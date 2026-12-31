#include "Bridge.h"
#include "Coverage.h"
#include "ps2/system.hpp"
#include "ps2/disc.hpp"
#include "ps2/memory.hpp"  // Build 29: the exec log reads the file name from guest RAM
#include <string>
#if TARGET_OS_IPHONE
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
#include <thread>
#include <pthread.h>
#ifdef __APPLE__
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <os/workgroup.h>
#include <notify.h>
#include <dlfcn.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include "hw.hpp"  // g_vu0_code, g_vu1_code (keepMissedProgram)
#include <unistd.h>
#include <map>
#include <vector>
#include <algorithm>
#include <string>
#endif
#include "gs/queue.hpp"
#ifdef NFS_PCSX2GS
#include "pcsx2gs.h"
#endif
void register_generated_code();
void register_generated_vu();
namespace ps2::vu { void clear_programs(); }
namespace ps2 { void set_window_data(uint32_t base,uint32_t size,uint32_t from,uint32_t to); }  // WindowData.inc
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
#ifdef NFS_MODULE_carbon
DECLARE_MODULE(carbon)
#endif
#ifdef NFS_MODULE_prostreet
DECLARE_MODULE(prostreet)
#endif
#ifdef NFS_MODULE_undercover
DECLARE_MODULE(undercover)
#endif
#ifdef PS2_NO_GAME_CODE
// No translated code in this build (docs/on-device.md): the discs it knows, for their video standard. Any other disc boots too,
// its standard guessed from the boot file's name (revisionFor).
static const NativeRevision revisions[] = {
    {"SLUS_203.62",false,nullptr,nullptr,nullptr}, {"SLES_519.67",true,nullptr,nullptr,nullptr}, {"SLES_527.25",true,nullptr,nullptr,nullptr},
    {"SLES_535.59",true,nullptr,nullptr,nullptr}, {"SLUS_214.94",false,nullptr,nullptr,nullptr}, {"SLES_550.05",true,nullptr,nullptr,nullptr},
    {"SLES_553.53",true,nullptr,nullptr,nullptr},
};
#else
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
#ifdef NFS_MODULE_carbon
    {"SLUS_214.94",false,carbon_register_ee,carbon_register_vu,ps2::iop::carbon::hp2_iop_dispatch},  // USA disc, 60 Hz
#endif
#ifdef NFS_MODULE_prostreet
    {"SLES_550.05",true,prostreet_register_ee,prostreet_register_vu,ps2::iop::prostreet::hp2_iop_dispatch},
#endif
#ifdef NFS_MODULE_undercover
    {"SLES_553.53",true,undercover_register_ee,undercover_register_vu,ps2::iop::undercover::hp2_iop_dispatch},
#endif
};
#endif
#ifdef PS2_ONDEVICE_COMPILE
#include "OnDeviceSetup.hpp"
#include "ps2/ee_live.hpp"
#include "ps2/vu_live.hpp"
#include "VuAhead.hpp"
#include <filesystem>
#else  // on-device builds use the runtime's live translation (ee_live.cpp)
namespace ps2::ee::live {
bool translate_missing(uint32_t) { ++coverage.eeMisses; return false; }
void frame_tick() {}
bool active() { return false; }
}
#endif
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
#if TARGET_OS_IPHONE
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
namespace ps2 { void drain_vu_thread(); }
#ifdef __APPLE__
// One work interval for the three guest threads (see Bridge.h). AudioWorkIntervalCreate is looked up at run
// time, so the library needs no extra framework; the app loads AudioToolbox for its sound output anyway.
namespace {
os_workgroup_interval_t fieldGroup() {
    static os_workgroup_interval_t group=[]() -> os_workgroup_interval_t {
        // Off unless NFS_PS2_WORKGROUP=1: on the iPad it did not keep the threads on the fast cores (Build 19 tests).
        const char *v=getenv("NFS_PS2_WORKGROUP");
        if (!v || strcmp(v,"1")) return nullptr;
        using Create=os_workgroup_interval_t (*)(const char *,os_clockid_t,os_workgroup_attr_t);
        auto create=reinterpret_cast<Create>(dlsym(RTLD_DEFAULT,"AudioWorkIntervalCreate"));
        os_workgroup_interval_t made=create ? create("PS2 fields",OS_CLOCK_MACH_ABSOLUTE_TIME,nullptr) : nullptr;
        fprintf(stderr,"[workgroup] %s\n",made ? "created" : "not available");
        return made;
    }();
    return group;
}
thread_local os_workgroup_join_token_s joinToken;
thread_local bool joined=false;
thread_local bool inInterval=false;
void joinFields(const char *who) {
    os_workgroup_interval_t group=fieldGroup();
    if (!group || joined) return;
    const int result=os_workgroup_join(group,&joinToken);
    joined=result==0;
    fprintf(stderr,"[workgroup] %s join %s (%d)\n",who,joined ? "ok" : "failed",result);
}
void leaveFields() {
    if (!joined) return;
    os_workgroup_leave(fieldGroup(),&joinToken);
    joined=false;
}
uint64_t ticks(double seconds) {
    static const double perSecond=[] { mach_timebase_info_data_t t; mach_timebase_info(&t); return 1e9*t.denom/t.numer; }();
    return uint64_t(seconds*perSecond);
}
}
void hp2_field_done(void) {
    if (!inInterval) return;
    inInterval=false;
    os_workgroup_interval_finish(fieldGroup(),nullptr);
}
void hp2_field_start(double seconds) {
    os_workgroup_interval_t group=fieldGroup();
    if (!group) return;
    if (!joined) joinFields("GS");
    if (!joined) return;
    if (inInterval) os_workgroup_interval_finish(group,nullptr);
    const uint64_t now=mach_absolute_time();
    // NFS_PS2_WORKGROUP_SHARE (0.1 to 1, default 1): the deadline as a share of the field time.
    static const double share=[]{ const char *v=getenv("NFS_PS2_WORKGROUP_SHARE"); double x=v ? atof(v) : 1.0; return x>=0.1 && x<=1.0 ? x : 1.0; }();
    inInterval=os_workgroup_interval_start(group,now,now+ticks(seconds*share),nullptr)==0;
}
#else
void hp2_field_done(void) {}
void hp2_field_start(double) {}
namespace { void joinFields(const char *) {} void leaveFields() {} }
#endif
// Threaded pipeline (the upstream window layout): the EE/IOP thread posts GS and VIF1 work to a vector-unit
// thread and a drawing thread. Both threads are started once per process and live for its whole life:
// their rings cannot be restarted, so a session ends by draining them instead.
namespace {
std::atomic<int> threadsWanted{-1};
std::atomic<HP2Video> liveVideo{nullptr};
std::once_flag threadsOnce;
void interactive(void *(*body)(void *)) {
    pthread_attr_t attr; pthread_attr_init(&attr);
    pthread_attr_setstacksize(&attr,16u<<20);
    pthread_attr_set_qos_class_np(&attr,QOS_CLASS_USER_INTERACTIVE,0);
    pthread_t thread; pthread_create(&thread,&attr,body,nullptr);
    pthread_attr_destroy(&attr); pthread_detach(thread);
}
void *renderLoop(void *) {
    pthread_setname_np("PS2 GS");
    joinFields("GS");
    const std::function<void(const uint32_t *,uint32_t,uint32_t)> copy=[](const uint32_t *p,uint32_t w,uint32_t h) {
        if (auto video=liveVideo.load(std::memory_order_acquire)) video(p,w,h,ps2::picture_frame());
    };
    for (;;) if (ps2::render_pending(false,copy,nullptr,8.0)==ps2::Rendered::idle) ps2::wait_render_work(4);
}
void *vectorLoop(void *) { pthread_setname_np("PS2 VU1"); joinFields("VU1"); ps2::run_vu_thread(); return nullptr; }
int useThreads() {
    if (const char *v=getenv("NFS_PS2_THREADS")) return atoi(v);
    const int wanted=threadsWanted.load();
    return wanted<0 ? 1 : wanted;
}
}
void hp2_threads(int enable) { threadsWanted=enable; }
int hp2_pcsx2_renderer(void) {
#ifdef NFS_PCSX2GS
    return 1;
#else
    return 0;
#endif
}
// 60 Hz on a Europe disc. The game keeps its video mode in one word, set once at boot from a fixed "PAL build" flag, and reads it
// for its clock (0.02 or 1/60 s a field), the picture (512 or 448 lines, sceGsResetGraph PAL or NTSC) and the screen layout.
// Writing the NTSC value there at every field, with the runtime at 60 fields a second, runs the game's own USA path.
// Movie names do not follow the word (they use the PAL flag), so the disc's _pal movies still play.
// pool: a pool of nodes inside a code window (base, size, from, to) that the translator took for code. Which nodes are in use
// when the code next to it first runs changes with timing (60 Hz) and with restarts (50 Hz), so its checks must skip it
// (ps2::set_window_data). Since Build 23 the pool rule is on at 50 Hz too (see hp2_play_reader).
struct SixtyHz { const char *serial; uint32_t word, ntsc; uint32_t pool[4]; };
static const SixtyHz sixtyHzGames[] = {
    // Most Wanted (Europe): getter 0x322d88, SetVideoMode 0x1fb4f8. Pool: the music library's callback nodes (0x44 of 0x28 bytes,
    // 0xAA fill) at 0x1a5a9c0, next to its callback code at 0x1a5ba24 or 0x1a5b6e4 (window 0x1a58000, 32 KiB).
    {"SLES_535.59",0x5745b4u,2u,{0x01a58000u,0x8000u,0x01a5a99cu,0x01a5b480u}},
    // Underground (Europe): gp 0x504df0. Wanted mode gp-2688 (getter 0x2ed458, set at boot 0x11b560 from the region:
    // 1 unless PAL). SetVideoMode 0x100420: 1 -> sceGsResetGraph NTSC, 448 lines. 0x31c9d0: 16 ms a field when not 0, else 20.
    {"SLES_519.67",0x504370u,1u,{}},
    // Underground 2 (Europe): gp 0x5695f0. Wanted mode gp-4656 (getter 0x2eed60, set at boot 0x32c8e4: 2 unless PAL).
    // SetVideoMode 0x1c6c58: 2 -> NTSC, 448 lines. 0x25aef0: 16 ms a field when not 0, else 20.
    {"SLES_527.25",0x5683c0u,2u,{}},
};
static const SixtyHz *sixtyHzDisc(const char *serial) {
    if (serial) for (const auto &g:sixtyHzGames) if (std::strcmp(serial,g.serial)==0) return &g;
    return nullptr;
}
static const SixtyHz *sixtyHzGame(const char *serial) {
    const char *on=getenv("NFS_PS2_60HZ");
    return on && std::strcmp(on,"1")==0 ? sixtyHzDisc(serial) : nullptr;
}
int hp2_sixty_hz(const char *serial) { return sixtyHzGame(serial) ? 1 : 0; }
// The menu row is hidden (Build 22). At 60 the game loads its race sound code at other heap addresses than at 50 (a sound
// effects block is loaded before the last sound bank, so the code after it sits 0x100 higher in Most Wanted), and the
// translated code covers only the 50 Hz places. So a race load from a cold boot stops (Most Wanted Quick Race: "no
// translated code at 0x01A68B04"). Races from a save made at 50 Hz are fine. NFS_PS2_60HZ=1 still turns 60 Hz on for
// tests; NFS_PS2_60HZ_ROW=1 shows the row again.
// Build 24: the row shows again (setting default off). Build 23 translated the race code at its 60 Hz places too: cold-boot race
// loads at 60 reach the race in all three games, and restart, quit and a new race, and the pursuit bust loop pass at 60
// (Mac, perf21 rounds 37-38). NFS_PS2_60HZ_ROW=0 hides the row again.
int hp2_sixty_hz_disc(const char *serial) {
    const char *row=getenv("NFS_PS2_60HZ_ROW");
    return sixtyHzDisc(serial) && !(row && std::strcmp(row,"0")==0) ? 1 : 0;
}
// The game's own Widescreen option (Options, Video). Most Wanted, Underground 2, Carbon and Undercover have one; Underground, Hot
// Pursuit 2 and ProStreet do not (ProStreet's options have no Video page on the PS2).
// With it on, the game draws for a 16:9 screen into the same picture (anamorphic): a wider camera, its widescreen HUD and movies.
// The app then shows the picture at 16:9 (hp2_widescreen). The app's "Widescreen" setting (hp2_set_widescreen) is written into
// the game's option: at each field where they differ, so it also wins over the value the game loads from the memory card. A
// change the player makes in the game's own menu (the option changes within kWidePress fields of a button press or release,
// or a stick move) is taken as the new setting instead (hp2_widescreen_setting), so the two never fight. A change with no input
// just before it (the game setting up its options, or loading them from the memory card) gets the setting written back.
//  Most Wanted: FEDatabase at 0x56f3ec, its user profile at +28, the option word at profile +52 (option row 0x227978,
//  label OPT_VIDEO_WIDESCREEN; read for the HUD 0x25f5cc, camera 0x20151c and movies 0x269c60).
//  Underground 2: the word at 0x4f12dc (options 0x4f1290 +76; toggled at 0x200fb8, label at 0x20100c; read for the camera,
//  HUD and drawing at 0x1b89f0, 0x1ccaa8, 0x1d1c2c, 0x1d5af0, 0x24eae4, 0x39d5d0).
//  Carbon (SLUS_214.94): FEDatabase at 0x645f40, its user profiles at +0xd8, the option word at profile 0 +0x241f4 (set by the
//  menu at 0x1b9960: profile +0x241d8 +0x1c).
//  Undercover (SLES_553.53): FEDatabase at 0x683a10, its user profiles at +0xfc, the option word at profile 0 +0x2aa2c (set by
//  the menu at 0x1be5b0: profile +0x2aa10 +0x1c).
//  Both found by toggling the option in the reference runner (memory before, after, and after toggling back), then PS2_WATCH.
namespace {
constexpr uint64_t kWidePress=15;
std::atomic<int> wideWanted{-1};  // the app's setting: -1 leaves the game alone (Mac, tests), 0 off, 1 on
std::atomic<int> wideShown{-1};   // the game's option at the last field: -1 not known (no such option, or not set up yet)
struct WideState { int game=0, seen=-1; uint64_t pressed=0; uint16_t buttons=0; bool stick=false; } wide;
int wideGame(const char *serial) {
    if (!serial) return 0;
    if (std::strcmp(serial,"SLES_535.59")==0) return 1;
    if (std::strcmp(serial,"SLES_527.25")==0) return 2;
    if (std::strcmp(serial,"SLUS_214.94")==0) return 3;
    if (std::strcmp(serial,"SLES_553.53")==0) return 4;
    return 0;
}
// A guest pointer to a word in main memory, or nullptr.
uint32_t *guestWord(uint32_t pointer) {
    const uint32_t a=pointer&0x1fffffffu;
    if (!pointer || (a&3) || a<0x100000u || a+4>ps2::kRamSize) return nullptr;
    return reinterpret_cast<uint32_t *>(ps2::g_ram+a);
}
// The word at offset in user profile 0 of the FEDatabase at database, whose profile list is at +list (Carbon, Undercover).
uint32_t *profileWord(uint32_t database,uint32_t list,uint32_t offset) {
    const uint32_t *fe=guestWord(database);
    const uint32_t *profiles=fe ? guestWord(*fe+list) : nullptr;
    const uint32_t *profile=profiles ? guestWord(*profiles) : nullptr;
    return profile ? guestWord(*profile+offset) : nullptr;
}
uint32_t *wideWord(int game) {
    if (game==2) return guestWord(0x4f12dcu);
    if (game==3) return profileWord(0x645f40u,0xd8u,0x241f4u);
    if (game==4) return profileWord(0x683a10u,0xfcu,0x2aa2cu);
    if (game!=1) return nullptr;
    const uint32_t *fe=guestWord(0x56f3ecu);
    const uint32_t *profile=fe ? guestWord(*fe+28) : nullptr;
    return profile ? guestWord(*profile+52) : nullptr;
}
// Once a field on the guest thread, with the pad as the game reads it.
void wideField(uint16_t buttons,const uint8_t *axes) {
    if (!wide.game) return;
    const uint64_t now=ps2::frame_count();
    bool stick=false;
    for (int i=0;i<4;i++) stick |= axes[i]<64 || axes[i]>192;
    if (buttons!=wide.buttons || stick!=wide.stick) wide.pressed=now;
    wide.buttons=buttons; wide.stick=stick;
    uint32_t *word=wideWord(wide.game);
    if (!word || *word>1) return;  // not set up yet: keep the last value
    int value=int(*word);
    if (wide.seen>=0 && value!=wide.seen && now-wide.pressed<=kWidePress && wideWanted.load()>=0) {
        wideWanted.store(value);
        fprintf(stderr,"[widescreen] the game's menu set %s at field %llu (input at %llu)\n",value ? "on" : "off",
                (unsigned long long)now,(unsigned long long)wide.pressed);
    }
    const int wanted=wideWanted.load();
    if (wanted>=0 && value!=wanted) {
        *word=uint32_t(wanted);
        fprintf(stderr,"[widescreen] %s written at field %llu (game had %s, last input at %llu)\n",wanted ? "on" : "off",
                (unsigned long long)now,value ? "on" : "off",(unsigned long long)wide.pressed);
        value=wanted;
    }
    wide.seen=value;
    wideShown.store(value,std::memory_order_relaxed);
}
}
int hp2_widescreen_disc(const char *serial) { return wideGame(serial) ? 1 : 0; }
int hp2_widescreen(void) { return wideShown.load(std::memory_order_relaxed); }
void hp2_set_widescreen(int value) { wideWanted.store(value<0 ? -1 : value ? 1 : 0); }
int hp2_widescreen_setting(void) { return wideWanted.load(); }
int hp2_play(const uint8_t *elf,size_t size,const char *iso,const char *card,
             uint64_t limit,HP2Video video,HP2Sound sound,char *detail,size_t capacity) {
    return hp2_play_reader(elf,size,iso,card,limit,video,sound,detail,capacity,0,nullptr,nullptr,NFS_BOOT_SERIAL);
}
// Build 29: a game that asks the PS2 to run another program (LoadExecPS2 or ExecPS2) starts again instead. UG2 "New/Edit" and
// UG "Create/Edit" (Online menu) run Sony's network setup program, cdrom0:\NETGUI\NTGUI.ELF, which on a PS2 boots the game from
// the disc again when it closes. There is no second program here, so the session ends and the game cold boots again in the same
// call, by the path of a new session from the library: every reset of a new session (memory, EE and IOP kernels, sound, GS,
// modules, VU programs; the threads drained), and the memory card is written out and opened again as it is. The callers see one
// field count across restarts (video frames and the frame limit). NFS_PS2_EXEC_RESTART=0 gives back the old stop
// ("program asked to run another executable"). A game that asks again within kExecQuiet fields of a start stops as before.
namespace {
constexpr uint64_t kExecQuiet=250;
const char *const kExecReason="program asked to run another executable";
std::atomic<HP2Video> sessionVideo{nullptr};
std::atomic<uint64_t> fieldBase{0};  // fields of the sessions before this one
void baseVideo(const uint32_t *p,uint32_t w,uint32_t h,uint64_t f) {
    if (auto video=sessionVideo.load(std::memory_order_acquire)) video(p,w,h,f+fieldBase.load(std::memory_order_relaxed));
}
// The file the game asked for (a0 of the call), for the log.
std::string execTarget() {
    const uint32_t a=ps2::g_cpu.r[4].w[0]&(ps2::kRamSize-1);
    std::string name;
    for (uint32_t i=0;i<128 && a+i<ps2::kRamSize;i++) {
        const unsigned char ch=ps2::g_ram[a+i];
        if (!ch) break;
        if (ch<32 || ch>126) return "?";
        name+=char(ch);
    }
    return name.empty() ? "?" : name;
}
double footprintMB() {
#ifdef __APPLE__
    task_vm_info_data_t info{}; mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
    if (task_info(mach_task_self(),TASK_VM_INFO,reinterpret_cast<task_info_t>(&info),&count)==KERN_SUCCESS) return info.phys_footprint/1048576.0;
#endif
    return 0;
}
int playSession(const uint8_t *elf,size_t size,const char *iso,const char *card,
                uint64_t limit,HP2Video video,HP2Sound sound,char *detail,size_t capacity,
                uint64_t imageBytes,void *ctx,HP2Read read,const char *serial);
}
// Maintainer test on a device: NFS_PS2_VU_MISS=1 keeps the VU microprogram that a "VU<n> native dispatch missed" stop
// names, as Documents/vu-miss/vu<n>/<hash>_<address>.bin, the file hp2check's NFS_CHECK_VU_MISS writes on the Mac. A device
// run can reach a program the Mac runs did not (Most Wanted's Quick Race picks a random track and car); put the file in the
// disc's capture/vu<n>, lift the VU code again (vurecomp) and rebuild, as tools/pal_vu_fill.py does.
static void keepMissedProgram(const std::string &reason) {
    const char *on=getenv("NFS_PS2_VU_MISS"),*home=getenv("HOME");
    unsigned unit,address;
    unsigned long long hash;
    if (!on || std::strcmp(on,"1")!=0 || !home ||
        std::sscanf(reason.c_str(),"VU%u native dispatch missed 0x%x, hash %llx",&unit,&address,&hash)!=3 || unit>1) return;
    std::string path=std::string(home)+"/Documents/vu-miss";
    mkdir(path.c_str(),0755);
    path+=unit ? "/vu1" : "/vu0";
    mkdir(path.c_str(),0755);
    char name[40];
    snprintf(name,sizeof name,"/%016llX_%04X.bin",hash,address);
    path+=name;
    FILE *file=fopen(path.c_str(),"wb");
    const bool kept=file && fwrite(unit ? ps2::g_vu1_code : ps2::g_vu0_code,1,unit ? sizeof ps2::g_vu1_code : sizeof ps2::g_vu0_code,file)
                            ==(unit ? sizeof ps2::g_vu1_code : sizeof ps2::g_vu0_code);
    if (file) fclose(file);
    fprintf(stderr,"[vu-miss] %s %s\n",kept ? "kept" : "could not write",path.c_str());
}

int hp2_play_reader(const uint8_t *elf,size_t size,const char *iso,const char *card,
                    uint64_t limit,HP2Video video,HP2Sound sound,char *detail,size_t capacity,
                    uint64_t imageBytes,void *ctx,HP2Read read,const char *serial) {
    std::unique_lock lock(session,std::try_to_lock);
    if (!lock) { snprintf(detail,capacity,"Another game is running."); return 1; }
    // The guest thread joins the work interval for this session (its thread ends with the session).
    joinFields("EE");
    struct Leave { ~Leave() { leaveFields(); } } leave;
    stopping=false;
    const char *gate=getenv("NFS_PS2_EXEC_RESTART");
    const bool restart=!(gate && std::strcmp(gate,"0")==0);
    sessionVideo.store(video,std::memory_order_release);
    fieldBase.store(0,std::memory_order_relaxed);
    for (unsigned n=1;;n++) {
        const uint64_t before=fieldBase.load(std::memory_order_relaxed);
        const int result=playSession(elf,size,iso,card,limit ? limit-before : 0,video ? baseVideo : nullptr,sound,detail,capacity,
                                     imageBytes,ctx,read,serial);
        if (result!=3 || ps2::halt_reason()!=kExecReason) {
            if (n>1 || getenv("NFS_PS2_MEMORY_LOG")) fprintf(stderr,"[exec] end after %u restarts, memory %.1f MB\n",n-1,footprintMB());
            return result;
        }
        const uint64_t fields=ps2::frame_count();
        const std::string target=execTarget();
        if (limit && before+fields>=limit) return result;  // no fields left (0 would mean no limit)
        if (!restart || stopping.load() || fields<kExecQuiet) {
            fprintf(stderr,"[exec] the game asked to run %s at field %llu: stop (%s)\n",target.c_str(),(unsigned long long)(before+fields),
                    !restart ? "NFS_PS2_EXEC_RESTART=0" : stopping.load() ? "returning to the library" : "again right after a start");
            return result;
        }
        fieldBase.store(before+fields,std::memory_order_relaxed);
        fprintf(stderr,"[exec] the game asked to run %s at field %llu: restart %u of the game, as a PS2 does when that program closes; "
                "memory %.1f MB\n",target.c_str(),(unsigned long long)(before+fields),n,footprintMB());
    }
}
namespace {
int playSession(const uint8_t *elf,size_t size,const char *iso,const char *card,
                uint64_t limit,HP2Video video,HP2Sound sound,char *detail,size_t capacity,
                uint64_t imageBytes,void *ctx,HP2Read read,const char *serial) {
    const NativeRevision *game=nullptr;
    for (const auto &entry:revisions) if (serial && std::strcmp(serial,entry.serial)==0) game=&entry;
#ifdef PS2_NO_GAME_CODE
    // A disc this build does not list: Europe's boot files (SLES, SCES) are PAL, the rest NTSC.
    static NativeRevision other{};
    if (!game && serial) { other={serial,std::strncmp(serial,"SLES",4)==0 || std::strncmp(serial,"SCES",4)==0,nullptr,nullptr,nullptr}; game=&other; }
#endif
    if (!game) { snprintf(detail,capacity,"Missing native revision."); return 2; }
#ifdef PS2_ONDEVICE_COMPILE
    // ee_live translates the code of one disc per run of the app (it starts once): another disc needs the app started again.
    static std::string translating;
    if (!translating.empty() && translating!=(serial ? serial : "game")) {
        snprintf(detail,capacity,"To play another game, close the app and open it again.");
        return 2;
    }
#endif
#ifdef NFS_PCSX2GS
    pcsx2gs_set_serial(serial);  // PS2_GS=pcsx2: the GameIndex fixes for this game
#endif
    static const ps2::ModuleInfo empty{};
    ps2::register_modules(&empty,0);
    ps2::set_window_data(0,0,0,0);  // no pool from the last game of this process
#ifndef PS2_NO_GAME_CODE
    ps2::vu::clear_programs();
    game->ee(); game->vu(); ps2::iop::selected_dispatch=game->iop;
#endif
    auto &options=ps2::g_options;
    options={};
    options.pal=game->pal; options.rate_forced=true; options.disc_program=true;
    options.disc_path=iso; options.memcard_path=card; options.max_frames=limit;
#if __has_include("intro.inc")
    if (std::strcmp(serial,"SLUS_203.62")==0) options.patches={
#include "intro.inc"
    };
#endif
    if (const SixtyHz *g=game->pal ? sixtyHzGame(serial) : nullptr) {
        // Maintainer test only: NFS_PS2_60HZ_PART=rate (60 fields, game mode left) or mode (game mode, 50 fields).
        const char *part=getenv("NFS_PS2_60HZ_PART");
        const bool rate=!part || std::strcmp(part,"mode")!=0, word=!part || std::strcmp(part,"rate")!=0;
        if (rate) options.pal=false;  // 60 fields a second (rate_forced keeps it)
        if (word) options.patches.push_back({2,4,g->word,g->ntsc});  // at boot and before every field
        fprintf(stderr,"[60hz] %s: %d fields a second, video mode word 0x%x = %s\n",serial,
                rate ? 60 : 50,g->word,word ? (g->ntsc==1 ? "1 (NTSC)" : "2 (NTSC)") : "as the game sets it");
    }
    // Build 23: the pool is data at 50 Hz too. A restart (Most Wanted pursuit: busted, then Restart) leaves other nodes in use
    // when the code next to the pool comes back, so the page matched no translated copy and the game stopped ("no translated
    // code at 0x01A5B6E4"). The rule only skips pool words; the code words of the window are still checked. It is on for every
    // run of the game; NFS_PS2_POOL_CHECK=1 (or the old NFS_PS2_60HZ_NOPOOL=1) checks the pool again, for tests.
    if (const SixtyHz *g=game->pal ? sixtyHzDisc(serial) : nullptr; g && g->pool[1]) {
        const bool check=getenv("NFS_PS2_POOL_CHECK") || getenv("NFS_PS2_60HZ_NOPOOL");
        if (!check) ps2::set_window_data(g->pool[0],g->pool[1],g->pool[2],g->pool[3]);
        fprintf(stderr,"[pool] %s: data 0x%x-0x%x of window 0x%x %s\n",serial,g->pool[2],g->pool[3],g->pool[0],
                check ? "checked (test switch)" : "not checked");
    }
    std::vector<uint32_t> pixels;
    // Once the rings exist the runtime routes through them, so a process stays threaded after its first session.
    static bool started=false;
    const int mode=started ? 1 : useThreads();
    const bool threaded=mode!=0;
    if (threaded && !started) {
        started=true;
        ps2::start_render_thread();
        if (mode!=2) { ps2::start_vu_thread(); interactive(vectorLoop); }
        interactive(renderLoop);
        fprintf(stderr,"[threads] GS drawing thread%s\n",mode!=2 ? " and vector-unit thread" : "");
    }
    options.sync_pictures=threaded;
    liveVideo.store(threaded ? video : nullptr,std::memory_order_release);
    options.on_vblank=[&]{
        const auto physical=controller.load(), screen=touch.load();
        const auto mask=uint16_t(physical | screen);
        ps2::set_pad_buttons(mask);
#if TARGET_OS_IPHONE
        uint64_t polled=mask;
#endif
        for (int i=0;i<4;i++) {
            const int shift=16+8*i;
            const uint8_t local=uint8_t(screen>>shift);
            const uint8_t axis=local==128 ? uint8_t(physical>>shift) : local;
            ps2::set_pad_axis(i,axis);
#if TARGET_OS_IPHONE
            polled |= uint64_t(axis)<<shift;
#endif
        }
#if TARGET_OS_IPHONE
        polledPad=polled;
#endif
        uint8_t axes[4];
        for (int i=0;i<4;i++) { const uint8_t local=uint8_t(screen>>(16+8*i)); axes[i]=local==128 ? uint8_t(physical>>(16+8*i)) : local; }
        wideField(mask,axes);
        if (stopping.load()) { ps2::halt("Returned to the library"); return; }
        if (threaded) { ps2::post_present(); return; }
        uint32_t w,h;
        if(video && ps2::display_frame(pixels,w,h)) video(pixels.data(),w,h,ps2::frame_count());
    };
    ps2::set_audio_sink(sound ? std::function<void(const int16_t*,size_t)>(sound) : nullptr);
    controller=neutral; touch=neutral;  // stopping: cleared once per call (hp2_play_reader), so a stop between restarts holds
    wide=WideState{}; wide.game=wideGame(serial); wideShown.store(-1);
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
#ifdef PS2_ONDEVICE_COMPILE
    // The game's code is translated from this disc while it runs (docs/on-device.md); once per run of the app (ee_live.cpp).
    // Three folders: ee and vu hold the libraries (each live translator removes files of its own kind that it did not make, so
    // they cannot share one), game the entry points and window images found while playing (read again by later translations).
    if (const std::string cache=ondevice::cache_for(serial ? serial : "game"); !cache.empty()) {
        translating=serial ? serial : "game";
        std::error_code error;
        for (const char *sub:{"/ee","/vu","/game"}) std::filesystem::create_directories(cache+sub,error);
        ps2::ee::live::start(std::span<const uint8_t>(reinterpret_cast<const uint8_t*>(elf),size),cache+"/ee",cache+"/game");
#ifdef PS2_NO_GAME_CODE
        ps2::vu::live::start(cache+"/vu");  // vector programs: interpreted until their library is made in the background
        // and the ones the boot executable's microcode can start, compiled from now on rather than when a race first needs them
        vuahead::queue(std::span<const uint8_t>(reinterpret_cast<const uint8_t*>(elf),size));  // a few milliseconds
#endif
    }
#endif
    ps2::boot(entry,{std::string("cdrom0:\\")+serial+";1"});
    int result=ps2::run();
    if (threaded) {
        // Hand back only after the other threads finished this session's work.
        ps2::drain_vu_thread();
        while (!ps2::gs::queue::render().empty()) ps2::wake_render_thread(), std::this_thread::sleep_for(std::chrono::milliseconds(1));
        liveVideo.store(nullptr,std::memory_order_release);
    }
    ps2::flush_memory_card(true);
    const auto &m=ps2::coverage;
    fprintf(stderr,"[native coverage] %llu IOP instructions, %llu vector calls, dispatch misses EE=%llu IOP=%llu VU=%llu\n",
        (unsigned long long)m.iopOps,(unsigned long long)m.vuCalls,(unsigned long long)m.eeMisses,
        (unsigned long long)m.iopMisses,(unsigned long long)m.vuMisses);
    keepMissedProgram(ps2::halt_reason());
    snprintf(detail,capacity,"%s (guest frame %llu)",ps2::halt_reason().c_str(),
             (unsigned long long)(fieldBase.load(std::memory_order_relaxed)+ps2::frame_count()));
    options.on_vblank={}; ps2::set_audio_sink({});
    return result ? result : (ps2::halt_reason()=="frame limit reached" || ps2::halt_reason()=="Returned to the library" ? 0 : 3);
}
}

#ifdef __APPLE__
extern "C" int proc_pid_rusage(int pid,int flavor,rusage_info_t *buffer);
extern "C" int nfs_wait_stats(char *out,int cap,double seconds);
// Processor time per thread since the last call, in ms per second of wall time.
// Threads are grouped by name: EE, VU1, GS, main, audio, other.
extern "C" int hp2_thread_cpu(char *out,int size) {
    static std::mutex lock; std::lock_guard<std::mutex> hold(lock);
    static std::map<uint64_t,uint64_t> before;
    static uint64_t wallBefore=0;
    const uint64_t wall=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    thread_act_array_t list; mach_msg_type_number_t count=0;
    if (task_threads(mach_task_self(),&list,&count)!=KERN_SUCCESS) return 0;
    const char *names[]={"EE","VU1","GS","main","audio","other"};
    double used[6]={};
    std::map<uint64_t,uint64_t> now;
    std::map<std::string,double> others;
    for (mach_msg_type_number_t i=0;i<count;++i) {
        thread_extended_info_data_t info; mach_msg_type_number_t n=THREAD_EXTENDED_INFO_COUNT;
        thread_identifier_info_data_t id; mach_msg_type_number_t m=THREAD_IDENTIFIER_INFO_COUNT;
        if (thread_info(list[i],THREAD_EXTENDED_INFO,(thread_info_t)&info,&n)==KERN_SUCCESS &&
            thread_info(list[i],THREAD_IDENTIFIER_INFO,(thread_info_t)&id,&m)==KERN_SUCCESS) {
            const uint64_t total=info.pth_user_time+info.pth_system_time;
            now[id.thread_id]=total;
            const auto old=before.find(id.thread_id);
            const uint64_t delta=old==before.end() ? 0 : total-old->second;
            char label[64]={};
            if (pthread_t t=pthread_from_mach_thread_np(list[i])) pthread_getname_np(t,label,sizeof label);
            if (!label[0]) strlcpy(label,info.pth_name,sizeof label);
            const std::string name=label;
            int group=5;
            // The runtime renames its threads: "ps2 emulation" (EE), "ps2 vu1", "ps2 gpu" (GS drawing).
            if (name=="PS2 EE" || name=="ps2 emulation") group=0;
            else if (name=="PS2 VU1" || name=="ps2 vu1") group=1;
            else if (name=="PS2 GS" || name=="ps2 gpu") group=2;
            else if (i==0) group=3;   // task_threads lists the main thread first
            else if (name.find("udio")!=std::string::npos || name.find("AU")!=std::string::npos) group=4;
            used[group]+=delta/1e6;
            if (group==5) others[name.empty() ? std::string("?") : name]+=delta/1e6;
        }
        mach_port_deallocate(mach_task_self(),list[i]);
    }
    vm_deallocate(mach_task_self(),(vm_address_t)list,count*sizeof(thread_act_t));
    const double seconds=wallBefore ? (wall-wallBefore)/1e9 : 0;
    before.swap(now); wallBefore=wall;
    if (seconds<=0) { if (size>0) out[0]=0; return 0; }
    int w=0; double sum=0;
    for (int g=0;g<6;++g) { sum+=used[g]; w+=snprintf(out+w,w<size ? size-w : 0,"%s=%.0f ",names[g],used[g]/seconds); }
    w+=snprintf(out+w,w<size ? size-w : 0,"total=%.0f threads=%u",sum/seconds,count);
    // The GS chip's own GPU time (timestamp queries on sampled submits, times all submits), ms per second.
    static double busyBefore=-1;
    const double busy=ps2::gpu_busy_ms();
    if (busyBefore>=0 && busy>0) w+=snprintf(out+w,w<size ? size-w : 0," gs_gpu=%.0f",(busy-busyBefore)/seconds);
    busyBefore=busy;
    // Build 19: where the process ran. pcore = share of its processor time on performance cores;
    // pghz/eghz = average clock while on P / E cores; ipc = instructions per cycle.
    // cores = busy ms per s of each core for the whole system (all apps), E cores first.
    {
        static rusage_info_v6 ruBefore{}; static bool haveRu=false;
        rusage_info_v6 ru{};
        if (proc_pid_rusage(getpid(),RUSAGE_INFO_V6,(rusage_info_t *)&ru)==0) {
            if (haveRu) {
                mach_timebase_info_data_t tb; mach_timebase_info(&tb);
                const double all=double(ru.ri_user_time+ru.ri_system_time-ruBefore.ri_user_time-ruBefore.ri_system_time)*tb.numer/tb.denom;
                const double pt=double(ru.ri_user_ptime+ru.ri_system_ptime-ruBefore.ri_user_ptime-ruBefore.ri_system_ptime)*tb.numer/tb.denom;
                const double cyc=double(ru.ri_cycles-ruBefore.ri_cycles), pcyc=double(ru.ri_pcycles-ruBefore.ri_pcycles);
                const double ins=double(ru.ri_instructions-ruBefore.ri_instructions);
                const double secs=seconds>0 ? seconds : 1;
                w+=snprintf(out+w,w<size ? size-w : 0," pcore=%.0f%% pghz=%.2f eghz=%.2f ipc=%.2f cpu_w=%.2f pcpu_w=%.2f",
                    all>0 ? 100*pt/all : 0,pt>0 ? pcyc/pt : 0,all-pt>1e6 ? (cyc-pcyc)/(all-pt) : 0,cyc>0 ? ins/cyc : 0,
                    double(ru.ri_energy_nj-ruBefore.ri_energy_nj)/1e9/secs,double(ru.ri_penergy_nj-ruBefore.ri_penergy_nj)/1e9/secs);
            }
            ruBefore=ru; haveRu=true;
        }
        static std::vector<uint64_t> coreBefore;
        processor_info_array_t info=nullptr; mach_msg_type_number_t infoCount=0; natural_t cpus=0;
        if (host_processor_info(mach_host_self(),PROCESSOR_CPU_LOAD_INFO,&cpus,&info,&infoCount)==KERN_SUCCESS) {
            std::vector<uint64_t> cur(cpus*2);
            for (natural_t c=0;c<cpus;++c) {
                const integer_t *t=info+c*CPU_STATE_MAX;
                cur[c*2]=uint64_t(uint32_t(t[CPU_STATE_USER]))+uint32_t(t[CPU_STATE_SYSTEM])+uint32_t(t[CPU_STATE_NICE]);
                cur[c*2+1]=cur[c*2]+uint32_t(t[CPU_STATE_IDLE]);
            }
            vm_deallocate(mach_task_self(),(vm_address_t)info,infoCount*sizeof(integer_t));
            if (coreBefore.size()==cur.size()) {
                w+=snprintf(out+w,w<size ? size-w : 0," cores=");
                for (natural_t c=0;c<cpus;++c) {
                    const double busy=double(cur[c*2]-coreBefore[c*2]), all=double(cur[c*2+1]-coreBefore[c*2+1]);
                    w+=snprintf(out+w,w<size ? size-w : 0,"%s%.0f",c ? "/" : "",all>0 ? 1000*busy/all : 0);
                }
            }
            coreBefore.swap(cur);
        }
    }
    // Build 20: the system's thermal pressure level (0 nominal; higher is hotter; -1 unknown). iOS lowers the
    // processor and GPU clocks at raised levels while ProcessInfo's thermal state can still say "nominal".
    {
        static int token=-1; static bool tried=false;
        if (!tried) { tried=true; if (notify_register_check("com.apple.system.thermalpressurelevel",&token)!=NOTIFY_STATUS_OK) token=-1; }
        uint64_t level=0;
        const bool known=token>=0 && notify_get_state(token,&level)==NOTIFY_STATUS_OK;
        w+=snprintf(out+w,w<size ? size-w : 0," tp=%lld",known ? (long long)level : -1LL);
    }
    // Blocking waits per second by call site (count/ms), from the hand-over queue (gs-queue.patch).
    w+=nfs_wait_stats(out+w,w<size ? size-w : 0,seconds);
    // The three busiest of the rest, by name.
    std::vector<std::pair<double,std::string>> top;
    for (auto &[n,ms]:others) top.push_back({ms,n});
    std::sort(top.rbegin(),top.rend());
    for (size_t k=0;k<top.size() && k<3;++k) w+=snprintf(out+w,w<size ? size-w : 0," [%s]=%.0f",top[k].second.c_str(),top[k].first/seconds);
    return w;
}
#endif
