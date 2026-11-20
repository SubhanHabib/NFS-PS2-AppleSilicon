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
    int slowFrames,rollingFrames,recoveryAttempts,wrongWay,uturn;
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
        score+=8*cosf(angle-s->heading)+12*cosf(angle+1.5707963f);
        if(score>best) { best=score;heading=angle; }
    }
    int red=0;
    for(int y=43;y<=61;y+=3) for(int x=129;x<=143;x+=3) {
        uint32_t p=pixels[(int)(y*sy)*width+(int)(x*sx)];
        int r=p&255,g=(p>>8)&255,b=(p>>16)&255;
        if(r>65 && r>g*3 && r>b*3) red++;
    }
    s->wrongWay=red>=8?s->wrongWay+4:0;
    if(s->wrongWay>=36 && !s->uturn) { s->uturn=96; s->wrongWay=0; }
    if(s->uturn>0) {
        s->uturn-=4; s->buttons=0x4000; s->stick=244; return;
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
    // Trace the map's road stripe forward from the car. A nearby parallel
    // road or a crossing is common on Coastal Parklands. Follow the closest
    // continuous stripe across rows, including when the car is off the road.
    float lateral=0,weighted=0,weight=0;
    for(int distance=6;distance<=18;distance+=2) {
        const int noRun=-44;
        int py=oy-(int)roundf(distance*sy),begin=noRun;
        float bestDistance=100,bestX=lateral;
        for(int x=-43;x<=44;x++) {
            uint32_t p=pixels[py*width+ox+(int)roundf(x*sx)];
            int r=p&255,g=(p>>8)&255,b=(p>>16)&255;
            int stripe=r>125 && g>125 && b>125 && abs(r-g)<22 && abs(r-b)<24;
            int opponent=g>115 && g>r*3 && g>b*3;
            int road=x<44 && (stripe || opponent);
            if(road && begin==noRun) begin=x;
            if(!road && begin!=noRun) {
                int run=x-begin;
                float center=(begin+x-1)*0.5f,delta=fabsf(center-lateral);
                if(run<=12 && delta<bestDistance) { bestDistance=delta; bestX=center; }
                begin=noRun;
            }
        }
        if(bestDistance<=(weight>0?12:42)) {
            lateral=bestX;
            float w=1.0f/distance;
            weighted+=w*atan2f(lateral,distance); weight+=w;
        }
    }
    if(weight>0) {
        float aim=weighted/weight;
        s->dx=sinf(aim); s->dy=-cosf(aim);
    }
    float error=atan2f(s->dy*cosf(heading)-s->dx*sinf(heading),s->dx*cosf(heading)+s->dy*sinf(heading));
    float steer=fmaxf(-1,fminf(1,error*1.15f));
    s->stick=(uint8_t)roundf(128+120*steer);
    unsigned throttle=fabsf(error)>0.7f?14:fabsf(error)>0.28f?24:37;
    s->buttons=frame%48<throttle?0x4000:0;
}
