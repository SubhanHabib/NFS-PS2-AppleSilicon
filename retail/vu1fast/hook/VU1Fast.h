#pragma once
// vu1gpu: PS2_VU1=fast switch (off by default). See vu1gpu/src/fast/VU1Fast.cpp.
#include "ps2/vu_ops.hpp"
namespace ps2::vu::fast {
// The fast build of the same table (same keys, same order), or nullptr to keep `table` as it is.
const ProgramFn *match(const Program *table, std::uint32_t count);
// Program keys remembered per start address and checked against the code bytes they were worked out from.
bool keys();
std::uint64_t key(int unit, const std::uint8_t *code, std::uint32_t mask, std::uint32_t entry);
// Quick dispatch: the program found for a start address, kept in a plain array (one slot per 8-byte instruction) until the unit's
// code changes. Empty slot (nullptr): look it up the usual way, then remember() it. On with PS2_VU1=math or fast.
extern ProgramFn g_quick[2][2048];
extern bool g_quick_on;
inline ProgramFn quick(int unit, std::uint32_t addr) { return (addr & 7u) ? nullptr : g_quick[unit & 1][addr >> 3]; }
inline void remember(int unit, std::uint32_t addr, ProgramFn fn) { if (g_quick_on && !(addr & 7u)) g_quick[unit & 1][addr >> 3] = fn; }
void forget(int unit);
}
