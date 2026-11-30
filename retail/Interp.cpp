// NFS Build 28: the safety net. Code the build has no translation for (a miss of the dispatcher) runs here, in an interpreter that
// does what the translated code does (recomp/codegen.cpp: write_unit, control, slot_flow, simple): the same helpers for the FPU
// (clamping, rounding), the MMI, the COP2 macro instructions and VU0, the same cycle count (c.budget, flushed where the translation
// flushes it) and the same preempt checks. It reads the instructions from memory as they are now, and hands back to translated code
// at the first block that has a translation. An instruction it does not know stops the game as before.
//
// PS2_INTERP=0: off (a miss stops the game as before). PS2_INTERP=force: every unit that has labels in PS2_INTERP_LABELS runs here
// instead of its translation (the proof: the pictures must be the same bytes as the translated run's).

#include "Interp.h"
#include "ps2/memory.hpp"

#include "r5900.hpp"

#include <bit>
#include <algorithm>
#include <bitset>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace ps2::interp {

namespace {

using recomp::Flow;
using recomp::Insn;
using recomp::Op;

constexpr unsigned kMaxNesting = 8;  // codegen.cpp

// ---- labels (force mode) -------------------------------------------------------------------------------------------------------

struct UnitLabels {
    std::bitset<4096> at;
    std::uint32_t straight = 0xFFFFu;  // a register jump inside the unit takes entries 1..straight (Translation::hard)
};

std::unordered_map<std::string, std::unordered_map<std::uint32_t, UnitLabels>> g_labels;  // "main" or module name -> unit base -> labels
std::unordered_map<const UnitInfo *, const UnitLabels *> g_label_cache;
std::unordered_set<const UnitInfo *> g_label_missing;

void load_labels() {
    static bool loaded = false;
    if (loaded) return;
    loaded = true;
    const char *path = std::getenv("PS2_INTERP_LABELS");
    if (!path || !*path) {
        std::fprintf(stderr, "[interp] force: no PS2_INTERP_LABELS, every unit runs its translation\n");
        return;
    }
    std::FILE *f = std::fopen(path, "r");
    if (!f) {
        std::fprintf(stderr, "[interp] force: cannot read %s\n", path);
        return;
    }
    char line[256];
    UnitLabels *unit = nullptr;
    std::uint32_t base = 0;
    std::size_t units = 0, labels = 0;
    while (std::fgets(line, sizeof line, f)) {
        if (line[0] == 'U') {
            char key[160];
            unsigned b = 0, n = 0;
            if (std::sscanf(line, "U %159s %x %u", key, &b, &n) != 3) continue;
            unit = &g_labels[key][b];
            unit->straight = n;
            base = b;
            ++units;
        } else if (line[0] == 'L' && unit) {
            unsigned a = 0;
            if (std::sscanf(line, "L %x", &a) != 1 || a - base >= 16384u) continue;
            unit->at.set((a - base) >> 2);
            ++labels;
        }
    }
    std::fclose(f);
    std::fprintf(stderr, "[interp] force: %zu units, %zu labels from %s\n", units, labels, path);
}

// PS2_INTERP_ONLY=LO-HI (hex): force mode runs only the units whose first word is in [LO, HI) in the interpreter (to find a unit that
// differs from its translation by halves); the others run their translations.
bool forced_unit(std::uint32_t ubase) {
    static const std::pair<std::uint32_t, std::uint32_t> range = [] {
        std::pair<std::uint32_t, std::uint32_t> r{0u, UINT32_MAX};
        if (const char *e = std::getenv("PS2_INTERP_ONLY")) {
            unsigned lo = 0, hi = 0;
            if (std::sscanf(e, "%x-%x", &lo, &hi) == 2) r = {lo, hi};
            std::fprintf(stderr, "[interp] force: only units at 0x%08X-0x%08X\n", r.first, r.second);
        }
        return r;
    }();
    return ubase >= range.first && ubase < range.second;
}

const UnitLabels *labels_for(const Place &p, const UnitInfo *u, std::uint32_t ubase) {
    if (const auto it = g_label_cache.find(u); it != g_label_cache.end()) return it->second;
    const UnitLabels *found = nullptr;
    if (!forced_unit(ubase)) {
        g_label_cache.emplace(u, nullptr);
        return nullptr;
    }
    if (const auto k = g_labels.find(p.kind == Kind::Main ? std::string("main") : std::string(p.module->name)); k != g_labels.end())
        if (const auto at = k->second.find(ubase); at != k->second.end()) found = &at->second;
    if (!found && g_label_missing.insert(u).second)
        std::fprintf(stderr, "[interp] force: no labels for unit 0x%08X (%s), it runs its translation\n", ubase,
                     p.kind == Kind::Main ? "main" : p.module->name);
    g_label_cache.emplace(u, found);
    return found;
}

// ---- statistics ---------------------------------------------------------------------------------------------------------------

struct MissStats {
    std::uint64_t hits = 0, insns = 0;
    std::uint32_t ra = 0, back = 0;
};
std::unordered_map<std::uint32_t, MissStats> g_stats;
std::unordered_set<std::uint32_t> g_no_back;  // a hand back here found no code in the dispatcher: do not hand back here again
std::uint32_t g_handed = UINT32_MAX;
std::uint64_t g_total = 0, g_next_total = 1u << 20;
std::uint64_t g_ns = 0;   // time in the net at its outer level (with the translated code it calls)
unsigned g_nest = 0;
std::uint64_t now_ns() {
    return static_cast<std::uint64_t>(std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count());
}

const char *place_name(const Place &p) { return p.kind == Kind::Main ? "main" : p.kind == Kind::Module ? p.module->name : p.kind == Kind::Raw ? "window" : "gap"; }

// ---- the interpreter ----------------------------------------------------------------------------------------------------------

enum class R { Next, Done, Dispatch };

struct Next {
    enum Kind { Jump, Call, Return, Indirect, IndirectCall };
    Kind kind;
    std::uint32_t pc;   // Jump, Call: the target
    std::uint32_t ret;  // Call, IndirectCall
    std::uint32_t var;  // Return, Indirect, IndirectCall: the target read from the register
    bool known() const { return kind == Jump || kind == Call; }
    std::uint32_t where() const { return known() ? pc : var; }
};

bool complex_slot(const Insn &ds) { return recomp::has_delay_slot(ds.op) || ds.op == Op::Syscall; }

// ---- the translated words (force mode) ---------------------------------------------------------------------------------------
// The game can rewrite its own main program after loading it (UG2 PAL puts cvt.w.s over its soft-float float-to-int at 0x445480):
// the translation is of the words on the disc, so the proof reads those (PS2_INTERP_IMAGE, the boot ELF) for the main program's
// units. The safety net itself (misses) always reads memory as it is now.
struct Image {
    std::vector<std::uint8_t> bytes;  // indexed by address
    std::uint32_t lo = 0, hi = 0;     // the file-backed part of the loaded segments
};
const Image &image() {
    static const Image *const img = new Image([] {  // never destroyed: the summary at exit still reads it
        Image m;
        const char *path = std::getenv("PS2_INTERP_IMAGE");
        if (!path || !*path) return m;
        std::FILE *f = std::fopen(path, "rb");
        if (!f) {
            std::fprintf(stderr, "[interp] force: cannot read the image %s\n", path);
            return m;
        }
        std::vector<std::uint8_t> elf;
        std::uint8_t buf[65536];
        for (std::size_t n; (n = std::fread(buf, 1, sizeof buf, f)) > 0;) elf.insert(elf.end(), buf, buf + n);
        std::fclose(f);
        const auto u32 = [&](std::size_t o) { std::uint32_t v = 0; if (o + 4 <= elf.size()) std::memcpy(&v, &elf[o], 4); return v; };
        const auto u16 = [&](std::size_t o) { std::uint16_t v = 0; if (o + 2 <= elf.size()) std::memcpy(&v, &elf[o], 2); return v; };
        if (elf.size() < 0x34 || u32(0) != 0x464C457Fu) return m;
        const std::uint32_t phoff = u32(0x1C), phnum = u16(0x2C);
        m.lo = UINT32_MAX;
        for (std::uint32_t k = 0; k < phnum; ++k) {
            const std::size_t h = phoff + 32u * k;
            if (u32(h) != 1u) continue;
            const std::uint32_t off = u32(h + 4), va = u32(h + 8), fs = u32(h + 16);
            if (!fs || off + std::size_t(fs) > elf.size() || va >= kRamSize || va + fs > kRamSize) continue;
            if (m.bytes.size() < va + fs) m.bytes.resize(va + fs);
            std::memcpy(&m.bytes[va], &elf[off], fs);
            m.lo = std::min(m.lo, va);
            m.hi = std::max(m.hi, va + fs);
        }
        if (m.lo >= m.hi) return Image{};
        std::fprintf(stderr, "[interp] force: the main program's words from %s (0x%08X-0x%08X)\n", path, m.lo, m.hi);
        return m;
    }());
    return *img;
}
// Once, at the end of a force run: the words of the units that memory holds differently from the image.
void report_rewrites() {
    static bool done = false;
    const Image &m = image();
    if (done || m.bytes.empty()) return;
    done = true;
    unsigned words = 0, runs = 0;
    std::uint32_t run_at = 0, run_n = 0;
    std::string list;
    const auto close = [&] {
        if (!run_n) return;
        if (++runs <= 24) { char t[48]; std::snprintf(t, sizeof t, " %08X+%u", run_at, run_n); list += t; }
        run_n = 0;
    };
    for (std::uint32_t a = m.lo & ~3u; a + 4 <= m.hi; a += 4) {
        std::uint32_t ub = 0;
        if (!unit_at(main_place(), a, ub)) { close(); continue; }
        std::uint32_t x, y;
        std::memcpy(&x, &m.bytes[a], 4);
        std::memcpy(&y, PS2_RAM + a, 4);
        if (x == y) { close(); continue; }
        ++words;
        if (run_n && a == run_at + 4 * run_n) ++run_n;
        else { close(); run_at = a; run_n = 1; }
    }
    close();
    std::fprintf(stderr, "[interp] force: %u words of the main program's units differ in memory from the image (%u runs):%s%s\n", words, runs,
                 list.c_str(), runs > 24 ? " ..." : "");
}

struct Run {
    Cpu &c;
    const std::uint32_t depth;
    const Place place;
    const bool force;
    // force: the unit the code runs in, as the translated code does
    const UnitInfo *unit = nullptr;
    std::uint32_t ubase = 0, usize = 0;
    const UnitLabels *labels = nullptr;

    std::uint32_t pending = 0;
    std::uint32_t pc = 0, start = 0;
    std::uint64_t count = 0, next_hot = 1u << 20;
    bool block = true;  // at the start of a block (On: the place where the code may go back to its translation)
    unsigned zeros = 0;

    Run(Cpu &cpu, std::uint32_t d, const Place &p, bool f) : c(cpu), depth(d), place(p), force(f) {}

    // The instruction word at p: in force mode the main program's words as translated (image()), otherwise memory as it is now.
    std::uint32_t code(std::uint32_t p) const {
        if (force && place.kind == Kind::Main) {
            const Image &m = image();
            if (p >= m.lo && p + 4u <= m.hi) {
                std::uint32_t w;
                std::memcpy(&w, &m.bytes[p], 4);
                return w;
            }
        }
        return ld32(p);
    }

    std::uint32_t W(std::uint32_t r) const { return r ? c.r[r].w[0] : 0u; }
    std::uint64_t D(std::uint32_t r) const { return r ? c.r[r].d[0] : 0ull; }
    std::int64_t SD(std::uint32_t r) const { return r ? c.r[r].sd[0] : 0ll; }
    void set_w(std::uint32_t r, std::uint32_t v) {
        if (r) set32(c.r[r], v);
    }
    void set_d(std::uint32_t r, std::uint64_t v) {
        if (r) c.r[r].d[0] = v;
    }
    void link(std::uint32_t ret) { c.r[31].sd[0] = static_cast<std::int32_t>(ret); }

    void flush() {
        if (pending) c.budget -= static_cast<std::int32_t>(pending);
        pending = 0;
    }

    bool in_unit(std::uint32_t a) const { return a - ubase < usize; }
    bool label(std::uint32_t a) const { return in_unit(a) && labels->at.test((a - ubase) >> 2); }
    bool in_place(std::uint32_t a) const { return a - place.lo < place.hi - place.lo; }

    void bind(const UnitInfo *u, std::uint32_t ub, const UnitLabels *l) {
        unit = u;
        ubase = ub;
        usize = u->size;
        labels = l;
    }

    // A translated unit's tail call into another unit of its program: `unit(c, id, depth)`.
    R enter(std::uint32_t t) {
        const UnitInfo *u = nullptr;
        std::uint32_t ub = 0;
        const std::uint16_t id = raw_entry(place, t, u, ub);
        if (const UnitLabels *l = labels_for(place, u, ub)) {
            bind(u, ub, l);
            pc = t;
            return R::Next;
        }
        u->function(c, id, depth);
        return R::Done;
    }

    bool preempted(std::uint32_t t, std::uint32_t from) {
        if (t <= from && c.budget < 0 && preempt(c)) {
            c.pc = t | kUnwind;
            return true;
        }
        return false;
    }

    // codegen jump(t, from)
    R jump(std::uint32_t t, std::uint32_t from) {
        if (force) {
            if (in_unit(t)) {
                if (preempted(t, from)) return R::Done;
                if (label(t)) {
                    pc = t;
                    return R::Next;
                }
                c.pc = t;  // code of the unit without a label: through the dispatcher
                return R::Dispatch;
            }
            const UnitInfo *u = nullptr;
            std::uint32_t ub = 0;
            if (raw_entry(place, t, u, ub)) {
                if (preempted(t, from)) return R::Done;
                return enter(t);
            }
            c.pc = t;
            return R::Dispatch;
        }
        if (preempted(t, from)) return R::Done;
        if (in_place(t)) {
            pc = t;
            block = true;
            return R::Next;
        }
        c.pc = t;
        return R::Dispatch;
    }

    // codegen call_to(t, ret): a direct call; the caller goes on only when the callee returned to ret.
    R call_to(std::uint32_t t, std::uint32_t ret);

    // A register jump that is not a return (codegen control, Flow::JumpRegister; transfer, Next::Indirect).
    R indirect(std::uint32_t t) {
        c.pc = t;
        if (force) {
            if (in_unit(t)) {
                const std::uint16_t e = unit->entries[(t - ubase) >> 2];
                if (e && e <= labels->straight) {
                    pc = t;
                    return R::Next;
                }
            }
            return R::Dispatch;
        }
        if (in_place(t)) {
            pc = t;
            block = true;
            return R::Next;
        }
        return R::Dispatch;
    }

    R transfer(const Next &n, std::uint32_t from) {
        switch (n.kind) {
        case Next::Jump: return jump(n.pc, from);
        case Next::Call: {
            const R r = call_to(n.pc, n.ret);
            if (r != R::Next) return r;
            return jump(n.ret, from);
        }
        case Next::Return: c.pc = n.var; return R::Done;
        case Next::Indirect: return indirect(n.var);
        case Next::IndirectCall:
            c.pc = n.var;
            call(c, n.var, depth + 1u);
            if (c.pc != n.ret) return R::Done;
            return jump(n.ret, from);
        }
        return R::Done;
    }

    bool condition(const Insn &i) const {
        switch (i.op) {
        case Op::Beq: case Op::Beql: return D(i.rs()) == D(i.rt());
        case Op::Bne: case Op::Bnel: return D(i.rs()) != D(i.rt());
        case Op::Blez: case Op::Blezl: return SD(i.rs()) <= 0;
        case Op::Bgtz: case Op::Bgtzl: return SD(i.rs()) > 0;
        case Op::Bltz: case Op::Bltzl: case Op::Bltzal: case Op::Bltzall: return SD(i.rs()) < 0;
        case Op::Bgez: case Op::Bgezl: case Op::Bgezal: case Op::Bgezall: return SD(i.rs()) >= 0;
        case Op::Bc0f: case Op::Bc0fl: return !cpcond0(c);
        case Op::Bc0t: case Op::Bc0tl: return cpcond0(c);
        case Op::Bc1f: case Op::Bc1fl: return !(c.fcr31 & kFpuCondition);
        case Op::Bc1t: case Op::Bc1tl: return (c.fcr31 & kFpuCondition) != 0;
        case Op::Bc2f: case Op::Bc2fl: return !vu0_busy(c);
        case Op::Bc2t: case Op::Bc2tl: return vu0_busy(c);
        default: return false;
        }
    }

    R unsupported(std::uint32_t p) {
        stop(c, p, "unsupported delay slot");
        return R::Done;
    }

    // codegen slot_flow: the instruction at p runs as the delay slot of the pending transfer `next`.
    R slot_flow(std::uint32_t p, const Next &next, unsigned d) {
        const Insn x = recomp::decode(code(p), p);
        if (x.op == Op::Invalid || d > kMaxNesting) return unsupported(p);
        ++count;
        if (!recomp::has_delay_slot(x.op)) {
            if (x.op != Op::Syscall) {
                const R r = simple(x);
                if (r != R::Next) return r;
            } else {
                const std::uint32_t w = next.where();
                c.pc = w;
                syscall(c, p);
                if (c.pc != w) return R::Done;
            }
            return transfer(next, p);
        }
        const std::uint32_t ret = p + 8u, target = x.branch_target_of();
        const bool likely = recomp::flow(x.op) == Flow::BranchLikely || x.op == Op::Bltzall || x.op == Op::Bgezall;
        bool go = true, conditional = false;
        Next to{Next::Jump, target, 0, 0};
        switch (x.op) {
        case Op::J: break;
        case Op::Jal:
            link(ret);
            to = Next{Next::Call, target, ret, 0};
            break;
        case Op::Jr: {
            const std::uint32_t v = W(x.rs());
            to = Next{x.rs() == 31 ? Next::Return : Next::Indirect, 0, 0, v};
            break;
        }
        case Op::Jalr: {
            const std::uint32_t v = W(x.rs());
            if (x.rd()) c.r[x.rd()].sd[0] = static_cast<std::int32_t>(ret);
            to = Next{Next::IndirectCall, 0, ret, v};
            break;
        }
        case Op::Bltzal: case Op::Bgezal: case Op::Bltzall: case Op::Bgezall:
            conditional = true;
            go = condition(x);
            link(ret);
            to = Next{Next::Call, target, ret, 0};
            break;
        default:
            conditional = true;
            go = condition(x);
            break;
        }
        if (go) {
            if (x.op == Op::Bc1f || x.op == Op::Bc1t) return slot_flow(p + 4u, to, d + 1);
            if (next.known()) return slot_flow(next.pc, to, d + 1);
            return unsupported(p);
        }
        (void)conditional;
        if (!likely) return transfer(next, p);
        if (next.known()) {
            Next skipped = next;
            skipped.pc += 4u;
            return transfer(skipped, p);
        }
        return unsupported(p);
    }

    // codegen control(i, ds). R::Next with `fell`: the code goes on after the delay slot (the caller applies write_unit's rules).
    R control(const Insn &i, const Insn &ds, bool &fell) {
        const std::uint32_t a = i.pc, ret = a + 8u;
        c.budget -= static_cast<std::int32_t>(pending + 2u);
        pending = 0;
        fell = false;
        if (complex_slot(ds)) return slot_flow(a, Next{Next::Jump, a + 4u, 0, 0}, 0);
        const std::uint32_t t = i.branch_target_of();
        const auto slot = [&]() -> R {
            if (ds.op == Op::Invalid) return unsupported(a + 4u);
            ++count;
            return simple(ds);
        };
        switch (i.op) {
        case Op::Jal: {
            link(ret);
            if (const R r = slot(); r != R::Next) return r;
            if (const R r = call_to(t, ret); r != R::Next) return r;
            fell = true;
            return R::Next;
        }
        case Op::Bltzal: case Op::Bgezal: {
            const bool go = condition(i);
            link(ret);
            if (const R r = slot(); r != R::Next) return r;
            if (go)
                if (const R r = call_to(t, ret); r != R::Next) return r;
            fell = true;
            return R::Next;
        }
        case Op::Bltzall: case Op::Bgezall: {
            const bool go = condition(i);
            link(ret);
            if (go) {
                if (const R r = slot(); r != R::Next) return r;
                if (const R r = call_to(t, ret); r != R::Next) return r;
            }
            fell = true;
            return R::Next;
        }
        default: break;
        }
        switch (recomp::flow(i.op)) {
        case Flow::Branch: {
            const bool go = condition(i);
            if (const R r = slot(); r != R::Next) return r;
            if (go) return jump(t, a);
            fell = true;
            return R::Next;
        }
        case Flow::BranchLikely:
            if (condition(i)) {
                if (const R r = slot(); r != R::Next) return r;
                return jump(t, a);
            }
            fell = true;
            return R::Next;
        case Flow::Jump: {
            if (const R r = slot(); r != R::Next) return r;
            return jump(t, a);
        }
        case Flow::JumpRegister: {
            const std::uint32_t v = W(i.rs());
            if (const R r = slot(); r != R::Next) return r;
            if (i.rs() == 31) {
                c.pc = v;
                return R::Done;
            }
            return indirect(v);
        }
        case Flow::CallRegister: {
            const std::uint32_t v = W(i.rs());
            if (i.rd()) c.r[i.rd()].sd[0] = static_cast<std::int32_t>(ret);
            if (const R r = slot(); r != R::Next) return r;
            c.pc = v;
            call(c, v, depth + 1u);
            if (c.pc != ret) return R::Done;
            fell = true;
            return R::Next;
        }
        default:
            stop(c, a, recomp::name(i.op));
            return R::Done;
        }
    }

    R simple(const Insn &i);
    R loop();
};

// PS2_INTERP_VERIFY=LO-HI (hex), force mode, for finding a difference: each direct call to an address in [LO, HI) runs twice from the
// same start, first the translation and then the interpreter, and the processor and RAM after both are compared (the first 40
// differences are logged). Only for calls without side effects outside RAM and the processor (a preempt in the callee spoils it).
std::pair<std::uint32_t, std::uint32_t> verify_range() {
    static const std::pair<std::uint32_t, std::uint32_t> r = [] {
        std::pair<std::uint32_t, std::uint32_t> v{1u, 0u};
        if (const char *e = std::getenv("PS2_INTERP_VERIFY")) {
            unsigned lo = 0, hi = 0;
            if (std::sscanf(e, "%x-%x", &lo, &hi) == 2) v = {lo, hi};
            std::fprintf(stderr, "[interp] verify calls to 0x%08X-0x%08X\n", v.first, v.second);
        }
        return v;
    }();
    return r;
}
bool g_v_active = false;  // a check is running: the calls inside it are not checked on their own
bool verify_call(std::uint32_t t) {
    const auto r = verify_range();
    return !g_v_active && t >= r.first && t < r.second;
}
Cpu g_v_start, g_v_tr;
std::vector<std::uint8_t> g_v_ram0, g_v_ram1;
unsigned g_v_logged = 0;
std::uint64_t g_v_calls = 0, g_v_bad = 0;
void verify_before(Cpu &c, const UnitInfo *u, std::uint16_t id, std::uint32_t depth) {
    g_v_active = true;
    g_v_start = c;
    g_v_ram0.assign(PS2_RAM, PS2_RAM + kRamSize);
    u->function(c, id, depth);
    g_v_tr = c;
    g_v_ram1.assign(PS2_RAM, PS2_RAM + kRamSize);
    c = g_v_start;
    std::memcpy(PS2_RAM, g_v_ram0.data(), kRamSize);
}
void verify_after(const Cpu &c, std::uint32_t t, std::uint32_t ret) {
    g_v_active = false;
    ++g_v_calls;
    const Cpu &a = g_v_tr;
    char what[2048];
    int n = 0;
    const auto add = [&](const char *fmt, auto... v) {
        if (n < static_cast<int>(sizeof what) - 120) n += std::snprintf(what + n, sizeof what - n, fmt, v...);
    };
    for (int k = 0; k < 32; ++k)
        if (std::memcmp(&a.r[k], &c.r[k], sizeof a.r[k])) add(" r%d %016llX:%016llX/%016llX:%016llX", k, (unsigned long long)a.r[k].d[1], (unsigned long long)a.r[k].d[0], (unsigned long long)c.r[k].d[1], (unsigned long long)c.r[k].d[0]);
    if (std::memcmp(&a.hi, &c.hi, sizeof a.hi)) add(" hi %016llX/%016llX", (unsigned long long)a.hi.d[0], (unsigned long long)c.hi.d[0]);
    if (std::memcmp(&a.lo, &c.lo, sizeof a.lo)) add(" lo %016llX/%016llX", (unsigned long long)a.lo.d[0], (unsigned long long)c.lo.d[0]);
    if (a.sa != c.sa) add(" sa %X/%X", a.sa, c.sa);
    if (a.pc != c.pc) add(" pc %08X/%08X", a.pc, c.pc);
    if (a.budget != c.budget) add(" budget %d/%d", a.budget, c.budget);
    for (int k = 0; k < 32; ++k)
        if (a.f[k] != c.f[k]) add(" f%d %08X/%08X", k, a.f[k], c.f[k]);
    if (a.facc != c.facc) add(" facc %08X/%08X", a.facc, c.facc);
    if (a.fcr31 != c.fcr31) add(" fcr31 %08X/%08X", a.fcr31, c.fcr31);
    if (std::memcmp(&a.vu0, &c.vu0, sizeof a.vu0)) add(" vu0");
    if (std::memcmp(a.cop0, c.cop0, sizeof a.cop0)) add(" cop0");
    int rams = 0;
    for (std::uint32_t k = 0; k < kRamSize; k += 4)
        if (std::memcmp(&g_v_ram1[k], PS2_RAM + k, 4)) {
            std::uint32_t x, y;
            std::memcpy(&x, &g_v_ram1[k], 4);
            std::memcpy(&y, PS2_RAM + k, 4);
            if (++rams <= 6) add(" [%08X] %08X/%08X", k, x, y);
        }
    if (rams > 6) add(" (%d RAM words)", rams);
    if (!n) return;
    ++g_v_bad;
    if (g_v_logged < 2) {
        add(" | code at t:");
        for (int k = 0; k < 8; ++k) { std::uint32_t w; std::memcpy(&w, &g_v_ram0[(t & (kRamSize - 1)) + 4 * k], 4); add(" %08X", w); }
    }
    if (g_v_logged++ < 40)
        std::fprintf(stderr, "[interp] verify: call 0x%08X (ret 0x%08X, a0 %08X, f12 %08X) translated/interpreted:%s (calls %llu, bad %llu)\n", t, ret,
                     g_v_start.r[4].w[0], g_v_start.f[12], what, (unsigned long long)g_v_calls, (unsigned long long)g_v_bad);
}

R Run::call_to(std::uint32_t t, std::uint32_t ret) {
    if (force) {
        const UnitInfo *u = nullptr;
        std::uint32_t ub = 0;
        if (const std::uint16_t id = raw_entry(place, t, u, ub)) {
            if (depth >= kMaxDepth) {
                c.pc = t;
                return R::Done;
            }
            if (const UnitLabels *l = labels_for(place, u, ub)) {
                const bool check = verify_call(t);
                if (check) verify_before(c, u, id, depth + 1u);
                Run callee(c, depth + 1u, place, true);
                callee.bind(u, ub, l);
                callee.pc = callee.start = t;
                const R r = callee.loop();
                count += callee.count;
                if (r == R::Dispatch) dispatch(c, 0u, depth + 1u);
                if (check) verify_after(c, t, ret);
            } else {
                u->function(c, id, depth + 1u);
            }
        } else {
            call(c, t, depth + 1u);
        }
    } else {
        call(c, t, depth + 1u);  // through the dispatcher: translated code if there is some, else this net again (a miss of its own)
    }
    return c.pc != ret ? R::Done : R::Next;
}

R Run::loop() {
    for (;;) {
        if (force) {
            if (!in_unit(pc)) {  // codegen exit_to: off the end of the unit
                flush();
                const UnitInfo *u = nullptr;
                std::uint32_t ub = 0;
                if (!raw_entry(place, pc, u, ub)) {
                    c.pc = pc;
                    return R::Dispatch;
                }
                if (const R r = enter(pc); r != R::Next) return r;
            }
            if (label(pc)) flush();
        } else {
            if (!in_place(pc)) {
                flush();
                c.pc = pc;
                return R::Dispatch;
            }
            if (block) {
                block = false;
                bool back = false;
                if (pc != start && !g_no_back.count(pc)) {
                    const UnitInfo *u = nullptr;
                    std::uint32_t ub = 0;
                    if (place.kind == Kind::Main) back = raw_entry(place, pc, u, ub) != 0;
                    else if (place.kind == Kind::Module) back = raw_entry(place, pc, u, ub) != 0 && has_code(pc);
                }
                if (back) {
                    flush();
                    c.pc = pc;
                    g_handed = pc;
                    return R::Dispatch;
                }
            }
            if (count >= next_hot) {
                next_hot *= 2;
                std::fprintf(stderr, "[interp] HOT: %llu instructions in one stay (from 0x%08X, now 0x%08X, %s)\n",
                             static_cast<unsigned long long>(count), start, pc, place_name(place));
            }
        }
        const std::uint32_t word = code(pc);
        if (!force) {
            if (word == 0u) {
                if (++zeros >= 64u) {
                    flush();
                    stop(c, pc, "interpreter: 64 zero words in a row");
                    return R::Done;
                }
            } else {
                zeros = 0;
            }
        }
        const Insn i = recomp::decode(word, pc);
        ++count;
        const Flow fl = recomp::flow(i.op);
        if (fl == Flow::None) {
            if (const R r = simple(i); r != R::Next) return r;
            ++pending;
            pc += 4u;
            continue;
        }
        if (i.op == Op::Eret) {
            flush();
            c.pc = eret(c);
            return R::Dispatch;
        }
        if (fl == Flow::Stop) {
            flush();
            stop(c, pc, recomp::name(i.op));
            return R::Done;
        }
        const std::uint32_t a = pc;
        const Insn ds = recomp::decode(code(a + 4u), a + 4u);
        bool fell = false;
        if (const R r = control(i, ds, fell); r != R::Next) return r;
        if (!fell) continue;  // a jump inside: pc is set
        const std::uint32_t n = a + 8u;
        if (!force) {
            pc = n;
            block = true;
            continue;
        }
        if (label(a + 4u) || !in_unit(a + 4u)) {
            if (in_unit(n)) {
                if (label(n)) {
                    pc = n;
                    continue;
                }
                flush();
                c.pc = n;
                return R::Dispatch;
            }
            flush();  // exit_to(a + 8)
            const UnitInfo *u = nullptr;
            std::uint32_t ub = 0;
            if (!raw_entry(place, n, u, ub)) {
                c.pc = n;
                return R::Dispatch;
            }
            if (const R r = enter(n); r != R::Next) return r;
            continue;
        }
        pc = n;  // the delay slot is skipped, the code goes on after it
    }
}

R Run::simple(const Insn &i) {
    const std::uint32_t rs = i.rs(), rt = i.rt(), rd = i.rd(), sa = i.sa();
    const std::uint32_t fsf = (i.word >> 21) & 3u, ftf = (i.word >> 23) & 3u;
    const std::uint32_t addr = W(rs) + static_cast<std::uint32_t>(i.simm());
    const std::uint32_t pc = i.pc;
    Vu0Regs &v = c.vu0;
    switch (i.op) {
    case Op::Sll: if (i.word) set_w(rd, W(rt) << sa); break;
    case Op::Srl: set_w(rd, W(rt) >> sa); break;
    case Op::Sra: set_w(rd, static_cast<std::uint32_t>(static_cast<std::int32_t>(W(rt)) >> sa)); break;
    case Op::Sllv: set_w(rd, W(rt) << (W(rs) & 31u)); break;
    case Op::Srlv: set_w(rd, W(rt) >> (W(rs) & 31u)); break;
    case Op::Srav: set_w(rd, static_cast<std::uint32_t>(static_cast<std::int32_t>(W(rt)) >> (W(rs) & 31u))); break;
    case Op::Movz: if (rd && D(rt) == 0) c.r[rd].d[0] = D(rs); break;
    case Op::Movn: if (rd && D(rt) != 0) c.r[rd].d[0] = D(rs); break;
    case Op::Syscall:
        flush();
        c.pc = pc + 4u;
        syscall(c, pc);
        if (c.pc != pc + 4u) return R::Done;
        break;
    case Op::Break: breakpoint(c, pc); break;
    case Op::Sync: case Op::Cache: case Op::Pref: break;
    case Op::Mfhi: set_d(rd, c.hi.d[0]); break;
    case Op::Mflo: set_d(rd, c.lo.d[0]); break;
    case Op::Mfhi1: set_d(rd, c.hi.d[1]); break;
    case Op::Mflo1: set_d(rd, c.lo.d[1]); break;
    case Op::Mthi: c.hi.d[0] = D(rs); break;
    case Op::Mtlo: c.lo.d[0] = D(rs); break;
    case Op::Mthi1: c.hi.d[1] = D(rs); break;
    case Op::Mtlo1: c.lo.d[1] = D(rs); break;
    case Op::Dsllv: set_d(rd, D(rt) << (W(rs) & 63u)); break;
    case Op::Dsrlv: set_d(rd, D(rt) >> (W(rs) & 63u)); break;
    case Op::Dsrav: set_d(rd, static_cast<std::uint64_t>(SD(rt) >> (W(rs) & 63u))); break;
    case Op::Mult: mmi::mult(c, 0, W(rs), W(rt)); set_d(rd, c.lo.d[0]); break;
    case Op::Multu: mmi::multu(c, 0, W(rs), W(rt)); set_d(rd, c.lo.d[0]); break;
    case Op::Madd: mmi::madd(c, 0, W(rs), W(rt)); set_d(rd, c.lo.d[0]); break;
    case Op::Maddu: mmi::maddu(c, 0, W(rs), W(rt)); set_d(rd, c.lo.d[0]); break;
    case Op::Mult1: mmi::mult(c, 1, W(rs), W(rt)); set_d(rd, c.lo.d[1]); break;
    case Op::Multu1: mmi::multu(c, 1, W(rs), W(rt)); set_d(rd, c.lo.d[1]); break;
    case Op::Madd1: mmi::madd(c, 1, W(rs), W(rt)); set_d(rd, c.lo.d[1]); break;
    case Op::Maddu1: mmi::maddu(c, 1, W(rs), W(rt)); set_d(rd, c.lo.d[1]); break;
    case Op::Div: mmi::div(c, 0, W(rs), W(rt)); break;
    case Op::Divu: mmi::divu(c, 0, W(rs), W(rt)); break;
    case Op::Div1: mmi::div(c, 1, W(rs), W(rt)); break;
    case Op::Divu1: mmi::divu(c, 1, W(rs), W(rt)); break;
    case Op::Add: case Op::Addu: set_w(rd, W(rs) + W(rt)); break;
    case Op::Sub: case Op::Subu: set_w(rd, W(rs) - W(rt)); break;
    case Op::And: set_d(rd, D(rs) & D(rt)); break;
    case Op::Or: set_d(rd, D(rs) | D(rt)); break;
    case Op::Xor: set_d(rd, D(rs) ^ D(rt)); break;
    case Op::Nor: set_d(rd, ~(D(rs) | D(rt))); break;
    case Op::Mfsa: set_d(rd, c.sa); break;
    case Op::Mtsa: c.sa = W(rs) & 15u; break;
    case Op::Mtsab: c.sa = (W(rs) ^ i.uimm()) & 15u; break;
    case Op::Mtsah: c.sa = ((W(rs) ^ i.uimm()) & 7u) * 2u; break;
    case Op::Slt: set_d(rd, SD(rs) < SD(rt) ? 1ull : 0ull); break;
    case Op::Sltu: set_d(rd, D(rs) < D(rt) ? 1ull : 0ull); break;
    case Op::Dadd: case Op::Daddu: set_d(rd, D(rs) + D(rt)); break;
    case Op::Dsub: case Op::Dsubu: set_d(rd, D(rs) - D(rt)); break;
    case Op::Tge: if (SD(rs) >= SD(rt)) trap(c, pc); break;
    case Op::Tgeu: if (D(rs) >= D(rt)) trap(c, pc); break;
    case Op::Tlt: if (SD(rs) < SD(rt)) trap(c, pc); break;
    case Op::Tltu: if (D(rs) < D(rt)) trap(c, pc); break;
    case Op::Teq: if (D(rs) == D(rt)) trap(c, pc); break;
    case Op::Tne: if (D(rs) != D(rt)) trap(c, pc); break;
    case Op::Tgei: if (SD(rs) >= static_cast<std::int64_t>(i.simm())) trap(c, pc); break;
    case Op::Tgeiu: if (D(rs) >= static_cast<std::uint64_t>(static_cast<std::int64_t>(i.simm()))) trap(c, pc); break;
    case Op::Tlti: if (SD(rs) < static_cast<std::int64_t>(i.simm())) trap(c, pc); break;
    case Op::Tltiu: if (D(rs) < static_cast<std::uint64_t>(static_cast<std::int64_t>(i.simm()))) trap(c, pc); break;
    case Op::Teqi: if (SD(rs) == static_cast<std::int64_t>(i.simm())) trap(c, pc); break;
    case Op::Tnei: if (SD(rs) != static_cast<std::int64_t>(i.simm())) trap(c, pc); break;
    case Op::Dsll: set_d(rd, D(rt) << sa); break;
    case Op::Dsrl: set_d(rd, D(rt) >> sa); break;
    case Op::Dsra: set_d(rd, static_cast<std::uint64_t>(SD(rt) >> sa)); break;
    case Op::Dsll32: set_d(rd, D(rt) << (sa + 32u)); break;
    case Op::Dsrl32: set_d(rd, D(rt) >> (sa + 32u)); break;
    case Op::Dsra32: set_d(rd, static_cast<std::uint64_t>(SD(rt) >> (sa + 32u))); break;
    case Op::Addi: case Op::Addiu: set_w(rt, W(rs) + static_cast<std::uint32_t>(i.simm())); break;
    case Op::Slti: set_d(rt, SD(rs) < static_cast<std::int64_t>(i.simm()) ? 1ull : 0ull); break;
    case Op::Sltiu: set_d(rt, D(rs) < static_cast<std::uint64_t>(static_cast<std::int64_t>(i.simm())) ? 1ull : 0ull); break;
    case Op::Andi: set_d(rt, D(rs) & static_cast<std::uint64_t>(i.uimm())); break;
    case Op::Ori: set_d(rt, D(rs) | static_cast<std::uint64_t>(i.uimm())); break;
    case Op::Xori: set_d(rt, D(rs) ^ static_cast<std::uint64_t>(i.uimm())); break;
    case Op::Lui: if (rt) c.r[rt].sd[0] = static_cast<std::int32_t>(i.uimm() << 16); break;
    case Op::Daddi: case Op::Daddiu: set_d(rt, D(rs) + static_cast<std::uint64_t>(static_cast<std::int64_t>(i.simm()))); break;
    case Op::Ldl: if (rt) ldl(c.r[rt], addr); break;
    case Op::Ldr: if (rt) ldr(c.r[rt], addr); break;
    case Op::Lwl: if (rt) lwl(c.r[rt], addr); break;
    case Op::Lwr: if (rt) lwr(c.r[rt], addr); break;
    case Op::Sdl: sdl(c.r[rt], addr); break;
    case Op::Sdr: sdr(c.r[rt], addr); break;
    case Op::Swl: swl(c.r[rt], addr); break;
    case Op::Swr: swr(c.r[rt], addr); break;
    case Op::Lq:
        if (rt) ld128(addr & ~15u, c.r[rt]);
        else { Reg128 scratch; ld128(addr & ~15u, scratch); }
        break;
    case Op::Sq: st128(addr & ~15u, c.r[rt]); break;
    case Op::Lb: if (rt) c.r[rt].sd[0] = static_cast<std::int8_t>(ld8(addr)); else (void)ld8(addr); break;
    case Op::Lbu: if (rt) c.r[rt].d[0] = ld8(addr); else (void)ld8(addr); break;
    case Op::Lh: if (rt) c.r[rt].sd[0] = static_cast<std::int16_t>(ld16(addr)); else (void)ld16(addr); break;
    case Op::Lhu: if (rt) c.r[rt].d[0] = ld16(addr); else (void)ld16(addr); break;
    case Op::Lw: if (rt) set32(c.r[rt], ld32(addr)); else (void)ld32(addr); break;
    case Op::Lwu: if (rt) c.r[rt].d[0] = ld32(addr); else (void)ld32(addr); break;
    case Op::Ld: if (rt) c.r[rt].d[0] = ld64(addr); else (void)ld64(addr); break;
    case Op::Sb: st8(addr, static_cast<std::uint8_t>(W(rt))); break;
    case Op::Sh: st16(addr, static_cast<std::uint16_t>(W(rt))); break;
    case Op::Sw: st32(addr, W(rt)); break;
    case Op::Sd: st64(addr, D(rt)); break;
    case Op::Lwc1: c.f[i.ft()] = ld32(addr); break;
    case Op::Swc1: st32(addr, c.f[i.ft()]); break;
    case Op::Lqc2:
        if (i.ft()) ld128(addr & ~15u, v.vf[i.ft()]);
        else { Reg128 scratch; ld128(addr & ~15u, scratch); }
        break;
    case Op::Sqc2: st128(addr & ~15u, v.vf[i.ft()]); break;

    case Op::Plzcw: if (rd) mmi::plzcw(c.r[rd], c.r[rs]); break;
    case Op::Pmfhl: if (rd) mmi::pmfhl(c, c.r[rd], sa); break;
    case Op::Pmthl: mmi::pmthl(c, c.r[rs]); break;
    case Op::Psllh: if (rd) mmi::psllh(c.r[rd], c.r[rt], sa); break;
    case Op::Psrlh: if (rd) mmi::psrlh(c.r[rd], c.r[rt], sa); break;
    case Op::Psrah: if (rd) mmi::psrah(c.r[rd], c.r[rt], sa); break;
    case Op::Psllw: if (rd) mmi::psllw(c.r[rd], c.r[rt], sa); break;
    case Op::Psrlw: if (rd) mmi::psrlw(c.r[rd], c.r[rt], sa); break;
    case Op::Psraw: if (rd) mmi::psraw(c.r[rd], c.r[rt], sa); break;
#define MMI3(OP, FN) case Op::OP: if (rd) mmi::FN(c.r[rd], c.r[rs], c.r[rt]); break;
#define MMI2(OP, FN) case Op::OP: if (rd) mmi::FN(c.r[rd], c.r[rt]); break;
    MMI3(Paddw, paddw) MMI3(Psubw, psubw) MMI3(Pcgtw, pcgtw) MMI3(Pmaxw, pmaxw) MMI3(Paddh, paddh) MMI3(Psubh, psubh)
    MMI3(Pcgth, pcgth) MMI3(Pmaxh, pmaxh) MMI3(Paddb, paddb) MMI3(Psubb, psubb) MMI3(Pcgtb, pcgtb) MMI3(Paddsw, paddsw)
    MMI3(Psubsw, psubsw) MMI3(Pextlw, pextlw) MMI3(Ppacw, ppacw) MMI3(Paddsh, paddsh) MMI3(Psubsh, psubsh) MMI3(Pextlh, pextlh)
    MMI3(Ppach, ppach) MMI3(Paddsb, paddsb) MMI3(Psubsb, psubsb) MMI3(Pextlb, pextlb) MMI3(Ppacb, ppacb)
    MMI2(Pext5, pext5) MMI2(Ppac5, ppac5) MMI2(Pabsw, pabsw) MMI3(Pceqw, pceqw) MMI3(Pminw, pminw) MMI3(Padsbh, padsbh)
    MMI2(Pabsh, pabsh) MMI3(Pceqh, pceqh) MMI3(Pminh, pminh) MMI3(Pceqb, pceqb) MMI3(Padduw, padduw) MMI3(Psubuw, psubuw)
    MMI3(Pextuw, pextuw) MMI3(Padduh, padduh) MMI3(Psubuh, psubuh) MMI3(Pextuh, pextuh) MMI3(Paddub, paddub) MMI3(Psubub, psubub)
    MMI3(Pextub, pextub) MMI3(Psllvw, psllvw) MMI3(Psrlvw, psrlvw) MMI3(Psravw, psravw) MMI3(Pinth, pinth) MMI3(Pinteh, pinteh)
    MMI3(Pcpyld, pcpyld) MMI3(Pcpyud, pcpyud) MMI3(Pand, pand) MMI3(Pxor, pxor) MMI3(Por, por) MMI3(Pnor, pnor)
    MMI2(Pexeh, pexeh) MMI2(Prevh, prevh) MMI2(Pexew, pexew) MMI2(Prot3w, prot3w) MMI2(Pexch, pexch) MMI2(Pcpyh, pcpyh)
    MMI2(Pexcw, pexcw)
#undef MMI3
#undef MMI2
    case Op::Qfsrv: if (rd) mmi::qfsrv(c.r[rd], c.r[rs], c.r[rt], c.sa); break;
    case Op::Pmaddw: case Op::Pmsubw: { Reg128 scratch; mmi::pmaddw(c, rd ? c.r[rd] : scratch, c.r[rs], c.r[rt], i.op == Op::Pmsubw); break; }
    case Op::Pmadduw: { Reg128 scratch; mmi::pmadduw(c, rd ? c.r[rd] : scratch, c.r[rs], c.r[rt]); break; }
    case Op::Pmultw: { Reg128 scratch; mmi::pmultw(c, rd ? c.r[rd] : scratch, c.r[rs], c.r[rt]); break; }
    case Op::Pmultuw: { Reg128 scratch; mmi::pmultuw(c, rd ? c.r[rd] : scratch, c.r[rs], c.r[rt]); break; }
    case Op::Pmulth: case Op::Pmaddh: case Op::Pmsubh: {
        Reg128 scratch;
        mmi::pmulth(c, rd ? c.r[rd] : scratch, c.r[rs], c.r[rt], i.op == Op::Pmulth ? 0 : i.op == Op::Pmaddh ? 1 : 2);
        break;
    }
    case Op::Phmadh: case Op::Phmsbh: { Reg128 scratch; mmi::phmadh(c, rd ? c.r[rd] : scratch, c.r[rs], c.r[rt], i.op == Op::Phmsbh); break; }
    case Op::Pdivw: mmi::pdivw(c, c.r[rs], c.r[rt]); break;
    case Op::Pdivuw: mmi::pdivuw(c, c.r[rs], c.r[rt]); break;
    case Op::Pdivbw: mmi::pdivbw(c, c.r[rs], c.r[rt]); break;
    case Op::Pmfhi: if (rd) c.r[rd] = c.hi; break;
    case Op::Pmflo: if (rd) c.r[rd] = c.lo; break;
    case Op::Pmthi: c.hi = c.r[rs]; break;
    case Op::Pmtlo: c.lo = c.r[rs]; break;

    case Op::Mfc0:
        if (rd == 25) flush();
        if (rt) set32(c.r[rt], rd == 25 ? mfperf(c, i.word & 63u) : mfc0(c, rd, i.word & 7u));
        break;
    case Op::Mtc0:
        if (rd == 25) flush();
        if (rd == 25) mtperf(c, i.word & 63u, W(rt));
        else mtc0(c, rd, W(rt));
        break;
    case Op::Ei: set_interrupts(c, true); break;
    case Op::Di: set_interrupts(c, false); break;
    case Op::Tlbr: case Op::Tlbwi: case Op::Tlbwr: case Op::Tlbp: stop(c, pc, recomp::name(i.op)); break;

    case Op::Mfc1: set_w(rt, c.f[i.fs()]); break;
    case Op::Mtc1: c.f[i.fs()] = W(rt); break;
    case Op::Cfc1: if (rt) set32(c.r[rt], cfc1(c, i.fs())); break;
    case Op::Ctc1: ctc1(c, i.fs(), W(rt)); break;
    case Op::AddS: c.f[i.fd()] = fp::ee::add(c.fcr31, c.f[i.fs()], c.f[i.ft()]); break;
    case Op::SubS: c.f[i.fd()] = fp::ee::sub(c.fcr31, c.f[i.fs()], c.f[i.ft()]); break;
    case Op::MulS: c.f[i.fd()] = fp::ee::mul(c.fcr31, c.f[i.fs()], c.f[i.ft()]); break;
    case Op::DivS: c.f[i.fd()] = fp::ee::div(c.fcr31, c.f[i.fs()], c.f[i.ft()]); break;
    case Op::SqrtS: c.f[i.fd()] = fp::ee::sqrt(c.fcr31, c.f[i.ft()]); break;
    case Op::AbsS: c.f[i.fd()] = c.f[i.fs()] & fp::kAbs; break;
    case Op::MovS: c.f[i.fd()] = c.f[i.fs()]; break;
    case Op::NegS: c.f[i.fd()] = c.f[i.fs()] ^ fp::kSign; break;
    case Op::RsqrtS: c.f[i.fd()] = fp::ee::rsqrt(c.fcr31, c.f[i.fs()], c.f[i.ft()]); break;
    case Op::AddaS: c.facc = fp::ee::add(c.fcr31, c.f[i.fs()], c.f[i.ft()]); break;
    case Op::SubaS: c.facc = fp::ee::sub(c.fcr31, c.f[i.fs()], c.f[i.ft()]); break;
    case Op::MulaS: c.facc = fp::ee::mul(c.fcr31, c.f[i.fs()], c.f[i.ft()]); break;
    case Op::MaddS: c.f[i.fd()] = fp::ee::madd(c.fcr31, c.facc, c.f[i.fs()], c.f[i.ft()]); break;
    case Op::MsubS: c.f[i.fd()] = fp::ee::msub(c.fcr31, c.facc, c.f[i.fs()], c.f[i.ft()]); break;
    case Op::MaddaS: c.facc = fp::ee::madd(c.fcr31, c.facc, c.f[i.fs()], c.f[i.ft()]); break;
    case Op::MsubaS: c.facc = fp::ee::msub(c.fcr31, c.facc, c.f[i.fs()], c.f[i.ft()]); break;
    case Op::CvtWS: c.f[i.fd()] = fp::cvt_w_s(c.f[i.fs()]); break;
    case Op::CvtSW: c.f[i.fd()] = fp::cvt_s_w(c.f[i.fs()]); break;
    case Op::MaxS: c.f[i.fd()] = fp::max(c.f[i.fs()], c.f[i.ft()]); break;
    case Op::MinS: c.f[i.fd()] = fp::min(c.f[i.fs()], c.f[i.ft()]); break;
    case Op::CF: fpu_compare(c, false); break;
    case Op::CEq: fpu_compare(c, fp::key(c.f[i.fs()]) == fp::key(c.f[i.ft()])); break;
    case Op::CLt: fpu_compare(c, fp::key(c.f[i.fs()]) < fp::key(c.f[i.ft()])); break;
    case Op::CLe: fpu_compare(c, fp::key(c.f[i.fs()]) <= fp::key(c.f[i.ft()])); break;

    case Op::Qmfc2:
        if (i.word & 1u) vu0_wait(c);
        if (rt) c.r[rt] = v.vf[i.fs()];
        break;
    case Op::Qmtc2:
        if (i.word & 1u) vu0_wait(c);
        if (i.fs()) v.vf[i.fs()] = c.r[rt];
        break;
    case Op::Cfc2:
        if (i.fs() < 16) set_w(rt, v.vi[i.fs()]);
        else if (rt) set32(c.r[rt], cfc2(c, i.fs()));
        break;
    case Op::Ctc2:
        if (i.fs() < 16) vu::set_vi(v, i.fs(), W(rt));
        else ctc2(c, i.fs(), W(rt));
        break;
    // The four-lane helpers, always with the flags: where the translation leaves them out (<0>) nothing can see them.
    case Op::Vaddbc: vu::addbc4<true>(v, i.dest(), i.fd(), i.fs(), v.vf[i.ft()].w[i.bc()]); break;
    case Op::Vsubbc: vu::subbc4<true>(v, i.dest(), i.fd(), i.fs(), v.vf[i.ft()].w[i.bc()]); break;
    case Op::Vmaddbc: vu::maddbc4<true>(v, i.dest(), i.fd(), i.fs(), v.vf[i.ft()].w[i.bc()]); break;
    case Op::Vmsubbc: vu::msubbc4<true>(v, i.dest(), i.fd(), i.fs(), v.vf[i.ft()].w[i.bc()]); break;
    case Op::Vmaxbc: vu::maxbc4(v, i.dest(), i.fd(), i.fs(), v.vf[i.ft()].w[i.bc()]); break;
    case Op::Vminibc: vu::minibc4(v, i.dest(), i.fd(), i.fs(), v.vf[i.ft()].w[i.bc()]); break;
    case Op::Vmulbc: vu::mulbc4<true>(v, i.dest(), i.fd(), i.fs(), v.vf[i.ft()].w[i.bc()]); break;
    case Op::Vmulq: vu::mulbc4<true>(v, i.dest(), i.fd(), i.fs(), v.q); break;
    case Op::Vmaxi: vu::maxbc4(v, i.dest(), i.fd(), i.fs(), v.i); break;
    case Op::Vmuli: vu::mulbc4<true>(v, i.dest(), i.fd(), i.fs(), v.i); break;
    case Op::Vminii: vu::minibc4(v, i.dest(), i.fd(), i.fs(), v.i); break;
    case Op::Vaddq: vu::addbc4<true>(v, i.dest(), i.fd(), i.fs(), v.q); break;
    case Op::Vmaddq: vu::maddbc4<true>(v, i.dest(), i.fd(), i.fs(), v.q); break;
    case Op::Vaddi: vu::addbc4<true>(v, i.dest(), i.fd(), i.fs(), v.i); break;
    case Op::Vmaddi: vu::maddbc4<true>(v, i.dest(), i.fd(), i.fs(), v.i); break;
    case Op::Vsubq: vu::subbc4<true>(v, i.dest(), i.fd(), i.fs(), v.q); break;
    case Op::Vmsubq: vu::msubbc4<true>(v, i.dest(), i.fd(), i.fs(), v.q); break;
    case Op::Vsubi: vu::subbc4<true>(v, i.dest(), i.fd(), i.fs(), v.i); break;
    case Op::Vmsubi: vu::msubbc4<true>(v, i.dest(), i.fd(), i.fs(), v.i); break;
    case Op::Vadd: vu::add4<true>(v, i.dest(), i.fd(), i.fs(), i.ft()); break;
    case Op::Vmadd: vu::madd4<true>(v, i.dest(), i.fd(), i.fs(), i.ft()); break;
    case Op::Vmul: vu::mul4<true>(v, i.dest(), i.fd(), i.fs(), i.ft()); break;
    case Op::Vmax: vu::max4(v, i.dest(), i.fd(), i.fs(), i.ft()); break;
    case Op::Vsub: vu::sub4<true>(v, i.dest(), i.fd(), i.fs(), i.ft()); break;
    case Op::Vmsub: vu::msub4<true>(v, i.dest(), i.fd(), i.fs(), i.ft()); break;
    case Op::Vmini: vu::mini4(v, i.dest(), i.fd(), i.fs(), i.ft()); break;
    case Op::Vopmsub: vu::opmsub4<true>(v, i.fd(), i.fs(), i.ft()); break;
    case Op::Viadd: vu::set_vi(v, i.fd(), v.vi[i.fs()] + v.vi[i.ft()]); break;
    case Op::Visub: vu::set_vi(v, i.fd(), v.vi[i.fs()] - v.vi[i.ft()]); break;
    case Op::Viaddi: vu::set_vi(v, i.ft(), v.vi[i.fs()] + i.imm5()); break;
    case Op::Viand: vu::set_vi(v, i.fd(), v.vi[i.fs()] & v.vi[i.ft()]); break;
    case Op::Vior: vu::set_vi(v, i.fd(), v.vi[i.fs()] | v.vi[i.ft()]); break;
    case Op::Vcallms: vcallms(c, i.imm15() * 8u); break;
    case Op::Vcallmsr: vcallms(c, v.cmsar0 * 8u); break;
    case Op::Vaddabc: vu::addabc4<true>(v, i.dest(), i.fs(), v.vf[i.ft()].w[i.bc()]); break;
    case Op::Vsubabc: vu::subabc4<true>(v, i.dest(), i.fs(), v.vf[i.ft()].w[i.bc()]); break;
    case Op::Vmaddabc: vu::maddabc4<true>(v, i.dest(), i.fs(), v.vf[i.ft()].w[i.bc()]); break;
    case Op::Vmsubabc: vu::msubabc4<true>(v, i.dest(), i.fs(), v.vf[i.ft()].w[i.bc()]); break;
    case Op::Vmulabc: vu::mulabc4<true>(v, i.dest(), i.fs(), v.vf[i.ft()].w[i.bc()]); break;
    case Op::Vmulaq: vu::mulabc4<true>(v, i.dest(), i.fs(), v.q); break;
    case Op::Vmulai: vu::mulabc4<true>(v, i.dest(), i.fs(), v.i); break;
    case Op::Vaddaq: vu::addabc4<true>(v, i.dest(), i.fs(), v.q); break;
    case Op::Vmaddaq: vu::maddabc4<true>(v, i.dest(), i.fs(), v.q); break;
    case Op::Vaddai: vu::addabc4<true>(v, i.dest(), i.fs(), v.i); break;
    case Op::Vmaddai: vu::maddabc4<true>(v, i.dest(), i.fs(), v.i); break;
    case Op::Vsubaq: vu::subabc4<true>(v, i.dest(), i.fs(), v.q); break;
    case Op::Vmsubaq: vu::msubabc4<true>(v, i.dest(), i.fs(), v.q); break;
    case Op::Vsubai: vu::subabc4<true>(v, i.dest(), i.fs(), v.i); break;
    case Op::Vmsubai: vu::msubabc4<true>(v, i.dest(), i.fs(), v.i); break;
    case Op::Vadda: vu::adda4<true>(v, i.dest(), i.fs(), i.ft()); break;
    case Op::Vmadda: vu::madda4<true>(v, i.dest(), i.fs(), i.ft()); break;
    case Op::Vmula: vu::mula4<true>(v, i.dest(), i.fs(), i.ft()); break;
    case Op::Vsuba: vu::suba4<true>(v, i.dest(), i.fs(), i.ft()); break;
    case Op::Vmsuba: vu::msuba4<true>(v, i.dest(), i.fs(), i.ft()); break;
    case Op::Vopmula: vu::opmula4<true>(v, i.fs(), i.ft()); break;
    case Op::Vitof0: vu::itof(v, i.dest(), i.ft(), i.fs(), 0); break;
    case Op::Vitof4: vu::itof(v, i.dest(), i.ft(), i.fs(), 4); break;
    case Op::Vitof12: vu::itof(v, i.dest(), i.ft(), i.fs(), 12); break;
    case Op::Vitof15: vu::itof(v, i.dest(), i.ft(), i.fs(), 15); break;
    case Op::Vftoi0: vu::ftoi4(v, i.dest(), i.ft(), i.fs(), 0); break;
    case Op::Vftoi4: vu::ftoi4(v, i.dest(), i.ft(), i.fs(), 4); break;
    case Op::Vftoi12: vu::ftoi4(v, i.dest(), i.ft(), i.fs(), 12); break;
    case Op::Vftoi15: vu::ftoi4(v, i.dest(), i.ft(), i.fs(), 15); break;
    case Op::Vabs: vu::abs4(v, i.dest(), i.ft(), i.fs()); break;
    case Op::Vmove: vu::move4(v, i.dest(), i.ft(), i.fs()); break;
    case Op::Vmr32: vu::mr32_4(v, i.dest(), i.ft(), i.fs()); break;
    case Op::Vclip: vu::clip(v, i.fs(), i.ft()); break;
    case Op::Vnop: case Op::Vwaitq: break;
    case Op::Vlqi: lqc2_vu(c, i.dest(), i.ft(), v.vi[i.fs()]); vu::set_vi(v, i.fs(), v.vi[i.fs()] + 1u); break;
    case Op::Vsqi: sqc2_vu(c, i.dest(), i.fs(), v.vi[i.ft()]); vu::set_vi(v, i.ft(), v.vi[i.ft()] + 1u); break;
    case Op::Vlqd: vu::set_vi(v, i.fs(), v.vi[i.fs()] - 1u); lqc2_vu(c, i.dest(), i.ft(), v.vi[i.fs()]); break;
    case Op::Vsqd: vu::set_vi(v, i.ft(), v.vi[i.ft()] - 1u); sqc2_vu(c, i.dest(), i.fs(), v.vi[i.ft()]); break;
    case Op::Vdiv: vu::div(v, v.vf[i.fs()].w[fsf], v.vf[i.ft()].w[ftf]); break;
    case Op::Vsqrt: vu::sqrt(v, v.vf[i.ft()].w[ftf]); break;
    case Op::Vrsqrt: vu::rsqrt(v, v.vf[i.fs()].w[fsf], v.vf[i.ft()].w[ftf]); break;
    case Op::Vmtir: vu::set_vi(v, i.ft(), v.vf[i.fs()].w[fsf]); break;
    case Op::Vmfir: vu::mfir(v, i.dest(), i.ft(), i.fs()); break;
    case Op::Vilwr: {
        std::uint16_t value;
        __builtin_memcpy(&value, vu0_data() + vu0_addr(v.vi[i.fs()]) + 4u * static_cast<std::uint32_t>(std::countl_zero(i.dest() << 28)), 2);
        vu::set_vi(v, i.ft(), value);
        break;
    }
    case Op::Viswr:
        for (int k = 0; k < 4; ++k)
            if (vu::lane(i.dest(), k)) {
                const std::uint32_t value = v.vi[i.ft()];
                __builtin_memcpy(vu0_data() + vu0_addr(v.vi[i.fs()]) + 4u * k, &value, 4);
            }
        break;
    case Op::Vrnext:
        v.r = vu::rand_next(v.r);
        vu::apply(v, i.dest(), i.ft(), [&](int) { return v.r | fp::kOne; });
        break;
    case Op::Vrget: vu::apply(v, i.dest(), i.ft(), [&](int) { return v.r | fp::kOne; }); break;
    case Op::Vrinit: v.r = v.vf[i.fs()].w[fsf] & 0x7FFFFFu; break;
    case Op::Vrxor: v.r = (v.r ^ v.vf[i.fs()].w[fsf]) & 0x7FFFFFu; break;

    default:
        stop(c, pc, recomp::name(i.op));
        return R::Done;
    }
    return R::Next;
}

void count_total(std::uint64_t n) {
    g_total += n;
    if (g_total >= g_next_total) {
        g_next_total *= 2;
        std::fprintf(stderr, "[interp] %llu instructions in the interpreter so far (%zu miss addresses, %.1f ms in the net)\n",
                     static_cast<unsigned long long>(g_total), g_stats.size(), g_ns / 1e6);
    }
}

void summary() {
    if (!g_total) return;
    if (mode() == Mode::Force) report_rewrites();
    std::vector<std::pair<std::uint64_t, std::uint32_t>> top;
    for (const auto &[pc, s] : g_stats) top.emplace_back(s.insns, pc);
    std::sort(top.rbegin(), top.rend());
    std::fprintf(stderr, "[interp] summary: %llu instructions, %.1f ms in the net (with the translated calls it made), %zu miss addresses\n",
                 static_cast<unsigned long long>(g_total), g_ns / 1e6, g_stats.size());
    for (std::size_t k = 0; k < top.size() && k < 12; ++k) {
        const MissStats &s = g_stats[top[k].second];
        std::fprintf(stderr, "[interp]   0x%08X ra 0x%08X: %llu hits, %llu instructions\n", top[k].second, s.ra,
                     static_cast<unsigned long long>(s.hits), static_cast<unsigned long long>(s.insns));
    }
}

}

Mode mode() {
    static const Mode m = [] {
        const char *e = std::getenv("PS2_INTERP");
        Mode chosen = Mode::On;
        if (e && e[0] == '0') chosen = Mode::Off;
        else if (e && std::strcmp(e, "force") == 0) chosen = Mode::Force;
        std::fprintf(stderr, "[interp] safety net %s (PS2_INTERP)\n", chosen == Mode::Off ? "off" : chosen == Mode::Force ? "force" : "on");
        if (chosen != Mode::Off) std::atexit(summary);
        return chosen;
    }();
    return m;
}

int run_force(Cpu &c, std::uint32_t depth, const Place &p) {
    load_labels();
    std::uint32_t ub = 0;
    const UnitInfo *u = unit_at(p, c.pc, ub);
    if (!u) return 0;
    const UnitLabels *l = labels_for(p, u, ub);
    if (!l) return 0;
    Run r(c, depth, p, true);
    r.bind(u, ub, l);
    r.pc = r.start = c.pc;
    const bool outer = g_nest++ == 0;
    const std::uint64_t t0 = outer ? now_ns() : 0;
    const R res = r.loop();
    if (outer) g_ns += now_ns() - t0;
    --g_nest;
    count_total(r.count);
    return res == R::Dispatch ? 2 : 1;
}

int run_miss(Cpu &c, std::uint32_t depth) {
    const std::uint32_t pc = c.pc;
    if (pc & 3u) return 0;
    Place p;
    if (!place_for_miss(pc, p)) return 0;
    if (pc == g_handed) {
        g_no_back.insert(pc);
        std::fprintf(stderr, "[interp] 0x%08X: handed back, but the dispatcher has no code there; no hand back there again\n", pc);
    }
    g_handed = UINT32_MAX;
    MissStats &s = g_stats[pc];
    if (!s.hits) {
        s.ra = c.r[31].w[0];
        record(pc);
    }
    ++s.hits;
    Run r(c, depth, p, false);
    r.pc = r.start = pc;
    const bool outer = g_nest++ == 0;
    const std::uint64_t t0 = outer ? now_ns() : 0;
    const R res = r.loop();
    if (outer) g_ns += now_ns() - t0;
    --g_nest;
    MissStats &after = g_stats[pc];  // the run may have added misses of its own (the map can rehash)
    after.insns += r.count;
    after.back = res == R::Dispatch ? c.pc : 0u;
    if ((after.hits & (after.hits - 1)) == 0)
        std::fprintf(stderr, "[interp] miss 0x%08X ra 0x%08X (%s 0x%08X-0x%08X): hit %llu, %llu instructions this time, %llu in all, %s 0x%08X\n", pc,
                     after.ra, place_name(p), p.lo, p.hi, static_cast<unsigned long long>(after.hits), static_cast<unsigned long long>(r.count),
                     static_cast<unsigned long long>(after.insns), res == R::Dispatch ? "back at" : "returned to", c.pc);
    count_total(r.count);
    return res == R::Dispatch ? 2 : 1;
}

}
