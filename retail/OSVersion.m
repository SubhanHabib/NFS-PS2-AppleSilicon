#import <Foundation/Foundation.h>
#include <stdint.h>

// objc2 uses this packed value to check Metal API availability.
uint32_t nfs_apple_os_version(void) {
    NSOperatingSystemVersion version = NSProcessInfo.processInfo.operatingSystemVersion;
    return ((uint32_t)version.majorVersion << 16) |
           ((uint32_t)version.minorVersion << 8) | (uint32_t)version.patchVersion;
}
