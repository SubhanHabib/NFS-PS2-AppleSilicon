// Mac test: compiles every file named on stdin with build_library's thread pool, as the device would (no SDK headers).
// live_library_test <stubs> <empty> <pch> <threads> [flags...] < list
#include "LiveLibrary.hpp"

#include <cstdio>
#include <iostream>

int main(int argc, char **argv) {
    if (argc < 5) return 2;
    ondevice::Toolchain tc;
    tc.stubs = argv[1];
    tc.empty = argv[2];
    const std::string pch = argv[3];
    tc.pch = [pch](const std::string &) { return pch; };
    ondevice::set_toolchain(tc);
    ondevice::LibraryJob job;
    job.threads = std::stoul(argv[4]);
    job.flags.assign(argv + 5, argv + argc);
    for (std::string line; std::getline(std::cin, line);) if (!line.empty()) job.sources.push_back(line);
    job.library = "/dev/null";
    ondevice::LibraryTiming timing;
    std::string log;
    const bool ok = ondevice::build_library(job, timing, log);
    std::fprintf(stderr, "%s\n%zu files, %zu threads: compile %.1f s, %s\n", log.substr(0, 2000).c_str(), job.sources.size(),
                 job.threads, timing.compile, ok ? "ok" : "stopped (expected without a linker)");
    return 0;
}
