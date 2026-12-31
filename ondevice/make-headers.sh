#!/bin/zsh
# Makes the compiler files the app ships (docs/on-device.md), with the Mac clang built from the same source as the app's:
#   stubs/         one empty file per standard header that the translated code's headers include
#   empty/         an empty folder (sysroot and resource dir on the device: nothing is read there)
#   std-O0.pch ... the standard headers, precompiled with exactly the flags live_build.cpp compiles with
# Usage: make-headers.sh <clang++> <output folder>
set -euo pipefail
CXX=${1:?clang++ built from the same llvm-project as the app}; OUT=${2:?output folder}
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
# every standard header that runtime/include/ps2/*.hpp and translated code include (check with: grep -h '#include <' ...)
H=(algorithm array atomic bit cassert chrono cmath cstddef cstdint cstdio cstdlib cstring deque exception filesystem functional
   limits map optional set span stdexcept string system_error thread type_traits unistd.h utility vector)
rm -rf $OUT/stubs $OUT/empty; mkdir -p $OUT/stubs $OUT/empty
# The .pch keeps the path of prelude.hpp (and the folder it was made in): make it in a fixed neutral folder, so the
# files the app ships do not name the builder's home folder.
W=/private/tmp/ps2-ondevice-headers; rm -rf $W; mkdir -p $W; OUT=${OUT:A}; cd $W
: > $W/prelude.hpp
for h in $H; do echo "#include <$h>" >> $W/prelude.hpp; : > $OUT/stubs/$h; done
# Two files: -O1 serves -O1 to -O3 as well (the same predefined macros; the level of the compile decides the code), so the
# vector programs' -O3 and the main processor's -O0 quick build and -O1 rebuild need only these.
for level in -O0 -O1; do
    # live_build.cpp compile_flags(level) and the additions of LiveLibrary.cpp, for the target of the device
    $CXX -target arm64-apple-ios17.0 -isysroot $SDK -std=c++20 $level -DNDEBUG -ffp-contract=off -w -fPIC -fvisibility=hidden \
        -fno-stack-protector -x c++-header prelude.hpp -o $OUT/std$level.pch -Xclang -fno-pch-timestamp \
        -Xclang -fmodules-embed-all-files   # the headers go inside: the device has no SDK (checked: same code with the SDK deleted)
done
cd /; rm -rf $W
ls -la $OUT
