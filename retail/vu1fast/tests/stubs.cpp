// Link stubs for test_fast.cpp (the helpers reference these; the test never calls them).
#include <cstdint>
namespace hp2_ps2::vu { void kick(int, std::uint32_t) {} void interpret(int, std::uint32_t) {} std::uint32_t top() { return 0; } std::uint32_t itop() { return 0; } }
namespace hp2_ps2::vu::fast { bool keep_fiz() { return false; } }
