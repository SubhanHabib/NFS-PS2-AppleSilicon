#include "OnDeviceSetup.hpp"
#include "compiler/LiveLibrary.hpp"

#include <mutex>

namespace {
std::mutex g_mutex;
std::string g_cache;
int (*g_sign)(const char *, char *, unsigned long) = nullptr;
}  // namespace

extern "C" void ps2_ondevice_set_signer(int (*sign)(const char *, char *, unsigned long)) {
    std::lock_guard lock(g_mutex);
    g_sign = sign;
}

extern "C" void ps2_ondevice_setup(const char *resources, const char *cache) {
    const std::string base = resources ? resources : "";
    ondevice::Toolchain tc;
    tc.stubs = base + "/stubs";
    tc.empty = base + "/empty";
    // std-O0.pch and std-O1.pch (make-headers.sh); -O1 serves every optimising level, whose predefined macros are the same.
    tc.pch = [base](const std::string &level) { return base + (level == "-O0" ? "/std-O0.pch" : "/std-O1.pch"); };
    tc.sign = [](const std::string &dylib, std::string &log) {
        int (*sign)(const char *, char *, unsigned long);
        {
            std::lock_guard lock(g_mutex);
            sign = g_sign;
        }
        if (!sign) return true;
        char error[512] = {};
        if (sign(dylib.c_str(), error, sizeof error) == 0) return true;
        log += std::string("signing failed: ") + error + "\n";
        return false;
    };
    ondevice::set_toolchain(tc);
    std::lock_guard lock(g_mutex);
    g_cache = cache ? cache : "";
}

namespace ondevice {
std::string cache_for(const std::string &game) {
    std::lock_guard lock(g_mutex);
    if (g_cache.empty() || !available()) return {};
    return g_cache + "/" + game;
}
}  // namespace ondevice
