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
#include "IOP.h"
#include "ps2/generated.hpp"
#include <cstring>
#include <atomic>
#include <cstdio>
#include <mutex>
void register_generated_code();
void register_generated_vu();
namespace ps2::vu { void clear_programs(); }
namespace ps2::iop { extern bool (*selected_dispatch)(Cpu &,uint32_t); }
struct NativeRevision {
    const char *serial;
    bool pal;
    void (*ee)();
    void (*vu)();
    bool (*iop)(ps2::iop::Cpu &,uint32_t);
};
#define DECLARE_MODULE(tag) void tag##_register_ee(); void tag##_register_vu(); \
    namespace ps2::iop::tag { bool hp2_iop_dispatch(Cpu &,uint32_t); }
#ifdef NFS_MODULE_ug
DECLARE_MODULE(ug)
#endif
#ifdef NFS_MODULE_ug2
DECLARE_MODULE(ug2)
#endif
#ifdef NFS_MODULE_mw
DECLARE_MODULE(mw)
#endif
static const NativeRevision revisions[] = {
    {NFS_BOOT_SERIAL, NFS_PAL, register_generated_code, register_generated_vu, ps2::iop::hp2_iop_dispatch},
#ifdef NFS_MODULE_ug
    {"SLES_519.67",true,ug_register_ee,ug_register_vu,ps2::iop::ug::hp2_iop_dispatch},
#endif
#ifdef NFS_MODULE_ug2
    {"SLES_527.25",true,ug2_register_ee,ug2_register_vu,ps2::iop::ug2::hp2_iop_dispatch},
#endif
#ifdef NFS_MODULE_mw
    {"SLES_535.59",true,mw_register_ee,mw_register_vu,ps2::iop::mw::hp2_iop_dispatch},
#endif
};
namespace ps2::ee::live {
bool translate_missing(uint32_t) { ++coverage.eeMisses; return false; }
void frame_tick() {}
bool active() { return false; }
}
namespace {
std::mutex session;
std::atomic<bool> stopping;
// One snapshot per source keeps a simultaneous button and stick movement together.
constexpr uint64_t padState(uint16_t buttons,uint8_t lx,uint8_t ly,uint8_t rx,uint8_t ry) {
    return buttons | (uint64_t(rx)<<16) | (uint64_t(ry)<<24) | (uint64_t(lx)<<32) | (uint64_t(ly)<<40);
}
constexpr auto neutral=padState(0,128,128,128,128);
std::atomic<uint64_t> controller{neutral}, touch{neutral};
}
#if TARGET_OS_SIMULATOR
static std::atomic<uint64_t> polledPad{neutral};
uint64_t hp2_test_polled_pad() { return polledPad.load(); }
#endif
void hp2_controller_input(uint16_t buttons,uint8_t lx,uint8_t ly,uint8_t rx,uint8_t ry) {
    controller=padState(buttons,lx,ly,rx,ry);
}
void hp2_touch_input(uint16_t buttons,uint8_t lx,uint8_t ly,uint8_t rx,uint8_t ry) {
    touch=padState(buttons,lx,ly,rx,ry);
}
void hp2_input(uint16_t buttons,uint8_t steering) { hp2_controller_input(buttons,steering,128,128,128); }
void hp2_stop() { stopping=true; }
int hp2_play(const uint8_t *elf,size_t size,const char *iso,const char *card,
             uint64_t limit,HP2Video video,HP2Sound sound,char *detail,size_t capacity) {
    return hp2_play_reader(elf,size,iso,card,limit,video,sound,detail,capacity,0,nullptr,nullptr,NFS_BOOT_SERIAL);
}
int hp2_play_reader(const uint8_t *elf,size_t size,const char *iso,const char *card,
                    uint64_t limit,HP2Video video,HP2Sound sound,char *detail,size_t capacity,
                    uint64_t imageBytes,void *ctx,HP2Read read,const char *serial) {
    std::unique_lock lock(session,std::try_to_lock);
    if (!lock) { snprintf(detail,capacity,"Another game is running."); return 1; }
    const NativeRevision *game=nullptr;
    for (const auto &entry:revisions) if (serial && std::strcmp(serial,entry.serial)==0) game=&entry;
    if (!game) { snprintf(detail,capacity,"Missing native revision."); return 2; }
    static const ps2::ModuleInfo empty{};
    ps2::register_modules(&empty,0);
    ps2::vu::clear_programs();
    game->ee(); game->vu(); ps2::iop::selected_dispatch=game->iop;
    auto &options=ps2::g_options;
    options={};
    options.pal=game->pal; options.rate_forced=true; options.disc_program=true;
    options.disc_path=iso; options.memcard_path=card; options.max_frames=limit;
    if (std::strcmp(serial,"SLUS_203.62")==0) options.patches={
#include "intro.inc"
    };
    std::vector<uint32_t> pixels;
    options.on_vblank=[&]{
        const auto physical=controller.load(), screen=touch.load();
        const auto mask=uint16_t(physical | screen);
        ps2::set_pad_buttons(mask);
#if TARGET_OS_SIMULATOR
        uint64_t polled=mask;
#endif
        for (int i=0;i<4;i++) {
            const int shift=16+8*i;
            const uint8_t local=uint8_t(screen>>shift);
            const uint8_t axis=local==128 ? uint8_t(physical>>shift) : local;
            ps2::set_pad_axis(i,axis);
#if TARGET_OS_SIMULATOR
            polled |= uint64_t(axis)<<shift;
#endif
        }
#if TARGET_OS_SIMULATOR
        polledPad=polled;
#endif
        if (stopping.load()) { ps2::halt("Returned to the library"); return; }
        uint32_t w,h;
        if(video && ps2::display_frame(pixels,w,h)) video(pixels.data(),w,h,ps2::frame_count());
    };
    ps2::set_audio_sink(sound ? std::function<void(const int16_t*,size_t)>(sound) : nullptr);
    stopping=false; controller=neutral; touch=neutral;
    ps2::cold_start();
    hp2_temporal_reset();
    ps2::coverage={};
    uint32_t entry;
    const bool opened=read ? ps2::disc::open(iso,imageBytes,[ctx,read](uint64_t off,void *out,size_t n) {
        return read(ctx,off,out,n);
    }) : ps2::disc::open(iso);
    if(!opened || !ps2::load_elf({elf,size},entry)) {
        snprintf(detail,capacity,"Could not open the installed ISO or load its boot executable");
        options.on_vblank={}; ps2::set_audio_sink({}); return 2;
    }
    ps2::boot(entry,{std::string("cdrom0:\\")+serial+";1"});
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
