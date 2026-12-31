// Linking game-code objects into a dylib inside the app, with lld's Mach-O driver as a library (an app may not start ld).
// Translated code calls the runtime only through the table the runner hands it at load (ps2/ee_live_abi.hpp). What is left are
// the few C library functions the compiler itself calls (Most Wanted's whole boot ELF: ___stack_chk_fail, ___stack_chk_guard,
// _memset_pattern16). The device has no SDK, so the linker gets a stub of libSystem written here: names only, with the ones a
// compiler may call on its own (memory, maths, 128-bit division).
#include "LiveLibrary.hpp"

#ifdef ONDEVICE_HAVE_LLD
#include "lld/Common/Driver.h"
#include "llvm/Support/raw_ostream.h"

#include <fstream>
#include <mutex>

LLD_HAS_DRIVER(macho)

namespace ondevice {

namespace {

// "arm64-apple-ios17.0" -> {"ios", "17.0"}; "arm64-apple-ios17.0-simulator" -> {"ios-simulator", "17.0"}
void platform_of(const std::string &target, std::string &platform, std::string &version) {
    platform = "ios";
    version = "17.0";
    const std::size_t at = target.find("-ios");
    if (at == std::string::npos) return;
    std::string rest = target.substr(at + 4);
    const std::size_t dash = rest.find('-');
    if (dash != std::string::npos) {
        if (rest.substr(dash + 1) == "simulator") platform = "ios-simulator";
        rest = rest.substr(0, dash);
    }
    if (!rest.empty()) version = rest;
}

// The C library functions a compiler may call by itself on Darwin (llvm/lib/Analysis/TargetLibraryInfo.cpp, RuntimeLibcalls).
const char *const kSystemStub = R"(--- !tapi-tbd
tbd-version: 4
targets: [ arm64-ios, arm64-ios-simulator ]
install-name: '/usr/lib/libSystem.B.dylib'
current-version: 1351
exports:
  - targets: [ arm64-ios, arm64-ios-simulator ]
    symbols: [ ___stack_chk_fail, ___stack_chk_guard, _memcpy, _memmove, _memset, _memcmp, _bcmp, _bzero, ___bzero,
               _memset_pattern4, _memset_pattern8, _memset_pattern16, _abort,
               _sqrt, _sqrtf, _floor, _floorf, _ceil, _ceilf, _trunc, _truncf, _round, _roundf, _rint, _rintf,
               _nearbyint, _nearbyintf, _fmod, _fmodf, _fmin, _fminf, _fmax, _fmaxf, _ldexp, _ldexpf, _frexp, _frexpf,
               _exp, _expf, _exp2, _exp2f, _log, _logf, _log2, _log2f, _log10, _log10f, _pow, _powf,
               _sin, _sinf, _cos, _cosf, _tan, _tanf, _atan, _atanf, _atan2, _atan2f, ___sincos_stret, ___sincosf_stret,
               ___exp10, ___exp10f, _lround, _lroundf, _llround, _llroundf,
               ___divti3, ___udivti3, ___modti3, ___umodti3 ]
...
)";

}  // namespace

bool link_dylib(const std::vector<std::string> &objects, const std::string &library, const std::string &target,
                std::string &log) {
    // lld keeps global state while it links: one link at a time.
    static std::mutex one_at_a_time;
    std::lock_guard lock(one_at_a_time);

    std::string platform, version;
    platform_of(target, platform, version);
    const std::size_t slash = library.find_last_of('/');
    const std::string name = slash == std::string::npos ? library : library.substr(slash + 1);
    const std::string folder = slash == std::string::npos ? std::string(".") : library.substr(0, slash);
    const std::string stub = folder + "/libSystem.tbd";
    {
        std::ofstream file(stub, std::ios::binary | std::ios::trunc);
        file << kSystemStub;
        if (!file) {
            log += "cannot write " + stub + "\n";
            return false;
        }
    }
    std::vector<std::string> words = {"ld64.lld", "-dylib", "-arch", "arm64", "-platform_version", platform, version, version,
                                      "-install_name", "@rpath/" + name, "-o", library, stub,
                                      // lld signs ad hoc by default only for macOS. The signature leaves room for LC_CODE_SIGNATURE at
                                      // the end of __LINKEDIT, which the app's signer (PSTouchCodeSign) replaces with the player's.
                                      "-adhoc_codesign"};
    words.insert(words.end(), objects.begin(), objects.end());
    std::vector<const char *> argv;
    for (const std::string &w : words) argv.push_back(w.c_str());

    std::string out_text, err_text;
    llvm::raw_string_ostream out(out_text), err(err_text);
    const lld::Result result = lld::lldMain(argv, out, err, {{lld::Darwin, &lld::macho::link}});
    out.flush();
    err.flush();
    log += out_text;
    log += err_text;
    if (!result.canRunAgain) log += "lld cannot run again in this process: restart the app before the next build\n";
    return result.retCode == 0;
}

}  // namespace ondevice

#else

namespace ondevice {
bool link_dylib(const std::vector<std::string> &, const std::string &, const std::string &, std::string &log) {
    log += "this build has no linker (ONDEVICE_HAVE_LLD)\n";
    return false;
}
}  // namespace ondevice

#endif
