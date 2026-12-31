#include "LiveLibrary.hpp"
#include "InProcessCompiler.hpp"

#include <algorithm>
#include <chrono>
#include <mutex>
#include <thread>
#if defined(__APPLE__)
#include <TargetConditionals.h>
#endif
#if defined(__APPLE__) && TARGET_OS_IPHONE
#include <os/proc.h>
#endif

namespace ondevice {

namespace {

std::mutex g_mutex;
Toolchain g_toolchain;
bool g_set = false;

double since(std::chrono::steady_clock::time_point t) {
    return std::chrono::duration<double>(std::chrono::steady_clock::now() - t).count();
}

std::string optimisation_of(const std::vector<std::string> &flags) {
    std::string level = "-O0";
    for (const std::string &f : flags)
        if (f.rfind("-O", 0) == 0) level = f;
    return level;
}

}  // namespace

void set_toolchain(Toolchain t) {
    std::lock_guard lock(g_mutex);
    g_toolchain = std::move(t);
    g_set = true;
}

bool available() {
    std::lock_guard lock(g_mutex);
#ifdef ONDEVICE_HAVE_LLD
    return g_set;
#else
    return false;
#endif
}

bool build_library(const LibraryJob &job, LibraryTiming &timing, std::string &log) {
    Toolchain tc;
    {
        std::lock_guard lock(g_mutex);
        if (!g_set) { log += "no toolchain set\n"; return false; }
        tc = g_toolchain;
    }
    // The device has no SDK: standard headers come from the precompiled header, their names from the empty stubs.
    std::vector<std::string> args = job.flags;
    args.insert(args.end(), {"-target", tc.target, "-isysroot", tc.empty, "-resource-dir", tc.empty, "-nostdinc++",
                             "-isystem", tc.stubs, "-Xclang", "-fno-validate-pch", "-Wno-unused-command-line-argument",
                             // game code needs no stack canaries: they cost time in every function and call into libSystem
                             "-fno-stack-protector"});
    if (tc.pch) args.insert(args.end(), {"-include-pch", tc.pch(optimisation_of(job.flags))});

    auto t = std::chrono::steady_clock::now();
    std::vector<std::string> objects(job.sources.size());
    std::atomic<std::size_t> next{0};
    std::atomic<bool> failed{false};
    std::mutex log_mutex;
    const auto worker = [&] {
        for (;;) {
            if (failed.load() || (job.cancel && job.cancel->load())) return;
            const std::size_t i = next.fetch_add(1);
            if (i >= job.sources.size()) return;
            std::string object = job.sources[i];
            const std::size_t dot = object.rfind('.');
            object = (dot == std::string::npos ? object : object.substr(0, dot)) + ".o";
            std::string text;
            if (!compile_to_object(job.sources[i], object, args, text)) failed.store(true);
            objects[i] = object;
            if (!text.empty()) {
                std::lock_guard lock(log_mutex);
                log += text;
            }
        }
    };
    std::vector<std::thread> pool;
    std::size_t threads = std::max<std::size_t>(job.threads, 1);
#if defined(__APPLE__) && TARGET_OS_IPHONE
    // iOS ends an app that uses more than its share. One compile thread peaked at 330 MB (Most Wanted, live form, 3 threads: 972 MB):
    // keep each thread 400 MB and leave half of what is free to the game.
    const std::size_t room = os_proc_available_memory() / 2 / (400u << 20);
    threads = std::clamp<std::size_t>(room, 1, threads);
#endif
    for (std::size_t k = 1; k < threads; ++k) pool.emplace_back(worker);
    worker();
    for (std::thread &th : pool) th.join();
    timing.compile = since(t);
    if (failed.load() || (job.cancel && job.cancel->load())) return false;

    t = std::chrono::steady_clock::now();
    if (!link_dylib(objects, job.library, tc.target, log)) return false;
    timing.link = since(t);

    if (tc.sign) {
        t = std::chrono::steady_clock::now();
        if (!tc.sign(job.library, log)) return false;
        timing.sign = since(t);
    }
    return true;
}

}  // namespace ondevice
