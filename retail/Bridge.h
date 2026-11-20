#pragma once
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
typedef void (*HP2Video)(const uint32_t *rgba,uint32_t width,uint32_t height,uint64_t frame);
typedef void (*HP2Sound)(const int16_t *pcm,size_t frames);
int hp2_play(const uint8_t *elf,size_t size,const char *iso,const char *card,
             uint64_t limit,HP2Video video,HP2Sound sound,char *detail,size_t capacity);
void hp2_input(uint16_t buttons,uint8_t steering);
void hp2_stop(void);
#ifdef __cplusplus
}
#endif
