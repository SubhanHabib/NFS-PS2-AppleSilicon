// ps2::set_window_data (Bridge.cpp, the "pool" of a Europe disc): words of a code window that hold data, not code. The translator
// took a pool of nodes next to the code for code, and which nodes are in use when the code first runs changes with timing and
// restarts. The checks that say whether a translated window is in place skip those words; the code words are still checked.
// Included at the top of dispatch_net.cpp (CMakeLists.txt patches dispatch.cpp's checks to call window_data_skip).
#include <cstdint>
#include <vector>

namespace ps2 {

struct WindowData { std::uint32_t base, size, from, to; };
static std::vector<WindowData> g_window_data;

// True when the check word at base + offset lies in the data part of a window that holds base.
static inline bool window_data_skip(std::uint32_t base, std::uint32_t offset) {
    const std::uint32_t at = base + offset;
    for (const WindowData &w : g_window_data)
        if (base - w.base < w.size && at >= w.from && at < w.to) return true;
    return false;
}

// One data range for the session: base and size name the window, [from, to) the data words. Size 0 clears it.
void set_window_data(std::uint32_t base, std::uint32_t size, std::uint32_t from, std::uint32_t to) {
    g_window_data.clear();
    if (size && from < to) g_window_data.push_back({base, size, from, to});
}

}
