// pcsx2gs: tiny stand-in for 3rdparty cpuinfo. On ARM the GS code only calls
// cpuinfo_initialize(); the x86 parts are compiled out.
#pragma once
#include <stdbool.h>
static inline bool cpuinfo_initialize(void) { return true; }
