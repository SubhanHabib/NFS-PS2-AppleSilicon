# NFS PS2 Recomps for Apple Silicon

The private development player imports a personal disc through Files and launches a revision-specific ARM64 module. The source checkout contains the launcher, import pipeline, offline compiler integration, native IOP and VU dispatch, and a small redistributable PS2SDK diagnostic. The compatibility table records the tested milestones and the limits of each build.

## Player

Sideload the unsigned device IPA with a sideloader that re-signs it. Open **NFS PS2 Recomps**, tap **Choose disc image** and select a PS2 ISO or lossless CISO v1 (.cso) image. CSO imports retain their compression and original sector addresses. Import makes a private read-only copy and can take several minutes from a cloud provider. An interrupted import can be retried. The library opens the installed copy on subsequent launches. Each revision has its own memory-card directory. The app also accepts extracted folders with the metadata described below.

On iPhone, rotate during a retail game to switch between the landscape overlay and a portrait layout with the game above the full controller. On a partially open iPhone Duo with a horizontal hinge, the controls sit below the fold. iPad uses the landscape overlay. In Hot Pursuit 2, **START** opens the title screen or pauses a race. **✕** confirms and accelerates, **□** brakes, **△** goes back, and **○** opens the game's help. Steer with the left floating stick or the D-pad. The four shoulder buttons sit along the top edge, and **MENU** opens the launcher menu to resume or return to the library. A connected extended controller hides the landscape overlay and supplies both sticks and the PlayStation buttons. The Mac player has onscreen controls for mouse input. A native-only dispatch miss ends the session and displays the guest address or vector-program hash.

The library has an optional **MetalFX upscaling** switch on supported devices. It defaults to on. The MetalFX spatial scaler sharpens each game picture by itself, so fast movement leaves no trails. From Build 16 it scales up to the full screen size (Build 15 stopped at 2×). From Build 16 the in-game menu also has **Internal resolution**: 1× (native PS2, the default), 2×, 3× or 4× GS drawing. The renderer has whole steps only. A change applies the next time the app starts, because the renderer sizes its memory once per app process. (Builds 10–14 used the temporal scaler. It guessed motion from colour and smeared moving scenes.) Each presented frame comes from a game scanout, with the original game clock and no frame generation. The Apple retail build draws PS2 primitives with the pinned GS compute rasterizer on Metal. Color currently passes through CPU memory for presentation. The simulator uses the same Metal rasterizer without MetalFX, which the Simulator SDK lacks. Set `PS2_GS=cpu` at launch for a software reference run, or pass `--no-metal-gs` to `build_retail.py` for a software-only build. See [per-disc results, race coverage and timings](../COMPATIBILITY.md).

From Build 15 the game runs on three threads: the EE guest, the vector unit (VU1) and GS drawing. All three use the user-interactive priority class. When the drawing side falls behind, the player skips a picture instead of holding up the game. It pauses while the app is in the background or the menu is open. Launch switches for A/B tests: `NFS_PS2_THREADS=0` runs the old single thread, and `NFS_PS2_BENCH=1` logs `PS2BENCH` lines every 50 fields (fields/s, new images, drops, sound in/out, underruns, iOS thermal state). Every 10 s it also logs `PS2CPU`: processor ms per second for the EE, VU1, GS, main and audio threads, display GPU ms per picture, the GS chip's own GPU ms per second (`gs_gpu`, from timestamp queries), how often a repeated picture was skipped, and the intervals between pictures on screen. Build 16 switches: `NFS_PS2_POLL=1` brings back the old polling waits on Apple, `NFS_PS2_SAME=1` sends repeated pictures to the screen again, `NFS_PS2_HEAT_STEP=0` keeps MetalFX on at thermal state "serious", `PS2_SCALE=1…4` overrides the internal resolution setting, `NFS_METAL_BATCH=N` submits GS work to Metal every N commands (default 256, was 64; 0 means once a field), and `NFS_PS2_TEXCACHE_MB=16…256` sizes the texture upload cache (default 16). Build 17: on iOS a CADisplayLink drives the game view and asks for a frame-rate range. PAL games ask for 50–100 Hz, preferred 100; NTSC games ask for 60–120 Hz, preferred 60. `NFS_PS2_RATE=50` asks for exactly 50 Hz, and `NFS_PS2_RATE=old` restores the Build 16 MTKView rate. `PS2CPU` then also logs `link_hz`, the screen rate in use. Build 18: `NFS_PS2_MAP_WAIT=block` brings back the old waiting poll when the app copies a picture for the screen, and `NFS_PS2_DEPTH_READ=exact` makes small depth-buffer reads wait for the GPU again, as before Build 18. Build 19: `PS2CPU` also logs `pcore` (share of app CPU time on performance cores), `pghz` and `eghz` (average P-core and E-core clock), `ipc`, `cpu_w` and `pcpu_w` (estimated CPU power in watts), `cores` (busy ms per second for each core) and `lowpower` (Low Power Mode). `NFS_PS2_CPU_EVERY=N` logs `PS2CPU` every N seconds instead of every 10. `NFS_PS2_WORKGROUP=1` joins the EE, VU1 and GS threads to an audio work interval, a test switch that is off by default because it did not help on the iPad; `NFS_PS2_WORKGROUP_SHARE=0.1…1` sets the share of each field given as its deadline. On a device, `NFS_PS2_CAPTURE_FRAMES=a,b,…` saves `shot-N.ppm` in the app's Documents folder from the first picture copied for the screen at or after each listed field. `PS2CPU` also logs `wait[...]`: for each place a game thread waited on another, waits per second and ms per second (`render_full` and `vu_full` are full rings; other names are code addresses). Pacing: a picture that is late by less than two fields now keeps the schedule, so the next pictures skip their wait and win the time back. Before Build 19 a late picture moved the schedule to "now", and the game lost that time for good. `NFS_PS2_PACE=old` restores the old rule. PCSX2's renderer (`PS2_GS=pcsx2`): `PCSX2GS_BLEND=0…5` sets the blending accuracy (default 1, Basic; GameIndex recommends 3 for Hot Pursuit 2 and Underground), and the `[pcsx2gs]` start line prints it. `hp2check` prints which renderer draws; it uses the painter unless `PS2_GS` is set.

## Maintainer build on Apple Silicon

The commands use Xcode including the Metal toolchain, XcodeGen, CMake, Ninja, Python 3 and Git. For the Metal device build, install Rust with rustup and run `rustup toolchain install 1.88.0 --profile minimal --target aarch64-apple-ios`. The build pins wgpu-native, compiles its Metal and WGSL features for iPhone, and uses Foundation to report OS availability. The simulator and Mac use checksum-verified wgpu-native releases. The mobile retail build uses the sibling `PSTouch-iOS` package for the touch controller, portrait split and iPhone Duo hinge layout. Set the private directory outside the checkout. The toolchain download for the fixture is pinned and SHA-256 checked. For a clean build, place the owner's Twin Rings PNG at `$PRIVATE/art/TwinRings.png`. The build also accepts the owner's existing adjacent `nfs-ps3-recomp` checkout at commit `3be5283` as the icon source.

```sh
PRIVATE=/absolute/path/to/PS2-maintainer
DISC='/absolute/path/to/Need for Speed - Hot Pursuit 2 (USA).iso'
mkdir -p "$PRIVATE"
python3 tools/prepare.py "$PRIVATE"
python3 tools/check.py "$PRIVATE"
python3 tools/inspect_disc.py "$PRIVATE" "$DISC"
python3 tools/reference.py "$PRIVATE" "$DISC" setup
python3 tools/reference.py "$PRIVATE" "$DISC" record
python3 tools/build_retail.py "$PRIVATE" prepare
for sdk in macosx iphoneos iphonesimulator; do
    python3 tools/build_retail.py "$PRIVATE" "$sdk"
done
python3 tools/build.py "$PRIVATE" --hp2
```

For the four-game build, set `UG`, `UG2` and `MW` to the three original PAL ISOs. Run each offline comparison through the same menu inputs before compiling the title's ARM64 code. The comparison commands may take several minutes per disc.

```sh
for image in "$UG" "$UG2" "$MW"; do
    python3 tools/inspect_disc.py "$PRIVATE" "$image"
    python3 tools/pal_reference.py "$PRIVATE" "$image" build
    python3 tools/pal_reference.py "$PRIVATE" "$image" record
    python3 tools/pal_reference.py "$PRIVATE" "$image" learn --frames 5000
    python3 tools/pal_reference.py "$PRIVATE" "$image" census --frames 3500
    pad=Tests/pal-quick-race.pad
    frames=5000
    if [ "$image" = "$MW" ]; then
        pad=Tests/mw-quick-sprint.pad
        frames=6600
    fi
    python3 tools/pal_reference.py "$PRIVATE" "$image" race-census --frames "$frames" --pad "$pad"
    python3 tools/pal_native.py "$PRIVATE" "$image"
done
for sdk in macosx iphoneos iphonesimulator; do
    python3 tools/build_retail.py "$PRIVATE" "$sdk" --pal
done
python3 tools/build.py "$PRIVATE" --pal
```

The player outputs are `$PRIVATE/products/NFS-PS2-unsigned.ipa`, `$PRIVATE/products/macosx/NFSPS2.app` and `$PRIVATE/products/iphonesimulator/NFSPS2.app`. For a compact personal library, use `python3 tools/compress_disc.py "$UG" "$PRIVATE/revisions/$IMAGE_SHA256/inventory.json" /private/Underground.cso` with the inventory digest for the same ISO.

Use `event-census --pad "$PAD" --resume "$STATE" --frames "$END"` in place of `race-census` to record an additional career or pursuit branch. The desktop comparison writes its separate event log and screenshots alongside the quick-race results. The next native build includes both sets of observed entry points. For Underground 2 use `Tests/ug2-career.pad` on a blank test card. For Challenge Series event 2 in Most Wanted, first save an alias with `Tests/mw-alias-save.pad`, then use that card for `Tests/mw-pursuit.pad`. A restored checkpoint keeps its absolute guest frame numbers.

Use a disposable directory for headless screenshots and card data. The test writes PPM frames there and returns a nonzero exit status on a coverage miss.

```sh
mkdir -p "$PRIVATE/retail/replay"
(cd "$PRIVATE/retail/replay" && ../strict-macosx/hp2check ../boot.elf "$DISC" "$PWD/card.ps2" 3500)
python3 tools/test_sim.py "$PRIVATE" build
python3 tools/test_sim.py "$PRIVATE" "$SIMULATOR_UDID"
python3 tools/sim_drive.py "$PRIVATE" "$SIMULATOR_UDID" "$DISC"
```

Use a dedicated simulator whose name begins with `NFS PS2 ` for the fresh-install test. The UI test reinstalls the app on that simulator. The separate driving test imports a local test image, supplies reproducible controller events and records frame timing and raw stereo output inside the simulator's Documents. Use `test_sim.py "$PRIVATE" "$SIMULATOR_UDID" --iso "$DISC"` to import the game through the system Files picker, enter a race, and press the onscreen driving controls. Add `--two-discs` to import the diagnostic first, save its steering setting, drive the retail game, and verify both library entries and the diagnostic save after relaunch. No simulator-only driving code is compiled into the device or Mac executable.

To replay a PAL race selection on ARM64 Mac, set `HASH` to its full image fingerprint from the compatibility table, `ISO` to that disc, and `TAG` to `ug`, `ug2` or `mw`. Use `Tests/mw-quick-sprint.pad` for the Most Wanted Quick Play sprint. Both input files start from an empty memory card. A strict dispatch stop reports its PC or VU hash. With `NFS_CHECK_VU_MISS="$CHECK"`, the desktop checker writes the halted unit’s microcode to `$CHECK/vu0` or `$CHECK/vu1`. Copy that file to the corresponding private capture directory and regenerate the module. The private dump can be passed to `pal_native.py --miss-dir "$CHECK"` to include an observed EE overlay in the next offline build.

```sh
CHECK="$PRIVATE/retail/pal/$TAG/replay"
PAD="$(pwd)/Tests/pal-quick-race.pad"
FRAMES=5000
if [ "$TAG" = mw ]; then
    PAD="$(pwd)/Tests/mw-quick-sprint.pad"
    FRAMES=6600
fi
mkdir -p "$CHECK"
(cd "$CHECK" && PS2_DUMP="$CHECK/miss.ram" NFS_CHECK_VU_MISS="$CHECK" NFS_CHECK_CAPTURE_EVERY=100 \
    "../strict-macosx/hp2check" "$PRIVATE/revisions/$HASH/boot.elf" "$ISO" "$CHECK/card.ps2" "$FRAMES" "$PAD" > run.log 2>&1)
```

To verify the MetalFX pass on supported Mac hardware, capture one game picture as a P6 PPM (for example with `NFS_CHECK_CAPTURE_EVERY`). Then compile the player's Swift scaler with the test and run it. It upscales 2×, checks that the result still matches the input, and prints the GPU time.

```sh
xcrun swiftc -O -D HP2_NATIVE apple/TemporalScaler.swift Tests/SpatialCheck.swift -o "$CHECK/spatial-check"
"$CHECK/spatial-check" "$CHECK/frames/strict-04800.ppm" "$CHECK/output.ppm"
```

## Native execution

The HP2 comparison pins the exact runtime used by the upstream Linux race setup and applies its seven default compatibility and controller patches. The desktop comparison may execute interpreted code while collecting traces. The Apple player links an explicit source list. It includes offline-generated EE functions, IOP operations specialized for each relocated guest address and instruction word, and precompiled VU functions keyed by uploaded microcode. A new IOP word, EE target or VU key stops execution. Standard disc, I/O, controller, card, GS, IPU and SPU2 services are native C++. The GS rasterizer produces textured pixels on the CPU. A precompiled Metal shader presents them. SPU2 delivers stereo samples to AVAudioEngine through a clock-paced buffer: 60 ms of pre-pad, a small rate trim of at most ±0.5% driven by the audio thread, and a faded repeat of the last block (then silence) when samples run out. Sound is never slowed down to match a slow game. Presentation uses the disc region’s nominal cadence of 50 Hz for PAL and 59.94 Hz for NTSC. The startup-movie skip is generated by the upstream utility from the owner's verified executable.

The public diagnostic uses the newer pinned translator to exercise integer, FPU, MMI, delay slots, VIF uploads, GIF output and a simple IOP sound driver. Its native tests check a missing EE entry, a different VU program, steering-dependent vertices and SPU2 output. Its JSON save verifies the library's persistence path. Retail games use PS2 memory cards.

An extracted image must include the upstream sector manifest, metadata and the full original ISO SHA-256 in `original-image.sha256`. Import reconstructs the sector layout and checks the resulting digest before installation. Ordinary folders without sufficient reconstruction information receive a request for the original ISO.

The private build root owns disc images, ELF and IRX data, translation units, runtime snapshots, screen/audio captures and Apple products. The source checkout carries neither private translations nor the owner's icon. Dependency notices are in `Notices/`. The in-scope titles end at the 2005 PS2 Most Wanted game disc.

Upstream implementation and hardware references are linked in [COMPATIBILITY.md](../COMPATIBILITY.md).

To stage the private deliverables and measure compressed sizes with matching launcher sources, build the shared launcher, diagnostic-only device app and retail app in that order.

```sh
python3 tools/build.py "$PRIVATE" --baseline --sdk iphoneos
python3 tools/build.py "$PRIVATE" --sdk iphoneos
mkdir -p "$PRIVATE/validation"
cp "$PRIVATE/products/NFS-PS2-unsigned.ipa" "$PRIVATE/validation/fixture-only.ipa"
mkdir -p "$PRIVATE/validation/pal-sizes"
python3 tools/build.py "$PRIVATE" --hp2 --sdk iphoneos
cp "$PRIVATE/products/NFS-PS2-unsigned.ipa" "$PRIVATE/validation/pal-sizes/hp2.ipa"
python3 tools/measure_pal.py "$PRIVATE"
python3 tools/build.py "$PRIVATE" --pal
python3 tools/package.py "$PRIVATE" /absolute/path/to/private-delivery
```

The package manifest lists every IPA member, native revision, package and imported-image size, and SHA-256. Use `tools/test_sim.py "$PRIVATE" "$SIMULATOR_UDID" --iso "$DISC"` for the retail Files test. Pass `--iso "$DISC" --pal "$UG_CSO" "$UG2_CSO" "$MW_CSO"` to test all four retail imports and launches in one library, including cold relaunch. Use `test_sim.py "$PRIVATE" "$SIMULATOR_UDID" --installed` to test all four titles after an in-place simulator update. The optional `--case save` and `--case reload` paths in the simulator driver exercise the in-game memory-card screens with a dedicated test library.

### Linux comparison from the same Mac

The reference comparison also ran as an x86-64 Debian executable. Build the private Apple comparison first, then use Homebrew LLVM for cross-compilation and a local Docker engine with linux/amd64 support to build and run the headless reference. This avoids running the compiler itself under x86 CPU emulation.

```sh
docker build --platform linux/amd64 -t nfs-ps2-linux-tooling:local - <<'DOCKER'
FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends clang-19 libc++-19-dev libc++abi-19-dev libc6-dev && rm -rf /var/lib/apt/lists/*
DOCKER
python3 tools/linux_reference.py "$PRIVATE"
mkdir -p "$PRIVATE/linux-reference/frames"
docker run --rm --platform linux/amd64 -v "$PRIVATE/linux-reference:/work" -v "$DISC:/media/owner.iso:ro" \
  nfs-ps2-linux-tooling:local /work/ps2run-linux-reference --disc /media/owner.iso --ntsc \
  --patches /work/setup-patches.txt --frames 2350 --memcard /work/card.ps2 --frames-dir /work/frames \
  --frame-every 300 --frame-at 2349 --press 300:start:8 --press 600:cross:8 --press 900:cross:8 \
  --press 1200:cross:8 --press 1500:cross:8 --press 1800:cross:8 --press 2100:cross:240
```

On a native x86-64 Linux host, the pinned HP2 project's `scripts/build.sh "$DISC"` and `scripts/play.sh` also expose the upstream graphical comparison. For an extended fresh-install Apple run, pass `--long-drive` to the retail Files test. The simulator-only test captures periodic frames and uses on-screen text recognition to identify a candidate results screen. Inspect the placing and lap count in its captures to establish completion.

The extended test writes a private checkpoint to `Documents/race.state` every 2,400 guest frames. During a supervised test, `Documents/drive-input.txt` accepts three whitespace-separated fields giving the last guest frame to hold the input, the hexadecimal button mask and the horizontal stick value (0–255, neutral 128). Bit `4000` accelerates and `8000` brakes or reverses. For a controlled replay use `sim_drive.py ... --resume /private/race.state`. To replay a saved pad sequence use `--pad /private/controls.pad --captures 2160,2205`. A pad line contains the first guest frame, hold duration, button mask such as `0x4000` and horizontal stick. The captures are written to the dedicated simulator's Documents directory.

To check a changed player name on a dedicated simulator with an initially blank retail card, run the first command and wait for the game's save confirmation in `Documents/pad-3300.ppm`. The second command terminates the app and opens the same installation, loads the memory card and revisits Player Names. Inspect `Documents/pad-1680.ppm` for `aceface`.

```sh
python3 tools/sim_drive.py "$PRIVATE" "$SIMULATOR_UDID" "$DISC" --pad Tests/hp2-name-save.pad --captures 2340,3300
python3 tools/sim_drive.py "$PRIVATE" "$SIMULATOR_UDID" "$DISC" --relaunch-installed --pad Tests/hp2-name-read.pad --captures 375,1680
```
