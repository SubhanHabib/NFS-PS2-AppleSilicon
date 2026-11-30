// vu1gpu: the two UNPACK codes PS2_VIFGIF picks between, entry by entry of their tables: new = runtime/vif_neon.hpp (neon::kFastUnpack),
// old = vif.cpp's own plain loop and kFastUnpack, taken out of the REFERENCE vif.cpp by test-fast.sh (plain_unpack.inc). Every
// [STMOD][VL][VN][USN] entry (32/16/8 bits, 1-4 components, signed and unsigned, STMOD 0-3), with and without a skip, near the end
// of memory (wrap), on random data. Checks the vector unit memory and the row registers byte for byte. Prints ALL OK.
// Build it with test-fast.sh (it makes plain_unpack.inc).
#include <arm_neon.h>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <random>

// vif.cpp's type for one table entry (vif_neon.hpp's tables use it).
using FastUnpack = void (*)(std::uint8_t *, std::uint32_t, std::uint32_t, std::uint32_t, std::uint32_t, const std::uint8_t *, std::uint32_t, std::uint32_t *);

namespace neon {
#include "../runtime/vif_neon.hpp"
}

namespace plain {
#include "plain_unpack.inc"
}

namespace {
constexpr std::uint32_t kQwords = 1024;  // VU1 data memory
std::mt19937_64 rng(12345);
int failures = 0;
long cases = 0;

// One table entry, old against new.
void check_entry(std::uint32_t mode, std::uint32_t vl, std::uint32_t vn, std::uint32_t usn) {
    alignas(16) static std::uint8_t mem_a[kQwords * 16], mem_b[kQwords * 16];
    static std::uint8_t data[256 * 16 + 16];
    const FastUnpack old_fn = plain::kFastUnpack[mode][vl][vn][usn], new_fn = neon::kFastUnpack[mode][vl][vn][usn];
    for (int round = 0; round < 400; ++round) {
        for (auto &b : mem_a) b = static_cast<std::uint8_t>(rng());
        std::memcpy(mem_b, mem_a, sizeof mem_a);
        for (auto &b : data) b = static_cast<std::uint8_t>(rng());
        // Edge values now and then: all ones, the sign bits.
        if (round % 4 == 1) std::memset(data, 0xFF, sizeof data);
        if (round % 4 == 2) for (std::size_t i = 0; i < sizeof data; ++i) data[i] = (i & 1) ? 0x80 : 0x7F;
        std::uint32_t row_a[4], row_b[4];
        for (auto &r : row_a) r = static_cast<std::uint32_t>(rng());
        std::memcpy(row_b, row_a, sizeof row_a);
        const std::uint32_t num = 1 + static_cast<std::uint32_t>(rng() % 256);
        const std::uint32_t addr = (round % 3 == 0) ? kQwords - 1 - static_cast<std::uint32_t>(rng() % 8) : static_cast<std::uint32_t>(rng() % kQwords);
        const std::uint32_t wl = 1 + static_cast<std::uint32_t>(rng() % 4);
        const std::uint32_t skip = (round & 1) ? 0 : static_cast<std::uint32_t>(rng() % 4);
        // Data offset 0 or 4 (VIF data is word aligned, not always 16-byte aligned).
        const std::uint8_t *bytes = data + ((round >> 1) & 1) * 4;
        old_fn(mem_a, kQwords - 1, addr, wl, skip, bytes, num, row_a);
        new_fn(mem_b, kQwords - 1, addr, wl, skip, bytes, num, row_b);
        ++cases;
        if (std::memcmp(mem_a, mem_b, sizeof mem_a) != 0 || std::memcmp(row_a, row_b, sizeof row_a) != 0) {
            if (failures++ < 10)
                std::printf("DIFF stmod %u vl %u vn %u usn %u num %u addr %u wl %u skip %u\n", mode, vl, vn, usn, num, addr, wl, skip);
        }
    }
}
}

int main() {
    for (std::uint32_t mode = 0; mode < 4; ++mode)
        for (std::uint32_t vl = 0; vl < 4; ++vl)
            for (std::uint32_t vn = 0; vn < 4; ++vn)
                for (std::uint32_t usn = 0; usn < 2; ++usn) check_entry(mode, vl, vn, usn);
    std::printf("unpack: 128 table entries, %ld cases, old (plain loop) and new (NEON) %d different\n", cases, failures);
    std::printf(failures ? "FAILED\n" : "ALL OK\n");
    return failures ? 1 : 0;
}
