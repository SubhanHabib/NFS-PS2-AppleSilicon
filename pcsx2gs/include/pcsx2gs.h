// pcsx2gs: PCSX2's hardware GS renderer (GSRendererHW + GSTextureCache + GSDeviceMTL), driven by the runtime's
// drawing thread. Licence: GPL-3.0-or-later (see Notices/pcsx2.txt). Used only when PS2_GS=pcsx2.
//
// Threads: everything but the display-job calls (take/map/release/depth) runs on the runtime's drawing thread.
// map/release may run on any thread (the app's copy queue).
#pragma once
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// The GS privileged registers at a picture (filled by the EE side when the picture is posted).
typedef struct pcsx2gs_regs {
    uint64_t pmode, smode1, smode2, srfsh, synch1, synch2, syncv;
    uint64_t dispfb[2], display[2];
    uint64_t extbuf, extdata, extwrite, bgcolor;
    uint64_t csr, imr, busdir, siglblid;
    uint32_t crt_mode;  // SetGsCrt mode: 2 NTSC, 3 PAL, 0x50 480p, 0x51 1080i, 0x52 720p (0 = unknown)
    uint32_t pad;
} pcsx2gs_regs;

// The GS drawing registers, in the runtime's order (gs.hpp State, without the vertex queue and CLUT).
typedef struct pcsx2gs_env {
    uint64_t prim, prmode, prmodecont, rgbaq, st, uv, fog, texclut, scanmsk, texa, fogcol, dimx, dthe, colclamp, pabe;
    uint64_t bitbltbuf, trxpos, trxreg, trxdir;
    uint64_t ctx[2][13];  // tex0, clamp, tex1, tex2, xyoffset, miptbp1, miptbp2, scissor, alpha, test, fba, frame, zbuf
    float q;
} pcsx2gs_env;

int pcsx2gs_on(void);    // PS2_GS=pcsx2 (read once)
int pcsx2gs_open(void);  // makes the device and renderer on first use; 1 when ready
int pcsx2gs_scale(void); // the internal resolution multiplier in use (PS2_SCALE, 1 to 4)
void pcsx2gs_set_serial(const char *serial);  // the game's serial (SLES_535.59 or SLES-53559): picks the GameIndex fixes
void pcsx2gs_defer_display(int enable);       // as hp2_defer_display: pictures are read back later, on the app's copy queue

void pcsx2gs_transfer(int path, const void *data, uint32_t qwc);  // path 1..3 (PATH1 = VU1 XGKICK, PATH2 = VIF1 DIRECT, PATH3 = GIF DMA)
void pcsx2gs_end_packet(int path);                                // the runtime ended a runaway PATH1 packet
void pcsx2gs_gif_reset(void);                                     // GIF reset: all paths
void pcsx2gs_reset(int hardware);                                 // GS reset (1) or CSR RESET (0)
void pcsx2gs_read_fifo(void *target, uint32_t qwc);               // local -> host transfer (TRXDIR 1)
void pcsx2gs_transfer_regs(uint64_t *bitbltbuf, uint64_t *trxpos, uint64_t *trxreg);

// One picture: the PCSX2 vsync steps (PCRTC setup, flush, Merge). With defer on, the read back of the picture is
// queued (pcsx2gs_take_display gives the job; none when the copy limit is hit, as the painter does); otherwise the
// picture is copied into the buffer the resize callback gives (RGBA8, alpha set to 255).
// Returns 0 when there is no picture (display off or blank).
int pcsx2gs_vsync(const pcsx2gs_regs *regs, uint32_t *width, uint32_t *height,
                  uint32_t *(*resize)(void *ctx, size_t words), void *ctx);

// Deferred display jobs (same rules as the painter's hp2_* calls in Bridge.h).
void *pcsx2gs_take_display(void);
const void *pcsx2gs_map_display(void *job);
void pcsx2gs_release_display(void *job);
size_t pcsx2gs_display_depth(void *job, float *jx, float *jy);

double pcsx2gs_gpu_ms(void);  // GPU time measured so far (ms, all command buffers)

// Save states keep the runtime's format: GS memory (4 MiB) and the drawing registers.
void pcsx2gs_save_state(pcsx2gs_env *env, uint8_t *vram);
void pcsx2gs_load_state(const pcsx2gs_env *env, const uint8_t *vram);

#ifdef __cplusplus
}
#endif
