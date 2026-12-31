# Translating the game on the device (plan, 31 Dec 2026)

Goal: the player installs an app that holds **no game code**, picks their own disc image, and the app turns the game's code
into native code on the iPhone or iPad. No Mac, no Xcode. Today this is **not** how the app works: every build is translated
on the Mac (tools/build_retail.py) and the .ipa carries the translated game code. Nothing below is built yet.

## Why a compiler has to be on the device

iOS runs native code only if it was signed before install, or if JIT is switched on for the app from outside (StikDebug;
on iOS 26+ with a per-app script). So the app can make and run native code only with JIT on (or by signing it, see below).

## The plan for PS2

**Main path, JIT on.**
1. Import: the app reads SYSTEM.CNF and the boot ELF from the player's ISO (as it does now).
2. Translate: the recompiler that the Mac runs today (upstream `recomp/analysis.cpp`, `codegen.cpp`, `vurecomp_gen.cpp`,
   plain C++) runs inside the app and writes the same C++ it writes on the Mac.
3. Compile: an embedded clang + LLVM (AArch64 only, linked into the app as libraries, no separate process) compiles that C++
   to object files, once, with a progress bar. The objects are kept in the app's data, keyed by disc and app version.
4. Play: each launch, LLVM's JIT linker (ORC/JITLink) loads the cached objects into JIT memory. That is fast.
5. Code the first pass did not find (code loaded later, new vector-unit programs) is compiled the same way on a worker thread
   while the game runs, as upstream's desktop `ee_live.cpp` / `vu_live.cpp` do with an external compiler. Until it is ready,
   that code runs in the interpreter (below), so the game does not stop.

Same translator as today, so the same behaviour as the builds we tested; only where the compiler runs changes.

**Fallback, JIT off.** The interpreters run everything: EE (Interp.cpp, made to work without the Mac's tables), vector units
(upstream `vu_micro.cpp`, PS2_VU_INTERPRET), IOP. Slower; to be measured before promising anything.

**Option to test: native speed without JIT.** Compile to a .dylib on the device and sign it with the player's own sideload
certificate imported from SideStore/AltStore, then load it. LiveContainer signs code on the device this way (bundled zsign).
Not tried yet on iOS 26/27.

## Shared with PS1 and PS3

Only the front end is per console (each recompiler already writes C or C++). The rest can be one shared package:
- embedded clang + LLVM, built once for iOS arm64;
- compile-to-object cache, JIT loader (ORC/JITLink) with a memory manager that uses the region StikDebug's script makes
  executable (PS1 thread proves how JIT is switched on);
- JIT-on check, and the shipped StikDebug script;
- later, the optional on-device signing.

## Cost

Measured 31 Dec on the Mac (ondevice/compiler, clang 23 as a library in the process, target arm64-apple-ios17.0, -O1):
- Most Wanted EE + VU, 278 files, 1.32 million lines: 176 s on one core, no failures, 38 MB of objects.
  IOP (0.36M lines) not timed yet.
- Biggest file: 146 MB peak memory.
- One process, 3 compile threads (ondevice/compiler/LiveLibrary.cpp): 52 s for the same 278 files, 607 MB peak.
  Needs DisableFree off: the driver's -disable-free otherwise leaks every file (1.9 GB peak).
- Estimate for the device (not measured): an iPad M4 or iPhone 16 Pro core is close to a Mac core, so with 3 threads
  about 1 to 3 minutes per disc.

- No Apple SDK on the device: a precompiled header made when the app is built (prelude including ps2/generated.hpp,
  3.4 MB, `-Xclang -fno-pch-timestamp`) lets the device compile with an empty sysroot and empty resource dir
  (`-include-pch prelude.pch -Xclang -fno-validate-pch -nostdinc++`). Only our own runtime headers ship in the app.
  Tested on the Mac: the same file gives byte-identical machine code; without the PCH it fails ('cstdint' not found).
  The PCH must come from the same clang version that is embedded.
  Better variant (tested, same code): the PCH holds only the standard headers that ps2/*.hpp use (23 MB), and the app
  ships empty files with those header names (`-isystem stubs`). Our own headers are then read fresh each time, so
  macros such as PS2_LIVE_EE still work. The PCH flags must match the compile flags (-std, -O level): one PCH per level.

Not measured: embedded clang + LLVM + lld adds very roughly 60 to 100 MB to the app.

## Already upstream

The upstream runtime already builds game code as loadable libraries while the game runs (runtime/src/ee_live.cpp,
vu_live.cpp, live_build.cpp): a library is not linked to the runner, it gets a table of runner functions at load
(ps2/ee_live_abi.hpp), libraries are cached by stamp, a quick -O0 build comes first and a better one later in the background.
On the desktop it starts an external compiler. On iOS, live_build's job runner becomes: in-process clang (ondevice/compiler)
-> in-process lld -> sign with the team certificate (PS3 thread, proven on the iPad 31 Dec: a team-signed dylib in Documents
loads with dlopen, no JIT) -> dlopen.

## What our iOS runtime lacks today

retail/CMakeLists.txt builds only part of the upstream runtime. Missing for on-device: ee_live.cpp, vu_live.cpp,
live_build.cpp, vu_micro.cpp (VU interpreter/JIT; we use Vector.cpp, which stops on an unknown program) and iop/cpu.cpp
(IOP interpreter; our IOP.cpp runs only translated IOP code and stops on a miss). Bridge.cpp stubs
ee::live::translate_missing. The clean app adds those units, drops the ${ee} ${vu} ${iop} lists, and wires live_build's
compile_and_link and find_compiler to ondevice/.

## Steps

1. Build clang + LLVM libraries for iOS arm64 (needs the llvm-project source).
2. Run the recompiler inside the app on the imported ISO; check its C++ matches the Mac's.
3. In-process compile to cached objects; load with JITLink.
4. Live compile of missed code and VU programs; interpreter until ready.
5. Clean .ipa with no game code; on the iPad: import disc, translate, race. Measure JIT on and off.
