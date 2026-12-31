// Vector unit 1 programs compiled before the game needs them (clean app, PS2_NO_GAME_CODE; docs/on-device.md).
//
// The clean app has no vector programs of its own: vu_live.cpp compiles a program the first time the game starts it, and the
// interpreter runs it until its library is loaded. Most programs are first met in the first race, so that race would start
// slow. But the microcode is in the boot executable on the player's disc: the linker put it in the .vutext section as VIF
// packets of MPG blocks (code, and the micro memory address it goes to). This file rebuilds the micro memory image of each
// packet and queues one program for every pair a program can start at (all but delay slots), with the same key the vector unit
// computes when the game starts one (vu_ops.hpp program_key), so vu_live builds them in the background from the first second.
//
// Checked against the programs recorded while playing all seven discs (retail/trace/vu1, retail/pal/*/capture/vu1): every
// recorded program is among the queued ones. That costs 1,400 to 2,400 programs a game (HP2: 1,446, 35 s on 4 cores of a
// desktop at -O3); vu_live keeps them in its cache, so it is once per disc and version of the runner. Programs the game is
// waiting for go first all the same: vu_live builds the most called programs first, and these are never called until then.

#include "VuAhead.hpp"

#include "ps2/vu_live.hpp"
#include "ps2/vu_ops.hpp"

#include <cstdio>
#include <cstring>
#include <set>
#include <string>
#include <vector>

namespace vuahead {

namespace {

constexpr std::uint32_t kCode = 16384, kMask = kCode - 1;

std::uint32_t u32(std::span<const std::uint8_t> d, std::size_t at) {
    std::uint32_t v = 0;
    if (at + 4 <= d.size()) std::memcpy(&v, d.data() + at, 4);
    return v;
}
std::uint16_t u16(std::span<const std::uint8_t> d, std::size_t at) {
    std::uint16_t v = 0;
    if (at + 2 <= d.size()) std::memcpy(&v, d.data() + at, 2);
    return v;
}

struct Range { std::size_t begin = 0, end = 0; };

// Where to look for packets: .vutext, or every section but .text when there is none (EE branch words look like VIF codes).
std::vector<Range> places(std::span<const std::uint8_t> elf) {
    std::vector<Range> vutext, others;
    if (elf.size() < 0x34 || std::memcmp(elf.data(), "\x7f" "ELF", 4) != 0) return {};
    const std::size_t shoff = u32(elf, 0x20), shentsize = u16(elf, 0x2E), shnum = u16(elf, 0x30), shstrndx = u16(elf, 0x32);
    if (shentsize < 40 || shstrndx >= shnum || shoff + shnum * shentsize > elf.size()) return {{0, elf.size()}};
    const std::size_t strs = u32(elf, shoff + shstrndx * shentsize + 16), strs_size = u32(elf, shoff + shstrndx * shentsize + 20);
    for (std::size_t i = 0; i < shnum; ++i) {
        const std::size_t h = shoff + i * shentsize, name = u32(elf, h), type = u32(elf, h + 4);
        const std::size_t off = u32(elf, h + 16), size = u32(elf, h + 20);
        if (type != 1 || off >= elf.size() || size > elf.size() - off) continue;  // PROGBITS in the file only
        std::string n;
        if (name < strs_size && strs + name < elf.size())
            for (std::size_t k = strs + name; k < elf.size() && k < strs + strs_size && elf[k]; ++k) n += static_cast<char>(elf[k]);
        if (n == ".vutext") vutext.push_back({off, off + size});
        else if (n != ".text") others.push_back({off, off + size});
    }
    return vutext.empty() ? others : vutext;
}

struct Block { std::size_t at; std::uint32_t addr, size; };

// MPG blocks: VIFcode command 0x4A (bit 7 is the interrupt flag), NUM pairs in bits 16-23 (0 means 256), the micro memory address
// / 8 in bits 0-15; the code follows on the next 8-byte boundary. Blocks that follow each other closely (other VIF codes in
// between) are one packet: one image.
std::vector<std::vector<Block>> packets(std::span<const std::uint8_t> elf) {
    std::vector<Block> blocks;
    for (const Range &r : places(elf))
        for (std::size_t i = (r.begin + 3) & ~std::size_t(3); i + 4 <= r.end; i += 4) {
            const std::uint32_t w = u32(elf, i);
            if (((w >> 24) & 0x7F) != 0x4A) continue;
            const std::uint32_t num = ((w >> 16) & 0xFF) ? (w >> 16) & 0xFF : 256, addr = (w & 0xFFFF) * 8;
            const std::size_t at = (i + 4 + 7) & ~std::size_t(7);
            if (addr + num * 8 > kCode || at + num * 8 > r.end) continue;
            blocks.push_back({at, addr, num * 8});
        }
    std::vector<std::vector<Block>> out;
    for (const Block &b : blocks) {
        if (!out.empty()) {
            const Block &last = out.back().back();
            if (b.at >= last.at + last.size && b.at - (last.at + last.size) <= 40) {
                out.back().push_back(b);
                continue;
            }
        }
        out.push_back({b});
    }
    return out;
}

}  // namespace

std::size_t queue(std::span<const std::uint8_t> elf) {
    if (!ps2::vu::live::active()) return 0;
    std::size_t queued = 0, images = 0;
    std::set<std::uint64_t> keys;
    for (const auto &packet : packets(elf)) {
        std::vector<std::uint8_t> code(kCode, 0), loaded(kCode / 8, 0);
        for (const Block &b : packet) {
            std::memcpy(&code[b.addr], elf.data() + b.at, b.size);
            std::memset(&loaded[b.addr / 8], 1, b.size / 8);
        }
        ++images;
        for (std::uint32_t pc = 0; pc < kCode; pc += 8) {
            if (!loaded[pc / 8]) continue;
            if (pc && loaded[pc / 8 - 1]) {  // a delay slot is never where a program starts
                std::uint32_t lo, hi;
                std::memcpy(&lo, &code[pc - 8], 4);
                std::memcpy(&hi, &code[pc - 4], 4);
                if ((hi & 0x40000000u) || (!(hi & 0x80000000u) && ps2::vu::is_branch(lo))) continue;
            }
            const auto pcs = ps2::vu::reachable(code.data(), kMask, pc);
            bool inside = true;  // a program that runs into memory this packet does not load belongs to another image
            for (std::uint32_t p : pcs) inside = inside && loaded[p / 8];
            if (!inside) continue;
            const std::uint64_t key = ps2::vu::program_key(code.data(), pcs, pc);
            if (!keys.insert(key).second) continue;
            ps2::vu::live::unknown(key, pc, code.data());  // nothing happens for a program vu_live already has (from its cache)
            ++queued;
        }
    }
    std::fprintf(stderr, "[vu-ahead] %zu vector programs in %zu microcode images of the boot executable; those not compiled yet are compiled in the background\n", queued, images);
    return queued;
}

}  // namespace vuahead
