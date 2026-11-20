// Original, freestanding PS2SDK diagnostic. The host supplies a steering sample
// in a0 and installs a return address. All output goes through the PS2 FIFOs.
#include <tamtypes.h>
#include <gif_tags.h>
#include <gs_gp.h>

typedef struct __attribute__((aligned(16))) { u64 value, reg; } Packet;
#define GS_FIFO ((volatile u128 *)0x10006000)
#define VIF1_FIFO ((volatile u128 *)0x10005000)
static inline void send(volatile u128 *fifo, u64 value, u64 reg) {
    Packet packet = {value, reg};
    u128 qword;
    __asm__ volatile("lq %0, 0(%1)" : "=r"(qword) : "r"(&packet) : "memory");
    __asm__ volatile("sq %0, 0(%1)" :: "r"(qword), "r"(fifo) : "memory");
}
unsigned int _start(int steering) {
    // MPG uploads three VU instruction pairs. MSCAL starts the compiled unit.
    static const unsigned int vif[] __attribute__((aligned(16))) = {
#include "vif.inc"
    };
    for (unsigned i = 0; i < sizeof(vif)/16; i++)
        __asm__ volatile("lq $8, 0(%0)\n\tsq $8, 0(%1)" :: "r"(vif+4*i), "r"(VIF1_FIFO) : "$8", "memory");
    float x = 128.f + 24.f * (float)steering;
    send(GS_FIFO, GIF_SET_TAG(5,1,0,0,GIF_FLG_PACKED,1), GIF_REG_AD);
    send(GS_FIFO, GS_SET_PRIM(3,0,0,0,0,0,0,0,0), GS_REG_PRIM);
    send(GS_FIFO, GS_SET_RGBAQ(255,152,38,128,0), GS_REG_RGBAQ);
    send(GS_FIFO, GS_SET_XYZ((unsigned)x << 4, 20 << 4, 1), GS_REG_XYZ2);
    send(GS_FIFO, GS_SET_XYZ(54 << 4, 124 << 4, 1), GS_REG_XYZ2);
    send(GS_FIFO, GS_SET_XYZ(202 << 4, 124 << 4, 1), GS_REG_XYZ2);
    unsigned int signature;
    __asm__ volatile("paddw %0, %1, %1" : "=r"(signature) : "r"(21));
    return signature;
}
