// Mac test: ondevice_cc_test <source> <object> [clang++ arguments...]. Times one in-process compile.
// InProcessCompiler.hpp is in PSTouch-iOS: build with -I ../PSTouch-iOS/Sources/PSTouchCompile/include (from the folder above this repo).
#include "InProcessCompiler.hpp"

#include <chrono>
#include <cstdio>

int main(int argc, char **argv) {
    if (argc < 3) { std::fprintf(stderr, "usage: %s source object [args...]\n", argv[0]); return 2; }
    std::vector<std::string> args(argv + 3, argv + argc);
    std::string log;
    auto t = std::chrono::steady_clock::now();
    bool ok = ondevice::compile_to_object(argv[1], argv[2], args, log);
    double s = std::chrono::duration<double>(std::chrono::steady_clock::now() - t).count();
    std::fprintf(stderr, "%s%s %.2f s\n", log.c_str(), ok ? "ok" : "FAILED", s);
    return ok ? 0 : 1;
}
