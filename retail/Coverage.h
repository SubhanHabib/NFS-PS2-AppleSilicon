#pragma once
#include <cstdint>
namespace ps2 {
// The player runs EE, IOP and vector dispatch on its game thread.
struct Coverage {
    std::uint64_t eeMisses{},iopOps{},iopMisses{},vuCalls{},vuMisses{};
};
extern Coverage coverage;
}
