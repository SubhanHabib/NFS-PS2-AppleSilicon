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

