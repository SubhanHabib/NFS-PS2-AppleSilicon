// vu1gpu: checks the ARM helpers of src/fast/ps2/vu_ops.hpp against the generic ones of the same header.
// Build: see vu1gpu/scripts/test-fast.sh. Exhaustive where the input is one 32-bit word, random plus edge values otherwise.
#include "ps2/vu_ops.hpp"
#include <cstdio>
#include <cstdlib>
#include <random>
#include <sys/sysctl.h>
using namespace ps2;
using namespace ps2::vuops;
static long fails = 0;
static bool quiet = false;
#define CHECK(cond, ...) do { if (!(cond)) { if (fails++ < 10 && !quiet) { std::printf("FAIL %s:%d ", __FILE__, __LINE__); std::printf(__VA_ARGS__); std::printf("\n"); } } } while (0)
static bool eq(v4u a, v4u b) { return a[0] == b[0] && a[1] == b[1] && a[2] == b[2] && a[3] == b[3]; }

__attribute__((noinline)) static void set_fiz(bool on) { __builtin_arm_wsr64("fpcr", on ? (vcsr() | kFpcrFiz) : vcsr()); }

// Every 32-bit word, four at a time.
__attribute__((noinline)) static void all_words() {
    for (uint64_t base = 0; base < (1ull << 32); base += 4) {
        const uint32_t b = uint32_t(base);
        const v4u x = v4u{b, b + 1, b + 2, b + 3};
        const v4u f = vfix(x), g = vfix_generic(x);
        CHECK(eq(f, g), "vfix %08X", b);
        for (int fr : {0, 4, 12, 15}) {
            const v4u a = vftoi(x, fr), c = vftoi_generic(x, fr);
            CHECK(eq(a, c), "vftoi %08X f%d: %08X vs %08X", b, fr, a[0], c[0]);
        }
    }
}
// With FIZ set: the late clean-up gives vfix's answer (x86 tests/test_vu_cleanup.cpp claims, on ARM).
__attribute__((noinline)) static void all_words_fiz() {
    const v4u all = vsplat(~0u);
    for (uint64_t base = 0; base < (1ull << 32); base += 4) {
        const uint32_t b = uint32_t(base);
        const v4u x = vopaque(v4u{b, b + 1, b + 2, b + 3});
        const v4u want = vfix_generic(x);
        CHECK(eq(vflush_value(vclamp(x), all), want), "vflush(vclamp) %08X", b);
        // vclamp_result: every input that is not a NaN (the VU never makes one), lane by lane.
        for (int l = 0; l < 4; ++l) {
            const uint32_t w = b + l;
            const bool lnan = (w & 0x7F800000u) == 0x7F800000u && (w & 0x7FFFFFu);
            if (lnan) continue;
            const v4u r = vclamp_result((v4f)vopaque(vsplat(w)));
            CHECK(vflush_value(r, all)[0] == want[l], "vflush(vclamp_result) %08X: %08X vs %08X", w, vflush_value(r, all)[0], want[l]);
            // The multiply-by-one flush, on a clamped value (exponent never 255).
            CHECK(vflush_mul_value(r, all)[0] == vflush_value(r, all)[0], "vflush_mul %08X", w);
        }
    }
}
// MAC flags: vector against the scalar flags() of a Reg128, for every dest; clip against the scalar loop.
static uint32_t clip_ref(uint32_t clip0, const Reg128 &s, uint32_t w) {
    const int32_t lim = fp::key(w & fp::kAbs);
    uint32_t f = 0;
    for (int i = 0; i < 3; ++i) {
        const int32_t x = fp::key(s.w[i]);
        if (x > lim) f |= 1u << (i * 2);
        if (x < -lim) f |= 2u << (i * 2);
    }
    return ((clip0 << 6) | f) & 0xFFFFFFu;
}
static uint32_t pick(std::mt19937 &rng) {
    static const uint32_t edge[] = {0u, 0x80000000u, 1u, 0x807FFFFFu, 0x007FFFFFu, 0x00800000u, 0x80800000u, 0x7F7FFFFFu, 0xFF7FFFFFu,
                                    0x7F800000u, 0xFF800000u, 0x7FFFFFFFu, 0xFFFFFFFFu, 0x7FC00000u, 0x3F800000u, 0xBF800000u, 0x00000010u, 0x3F000000u};
    switch (rng() % 4) {
    case 0: return edge[rng() % (sizeof edge / 4)];
    case 1: return (rng() & 0x807FFFFFu) | (((rng() % 3) == 0 ? 0u : (rng() % 3) == 0 ? 255u : (rng() % 256)) << 23);
    default: return rng();
    }
}
__attribute__((noinline)) static void flags_clip(long n) {
    std::mt19937 rng(1234);
    for (long k = 0; k < n; ++k) {
        Reg128 s;
        for (int i = 0; i < 4; ++i) s.w[i] = pick(rng);
        const v4u v = vload(s);
        for (unsigned dest = 0; dest < 16; ++dest) {
            Vu0Regs a{}, b{};
            a.status = b.status = rng() & 0xFFFu;
            flags(a, s, dest);   // scalar (Reg128)
            flags(b, v, dest);   // NEON (v4u)
            CHECK(a.mac == b.mac && a.status == b.status, "flags dest %u: %08X %08X %08X %08X", dest, s.w[0], s.w[1], s.w[2], s.w[3]);
        }
        { Vu0Regs t{}; flags(t, s, 15u); CHECK(FlagPipeV::mac_of(v) == t.mac, "mac_of"); }
        Vu0Regs r{};
        r.clip = rng() & 0xFFFFFFu;
        const uint32_t w = (k & 1) ? s.w[3] : pick(rng);
        CHECK(clip_value(r, s, w) == clip_ref(r.clip, s, w), "clip %08X %08X %08X w %08X", s.w[0], s.w[1], s.w[2], w);
    }
}
// Arithmetic with FIZ: lazy result then flush equals the eager result (vaddn etc. on vfix'd operands).
__attribute__((noinline)) static void arith(long n) {
    std::mt19937 rng(99);
    const v4u all = vsplat(~0u);
    for (long k = 0; k < n; ++k) {
        v4u a, b, c;
        for (int i = 0; i < 4; ++i) { a[i] = pick(rng); b[i] = pick(rng); c[i] = pick(rng); }
        // Operands as a program holds them: vshadow (vclamp of a register value, denormals kept).
        const v4u la = vopaque(vclamp(a)), lb = vopaque(vclamp(b)), lc = vopaque(vclamp(c));
        const v4u ea = vfix(a), eb = vfix(b), ec = vfix(c);
        CHECK(eq(vflush_value(vaddd(la, lb), all), vaddn(ea, eb)), "add %08X %08X", a[0], b[0]);
        CHECK(eq(vflush_value(vsubd(la, lb), all), vsubn(ea, eb)), "sub %08X %08X", a[0], b[0]);
        CHECK(eq(vflush_value(vmuld(la, lb), all), vmuln(ea, eb)), "mul %08X %08X", a[0], b[0]);
        CHECK(eq(vflush_value(vmaddd(lc, la, lb), all), vmaddn(ec, ea, eb)), "madd %08X %08X %08X", c[0], a[0], b[0]);
        CHECK(eq(vflush_value(vmsubd(lc, la, lb), all), vmsubn(ec, ea, eb)), "msub %08X %08X %08X", c[0], a[0], b[0]);
        // A chain: lazy values fed back in without a flush, as a program does.
        const v4u l2 = vmaddd(vmuld(la, lb), lc, vaddd(la, lc));
        const v4u e2 = vmaddn(vmuln(ea, eb), ec, vaddn(ea, ec));
        CHECK(eq(vflush_value(l2, all), e2), "chain %08X %08X %08X", a[0], b[0], c[0]);
        // Flags of a lazy result equal flags of the eager one (zero = exponent 0, same sign, same overflow).
        CHECK(FlagPipeV::mac_of(vmuld(la, lb)) == FlagPipeV::mac_of(vmuln(ea, eb)), "mac of lazy mul");
    }
}
int main(int argc, char **argv) {
    int afp = 0; size_t len = sizeof afp;
    sysctlbyname("hw.optional.arm.FEAT_AFP", &afp, &len, nullptr, 0);
    std::printf("FEAT_AFP %d\n", afp);
    if (!afp) return 2;
    const long n = argc > 1 ? std::atol(argv[1]) : 20000000;
    all_words(); std::printf("vfix, vftoi: %ld fails\n", fails);
    flags_clip(n); std::printf("flags, mac_of, clip: %ld fails\n", fails);
    set_fiz(true); all_words_fiz(); arith(n); set_fiz(false);
    std::printf("late clean-up with FIZ: %ld fails\n", fails);
    // Without FIZ the lazy path must NOT match (shows the bit really does something).
    long before = fails; quiet = true; arith(100000); quiet = false; std::printf("same arithmetic without FIZ: %ld differences (expected > 0)\n", fails - before); fails = before;
    std::printf(fails ? "FAILED\n" : "ALL OK\n");
    return fails ? 1 : 0;
}
