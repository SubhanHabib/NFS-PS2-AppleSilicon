#pragma once
#include <stdint.h>
#include <stddef.h>
#ifdef __APPLE__
#include <TargetConditionals.h>
#endif
#ifdef __cplusplus
extern "C" {
#endif
typedef void (*HP2Video)(const uint32_t *rgba,uint32_t width,uint32_t height,uint64_t frame);
typedef void (*HP2Sound)(const int16_t *pcm,size_t frames);
int hp2_play(const uint8_t *elf,size_t size,const char *iso,const char *card,
             uint64_t limit,HP2Video video,HP2Sound sound,char *detail,size_t capacity);
typedef size_t (*HP2Read)(void *ctx,uint64_t offset,void *out,size_t length);
int hp2_play_reader(const uint8_t *elf,size_t size,const char *iso,const char *card,
                    uint64_t limit,HP2Video video,HP2Sound sound,char *detail,size_t capacity,
                    uint64_t imageBytes,void *ctx,HP2Read read,const char *serial);
// On-device translation (docs/on-device.md, builds with PS2_ONDEVICE_COMPILE): resources is the folder of the compiler's
// header files (ondevice/make-headers.sh), cache a folder that survives restarts, for the translated libraries. Call it before
// hp2_play_reader. sign signs a library with the player's certificate (0: signed): iOS loads only signed code.
void ps2_ondevice_setup(const char *resources,const char *cache);
void ps2_ondevice_set_signer(int (*sign)(const char *dylib,char *error,unsigned long error_size));
void hp2_input(uint16_t buttons,uint8_t steering);
void hp2_controller_input(uint16_t buttons,uint8_t lx,uint8_t ly,uint8_t rx,uint8_t ry);
void hp2_touch_input(uint16_t buttons,uint8_t lx,uint8_t ly,uint8_t rx,uint8_t ry);
void hp2_stop(void);
// 1: EE/IOP, vector unit 1 and GS drawing on three threads (default). 2: GS drawing on its own thread,
// vector unit 1 stays with the EE. 0: one thread. The environment variable NFS_PS2_THREADS overrides it.
// The video callback then runs on the drawing thread. Takes effect at the first session of a process.
void hp2_threads(int enable);
// 1 when this build has PCSX2's hardware GS renderer (PS2_GS=pcsx2 picks it), 0 when it has only the painter.
int hp2_pcsx2_renderer(void);
// 1 when a session of this disc (serial) runs at 60 Hz: NFS_PS2_60HZ=1 (the "60 Hz" setting) and a Europe disc whose
// own NTSC mode is known. The game then takes its USA path (1/60 s a field, 448 lines) at 59.94 fields a second.
int hp2_sixty_hz(const char *serial);
// 1 when this disc (serial) has a known 60 Hz mode, whatever the setting (the menu shows the row only then).
int hp2_sixty_hz_disc(const char *serial);
// The game's own Widescreen option (Most Wanted, Underground 2, Carbon, Undercover). hp2_widescreen_disc: 1 when this disc has one.
// hp2_widescreen: the option in the running game, 1 on (show the picture at 16:9), 0 off, -1 not known.
// hp2_set_widescreen: the app's setting, written into the game (-1 leaves the game alone). A change made in the game's
// own menu becomes the setting: hp2_widescreen_setting returns it.
int hp2_widescreen_disc(const char *serial);
int hp2_widescreen(void);
void hp2_set_widescreen(int value);
int hp2_widescreen_setting(void);
// Opt-in for a caller that claims a queued color map on each video callback.
void hp2_defer_display(int enable);
void *hp2_take_display(void);
size_t hp2_display_depth(void *handle,float *jitterX,float *jitterY);
const void *hp2_map_display(void *handle);
void hp2_release_display(void *handle);
// Processor ms per second for each thread group since the last call (EE, VU1, GS, main, audio, other).
int hp2_thread_cpu(char *out,int size);
// Build 19 (Apple), test switch: NFS_PS2_WORKGROUP=1 puts the EE, VU1 and GS threads in one work interval
// with a deadline per picture (NFS_PS2_WORKGROUP_SHARE scales the deadline, 0.1 to 1). Off by default:
// on the iPad Pro M4 it did not keep the threads on the performance cores in heavy scenes.
// The drawing thread calls hp2_field_done() when a picture is ready, before it waits for the screen,
// and hp2_field_start(seconds) when it starts on the next picture, due that many seconds later.
void hp2_field_done(void);
void hp2_field_start(double seconds);
void hp2_temporal_enable(int enabled);
void hp2_temporal_reset(void);
const float *hp2_temporal_depth(uint32_t width,uint32_t height,float *jitterX,float *jitterY);
#if TARGET_OS_IPHONE
void hp2_test_state(const char *path,int load);
uint64_t hp2_test_polled_pad(void);
#endif
#ifdef __cplusplus
}
#endif
