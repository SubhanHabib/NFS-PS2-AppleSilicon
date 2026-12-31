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

## Rough cost (estimates, not measured)

- Most Wanted's translated code is about 1.7 million lines of C++ (EE 1.3M, IOP 0.36M, VU 23k). On the Mac it builds in
  minutes; on an iPhone 16 Pro expect roughly 5 to 15 minutes, once per disc.
- Embedded clang + LLVM adds very roughly 60 to 100 MB to the app.

## Steps

1. Build clang + LLVM libraries for iOS arm64 (needs the llvm-project source).
2. Run the recompiler inside the app on the imported ISO; check its C++ matches the Mac's.
3. In-process compile to cached objects; load with JITLink.
4. Live compile of missed code and VU programs; interpreter until ready.
5. Clean .ipa with no game code; on the iPad: import disc, translate, race. Measure JIT on and off.
