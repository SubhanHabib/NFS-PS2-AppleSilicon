// Put in front of the runtime's live_build.cpp by OnDevice.cmake. On iOS an app may not start a compiler program, so when the
// in-app toolchain is set up (ondevice::set_toolchain), find_compiler names it and compile_and_link hands the job to it:
// clang and lld as libraries, then the team-certificate signature, so dlopen accepts the library without JIT.
#include "live_build.hpp"
#include "ps2/os.hpp"
#include "compiler/LiveLibrary.hpp"

#include <fstream>

namespace ps2::live {

static const char *const kInProcess = "in-app-clang";

static bool ondevice_compile_and_link(const Job &job, Timing &timing) {
    ondevice::LibraryJob j;
    for (const fs::path &s : job.sources) j.sources.push_back(ps2::os::utf8(s));
    j.flags = job.flags;
    j.flags.push_back("-I" + ps2::os::utf8(job.include_dir));
    j.library = ps2::os::utf8(job.library);
    // The game waits for this job: use as many threads as the caller allows then. Each compile thread costs up to about 150 MB.
    j.threads = (job.urgent && job.urgent->load()) ? std::max(job.jobs, job.jobs_urgent) : job.jobs;
    j.cancel = job.cancel;
    ondevice::LibraryTiming t;
    std::string log;
    const bool ok = ondevice::build_library(j, t, log);
    timing.compile = t.compile;
    timing.link = t.link + t.sign;
    if (!log.empty()) {
        std::ofstream(job.work / "log.txt", std::ios::binary | std::ios::app) << log;
    }
    if (!ok && !(job.cancel && job.cancel->load()) && job.say) {
        const std::size_t keep = 600;
        job.say("in-app compile failed: " + (log.size() > keep ? log.substr(log.size() - keep) : log));
    }
    return ok;
}

}  // namespace ps2::live
