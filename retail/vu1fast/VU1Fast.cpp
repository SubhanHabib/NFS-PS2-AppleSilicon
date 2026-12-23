// vu1gpu: a cheaper VU1 on 64-bit ARM, behind PS2_VU1 (off by default).
//   PS2_VU1=fast   both parts below
//   PS2_VU1=math   only the fast maths
//   PS2_VU1=keys   only the remembered program keys
// Fast maths: every VU table is built twice. The second build uses vu1gpu/src/fast/ps2/vu_ops.hpp (NEON helpers, and the late
// clean-up of denormals with FPCR.FIZ, the ARM twin of the x86 DAZ bit). It is used only when the processor has FEAT_AFP and
// a self-test of the bit passes; otherwise the normal table stays.
// Remembered keys: after new microcode arrives the runner works out a program's key again (reachable() and a byte hash).
// Here each start address keeps the instruction words that key came from; if they are all the same the key is the same,
// because reachable() and program_key() read code only at those addresses.
// The [vu1] line at start also says which code of the two runtime patches runs (vif.patch, gif.patch; PS2_VIFGIF=old for the old).
#include "VU1Fast.h"
#include "runtime/vifgif.hpp"
#if defined(PS2_VU_ARM)
#error "the fast vu_ops.hpp must only reach the fast tables"
#endif
#include "gs/queue.hpp"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <unordered_map>
#include <vector>
#if defined(__APPLE__)
#include <sys/sysctl.h>
#endif

#define VU1FAST_TABLE(tag) void tag##_register_vu_fast();
#if defined(__aarch64__)
VU1FAST_TABLE(hp2)
#ifdef NFS_MODULE_ug
VU1FAST_TABLE(ug)
#endif
#ifdef NFS_MODULE_ug2
VU1FAST_TABLE(ug2)
#endif
#ifdef NFS_MODULE_mw
VU1FAST_TABLE(mw)
#endif
#ifdef NFS_MODULE_carbon
VU1FAST_TABLE(carbon)
#endif
#ifdef NFS_MODULE_prostreet
VU1FAST_TABLE(prostreet)
#endif
#ifdef NFS_MODULE_undercover
VU1FAST_TABLE(undercover)
#endif
#endif

namespace ps2::vu {
namespace {
struct FastTable { const Program *table; std::uint32_t count; std::vector<ProgramFn> fns; };
std::vector<FastTable> &fast_tables() { static std::vector<FastTable> t; return t; }
}
// The fast tables call this (register_programs is renamed for them, VU1Fast.cmake).
void register_programs_fast(const Program *p, std::uint32_t count) {
    FastTable t{p, count, {}};
    for (std::uint32_t i = 0; i < count; ++i) t.fns.push_back(p[i].function);
    fast_tables().push_back(std::move(t));
}
}

namespace ps2::vu::fast {
ProgramFn g_quick[2][2048];
bool g_quick_on = false;
void forget(int unit) { std::memset(g_quick[unit & 1], 0, sizeof g_quick[0]); }
namespace {
// FPCR.FIZ must read a denormal input as zero, keep a denormal result (FZ off), and change nothing when clear.
bool fiz_self_test(char *why, std::size_t n) {
#if defined(__aarch64__)
    int afp = 0;
#if defined(__APPLE__)
    std::size_t len = sizeof afp;
    if (sysctlbyname("hw.optional.arm.FEAT_AFP", &afp, &len, nullptr, 0) != 0) afp = 0;
#endif
    if (!afp) { std::snprintf(why, n, "no FEAT_AFP"); return false; }
    std::uint32_t in_on, in_off, out_on;
    __asm__ volatile(
        "mrs x9, fpcr\n"
        "orr x10, x9, #1\n"
        "fmov s1, %w[one]\n"
        "fmov s0, %w[tiny]\n"
        "msr fpcr, x10\n"
        "fmul s2, s0, s1\n"      // denormal * 1 with FIZ: 0
        "fmov s0, %w[small]\n"
        "fmov s3, %w[half]\n"
        "fmul s3, s0, s3\n"      // 2^-126 * 0.5 with FIZ: denormal result kept
        "msr fpcr, x9\n"
        "fmov s0, %w[tiny]\n"
        "fmul s0, s0, s1\n"      // denormal * 1 without FIZ: unchanged
        "fmov %w[on], s2\n"
        "fmov %w[out], s3\n"
        "fmov %w[off], s0\n"
        : [on] "=&r"(in_on), [off] "=&r"(in_off), [out] "=&r"(out_on)
        : [one] "r"(0x3F800000u), [tiny] "r"(0x00000123u), [small] "r"(0x00800000u), [half] "r"(0x3F000000u)
        : "x9", "x10", "v0", "v1", "v2", "v3");
    if (in_on != 0 || out_on != 0x00400000u || in_off != 0x00000123u) {
        std::snprintf(why, n, "self-test failed (%08X %08X %08X)", in_on, out_on, in_off);
        return false;
    }
    return true;
#else
    std::snprintf(why, n, "not 64-bit ARM");
    return false;
#endif
}
// What PS2_VU1 means when it is not set: the build's VU1FAST_DEFAULT (VU1Fast.cmake), "off" unless the build says otherwise.
#if defined(VU1FAST_DEFAULT_fast)
#define VU1FAST_DEFAULT "fast"
#elif defined(VU1FAST_DEFAULT_math)
#define VU1FAST_DEFAULT "math"
#elif defined(VU1FAST_DEFAULT_keys)
#define VU1FAST_DEFAULT "keys"
#else
#define VU1FAST_DEFAULT "off"
#endif
struct Mode { bool math = false, keys = false; };
// For the log line: the two runtime patches (VU1Fast.cmake sets VU1FAST_*_PATCHED when it builds them) and PS2_VIFGIF.
// The NEON unpack exists only on 64-bit ARM without SSE4.1; elsewhere vif.cpp runs as it was.
void vifgif_text(char *s, std::size_t n) {
#if defined(VU1FAST_VIF_PATCHED) && defined(__aarch64__) && !defined(__SSE4_1__)
    constexpr bool vif = true;
#else
    constexpr bool vif = false;
#endif
#if defined(VU1FAST_GIF_PATCHED)
    constexpr bool gif = true;
#else
    constexpr bool gif = false;
#endif
    const bool old = vu1fast::vifgif_old();
    if (vif && gif) {
        std::snprintf(s, n, "%s", old ? "vif/gif old (PS2_VIFGIF=old)" : "vif/gif new (NEON unpack, no zero-fill)");
    } else if (!vif && !gif) {
        std::snprintf(s, n, "vif/gif plain (patches not built)");
    } else {
        std::snprintf(s, n, "vif %s, gif %s", !vif ? "plain (not built)" : old ? "old (PS2_VIFGIF=old)" : "new (NEON unpack)",
                      !gif ? "plain (not built)" : old ? "old (PS2_VIFGIF=old)" : "new (no zero-fill)");
    }
}
// PS2_VU1_QUICK=0 turns the quick dispatch off while the rest stays on (to measure what it saves).
bool quick_allowed() { const char *v = std::getenv("PS2_VU1_QUICK"); return !v || std::strcmp(v, "0") != 0; }
const Mode &mode() {
    static const Mode m = [] {
        Mode r;
        const char *v = std::getenv("PS2_VU1");
        const bool given = v != nullptr;
        if (!given) v = VU1FAST_DEFAULT;
        char vifgif[96];
        vifgif_text(vifgif, sizeof vifgif);
        if (std::strcmp(v, "off") == 0) {
            std::fprintf(stderr, "[vu1] PS2_VU1=off%s: normal tables, %s\n", given ? "" : " (build default)", vifgif);
            return r;
        }
        const bool all = std::strcmp(v, "fast") == 0;
        r.keys = all || std::strcmp(v, "keys") == 0;
        r.math = all || std::strcmp(v, "math") == 0;
        char why[96] = "";
        // The quick dispatch has no maths in it: it is on with math or fast even where the fast maths are not.
        g_quick_on = (all || std::strcmp(v, "math") == 0) && quick_allowed();
        if (r.math && !fiz_self_test(why, sizeof why)) r.math = false;
        std::fprintf(stderr, "[vu1] PS2_VU1=%s%s: fast maths %s%s%s, remembered keys %s, quick dispatch %s, %s\n", v, given ? "" : " (build default)",
                     r.math ? "on" : "off", *why ? " - " : "", why, r.keys ? "on" : "off", g_quick_on ? "on" : "off", vifgif);
        return r;
    }();
    return m;
}
void load_fast_tables() {
    static bool loaded = false;
    if (loaded) return;
    loaded = true;
#if defined(__aarch64__)
    hp2_register_vu_fast();
#ifdef NFS_MODULE_ug
    ug_register_vu_fast();
#endif
#ifdef NFS_MODULE_ug2
    ug2_register_vu_fast();
#endif
#ifdef NFS_MODULE_mw
    mw_register_vu_fast();
#endif
#ifdef NFS_MODULE_carbon
    carbon_register_vu_fast();
#endif
#ifdef NFS_MODULE_prostreet
    prostreet_register_vu_fast();
#endif
#ifdef NFS_MODULE_undercover
    undercover_register_vu_fast();
#endif
#endif
}
struct Candidate { std::uint64_t key; std::vector<std::uint32_t> pcs; std::vector<std::uint64_t> words; };
std::unordered_map<std::uint32_t, std::vector<Candidate>> candidates[2];
}

const ProgramFn *match(const Program *table, std::uint32_t count) {
    if (!mode().math) return nullptr;
    load_fast_tables();
    for (const auto &t : fast_tables()) {
        if (t.count != count) continue;
        bool same = true;
        for (std::uint32_t i = 0; i < count && same; ++i) same = t.table[i].key == table[i].key && t.table[i].unit == table[i].unit;
        if (same) {
            std::fprintf(stderr, "[vu1] fast maths: %u programs\n", count);
            return t.fns.data();
        }
    }
    std::fprintf(stderr, "[vu1] fast maths: no fast table with these %u programs, normal table kept\n", count);
    return nullptr;
}

bool keys() { return mode().keys; }

// Asked once per thread by the fast programs (vu_ops.hpp, vfirst_fpcr): may this thread keep FPCR.FIZ set between programs?
// Yes on the VU1 thread (PS2_VU1_STICKY=0 turns it off, to measure what it saves).
bool keep_fiz() {
    static const bool allowed = [] { const char *v = std::getenv("PS2_VU1_STICKY"); return !v || std::strcmp(v, "0") != 0; }();
    return allowed && gs::queue::role() == gs::queue::Role::Vu;
}

std::uint64_t key(int unit, const std::uint8_t *code, std::uint32_t mask, std::uint32_t entry) {
    auto &list = candidates[unit & 1][entry];
    for (std::size_t i = 0; i < list.size(); ++i) {
        const Candidate &c = list[i];
        bool same = true;
        for (std::size_t k = 0; k < c.pcs.size(); ++k) {
            std::uint64_t w;
            std::memcpy(&w, code + c.pcs[k], 8);
            if (w != c.words[k]) { same = false; break; }
        }
        if (same) {
            const std::uint64_t found = c.key;
            if (i) std::swap(list[i], list[0]);
            return found;
        }
    }
    Candidate c;
    c.pcs = reachable(code, mask, entry);
    c.key = program_key(code, c.pcs, entry);
    c.words.resize(c.pcs.size());
    for (std::size_t k = 0; k < c.pcs.size(); ++k) std::memcpy(&c.words[k], code + c.pcs[k], 8);
    const std::uint64_t found = c.key;
    list.insert(list.begin(), std::move(c));
    if (list.size() > 16) list.pop_back();
    return found;
}
}
