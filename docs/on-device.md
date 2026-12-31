# Translating the game on the device (plan, 31 Dec 2026)

Goal: the player installs an app that holds **no game code**, picks their own disc image, and the app turns the game's code
into native code on the iPhone or iPad. No Mac, no Xcode. Today this is **not** how the app works: every build is translated
on the Mac (tools/build_retail.py) and the .ipa carries the translated game code. Nothing below is built yet.

## Why a compiler has to be on the device

iOS runs native code only if it is signed by a certificate the device trusts, or if JIT is switched on for the app from
outside (StikDebug; on iOS 26+ with a per-app script). The PS3 thread proved on an iPad Pro M4 (iPadOS 27.4, no debugger,
31 Dec) that a library signed with the team certificate the app was installed with, copied into Documents, loads with
dlopen and runs. Ad-hoc signed, unsigned and MAP_JIT memory were refused. The library needs no profile or entitlements.
Not tested yet: signing on the device itself, and free Apple ID certificates.

## The plan for PS2

**Main path, signed libraries.** The upstream runtime's live translation (runtime/src/ee_live.cpp, below) does the work;
only where its compiler runs changes.
1. Import: the app reads SYSTEM.CNF and the boot ELF from the player's ISO (as it does now).
2. Translate: ee_live.cpp runs the recompiler in the app (upstream `recomp/eerecomp_gen.cpp`, `codegen.cpp`,
   `analysis.cpp`) on the boot ELF and writes the same live-form C++ the Mac's `eerecomp --live-image` writes.
3. Compile and link: clang and lld as libraries in the app (ondevice/compiler) make a .dylib, a quick -O0 one first and
   an -O1 one later in the background (ee_live's own two-step build).
4. Sign with the team certificate (the PS3 thread's signer, hooked in through `ps2_ondevice_set_signer`), then dlopen.
   Libraries are cached in the app's data by stamp (translator, headers, flags, program), so this happens once per disc.
5. Code found later (loaded overlays, missed entries) goes through the same path while the game runs.

**Backup, JIT.** With get-task-allow and StikDebug attached, the same objects can go into a JIT region instead of a signed
library (shared JIT check and region code with PS1 and PS3). Only if signing fails for some players.

**Fallback, nothing native.** The interpreters: EE (upstream ee_live falls back to its interpreter until a library is
ready), vector units (upstream `vu_micro.cpp`), IOP (`iop/cpu.cpp`). Slower; to be measured before promising anything.

## Shared with PS1 and PS3

Only the front end is per console (each recompiler already writes C or C++). The rest can be one shared package:
- embedded clang + LLVM, built once for iOS arm64;
- compile-to-object cache, JIT loader (ORC/JITLink) with a memory manager that uses the region StikDebug's script makes
  executable (PS1 thread proves how JIT is switched on);
- the team-certificate signer and the dlopen path (PS3 thread);
- JIT-on check, and the shipped StikDebug script, as the backup.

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

- Most Wanted's whole boot ELF in live form (`eerecomp --live-image`, 370 units, 1.32 MB of code): 371 files, 64 s on
  3 threads, 972 MB peak. The objects need only three symbols from outside: ___stack_chk_fail, ___stack_chk_guard and
  _memset_pattern16. Game code is compiled without stack canaries, and the linker (PSTouch-iOS Sources/PSTouchCompile/Linker.cpp) links against a names-only
  libSystem stub that it writes itself, so the device needs no SDK to link either.
- Shipped header files (ondevice/make-headers.sh): the precompiled standard headers carry the header text inside
  (`-Xclang -fmodules-embed-all-files`). Tested: same machine code with the SDK copy they were made from deleted.
- On iOS the compile threads are capped by `os_proc_available_memory()`: 400 MB each, half of what is free.

Not measured: embedded clang + LLVM + lld adds very roughly 60 to 100 MB to the app.

## Already upstream

The upstream runtime already builds game code as loadable libraries while the game runs (runtime/src/ee_live.cpp,
vu_live.cpp, live_build.cpp): a library is not linked to the runner, it gets a table of runner functions at load
(ps2/ee_live_abi.hpp), libraries are cached by stamp, a quick -O0 build comes first and a better one later in the background.
On the desktop it starts an external compiler. On iOS, live_build's job runner becomes: in-process clang (ondevice/compiler)
-> in-process lld -> sign with the team certificate (PS3 thread, proven on the iPad 31 Dec: a team-signed dylib in Documents
loads with dlopen, no JIT) -> dlopen.

## Built so far (31 Dec)

With `-DPS2_ONDEVICE_COMPILE=ON -DONDEVICE_LLVM_DIR=<iOS clang/lld/LLVM install>` (ondevice/OnDevice.cmake):
- ee_live.cpp and the translator are built into the app; live_build.cpp is patched at configure time so find_compiler
  names the in-app compiler and compile_and_link calls ondevice::build_library (ondevice/live_build_ondevice.inc).
- `ps2_ondevice_setup(resources, cache)` tells it where the shipped header files and the library cache are;
  the bridge starts ee_live from the boot ELF it loaded off the disc.
- ondevice/build-llvm-ios.sh builds clang, lld and LLVM 23.1.7 as iOS arm64 static libraries (host tblgen first; no
  shared libraries, libLTO or libRemarks dylibs, which iOS's linker refuses; installs libraries and headers only:
  168 archives, 317 MB, platform iOS, minimum 17.0). The clean app links them, so its minimum iOS is 17.0.

## The clean app (no game code)

- `-DPS2_NO_GAME_CODE=ON` (retail/CMakeLists.txt, needs PS2_ONDEVICE_COMPILE) leaves out all translated game code
  (${ee} ${vu} ${iop}, Modules.cmake, VU1Fast, EEFast) and builds the runtime's own vu_micro.cpp / vu_live.cpp (vector
  programs compiled as the game uses them, interpreted until then) and iop/cpu.cpp (IOP interpreter). Bridge.cpp keeps
  only each known disc's serial and video standard. Checked: it builds for iOS arm64 and the archive needs no game symbol.
- The main processor's code: the first miss, at the entry point, translates the whole boot program in one build (as the
  Mac tools do), later misses build small libraries. All are kept, keyed by the program's stamp, in
  Application Support/NFS PS2 Recomps/Translated/<serial>/{ee,vu} (excluded from backups).
- `tools/build.py <private> --no-game-code` makes NFS-PS2-clean-unsigned.ipa (bundle id org.nfsrecomp.ps2.clean, beside
  the beta app) from retail/clean-iphoneos: it links clang, lld and LLVM, ships <private>/OnDevice (make-headers.sh) as the
  app's OnDevice folder, and lists every NFS disc as playable. apple/OnDevice.swift calls `ps2_ondevice_setup` and sets the
  signer before the first session.
- Signing: PSTouch-iOS's PSTouchCodeSign (`ps2_ondevice_set_signer(nfs_codesign_sign_path)`). The player imports their .p12
  once on PSTouch-iOS's shared "Signing certificate" screen; lld links with `-adhoc_codesign` so the signer has an
  LC_CODE_SIGNATURE at the end of __LINKEDIT to replace.
- Compiles run on threads with 8 MB stacks (the live translators' own threads have 512 KB), as many as
  os_proc_available_memory allows at 400 MB each.
- Two precompiled headers: std-O0.pch, and std-O1.pch for every optimising level (an -O3 compile with it gives the same
  code as one without).
- Before a game starts the app checks `PSTouchSigningCertificate.canSign` and opens the Signing certificate screen if no
  certificate is imported (Settings > System > Signing certificate shows its state).
- Maintainer test without a certificate on the device: launch with devicectl and NFS_PS2_TEST_DRIVE=1
  NFS_PS2_TEST_MAC_SIGN=1. The app sets no signer, so the libraries keep lld's ad-hoc signature, iOS refuses them and the
  game stops; copy the cache folder to the Mac, `codesign -f -s <team identity>` each library, copy it back and launch
  again. Repeat until a launch makes no new library. Tests everything but signing on the device.
- No builder paths ship: make-headers.sh makes the .pch files in /private/tmp/ps2-ondevice-headers, the runtime compiles
  with -ffile-prefix-map=$HOME/=, and wgpu-native with --remap-path-prefix (tools/metal_device.py).
- Notices: Notices/llvm.txt (Apache-2.0 WITH LLVM-exception) and Notices/apple-libc-headers.txt (APSL 2.0 and the BSD
  notices of the SDK headers inside the .pch files). The .pch files must be made with build-llvm-ios.sh's host clang:
  a clang with zstd or zlib (Homebrew's) packs the headers, and the device's clang cannot read them (seen on the iPad).
- Limits: ee_live starts once per process (a second game needs an app restart); the first session waits for the whole
  boot program's translation; nothing has run on a device yet.

## Steps

1. Build clang + LLVM + lld libraries for iOS arm64 (ondevice/build-llvm-ios.sh; needs the llvm-project source).
2. Link the app with them; make the header files (ondevice/make-headers.sh) with the Mac clang from the same source.
3. Hook in the signer; on the iPad, check one library is made, signed and loaded.
4. Clean .ipa with no game code (generic boot, IOP and VU interpreters); import a disc, translate, race.
5. Measure: first translation time, memory, speed. Then the JIT backup only if needed.
