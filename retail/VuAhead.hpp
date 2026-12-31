#pragma once

// Vector unit 1 programs compiled before the game needs them (clean app; VuAhead.cpp).

#include <cstddef>
#include <cstdint>
#include <span>

namespace vuahead {

// Finds the microcode in the boot executable and hands every program it can start to vu_live (call after
// ps2::vu::live::start). Returns how many distinct programs it found; vu_live compiles those its cache does not have yet.
std::size_t queue(std::span<const std::uint8_t> elf);

}  // namespace vuahead
