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
void hp2_input(uint16_t buttons,uint8_t steering);
void hp2_controller_input(uint16_t buttons,uint8_t lx,uint8_t ly,uint8_t rx,uint8_t ry);
void hp2_touch_input(uint16_t buttons,uint8_t lx,uint8_t ly,uint8_t rx,uint8_t ry);
void hp2_stop(void);
void hp2_temporal_enable(int enabled);
void hp2_temporal_reset(void);
const float *hp2_temporal_depth(uint32_t width,uint32_t height,float *jitterX,float *jitterY);
#if TARGET_OS_SIMULATOR
void hp2_test_state(const char *path,int load);
uint64_t hp2_test_polled_pad(void);
#endif
#ifdef __cplusplus
}
#endif
