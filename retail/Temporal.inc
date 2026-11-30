// Included alongside the pinned GS display and rasterizer implementations.
#include "Bridge.h"
#include <atomic>
#include <array>
namespace ps2::gs::temporal {
struct Target {
    uint32_t zbp{},format{},width{};
    uint64_t frame{};
    int sx{},sy{};
    bool valid{};
};
static std::array<Target,512> targets;
static std::atomic<bool> enabled{false};
static std::vector<float> depth;
static bool everEnabled=false;

static void reset() { targets={}; depth.clear(); everEnabled=false; }
static void sample(uint32_t fbp,uint32_t fbw,uint32_t zbp,uint32_t zpsm,int &offsetX,int &offsetY) {
    if (!enabled.load(std::memory_order_relaxed) || queue::active() || !fbw || fbp/32>=targets.size()) return;
    // In sixteenths of a GS pixel. Every offset has zero mean over the sequence.
    static constexpr int jitter[8][2]={{1,-3},{-3,5},{5,1},{-5,-5},{-1,3},{3,-7},{7,7},{-7,-1}};
    const auto frame=frame_count();
    const auto &j=jitter[frame%8];
    offsetX+=j[0]; offsetY+=j[1]/2;
    targets[fbp/32]={zbp,zpsm,fbw,frame,j[0],j[1]/2,true};
    everEnabled=true;
}
}
#ifndef PS2_GPU
extern "C" void hp2_defer_display(int) {}
extern "C" void *hp2_take_display() { return nullptr; }
extern "C" size_t hp2_display_depth(void *,float *,float *) { return 0; }
extern "C" const void *hp2_map_display(void *) { return nullptr; }
extern "C" void hp2_release_display(void *) {}
#else
extern "C" void nfs_temporal_sample(uint32_t fbp,uint32_t fbw,uint32_t zbp,uint32_t format,int &x,int &y) {
    ps2::gs::temporal::sample(fbp,fbw,zbp,format,x,y);
}
#endif
extern "C" void hp2_temporal_enable(int value) {
    ps2::gs::temporal::enabled.store(value!=0,std::memory_order_relaxed);
}
extern "C" void hp2_temporal_reset() { ps2::gs::temporal::reset(); }
// Latch the same color target, Z layout and projection jitter for either export path.
extern "C" bool nfs_depth_target(uint32_t w,uint32_t h,uint32_t *base,uint32_t *format,uint32_t *bitsMask,float *jx,float *jy) {
    using namespace ps2;
    using namespace ps2::gs;
    using namespace ps2::gs::temporal;
    if (!enabled.load(std::memory_order_relaxed) || !everEnabled || queue::active() || !w || !h || w>2048 || h>2048) return false;
    const auto regs=display_regs();
    const int circuit=(regs.pmode&2)?1:(regs.pmode&1)?0:-1;
    if (circuit<0) return false;
    const uint64_t fb=regs.dispfb[circuit];
    const auto &target=targets[fb&511];
    const uint32_t width=(fb>>9)&63;
    if (!target.valid || target.width!=width || frame_count()-target.frame>3) return false;
    const bool halved=(regs.smode2&3)==3;
    const unsigned bits=target.format==PSMZ32?32:target.format==PSMZ24?24:16;
    const uint32_t mask=bits==32?0xffffffffu:(1u<<bits)-1;
    *base=target.zbp; *format=target.format; *bitsMask=mask;
    *jx=target.sx/16.f; *jy=target.sy*(halved?2.f:1.f)/16.f;
    return true;
}
extern "C" const float *hp2_temporal_depth(uint32_t w,uint32_t h,float *jx,float *jy) {
    using namespace ps2;
    using namespace ps2::gs;
    using namespace ps2::gs::temporal;
    uint32_t base,format,mask;
    if (!nfs_depth_target(w,h,&base,&format,&mask,jx,jy)) return nullptr;
    const auto regs=display_regs();
    const auto fb=regs.dispfb[(regs.pmode&2)?1:0];
    const uint32_t width=(fb>>9)&63, x0=(fb>>32)&2047, y0=(fb>>43)&2047;
    const bool halved=(regs.smode2&3)==3;
    const float scale=1.f/float(mask);
#ifdef PS2_GPU
    // The GPU owns current VRAM. Resolve it before reading swizzled guest depth.
    if (!cpu_raster()) gpu::download(g_memory);
#endif
    depth.resize(size_t(w)*h);
    for (uint32_t y=0;y<h;++y) {
        auto *row=depth.data()+size_t(y)*w;
        if (halved && (y&1)) { std::copy_n(row-w,w,row); continue; }
        for(uint32_t x=0;x<w;++x)
            row[x]=float(read_pixel(format,base,width,x0+x,y0+(halved?y/2:y))&mask)*scale;
    }
    // Increasing XYOFFSET moves the sample to the right/down in scene coordinates.
    return depth.data();
}
