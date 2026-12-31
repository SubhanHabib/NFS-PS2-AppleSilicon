#!/bin/zsh
# Builds what the on-device translation needs from one llvm-project source tree (docs/on-device.md):
#   host/   clang for the Mac, from the same source, to make the precompiled headers the app ships (versions must match)
#   ios/    clang, lld and LLVM as static libraries for iOS arm64 (AArch64 target only), installed into $OUT/ios-install
# Usage: build-llvm-ios.sh <llvm-project source> <output folder>
# Untested as a whole. Paths with a quote break some of LLVM's build commands: give the output folder through a link without one.
set -euo pipefail
SRC=${1:?llvm-project source}; OUT=${2:?output folder}
JOBS=${JOBS:-3}
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
common=(-G Ninja -DCMAKE_BUILD_TYPE=Release -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF
        -DLLVM_INCLUDE_DOCS=OFF -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_LIBEDIT=OFF
        -DLLVM_ENABLE_TERMINFO=OFF -DCLANG_ENABLE_STATIC_ANALYZER=OFF -DCLANG_ENABLE_ARCMT=OFF -DLLVM_TARGETS_TO_BUILD=AArch64)

# 1. The Mac side: tablegen tools for the cross build, and a clang for the precompiled headers (make-headers.sh). That clang
#    must come from here: a clang built with zstd or zlib (Homebrew's) packs the headers inside the .pch with it, and the
#    device's clang has neither ("malformed or corrupted precompiled file: LLVM was not built with LLVM_ENABLE_ZSTD", seen
#    on the iPad 31 Dec). With no libc++ of its own it also takes the SDK's libc++ headers, the ones iOS's libc++ matches.
cmake -S $SRC/llvm -B $OUT/host "${common[@]}" -DLLVM_ENABLE_PROJECTS=clang -DCMAKE_INSTALL_PREFIX=$OUT/host-install
nice -n 15 ninja -C $OUT/host -j $JOBS llvm-tblgen llvm-min-tblgen clang-tblgen clang

# 2. iOS: libraries only, no programs (an app cannot start them anyway).
cmake -S $SRC/llvm -B $OUT/ios "${common[@]}" -DLLVM_ENABLE_PROJECTS="clang;lld" -DCMAKE_INSTALL_PREFIX=$OUT/ios-install \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=$SDK -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0 \
    -DLLVM_HOST_TRIPLE=arm64-apple-ios17.0 -DLLVM_DEFAULT_TARGET_TRIPLE=arm64-apple-ios17.0 -DLLVM_TARGET_ARCH=AArch64 \
    -DLLVM_NATIVE_TOOL_DIR=$OUT/host/bin -DLLVM_TABLEGEN=$OUT/host/bin/llvm-tblgen -DCLANG_TABLEGEN=$OUT/host/bin/clang-tblgen \
    -DLLVM_BUILD_TOOLS=OFF -DLLVM_BUILD_UTILS=OFF -DCLANG_BUILD_TOOLS=OFF -DLLD_BUILD_TOOLS=OFF -DLLVM_ENABLE_PLUGINS=OFF \
    -DCLANG_TOOL_LIBCLANG_BUILD=OFF -DCLANG_TOOL_CLANG_SHLIB_BUILD=OFF -DLLVM_BUILD_LLVM_DYLIB=OFF -DLLVM_TOOL_REMARKS_SHLIB_BUILD=OFF -DLLVM_TOOL_LTO_BUILD=OFF \
    -DLLVM_ENABLE_THREADS=ON -DLLVM_ENABLE_RTTI=OFF -DLLVM_ENABLE_EH=OFF
# Only the static libraries and headers: "install" would also link host-style tools and dylibs (libRemarks fails for iOS).
nice -n 15 ninja -C $OUT/ios -j $JOBS install-llvm-libraries install-llvm-headers install-clang-libraries install-clang-headers \
    install-lld-libraries install-lld-headers
echo "iOS libraries: $OUT/ios-install (ONDEVICE_LLVM_DIR)"
