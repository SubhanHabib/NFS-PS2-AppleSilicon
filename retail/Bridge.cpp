#include "Bridge.h"
#include "Coverage.h"
#include "ps2/system.hpp"
#include "ps2/disc.hpp"
#if TARGET_OS_SIMULATOR
#include "ps2/state_request.hpp"
void hp2_test_state(const char *path,int load) {
    ps2::request_state_operation(load!=0,path,nullptr);
}
#endif
namespace ps2 { void cold_start(); Coverage coverage; }
#include <atomic>
#include <cstdio>
#include <mutex>
void register_generated_code();
void register_generated_vu();
namespace ps2::ee::live {
bool translate_missing(uint32_t) { ++coverage.eeMisses; return false; }
void frame_tick() {}
bool active() { return false; }
}
namespace {
std::mutex session;
std::atomic<bool> stopping;
std::atomic<unsigned> buttons, axis{128};
}
void hp2_input(uint16_t value,uint8_t steering) { buttons=value; axis=steering; }
void hp2_stop() { stopping=true; }
int hp2_play(const uint8_t *elf,size_t size,const char *iso,const char *card,
             uint64_t limit,HP2Video video,HP2Sound sound,char *detail,size_t capacity) {
    std::unique_lock lock(session,std::try_to_lock);
    if (!lock) { snprintf(detail,capacity,"Another game is running."); return 1; }
    static std::once_flag registered;
    std::call_once(registered,[]{ register_generated_code(); register_generated_vu(); });
    auto &options=ps2::g_options;
    options={};
    options.pal=false; options.rate_forced=true; options.disc_program=true;
    options.disc_path=iso; options.memcard_path=card; options.max_frames=limit;
    options.patches={
#include "intro.inc"
    };
    std::vector<uint32_t> pixels;
    options.on_vblank=[&]{
        ps2::set_pad_buttons(buttons.load());
        ps2::set_pad_axis(2,axis.load());
        if (stopping.load()) { ps2::halt("Returned to the library"); return; }
        uint32_t w,h;
        if(video && ps2::display_frame(pixels,w,h)) video(pixels.data(),w,h,ps2::frame_count());
    };
    ps2::set_audio_sink(sound ? std::function<void(const int16_t*,size_t)>(sound) : nullptr);
    stopping=false; hp2_input(0,128);
    ps2::cold_start();
    ps2::coverage={};
    uint32_t entry;
    if(!ps2::disc::open(iso) || !ps2::load_elf({elf,size},entry)) {
        snprintf(detail,capacity,"Could not open the installed ISO or load its boot executable");
        options.on_vblank={}; ps2::set_audio_sink({}); return 2;
    }
    ps2::boot(entry,{"cdrom0:\\SLUS_203.62;1"});
    int result=ps2::run();
    ps2::flush_memory_card(true);
    const auto &m=ps2::coverage;
    fprintf(stderr,"[native coverage] %llu IOP instructions, %llu vector calls, dispatch misses EE=%llu IOP=%llu VU=%llu\n",
        (unsigned long long)m.iopOps,(unsigned long long)m.vuCalls,(unsigned long long)m.eeMisses,
        (unsigned long long)m.iopMisses,(unsigned long long)m.vuMisses);
    snprintf(detail,capacity,"%s (guest frame %llu)",ps2::halt_reason().c_str(),(unsigned long long)ps2::frame_count());
    options.on_vblank={}; ps2::set_audio_sink({});
    return result ? result : (ps2::halt_reason()=="frame limit reached" || ps2::halt_reason()=="Returned to the library" ? 0 : 3);
}
