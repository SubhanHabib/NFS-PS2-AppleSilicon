#pragma once
// Test controller for the US Quick Race HUD. It samples the orange player
// arrow and the white road on the minimap, and sends ordinary pad input.
#include <stdint.h>
#include <stdlib.h>
#include <math.h>
typedef struct {
    float dx,dy,heading;
    uint8_t stick;
    uint16_t buttons;
    int initialized,still,maneuver;
    int slowFrames,rollingFrames,recoveryAttempts;
    uint32_t previous[4];
    float turn;
} DriveState;

static inline int drive_orange(uint32_t p) {
    int r=p&255,g=(p>>8)&255,b=(p>>16)&255;
    return r>175 && g>55 && g<185 && r>g*1.45f && b<64;
}
static inline void drive_road(DriveState *s,const uint32_t *pixels,int width,int height,uint64_t frame) {
    if (!s->initialized) { s->dx=0;s->dy=-1;s->heading=-1.5707963f;s->stick=128;s->buttons=0x4000;s->initialized=1; }
    if (frame%4) return;
    const float sx=width/512.f,sy=height/444.f;
    int ox=(int)(73.5f*sx),oy=(int)(231.5f*sy);
    // Fit the heading of the narrow isosceles arrow. Other racers are
    // painted in different colors and do not contribute to the fit.
    float best=-1e9f,heading=s->heading;
    for(int i=0;i<48;i++) {
        float angle=i*0.130899694f,dx=cosf(angle),dy=sinf(angle);
        float score=0;
        for(int y=-7;y<=7;y++) for(int x=-7;x<=7;x++) {
            float along=x*dx+y*dy,side=-x*dy+y*dx;
            int inside=along>=-2.8f && along<=5.6f && fabsf(side)<(5.9f-along)*0.54f;
            uint32_t p=pixels[(oy+(int)roundf(y*sy))*width+ox+(int)roundf(x*sx)];
            if(inside) score+=drive_orange(p)?1.0f:-0.75f;
        }
        score+=2*cosf(angle-s->heading);
        if(score>best) { best=score;heading=angle; }
    }
    if(s->maneuver>0) {
        s->maneuver-=4;
        s->buttons=s->maneuver>60?0x8000:0x4000;
        s->stick=(uint8_t)(128+(s->maneuver>60?-1:1)*s->turn*108);
        return;
    }
    // The speedometer is right-aligned. A single illuminated digit means
    // less than ten MPH, even when dust or opponents move across the map.
    int leading=0,ones=0;
    for(int y=393;y<=406;y+=2) for(int x=438;x<=474;x+=2) {
        uint32_t p=pixels[(int)(y*sy)*width+(int)(x*sx)];
        int r=p&255,g=(p>>8)&255,b=(p>>16)&255;
        if(r>200 && g>105 && g<210 && b<120 && r>g+45 && g>b+35) {
            if(x<=458) leading++; else ones++;
        }
    }
    if (ones>2 && leading<2) { s->slowFrames+=4; s->rollingFrames=0; }
    else { s->slowFrames=0; if((s->rollingFrames+=4)>180) s->recoveryAttempts=0; }
    // A fixed map over several samples while the throttle is held indicates
    // contact with scenery. Back away and turn toward the projected road.
    if(frame%16==0) {
        uint32_t now[4]={0};
        for(int y=-25;y<=25;y+=2) for(int x=-34;x<=34;x+=2) {
            if(abs(x)<7 && abs(y)<7) continue;
            uint32_t p=pixels[(oy+(int)roundf(y*sy))*width+ox+(int)roundf(x*sx)];
            int r=p&255,g=(p>>8)&255,b=(p>>16)&255;
            if(r>130 && g>130 && b>130 && abs(r-b)<20) {
                int j=((x+34)/2+7*((y+25)/2))%128;
                now[j/32]|=1u<<(j%32);
            }
        }
        unsigned overlap=0;
        for(int j=0;j<4;j++) { overlap+=__builtin_popcount(now[j]^s->previous[j]); s->previous[j]=now[j]; }
        s->still=overlap<8?s->still+16:0;
        if(s->still>=80 || s->slowFrames>=80) {
            s->still=s->slowFrames=0;
            s->turn=s->recoveryAttempts ? -s->turn : (s->stick<128?-1:1);
            if(s->recoveryAttempts<4) s->recoveryAttempts++;
            s->maneuver=180+40*s->recoveryAttempts;
        }
    }
    if(best<3) return;
    s->heading=heading;
    float follow=-1e9f,tx=s->dx,ty=s->dy;
    for(int i=0;i<64;i++) {
        float a=i*0.09817477f,x=cosf(a),y=sinf(a);
        float alignment=x*s->dx+y*s->dy;
        if(alignment<0.12f) continue;
        float score=alignment*7;
        for(int distance=7;distance<=21;distance+=2) {
            float fit=0;
            for(int across=-3;across<=3;across++) {
                int px=ox+(int)roundf((x*distance-y*across)*sx);
                int py=oy+(int)roundf((y*distance+x*across)*sy);
                uint32_t p=pixels[py*width+px];int r=p&255,g=(p>>8)&255,b=(p>>16)&255;
                if(r>115 && g>115 && b>115 && abs(r-g)<24 && abs(r-b)<26) {
                    fit=fmaxf(fit,(1-0.15f*abs(across))*(r/200.f));
                }
            }
            score+=fit*3;
        }
        if(score>follow) { follow=score;tx=x;ty=y; }
    }
    if(follow>8) { s->dx=tx; s->dy=ty; }
    float error=atan2f(s->dy*cosf(heading)-s->dx*sinf(heading),s->dx*cosf(heading)+s->dy*sinf(heading));
    float steer=fmaxf(-1,fminf(1,error*1.65f));
    s->stick=(uint8_t)roundf(128+126*steer);
    // Pulse the throttle on tight corners. The brake and steering input
    // sequence before this driver starts is checked separately.
    s->buttons=(fabsf(error)>0.65f && frame%40>21)?0:0x4000;
}
