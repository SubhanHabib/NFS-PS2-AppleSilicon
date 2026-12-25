#include "Bridge.h"
#include "ps2/system.hpp"
#include "ps2/state_request.hpp"
#include "hw.hpp"
#include "../Tests/Drive.h"
#include <cstring>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <filesystem>
#include <iterator>
#include <vector>
#include <chrono>
#include <deque>
struct PadEvent { uint64_t begin,end; unsigned buttons,axis; };
static std::vector<PadEvent> sequence;
static uint64_t frameLimit;
// NFS_CHECK_TIMING=1: wall time every 50 guest frames. NFS_CHECK_DEFER=1: the app's deferred
// readback (each map is claimed one picture later, as the app's copy queue does).
static void timing(uint64_t f) {
    static const bool on=getenv("NFS_CHECK_TIMING")!=nullptr;
    static const auto start=std::chrono::steady_clock::now();
    // Build 21: and the GPU's measured busy time so far (ms; gs_gpu of the phone's PS2BENCH line is this per second)
    if (on && !(f%50)) fprintf(stderr,"[timing] %llu %.4f gpu %.1f\n",(unsigned long long)f,std::chrono::duration<double>(std::chrono::steady_clock::now()-start).count(),ps2::gpu_busy_ms());
    // Build 21: processor time per thread group (ms per s) and gs_gpu since the last line, every 500 fields.
    if (on && !(f%500)) { char text[1024]{}; if (hp2_thread_cpu(text,sizeof text)) fprintf(stderr,"[cpu] %llu %s\n",(unsigned long long)f,text); }
}
static void deferred() {
    static std::deque<void *> waiting;
    if (void *job=hp2_take_display()) waiting.push_back(job);
    while (waiting.size()>1) { hp2_map_display(waiting.front()); hp2_release_display(waiting.front()); waiting.pop_front(); }
}
static void video(const uint32_t *p,uint32_t w,uint32_t h,uint64_t f) {
    static bool restored=false,saved=false;
    timing(f);
    static const bool defer=getenv("NFS_CHECK_DEFER")!=nullptr;
    if (defer) deferred();
    if (!restored && getenv("NFS_CHECK_LOAD")) {
        restored=true;ps2::request_state_operation(true,getenv("NFS_CHECK_LOAD"),nullptr);
        return;
    }
    if (!saved && getenv("NFS_CHECK_SAVE") && getenv("NFS_CHECK_FRAME") && f>=strtoull(getenv("NFS_CHECK_FRAME"),nullptr,10)) {
        saved=true;ps2::request_state_operation(false,getenv("NFS_CHECK_SAVE"),nullptr);
    }
    unsigned mask = f>=300 && (f%300)<9 ? (f<309?8:0x4000):0;
    if(getenv("NFS_CHECK_WORLD_RACING") && f>=1100 && f<1109) mask=0x40;
    // NFS_CHECK_COP=1: Down on the Hot Pursuit menu picks You're The Cop instead of Quick Race.
    if(getenv("NFS_CHECK_COP") && f>=1400 && f<1409) mask=0x40;
    // NFS_CHECK_HP_DOWN=n: n Downs on the Hot Pursuit menu (2 Challenge, 3 Ultimate Racer).
    static const int hpDown=getenv("NFS_CHECK_HP_DOWN")?atoi(getenv("NFS_CHECK_HP_DOWN")):0;
    if(f>=1400 && f<1400+20*uint64_t(hpDown) && (f-1400)%20<9) mask=0x40;
    uint8_t stick=128;
    if (f>=2200) mask=0x4000;
    if (f>=2450 && f<2480) stick=74;
    if (f>=2500 && f<2530) stick=185;
    if (f>=2550 && f<2585) mask=0x8000;
    if (sequence.empty() && f>=2600) {
        static DriveState driver{};
        // NFS_CHECK_PURSUIT=1: the Hot Pursuit Quick Race (the racer side, with police) with the throttle held between the road test's
        // recovery moves, so the car is fast enough for the police to chase it.
        static const bool pursuit=getenv("NFS_CHECK_PURSUIT")!=nullptr;
        // Events with loading and briefing screens after frame 2,600 (Ultimate Racer) have no minimap yet. Without the player's
        // orange arrow the road test's still-map check would start a reverse move, so it is reset and Cross pages through the
        // screens instead. For 300 frames after the arrow shows (the countdown) no recovery move starts.
        static int noArrow=0,sinceArrow=0;
        bool briefing=false;
        if (pursuit) {
            int orange=0;
            for(int y=-6;y<=6;y++) for(int x=-6;x<=6;x++) orange+=drive_orange(p[int((231.5f+y)*h/444.f)*w+int((73.5f+x)*w/512.f)]);
            noArrow=orange<3?noArrow+1:0;
            if (noArrow>=30) { driver=DriveState{};sinceArrow=0;briefing=true; } else if (sinceArrow<300) { sinceArrow++;driver.still=driver.slowFrames=driver.maneuver=0; }
        }
        drive_road(&driver,p,w,h,f);
        // A forward U-turn against a wall repeats while the wrong-way sign stays. From the second U-turn without 300 clear
        // frames between them, back up and turn (a three-point turn) instead, alternating the side each time.
        static int uturns=0,lastUturn=0,clear=0;
        if (pursuit && !briefing) {
            if (driver.uturn>lastUturn) uturns++;
            clear=driver.wrongWay?0:clear+1;
            if (clear>300) uturns=0;
            if (uturns>=2 && driver.uturn>0) { driver.uturn=0;driver.maneuver=260;driver.turn=uturns%2?-1:1; }
            lastUturn=driver.uturn;
        }
        mask=driver.buttons;stick=driver.stick;
        if (briefing) { mask=f%40<9?0x4000:0;stick=128; }
        else if (pursuit && driver.maneuver<=0 && driver.uturn<=0) mask=0x4000;
        if (!(f%300)) fprintf(stderr,"[test pad] frame %llu road %.1f %.1f heading %.1f stick %u\n",(unsigned long long)f,driver.dx,driver.dy,driver.heading,stick);
        // NFS_CHECK_COP: once the pursuit runs, Circle targets a speeder, L2 calls the helicopter and R2 a roadblock (the game's help page).
        if (getenv("NFS_CHECK_COP") && f>=3600) {
            const uint64_t t=(f-3600)%600;
            if (t<9) mask|=0x2000; else if (t>=60 && t<69) mask|=0x100; else if (t>=120 && t<129) mask|=0x200;
        }
    }
    if(!sequence.empty()) {
        mask=0; stick=128;
        for(const auto &e:sequence) if(f>=e.begin && f<e.end) { mask|=e.buttons;stick=e.axis; }
    }
    hp2_input(mask,stick);
    static const uint64_t interval = getenv("NFS_CHECK_CAPTURE_EVERY") ? std::max(1,atoi(getenv("NFS_CHECK_CAPTURE_EVERY"))) : (sequence.empty()?150:45);
    // Build 29: NFS_CHECK_CAPTURE_SHIFT=s takes the pictures at the fields f with (f+s)%every==0, so a cold boot lines up with a run
    // that restarted (NFS_PS2_EXEC_RESTART) at field s. Names stay strict-<f>.
    static const uint64_t shift = getenv("NFS_CHECK_CAPTURE_SHIFT") ? strtoull(getenv("NFS_CHECK_CAPTURE_SHIFT"),nullptr,10) : 0;
    if (!defer && (((f+shift)%interval)==0 || (frameLimit && f==frameLimit-1))) {
        if (getenv("NFS_CHECK_TEMPORAL")) {
            float x=0,y=0;
            if (auto depth=hp2_temporal_depth(w,h,&x,&y)) {
                char path[64]; snprintf(path,sizeof(path),"depth-%05llu.f32",(unsigned long long)f);
                if (auto file=fopen(path,"wb")) { fwrite(depth,sizeof(float),size_t(w)*h,file);fclose(file); }
                fprintf(stderr,"[temporal] %llu %u %u %.5f %.5f\n",(unsigned long long)f,w,h,x,y);
            }
        }
        char name[60]; snprintf(name,sizeof(name),"strict-%05llu.ppm",(unsigned long long)f);
        if (auto fp=fopen(name,"wb")) {
            fprintf(fp,"P6\n%u %u\n255\n",w,h);
            for(size_t i=0;i<size_t(w)*h;i++) fwrite(p+i,3,1,fp);
            fclose(fp);
        }
    }
}
int main(int argc,char **argv) {
    if(argc!=5 && argc!=6) { fprintf(stderr,"Usage: hp2check BOOT_ELF ISO CARD FRAME_LIMIT [PAD_SEQUENCE]\n");return 2; }
    if(argc==6) {
        std::ifstream script(argv[5]);
        uint64_t first,duration;std::string mask;unsigned axis;
        while(script>>first>>duration>>mask>>axis) sequence.push_back({first,first+duration,unsigned(strtoul(mask.c_str(),nullptr,0)),axis});
        if(!script.eof() || sequence.empty()) return 2;
    }
    std::ifstream in(argv[1],std::ios::binary);
    std::vector<uint8_t> elf{std::istreambuf_iterator<char>(in),{}};
    char reason[256]{};
    frameLimit=strtoull(argv[4],nullptr,10);
    // The app draws with PCSX2's renderer when the build has it (RetailPlayer.swift sets PS2_GS=pcsx2). hp2check keeps the
    // painter unless PS2_GS is set, so say which one drew the captures.
    if (const char *gs=getenv("PS2_GS"); gs && *gs) fprintf(stderr,"[hp2check] GS renderer: PS2_GS=%s\n",gs);
    else fprintf(stderr,"[hp2check] GS renderer: painter (PS2_GS unset)%s\n",
                 hp2_pcsx2_renderer() ? "; the app uses PS2_GS=pcsx2 with this build" : "");
    hp2_temporal_enable(getenv("NFS_CHECK_TEMPORAL")!=nullptr);
    if (getenv("NFS_CHECK_DEFER")) hp2_defer_display(1);
    // NFS_CHECK_WIDESCREEN=0 or 1: the app's Widescreen setting, written into the game's own option (games that have one).
    if (const char *wide=getenv("NFS_CHECK_WIDESCREEN")) hp2_set_widescreen(atoi(wide));
    const char *serial=getenv("NFS_CHECK_SERIAL");
    int code=serial ? hp2_play_reader(elf.data(),elf.size(),argv[2],argv[3],frameLimit,video,nullptr,reason,sizeof reason,0,nullptr,nullptr,serial)
                    : hp2_play(elf.data(),elf.size(),argv[2],argv[3],frameLimit,video,nullptr,reason,sizeof reason);
    if (const char *directory=std::getenv("NFS_CHECK_VU_MISS"); directory && code) {
        unsigned unit,address;
        unsigned long long hash;
        if (std::sscanf(reason,"VU%u native dispatch missed 0x%x, hash %llx",&unit,&address,&hash)==3 && unit<=1) {
            const auto path=std::filesystem::path(directory)/(unit?"vu1":"vu0");
            std::filesystem::create_directories(path);
            char name[40];
            std::snprintf(name,sizeof(name),"%016llX_%04X.bin",hash,address);
            std::ofstream output(path/name,std::ios::binary);
            output.write(reinterpret_cast<const char *>(unit?ps2::g_vu1_code:ps2::g_vu0_code),
                         unit?sizeof(ps2::g_vu1_code):sizeof(ps2::g_vu0_code));
            if (!output) { std::fprintf(stderr,"Failed to record missing VU program\n"); return 2; }
        }
    }
    fprintf(stderr,"strict PS2 result %d: %s\n",code,reason);
    return code;
}
