// eegpu: one line at start-up, so every log says which build ran (EEFAST=ON). EEFast.cmake force-includes this file into
// Bridge.cpp, which every build links (EEFast.cpp is only linked when the fast memory helpers use it).
#include <cstdio>
namespace {
struct EEFastSay {
    EEFastSay() { std::fprintf(stderr, "[ee] PS2_EE fast build (EEFAST=ON): %s, tables %s\n", EEFAST_MEM_TEXT, EEFAST_TABLE_OPT_TEXT); }
} eefast_say;
}
