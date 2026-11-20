#ifndef NFS_PS2_NATIVE_H
#define NFS_PS2_NATIVE_H
#include <stdint.h>
#include <stddef.h>
#include "../retail/Bridge.h"
#ifdef __APPLE__
#include <TargetConditionals.h>
#if TARGET_OS_IOS && defined(__OBJC__)
#import <UIKit/UIKit.h>
#ifdef __cplusplus
extern "C" {
#endif
UIView * _Nonnull nfs_make_touch_pad(void (^ _Nonnull menu)(void));
#ifdef __cplusplus
}
#endif
#endif
#if TARGET_OS_SIMULATOR
#include "../Tests/Drive.h"
#endif
#endif
#ifdef __cplusplus
extern "C" {
#endif
typedef struct {
    float x, y;
    uint32_t rgba;
} NFSVertex;
typedef struct {
    NFSVertex vertices[3];
    uint32_t eeResult, iopResult, vuResult, dispatchMisses, vifUploads, gifVertices;
    uint64_t vuKey;
    char error[192];
} NFSFrame;
// Caller supplies the verified ELF from the ISO and serializes guest execution.
int nfs_fixture_sound(int16_t *samples, size_t frames, char *error, size_t errorSize);
int nfs_fixture_frame(const uint8_t *elf, size_t size, int input, NFSFrame *out);
#ifdef __cplusplus
}
#endif
#endif
