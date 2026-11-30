// pcsx2gs: the few platform functions PCSX2's GS code needs from common/Darwin/DarwinMisc.cpp.
// (DarwinMisc itself pulls in page-fault handlers, CPU info and mouse hooks we do not want.)
// SPDX-License-Identifier: GPL-3.0+
#include "common/Pcsx2Defs.h"
#include "common/HostSys.h"
#include "common/Threading.h"
#include <mach/mach_time.h>
#include <time.h>
#include <unistd.h>
#include <cstdlib>

static mach_timebase_info_data_t s_timebase;
static const u64 s_tickfreq = [] {
	if (mach_timebase_info(&s_timebase) != KERN_SUCCESS)
		abort();
	return u64(1000000000ull) * s_timebase.denom / s_timebase.numer;
}();

u64 GetTickFrequency() { return s_tickfreq; }
u64 GetCPUTicks() { return mach_absolute_time(); }

void Threading::Sleep(int ms) { usleep(1000 * ms); }

void Threading::SleepUntil(u64 ticks)
{
	const s64 diff = s64(ticks - GetCPUTicks());
	if (diff <= 0)
		return;
	const u64 nanos = u64(diff) * s_timebase.numer / s_timebase.denom;
	if (!nanos)
		return;
	timespec ts{time_t(nanos / 1000000000ull), long(nanos % 1000000000ull)};
	nanosleep(&ts, nullptr);
}
