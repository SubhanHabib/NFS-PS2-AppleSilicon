# PS2 disc compatibility

Verification used four personal discs. The private Apple player links an ARM64 module for each verified revision. A preview label identifies the titles whose career and race coverage is still being measured. An unknown boot executable produces its serial and SHA-256 in the launcher.

| Title and revision | Identification | Observed milestone |
| --- | --- | --- |
| Hot Pursuit 2, USA v1.00 | SLUS_203.62, CRC 1D2818AF | Cold boot, menus and Coastal Parklands Quick Race in both Hot Pursuit and World Racing modes on ARM64. Textures, track geometry, car, HUD and generated stereo audio captured. Fresh iPhone and iPad Files UI tests imported the full ISO and reached the race. |
| Hot Pursuit 2, Europe v1.00 | SLES-50731 | Owner disc pending. Separate boot hash and native verification required. |
| Hot Pursuit 2, Europe v2.00 | SLES-50731 | Owner disc pending. Shares its serial with v1.00. |
| Underground, Europe/Australia v1.01 | SLES_519.67 | Cold launch on both mobile simulators. The native circuit rendered the Volkswagen, four racers and the lap HUD. The strict ARM64 circuit reached frame 5,000. Throttle took the Volkswagen above 35 mph and the brake input reduced its speed to 28 mph. The game saved profile `QW` and loaded it in a new process. A classified finish is unverified. |
| Underground J, Japan | No owner disc | Separate executable and tests pending. |
| Underground 2, Europe/Australia v2.00 | SLES_527.25 | Cold launch on both mobile simulators. Quick Race reached a three-lap circuit. Throttle, steering and braking ran through guest frame 5,000. The final captured speed was 49 mph. Profile QW saved and loaded after a cold restart. Career Explore Mode reached the airport. The car accelerated to 10 mph. Entry from free roam into an event, race completion and post-event progress are unverified. |
| Underground 2 Sha_Do, Japan | No owner disc | Separate executable and tests pending. |
| Most Wanted, Europe v1.00, standard | SLES_535.59 | Cold launch on both mobile simulators. Strict ARM64 rendered the two-car Beacon & Station Quick Play sprint. Throttle moved the car through the opening section. A strict native run reached frame 6,600 with 11% of the sprint completed. The saved alias loaded in a fresh process. Challenge Series event 2 entered a live police pursuit. The capture shows a police cruiser, the evasion meter and the running pursuit clock. A race finish and an escape are unverified. |
| Most Wanted, Black Edition game disc | No owner disc | Independent fingerprint, race and pursuit untested. |
| Most Wanted, Black Edition bonus video | DVD-Video | The importer identifies a conventional VIDEO_TS video volume and requests the PS2 game disc. A physical bonus disc has not been tested. |
| PS2SDK diagnostic | HBRE_000.01 | Host regression suite and iPhone fresh-install Files, Metal, input, sound and save/relaunch tests passed. |

## Hot Pursuit 2 USA

| Field | Value |
| --- | --- |
| Full ISO SHA-256 | `9aaa58f238dd2e17814945c0802f327ba36c94a8391d5d7ea43a03a89066cbcb` |
| Original / imported ISO length | 3,121,184,768 bytes |
| BOOT2 file | `SLUS_203.62;1` |
| Boot ELF SHA-256 | `7335b8ed479481082c648958f4b5be4da65b74d042d0ab2f5237df801eafacc2` |
| Boot ELF location | Sector 1,522,871, length 2,321,608 bytes, entry PC 0x00100008 |
| Offline EE translation | 406,319 decoded instructions, 5,489 function starts, 37,522 entry labels |
| Offline IOP translation | 78,508 relocated PC/word pairs accepted from the census and executable IRX sections used for bring-up |
| Offline vector translation | 75 VU programs including 23 jump targets |
| Import policy | BOOT2 filename, boot SHA-256, and SHA-256 checks for the inventoried secondary programs. The full image digest names the installed copy. |
| Intro movies | The verified upstream no-intro option clears eleven startup movie paths in memory. Testing started after those movies. |

The first strict run stopped at frame 112 in MCMAN at IOP PC `0x00036A3C`, instruction `0x3C020004`. At guest frame 2,901 a subsequent run counted 74,591,815 native IOP instructions and 37,640,735 native vector calls. EE, IOP and VU dispatch misses were all zero. The comparison recorded the relocated executable sections of SIO2MAN, MTAPMAN, PADMAN, LIBSD, SDRDRV, MCMAN, MCSERV, USBD, LGDEV and STREAM from IRX253. Regenerating the static IOP translation allowed the next strict ARM64 run to reach its 3,500-frame test limit. IRX243 is also on the disc. Its files are inventoried and fingerprinted. The observed boot loaded IRX253.

**Driving.** The iPhone and iPad simulators displayed the Viper GTS on Coastal Parklands with all four racers, lap count, speedometer and minimap. Repeatable controller inputs exercised acceleration, opposite steering inputs and braking. On the 11-inch M5 iPad Pro simulator a separate XCTest pressed and held the actual Gas, Left, Right and Brake controls after scripted input stopped. The captured guest SPU2 mix contains 15.02 seconds of stereo at 48 kHz. An independent post-mixer tap captured 8.2 wall-clock seconds of live iPad playback. All 164 consecutive 50-ms windows had 16-bit RMS above 32, up from 100 of 168 windows before pitch-preserving playback timing was added. Inputs, audio and geometry advance at guest speed. A timed iPhone pass processed 6,000 guest vertical blanks in 475.325 elapsed seconds while other jobs were running. This is a simulator measurement.

**Persistence.** The strict native Mac runner selected Options → Save/Load → Save, confirmed formatting on its dedicated blank memory card, and reached the game's “Game settings saved successfully!” screen. A new process reopened the resulting 8,650,752-byte card and the game displayed “Game settings loaded successfully!” The iPhone 17e simulator independently formatted its own card and showed the same success message at frame 2,160. After termination, the next app process loaded settings and showed the confirmation at frame 375. The iPhone card SHA-256 was `4727d34aeb29e729ce97e9b2258749d0259045b47d2afe94b3712ab8f707e025`. A second test entered `aceface` on the game's character grid with ordinary controller inputs, saved it and terminated the process. The iPhone 17e, iPad Pro and Mac each showed `aceface` in Player Names after a cold relaunch. Each wrote its own 8,650,752-byte card. The iPhone named card SHA-256 was `d865f4773c6a27db6cb19e9f9dcda3525a39b6d7310cac7f708586e88660ff4c`. The iPad named card SHA-256 was `c82273a37cc570dde96235f0517937ae7d4d315ee79527ed68598e18ccb7be39`. The reproducible input files are in `Tests/hp2-name-save.pad` and `Tests/hp2-name-read.pad`.

**Race finish.** A native Hot Pursuit race ended in a police arrest on the bridge at guest frame 12,300. On a fresh iPhone install the World Racing test started an eight-car Coastal Parklands Quick Race. The first failed maneuver was holding the opening bend after accelerating and exercising the two steering directions. The car reached the right shoulder by guest frame 2,700, rejoined the road, and went off course again. It was still on lap 1 of 2 at frame 8,400. The corresponding Mac run also showed lap 1 at frame 10,650. Earlier World Racing runs also remained on the first lap after other competitors finished. A classified player finish and post-race progress are unverified.

The road-following test now reads minimap stripes on either side of the car. A controlled Mac replay gave the same starting state opposite full-stick inputs and produced distinct trajectories. Restoring the iPhone's actual frame-7,200 checkpoint on strict ARM64 replayed 91 guest frames with 3,089,377 IOP instructions, 2,265,601 vector calls and zero EE, IOP or VU misses. The remaining observed failure is in automated steering and recovery. Later guest-code coverage remains unmeasured.

To reproduce the opening bend from cold boot, run the following from the checkout with the private directory and personal ISO set as in [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md). Inspect the car and track in `strict-02700.ppm`. The second command replays the short segment from the private iPhone checkpoint supplied in this workspace.

```sh
mkdir -p "$PRIVATE/retail/finish-check"
(cd "$PRIVATE/retail/finish-check" && NFS_CHECK_WORLD_RACING=1 ../strict-macosx/hp2check ../boot.elf "$DISC" "$PWD/card.ps2" 2701)
(cd "$PRIVATE/retail/finish-check" && NFS_CHECK_LOAD="$PRIVATE/retail/finish-repro/iphone-7200.state" ../strict-macosx/hp2check ../boot.elf "$DISC" "$PWD/card.ps2" 7291)
```

**Mac strict build fix.** Build 32's `Bridge.cpp` calls `ps2::set_window_data` for the Most Wanted Europe pool, but the pinned runtime has no such function, so the strict Mac build stopped with a compile error. `retail/WindowData.inc` now defines it. `retail/CMakeLists.txt` patches the three window checks in `dispatch.cpp` so they skip the pool's data words, and `Bridge.cpp` clears the pool before each game starts. Hot Pursuit 2 sets no pool, so its checks are unchanged.

**Quick Race and You're The Cop on the Mac.** The host was an Apple M1 Max running macOS 27.2 while other jobs kept the load average between 600 and 980. The strict build used the IOP and VU trace from a partial reference recording of about 3,000 frames. The Hot Pursuit Quick Race (Viper GTS, Coastal Parklands, four racers) ran 12,601 guest frames in 349.4 seconds, an average of 36 frames per second. It executed 400,377,871 native IOP instructions and 301,670,820 vector calls, with zero EE, IOP or VU misses. The autopilot stayed fourth on lap 1, often off the road or driving the wrong way. No police car appeared in its 84 captures, so this run did not show a chase or an arrest. A complete 4,000-frame reference recording then replaced the partial trace (411,576 bytes of IOP PC/word pairs, the same 52 VU1 programs). After rebuilding, the same race ran 12,601 frames in 327.7 seconds (38 frames per second) with 403,458,992 native IOP instructions, 333,768,989 vector calls and zero misses.

`NFS_CHECK_COP=1` presses Down on the Hot Pursuit menu at frame 1,400 to select You're The Cop. The run passed One Player, the Crown Victoria, Classic handling and Coastal Parklands, and the intro showed the speeders. It reached 12,601 frames in 221.3 seconds (57 frames per second) with zero misses. A 14,101-frame run took 281.6 seconds with zero misses. When the clock ran out it showed "You failed to fill your ticket quota!", then Pursuit Results with 0 points, then the Pursuit Over menu and its Restart confirmation. The road-following test reads the orange arrow on the Quick Race minimap. You're The Cop shows a fixed map of the whole circuit with coloured dots instead, so the cop car does not steer and no speeder was caught. Those runs pressed only Down. From frame 3,600 the switch now also presses Circle (target a speeder), L2 (helicopter) and R2 (roadblock) every 600 frames, as the game's help page lists. A 7,201-frame run with these presses had zero misses. The cop car's lights came on, target arrows pointed at the speeders and the minimap changed to the close-up road view. No helicopter or roadblock was visible in the captures. On the rebuilt binary a 14,101-frame run with the presses took 377.4 seconds (37 frames per second), executed 446,049,430 native IOP instructions and 402,620,068 vector calls with zero misses, and reached the same time-out, results and Pursuit Over screens. A bust by the player is unverified. Two cop runs gave different pixels at frame 9,000, so comparing Mac runs frame by frame needs a saved state.

`NFS_CHECK_PURSUIT=1` runs the same Hot Pursuit Quick Race but holds the throttle between the road test's recovery moves. From a state saved at frame 2,602 it ran to frame 12,601 in 229.1 seconds (44 frames per second), with 302,668,015 native IOP instructions, 260,649,831 vector calls and zero misses. The car reached 155 MPH and got further than any earlier run, past the lighthouse, over the bridge and into the tunnel. It was still fourth on lap 1, about a minute behind the leader. No police car, spike strip, roadblock or helicopter appeared in its 167 captures, and there was no bust. `NFS_CHECK_HP_DOWN=n` presses Down n times on the Hot Pursuit menu (2 Challenge, 3 Ultimate Racer).

A real police chase and arrest run with `NFS_CHECK_PURSUIT=1 NFS_CHECK_HP_DOWN=3`. That picks Ultimate Racer Event 1, a solo Lotus Elise delivery on Scenic Drive within 5:00 while "the cops will be looking for you". With the pursuit switch, the test pad now pages through the briefing and starting grid screens with Cross while the minimap arrow is missing. It starts no recovery move during the countdown. A U-turn that repeats against a wall becomes a three-point turn. Without the first fix the car reversed off the start and stayed stuck. A cold boot to frame 12,001 took 226.5 seconds (53 frames per second), with 353,675,953 native IOP instructions, 259,640,439 vector calls and zero misses. The heat stars rose, police cars showed as blue markers on the map and pulled alongside, and the "BUSTED!" camera screen showed from about frame 8,600. The event then went on with one strike. Four runs from a state saved at frame 3,602 reached frame 22,001 in 272.6 to 342.2 seconds (54 to 67 frames per second) with zero misses, at 570 to 581 million IOP instructions and 569 to 635 million vector calls. The runs differ, so each one is a new chase. Up to three police cars rammed and boxed in the Elise, in the tunnel and on the open road, at up to four heat stars. The runs were busted once, twice and three times (two runs). The run busted once passed the 5:00 limit, and then the clock counted up in red. Each third bust showed "You were arrested! You didn't get to the finish.", then the Event Over menu (Restart Event, View Replay, View Lap Times, Return to Ultimate Racer). The best run got 58% of the way. No spike strip, roadblock or helicopter was seen in captures every 50 or 100 frames. Two longer runs from the same state reached frame 30,001 in 693.5 and 687.2 seconds (38 frames per second on a busy Mac) with zero misses, at 813 and 822 million IOP instructions and 796 and 770 million vector calls. One was busted once and drove on, the other was arrested by about frame 23,000, and the heat again stopped at four stars. Two things look odd but are not checked against a PS2. In both tunnels the Elise turns yellow on some frames and is grey on the next. Near 55% (frames 18,900 to 19,050 of one run) a roadside fence glows bright gold. These captures came from the painter, not the renderer players see: `hp2check` leaves `PS2_GS` unset, while the app sets `PS2_GS=pcsx2` when the build has PCSX2's renderer. A police car in the same tunnel frames had the same warm tint, so the yellow is probably the tunnel lights. PCSX2's GameIndex recommends blending accuracy 3 (High) for Hot Pursuit 2 and Underground. PCSX2 only warns about it, and the app keeps 1 (Basic). `PCSX2GS_BLEND=0…5` sets it for a test. From now on `hp2check` prints which renderer drew. Challenge (`NFS_CHECK_HP_DOWN=2`) is a two-lap Single Race on Coastal Parklands with an Opel Speedster and three AI cars. A cold boot to frame 14,001 took 276.5 seconds (51 frames per second) with 428,867,703 IOP instructions, 462,835,883 vector calls and zero misses. The car stayed fourth, was lapped and met no police.

```sh
mkdir -p "$PRIVATE/retail/hp-cop"
(cd "$PRIVATE/retail/hp-cop" && NFS_CHECK_COP=1 NFS_CHECK_TIMING=1 ../strict-macosx/hp2check ../boot.elf "$DISC" "$PWD/card.ps2" 14101)
```

**Two-disc library.** A fresh iPad test imported the redistributable diagnostic through Files, saved its steering setting, then imported and drove the retail game. After app termination the library retained both entries and the diagnostic restored its prior setting. The final touch-layout build repeated this test in 346.657 seconds with zero failures. Separate Files tests imported all three PAL titles on each mobile simulator, launched each, and retained the entries after restarting the app.

**Platform coverage.** The host was an Apple M5 Pro running macOS 27.0 and Xcode 27.2. The iPhone 17e and 11-inch M5 iPad Pro ran iOS/iPadOS 27.2 ARM64 simulators. The device IPA is unsigned and must be re-signed by the sideloader. The physical iPhone 16 Pro last received signed Build 4. Hot Pursuit 2, Underground and Underground 2 were copied there. The Most Wanted transfer stopped when the owner switched testing to Simulator. Gameplay measurements use the simulators and the Mac.

The Apple GS renderer rejects pixels that fail the depth test before sampling their textures and caches mip-level setup for each primitive. A fixed Mac replay from guest frame 2,200 through 2,551 took 27.64 user CPU seconds versus 34.36 before this change. Samples at frames 2,250, 2,400 and 2,550 matched byte for byte. The runs used the same Apple M5 Pro with other local workloads.

The strict race log and pinned desktop reference both report a GIF path 2 A+D write to reserved GS register `0x0B`, with packet tag `000000000000000E 10000000000080FB`. The strict 2,901-frame run logged 437,994 writes to reserved registers. The visual effect of these writes is unresolved. To reproduce, cold-boot the USA ISO with the documented `hp2check` command and inspect the first `[gif] path 2` warning in stderr.

## PAL disc identification and native coverage

Each title has a private EE translation and an offline IOP and VU dispatch table. The Apple targets share the console runtime. The verification report distinguishes reference runs, which can collect new code on the desktop, from the strict native runs shipped in the Apple player.

| Revision | Original image bytes | Stored CSO bytes | Original image SHA-256 |
| --- | ---: | ---: | --- |
| Underground | 2,726,166,528 | 2,208,389,228 | `20b4c16764d74733c1821645b2d8cb7e6051d10adb9ca7c5856ccd80b7b569d1` |
| Underground 2 | 4,367,122,432 | 3,085,317,560 | `5ca94496cce5092a2ee7269de294aac27eab877ac2861022e3888ed1be018b25` |
| Most Wanted | 4,094,197,760 | 3,634,388,596 | `5949a98565d6ccde0f0fe3176e66bd9595e3710349417719cf761382c9b2582e` |

The catalog generator records the complete BOOT2 digests and verifies each secondary program against the original inventory. [PAL revision identities](tools/pal_revisions.py)

On the desktop comparison, Underground and Underground 2 displayed a race, other cars, a lap counter and a speedometer by frame 4,800. The Most Wanted desktop comparison reached frame 6,600 of the Beacon & Station sprint. On fresh iPhone 17e and 11-inch iPad Pro simulators, Build 6 imported all four discs through Files, booted each through guest frame 1,000, returned to the library between titles, and retained all four after a cold relaunch. Build 7 was installed over those libraries. A second XCTest on each simulator launched all four retained discs through guest frame 1,000 and verified the library after relaunch. Build 8 repeated that test on the iPhone and iPad in 125.337 and 126.255 seconds respectively, with zero failures. These runs include switching from Hot Pursuit 2 to Underground in one process after adding the relocated IOP sound driver. The earlier Build 5 stopped on that switch at guest frame 15, IOP PC `0x000B1EB0`, word `0x28A20020`.

Separate mobile driving tests captured the Underground circuit on iPhone 17e Simulator and the Underground 2 circuit on iPad Simulator. The first resumed the strict frame-2,900 checkpoint after a verified cold boot. The second started from the imported compact disc. The Build 7 iPhone simulator also resumed the native Most Wanted grid and displayed the moving sprint at 2% with the track, minimap, race clock, opponent and speedometer visible.

Underground’s in-game keyboard created profile `QW`. The Mac and iPad simulator formatted their own cards and showed “Save complete”. Fresh Mac and iPad simulator processes listed `QW`, loaded it and showed “Load complete” at frame 2,650. The input files are `Tests/ug-profile-save.pad` and `Tests/ug-profile-load.pad`.

The Most Wanted sprint starts from an empty memory card with the inputs in `Tests/mw-quick-sprint.pad`. The native frame-5,280 capture shows the green start signal. Frame 5,640 shows the car moving with the timer advancing, the opponent ahead and 2% of the course completed. Frame 6,599 shows 11% complete and 26.88 seconds on the race clock. The final native replay from the grid to frame 6,600 recorded 83,034,222 IOP instructions, 118,147,332 VU calls and zero EE, IOP or VU dispatch misses. Separately, the alias screen wrote `AA` to an 8,650,752-byte card, and a cold process showed “Load Successful” when opening that card. Underground 2 created profile `QW`, formatted its own card and showed “Save Successful” at frame 4,320. A fresh process showed “Load Successful” at frame 2,025. The corresponding pad sequences are `Tests/ug2-profile-save.pad`, `Tests/ug2-profile-load.pad`, `Tests/mw-alias-save.pad` and `Tests/mw-alias-load.pad`.

Build 7 stopped at missing static EE entries on two career routes. In Underground 2, choose Career → Start New Career. A strict replay of the private `ug2/profile-name/end.state` with `ug2/career-replay/inputs.pad` stopped during loading at guest frame 4,223, EE PC `0x01BE479C`, return address `0x003D37FC`. Most Wanted’s career opening after saving the alias stopped at guest frame 5,479, EE PC `0x01A736F8`, return address `0x0045AA3C`. Replay the private `mw/persist-alias/end.state` with `mw/career-final/inputs.pad`. The independent Challenge Series route loaded the saved alias, displayed the Pursuit Length objective for event 2, accepted the event and automatic transmission, then stopped during loading at frame 3,517, EE PC `0x01A72CF8`, return address `0x0045AA3C`. Replay `mw/challenge-alias/end.state` with `mw/challenge-pursuit/inputs.pad`. Each of these stops reported one EE miss and zero IOP or VU misses. These checkpoints are under the maintainer directory’s `retail/pal` tree.

Build 8 passed the Underground 2 career load on strict ARM64. A separate iPad simulator run displayed the airport drive, speedometer and GPS arrow, with the PS3 touch controls visible. In Explore Mode, the 350Z appeared outside the airport. Throttle reached 10 mph, the driving HUD and GPS arrow became visible, and the car approached the parking barrier. The next missing EE entry on this route was `0x01C0D71C`, return address `0x003D37FC`, at frame 6,189. The smallest local replay uses `ug2/street-final/before.state` at frame 6,120 with `Tests/ug2-career.pad` and a frame limit of 6,190. The test has not reached an event entrance or completed a career race. Most Wanted’s Challenge Series event 2 also passed its earlier loading stop on Mac and iPhone Simulator. At frame 4,160 the live pursuit showed a marked police car beside the player, the Busted/Evade meter and 9.33 seconds of pursuit time. At frame 4,899 the clock read 24.13 seconds and the bounty reached 200. The 4,900-frame limit ended the test with zero EE, IOP or VU dispatch misses. `Tests/mw-pursuit.pad` selects the event on a card with a saved alias.

## MetalFX Temporal

From Build 15 the Apple player uses the MetalFX spatial scaler instead. The temporal results below are kept for reference.

The player supplies the GS depth surface and eight subpixel jitter positions. A Metal compute pass estimates screen motion from consecutive rendered frames. With the option enabled on an Apple M5 Pro, 15 consecutive Coastal Parklands frames passed through MetalFX Temporal at 512 × 444 input and 1,024 × 888 output. Two runs of the same sequence measured median GPU times of 1.145 and 1.562 ms. Each median covers 14 warm frames and includes motion estimation, scaling and test readback. CPU time spent producing each guest frame is additional. The shader profile still shows software pixel shading and texture fetches. A separate native sample during the Most Wanted sprint found pixel shading, texture fetches and PS2 pixel reads at the top of the main-thread stack in 394 of 582 samples. MetalFX operates after those functions have produced the source frame. The Build 8 iPhone 17e simulator processed 360 guest vertical blanks of Most Wanted’s live police pursuit in 65.706 wall seconds (5.48 per second), measured between the frame-4,080 and frame-4,440 test captures while other host jobs were running. The simulator SDK lacks MetalFX. [Apple temporal scaler](https://developer.apple.com/documentation/metalfx/mtlfxtemporalscaler)

## Build 9 Metal rendering

The iPhone 17e simulator replayed each PAL scene using the same game, inputs, capture frames and player code with either CPU or Metal rasterization. A real-time PAL second spans 50 guest vertical blanks. These timings count emulated time, including repeated pictures. Other work on the Mac can affect the values.

| Scene and guest frames | Software ticks/s | Metal ticks/s | Metal speed relative to real time |
| --- | ---: | ---: | ---: |
| Underground 2 opening video, 800–1,800 | 44.92 | 50.00 | 100% |
| Underground 2 airport, 4,700–4,960 | 9.78 | 31.66 | 63% |
| Most Wanted Challenge Series pursuit, 4,080–4,440 | 4.23 | 25.18 | 50% |

The intro produced 43,159 stereo sample frames per wall second with software and 48,002 with Metal. The intended rate is 48,000. Median pitch-preserving audio playback rate rose from 0.899× to 0.998×. The matched pursuit snapshots retained the road, car, police and HUD. Fewer than 0.006% of RGB channel values differed across each matched frame. On the M5 Pro, 17 new Hot Pursuit 2 frames from the GPU renderer passed through MetalFX Temporal with varying GS depth and nonzero motion. The median scaling command took 1.167 ms across 16 warm samples, including its test readback.

For matched simulator runs, launch `tools/sim_drive.py` with the same `--pad`, `--captures` and optional `--resume` arguments. Select `--renderer cpu` or `--renderer gpu` and pass a separate `--audio-timing-log` file to each invocation. Divide the elapsed guest-frame count by the difference between the first and last capture timestamps. For the cold opening, select English at frame 300 and leave the video playing.

## Build 10 physical iPad measurements

Underground 2 (PAL v2.00) ran on an 11-inch M4 iPad Pro with MetalFX Temporal enabled. A measurement build hashed the original RGBA scanout before scaling and recorded the source-frame identifier when Metal confirmed each presentation. Consecutive identical source images counted once. Frame generation was disabled throughout and is absent from the release.

| Scene | Guest fields per second | Distinct source images displayed per second | Guest audio sample frames per wall second |
| --- | ---: | ---: | ---: |
| Spoken intro beside the green car, fields 800–1,799 | 49.99 | 24.10 | 47,993 |
| Airport gameplay, fields 4,700–4,949 | 30.10 | 20.59 | 28,895 |

The scaler processed every presentation in both samples. The 20-second spoken segment took 20.003 seconds. At the airport, five seconds of guest time took 8.306 seconds. The PAL runtime currently supplies at most one display image per 50 Hz field at normal game speed. The physical results measure consecutive changes in raw source pixels, which can include HUD and subpixel changes.

## Build 12 physical performance

The physical M4 iPad replayed the same saved game and controller inputs with MetalFX Temporal enabled. Distinct images count consecutive changes to the unscaled game output at presentation. No generated frames enter the count. The PAL guest clock advances 50 fields per second at normal speed.

| Scene and guest fields | Guest fields/s | Distinct images displayed/s | Stereo sample frames/s |
| --- | ---: | ---: | ---: |
| Underground 2 spoken intro, 800–1,799 | 49.99 | 24.10 | 47,995 |
| Underground 2 airport, 4,700–4,949, first run | 39.15 | 26.78 | 37,587 |
| Underground 2 airport, same replay repeated | 39.15 | 26.78 | 37,580 |
| Most Wanted pursuit, 4,080–4,439 | 50.01 | 49.87 | 48,005 |
| Most Wanted pursuit, 4,600–4,799 | 50.00 | 49.75 | 48,004 |

Metal now receives GS work in smaller batches. The CPU checks texture and framebuffer overlap using exact word masks in each 256-byte video-memory block. The display shader exports eligible Z buffers alongside the original color image, and the player copies completed frames in order on a separate queue. Eight complete pursuit depth planes and their projection jitter matched the CPU reference. All 1,000 intro and 250 airport source-image hashes in the measurement windows matched Build 10. All 560 pursuit hashes matched Build 11. A separate iPhone 17e simulator replay advanced at 48.96 guest fields/s over fields 4,080–4,440, versus 25.18 in Build 9. All three RGB captures matched byte for byte.

## Build 15 threads, sound and pause

The guest (EE and IOP), vector unit 1 and GS drawing run on three threads. All three use the user-interactive priority class. When drawing falls behind, the player skips a picture rather than slowing the guest. Sound plays on the output clock after a short pre-pad. It trims the rate by at most 0.5% and covers a gap by repeating the last block with a crossfade. The guest, sound and drawing pause while the app is inactive or the menu is open. `NFS_PS2_THREADS=0` selects the single-thread layout for A/B runs. `NFS_PS2_BENCH=1` logs fields, changed images, skipped pictures, sound counters, underruns and the iOS thermal state every 50 fields.

The physical iPhone 16 Pro replayed the same saved game and inputs. The first runs of each session did not log the thermal state.

| iPhone 16 Pro scene and guest fields | Threads | Guest fields/s | Changed images/s | Underruns |
| --- | --- | ---: | ---: | ---: |
| Most Wanted pursuit, 4,080–4,440 | 3 | 49.99–50.01 in 7 runs | 49.83 | 0 |
| Most Wanted pursuit, same | 1 | 48.01 / 47.61 | 48.01 / 47.61 | 19 / 24 |
| Underground 2 airport, 4,700–4,950 | 3 | 49.88 / 49.33 | 24.74 / 24.47 | 0 / 2 |
| Underground 2 airport, same | 1 | 40.89 | 20.28 | 109 |
| Airport at thermal state "serious" | 3 | 31.56 / 31.11 | 15.65 / 15.43 | 201 / 199 |
| Airport at thermal state "serious" | 1 | 31.89 / 32.21 | 15.82 / 15.98 | 125 / 125 |
| Pursuit at thermal state "serious" | 3 | 50.01 / 30.63 | 49.84 / 30.53 | 0 / 304 |
| Pursuit at thermal state "serious" | 1 | 27.35 / 29.19 | 27.35 / 29.19 | 275 / 295 |

One further three-thread pursuit run measured 44.84 fields/s with 57 underruns. After a 13-minute rest, back-to-back runs logged thermal states 0, 1, 2 and 2. Pursuit with three threads measured 50.0 fields/s at state 0. Airport with three threads measured 48.5 at state 1. At state 2, airport with one thread measured 40.04 and pursuit with one thread 30.99. On the iPhone 17e simulator, three-thread pursuit measured 49.82, 49.69 and 49.80 fields/s, against 46.83 and 45.05 for Build 14. Other host jobs were running during the simulator runs.

Before the pause fix, 8 of 14 threaded pursuit launches on the phone stopped on the first picture. A debugger stack showed the drawing thread waiting on the pause lock and the guest waiting for drawing. The pause code had read the scene phase from before the change. After the fix, 0 of 16 phone launches stopped. -O2 showed no consistent gain over -O1, so the build keeps -O1. In Build 15, Underground 2 Explore Mode stopped at frame 6,189, EE address `0x01C0D71C`, return address `0x003D37FC`. Build 16 translates that entry (see below).

## Build 16 heat, waits and the two missing entries

The heat work started by measuring, not guessing. `NFS_PS2_BENCH=1` now also logs a `PS2CPU` line every 10 seconds. It gives CPU time per thread in milliseconds per second (EE, VU1, GS, main, audio and the rest), the display GPU time per picture, the GS chip's GPU time (`gs_gpu`, from timestamp queries) and how often the screen showed each picture.

On the physical iPhone 16 Pro, 10 seconds into the Most Wanted pursuit, the threads used EE 341, VU1 330, GS 243, main 15 and audio 5 ms per second, about 1.06 cores in all. As the phone heated, the same 50 fields/s cost 1.6 to 2.2 cores, because the cores ran slower. The display pass took 0.6 to 0.9 ms per picture. No thread spun while idle: a simulator sample showed the EE and VU1 waits sleeping in `os_sync_wait_on_address`.

Changes:

- The EE, VU1 and GS hand-off waits use `os_sync_wait_on_address` and wake calls (`gs-queue.patch`).
- The player does not redraw or rescale a picture whose sparse hash matches the one on screen.
- The GS backend submits Metal work every 256 commands instead of every 64 (`NFS_METAL_BATCH`, 0 means once a field). In the pursuit on the Mac this cut submits from 11.5–13.2 to 3.6–4.0 a field and the drawing thread's wgpu time from 3.9–4.6 ms to 2.9–3.2 ms a field.
- Most Wanted uploads about 586 textures, 3.8 MB, a field in the pursuit. The game streams them, so this is not waste the runtime can skip. A 64 MB upload cache (`NFS_PS2_TEXCACHE_MB`) did not change it.
- MetalFX scaling switches off at thermal state "serious" and back on at "fair" or cooler.
- The screen stays awake during play (`isIdleTimerDisabled`).
- The menu offers internal resolution 1x to 4x (applied after an app restart) and MetalFX upscaling on or off (applied at once). Both persist in UserDefaults. The default is 1x with MetalFX on.

Underground 2 Explore Mode now runs past frame 6,189: the entry at `0x01C0D71C` is translated, and the strict Mac checker reaches frame 7,500 with no misses. The Most Wanted pursuit also stopped on the phone at frame 7,479, at `0x01A72CF8`. That page had a second content variant on the app path. Its entry (`01A70000_200C94C07468ADE9:2cf8`) is now translated, and the Mac app runner reaches frame 18,000 with no misses.

The physical iPad Pro M4 replayed the same Most Wanted pursuit for 5 minutes per run after an 8-minute rest. Steady play from second 3:

| iPad Pro M4 run | Guest fields/s | Shown pictures/s | Underruns | CPU cores | Last field |
| --- | ---: | ---: | ---: | ---: | ---: |
| Build 15, 1x | 50.0 | 40.0 | 0 | – | 7,479 (missing code) |
| Build 16, 1x | 50.0 | 40.0 | 0 | 1.0 | 18,550 |
| Build 16, 1x, 64-command batches | 48.0 | 39.7 | 1,155 | 1.58 | 18,050 |
| Build 16, 2x | 21.5 | 21.5 | 5,843 | 0.73 | 10,050 |
| Build 16, 3x | 10.2 | 10.2 | 1,249 | 0.32 | 6,600 |
| Build 16, 4x | 6.5 | 6.5 | 650 | 0.23 | 5,550 |

The iPad stayed at thermal state "normal" in every run. Above 1x the CPU time falls while the field rate falls, so the GS compute rasterizer is GPU-bound there. The menu labels 1x "native PS2, full speed" and higher steps "sharper, below full speed". The `gs_gpu` estimate read about 1,000 ms per second in every run, which suggests the sampled pass timestamps include waiting time, so it is not used as a GPU load figure.

PAL games produce 50 fields a second. The iPhone 16 Pro ProMotion screen showed them at an even 20 ms, so no field was doubled. A fixed 60 Hz screen would show every fifth field twice. The iPad Pro M4 showed the game at 40 Hz (25 ms per picture), so one picture in five was never shown; Build 15 behaves the same. This was noted, not changed. The USA Hot Pursuit 2 disc (SLUS_203.62) runs at 60 fields a second and avoids this.

## Build 17 PAL display rate

Build 16 asked the screen for 50 frames a second through `MTKView.preferredFramesPerSecond`. The ProMotion iPad Pro M4 ran at 40 Hz instead, so one PAL picture in five never reached the screen. Build 17 drives the view from a `CADisplayLink` with `preferredFrameRateRange`: 50–100 Hz, preferred 100, for PAL games and 60–120 Hz, preferred 60, for NTSC games. The Info.plist now sets `CADisableMinimumFrameDurationOnPhone`.

The same 5-minute Most Wanted pursuit ran on the physical iPad Pro M4 at 1x from the same saved game. From second 3, the 50–100 Hz range ran the screen at 120 Hz and showed 49.96 pictures a second for 49.96 new images, with no underruns. Each picture stayed on screen for 2 or 3 refreshes (16.7 or 25 ms, 20 ms on average), because this panel offers no 100 Hz mode. An exact 50 Hz request ran at 40 Hz and showed 39.96 of 49.69 new images, as in Build 16. Hot Pursuit 2 USA ran the screen at 60 Hz, with gaps of 16.7 ms in the opening sequence and 33 ms once the game drew a new image every second field.

## Build 18 Hot Pursuit 2 slowdown

On the iPad Pro M4, Hot Pursuit 2 USA slowed to 41–58 fields a second after about second 60, with sound gaps. Heat was not the cause: the thermal state stayed "normal". No processor thread was over budget. Two waits on the GPU were the cause.

1. The app's screen-copy thread waited for each picture with a blocking `wgpuDevicePoll`. wgpu holds the device's fence lock during that wait, so the GS thread's next `wgpuQueueSubmit` waited too. Submit time rose from 0.05 ms to 8–9 ms a vblank. Build 18 polls without blocking and sleeps 250 µs between polls.
2. In some parts of the track the game reads 32 × 32 pixels of its depth buffer (PSMZ32 at block 0x2000) in every frame, at the sun's place on screen. Each read waited for all queued GPU work, about 10 ms on the iPad. Build 18 answers a small depth read (64 × 64 pixels or less) from the copy started at the same place one read before, when that copy is done and at most 4 fields old. The first read at a new place still waits. Large depth reads stay exact.

The same 180-second cold boot with the same scripted pad, from second 3:

| Build | Fields/s | Sound gaps | Last minute |
| --- | ---: | ---: | ---: |
| Build 17 | 52.96 | 1,584 | 47.28 |
| Build 18, fix 1 only | 58.69 | 326 | 58.86 |
| Build 18 | 59.92 | 2 | 59.91 |

Because the game sees depth one frame older, a scripted drive on the Mac drifts onto a slightly different line after about field 2,100. Two runs with exact reads matched pixel for pixel, so the drift comes from this change. The pictures stay correct.

## Package and comparison

| Measured private device archive | Compressed bytes |
| --- | ---: |
| Shared Apple launcher and artwork | 4,272,490 |
| Increment for SDK diagnostic | 27,852 |
| Increment for USA Hot Pursuit 2 and the retail Metal backend | 7,777,844 |
| Increment for PAL Underground | 8,571,315 |
| Increment for PAL Underground 2 | 10,418,388 |
| Increment for PAL Most Wanted | 11,815,155 |
| Complete unsigned IPA, Build 12 | 42,883,044 |
| Complete unsigned IPA, Build 15 | 48,158,415 |

The standalone diagnostic ISO is 116,736 bytes. The manifest in the private delivery lists the IPA members and their catalog fingerprints. The USA disc consumes 3,121,184,768 bytes in the imported library, plus its small receipt and separate memory card. The three PAL increments use cumulative device builds from the same generated objects.

The matching HP2 runtime was also built as a Debian 13 x86-64 ELF. Its restored-state comparison loaded the genuine Apple race-grid state at frame 2,200 and independently rendered the starting countdown at frame 2,209. The two grid captures matched at 174,664 of 227,328 pixels, with RGB root-mean-square difference 3.335 on a 0–255 scale. A longer x86-64 replay from that grid accelerated the Viper to 69 on the HUD and reached guest frame 2,511. In a separate Linux cold boot the full USA ISO reached the on-track camera sequence at frame 2,100, then reached the requested 2,350-frame limit after 11,550,797,460 guest cycles. These runs used the upstream headless renderer under x86-64 CPU emulation on the Mac.

## Sources

The [pinned Linux HP2 project](https://github.com/gabegm/nfshp2-recomp/tree/a0f22e12abd99a455d3e45c6c36beae37489df67) identifies the US ELF, builds from a personal ISO, and pins the [race comparison runtime](https://github.com/exoteric33/ps2-native-recomp/tree/5d1ebbcf133cb3c31df75a294dbe38e30734c1ce). The [Windows project](https://github.com/ZloiKILLER/nfshp2-port-win/tree/da838179be46821eb10c306326504320850733fc) distinguishes the European revisions. The diagnostic uses the [newer native toolchain](https://github.com/exoteric33/ps2-native-recomp/tree/74912bd8e57c327a02242cde4df36f12e986a2c0) and [PS2SDK](https://github.com/ps2dev/ps2sdk). The other evaluated recompiler documents its R3000A IRX interpreter in [ps2xIOP](https://github.com/ran-j/PS2Recomp/blob/e5636981a1c9de368f6b71e819c3dc188dfedbf4/ps2xIOP/README.md).

Disc identification, hardware behavior and Apple signing references are the [PCSX2 CD/DVD implementation](https://github.com/PCSX2/pcsx2/blob/master/pcsx2/CDVD/CDVD.cpp), [ps2tek](https://psi-rockin.github.io/ps2tek/index.html) and [Apple Platform Security](https://support.apple.com/guide/security/app-code-signing-process-sec7c917bf14/web).
