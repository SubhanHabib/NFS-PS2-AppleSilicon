#include <metal_stdlib>
using namespace metal;
struct GuestVertex { float x, y; uint rgba; };
struct Raster { float4 position [[position]]; float4 color; };
vertex Raster ps2_vertex(uint id [[vertex_id]], const device GuestVertex *v [[buffer(0)]]) {
    GuestVertex p=v[id];
    return {float4(p.x/128.f-1.f, 1.f-p.y/72.f, 0, 1),
            float4(p.rgba & 255, (p.rgba>>8)&255, (p.rgba>>16)&255, 255)/255.f};
}
fragment float4 ps2_color(Raster in [[stage_in]]) { return in.color; }

struct DiscVarying { float4 position [[position]]; float2 uv; };
vertex DiscVarying disc_vertex(uint i [[vertex_id]]) {
    float2 position[] = {float2(-1,-1),float2(3,-1),float2(-1,3)};
    float2 p=position[i];
    return {float4(p,0,1),float2((p.x+1)*0.5,(1-p.y)*0.5)};
}
fragment float4 disc_pixel(DiscVarying p [[stage_in]],texture2d<float> frame [[texture(0)]]) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge,filter::linear);
    return float4(frame.sample(s,p.uv).rgb,1);
}

// Estimate backward motion between successive guest color buffers. Each 8x8
// tile searches coarse-to-fine in guest pixels. Flat tiles prefer zero motion.
kernel void disc_motion(texture2d<float,access::read> current [[texture(0)]],
                        texture2d<float,access::read> previous [[texture(1)]],
                        texture2d<half,access::write> field [[texture(2)]],
                        constant float2 &jitterDelta [[buffer(0)]],
                        uint2 tile [[thread_position_in_grid]]) {
    int2 size=int2(current.get_width(),current.get_height()), origin=int2(tile)*8;
    if(any(origin>=size)) return;
    int2 best=0;
    for(int step=8;step>=1;step/=2) {
        int2 center=best;
        float score=1e8;
        for(int y=-1;y<=1;y++) for(int x=-1;x<=1;x++) {
            int2 d=center+int2(x,y)*step;
            float cost=0.0015*float(abs(d.x)+abs(d.y));
            for(int v=1;v<8;v+=3) for(int u=1;u<8;u+=3) {
                int2 p=min(origin+int2(u,v),size-1);
                float3 a=current.read(uint2(p)).rgb,b=previous.read(uint2(clamp(p+d,int2(0),size-1))).rgb;
                cost+=dot(abs(a-b),float3(0.26,0.53,0.21));
            }
            if(cost<score) { score=cost;best=d; }
        }
    }
    half2 vector=half2(float2(best)+jitterDelta);
    for(int y=0;y<8;y++) for(int x=0;x<8;x++) {
        int2 p=origin+int2(x,y);
        if(all(p<size)) field.write(half4(vector,0,0),uint2(p));
    }
}
