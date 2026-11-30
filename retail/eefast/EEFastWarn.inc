// The other half of EEFastSay.inc: a release runtime built with EEFAST=OFF (profile files missing, or turned off on
// purpose) says so loudly at start-up. EEFast.cmake force-includes this file into Bridge.cpp only when
// EEFAST_OFF_REASON is set. It only adds the line, nothing else changes.
#include <cstdio>
namespace {
struct EEFastWarn {
    EEFastWarn() { std::fprintf(stderr, "[ee] WARNING: PS2_EE plain build (EEFAST=OFF): %s. The main CPU runs about 15%% slower than a normal Build.\n", EEFAST_OFF_TEXT); }
} eefast_warn;
}
