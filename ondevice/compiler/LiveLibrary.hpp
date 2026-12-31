#pragma once
// Making a loadable library of game code inside the app: compile each C++ file (InProcessCompiler), link the objects into a
// dylib (lld as a library), sign it with the team certificate the app was installed with (PS3 thread's signer), so that iOS
// loads it with dlopen without JIT. Used by the runtime's live_build.cpp in place of starting a compiler program.
#include <atomic>
#include <cstddef>
#include <functional>
#include <string>
#include <vector>

namespace ondevice {

struct Toolchain {
    std::string target = "arm64-apple-ios17.0";
    std::string stubs;                       // folder of empty files named like the standard headers (-isystem)
    std::string empty;                       // an empty folder: sysroot and resource dir (nothing is read from them)
    std::function<std::string(const std::string &optimisation)> pch;  // precompiled standard headers for -O0 / -O2 ...
    std::function<bool(const std::string &dylib, std::string &log)> sign;  // empty: leave unsigned (JIT backup, tests)
};

void set_toolchain(Toolchain t);
bool available();  // a toolchain is set and a linker is built in

struct LibraryJob {
    std::vector<std::string> sources;
    std::vector<std::string> flags;          // as live_build passes them (-std, -O, -D, -I ...)
    std::string library;                     // the dylib to write
    std::size_t threads = 2;
    const std::atomic<bool> *cancel = nullptr;
};

struct LibraryTiming { double compile = 0, link = 0, sign = 0; };

// False when any step failed or was cancelled; what went wrong is appended to `log`.
bool build_library(const LibraryJob &job, LibraryTiming &timing, std::string &log);

// Links object files into a dylib. False without a built-in linker (ONDEVICE_HAVE_LLD) or on failure.
bool link_dylib(const std::vector<std::string> &objects, const std::string &library, const std::string &target,
                std::string &log);

}  // namespace ondevice
