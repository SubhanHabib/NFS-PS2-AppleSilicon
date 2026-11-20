# PS2 disc compatibility

Verification used four personal discs. The private Apple player links an ARM64 module for each verified revision. A preview label identifies the titles whose career and race coverage is still being measured. An unknown boot executable produces its serial and SHA-256 in the launcher.

| Title and revision | Identification | Observed milestone |
| --- | --- | --- |
| Hot Pursuit 2, USA v1.00 | SLUS_203.62, CRC 1D2818AF | Cold boot, menus and Coastal Parklands Quick Race in both Hot Pursuit and World Racing modes on ARM64. Textures, track geometry, car, HUD and generated stereo audio captured. Fresh iPhone and iPad Files UI tests imported the full ISO and reached the race. |
| Hot Pursuit 2, Europe v1.00 | SLES-50731 | Owner disc pending. Separate boot hash and native verification required. |
| Hot Pursuit 2, Europe v2.00 | SLES-50731 | Owner disc pending. Shares its serial with v1.00. |
| Underground, Europe/Australia v1.01 | SLES_519.67 | Cold launch on both mobile simulators. The native circuit rendered the Volkswagen, four racers and the lap HUD. Cross accelerated the car from 0 to 34 mph. A saved player profile and a classified finish are unverified. |
| Underground J, Japan | No owner disc | Separate executable and tests pending. |
| Underground 2, Europe/Australia v2.00 | SLES_527.25 | Cold launch on both mobile simulators. Quick Race reached a three-lap circuit and Cross accelerated the car from 0 to 13 mph. Career free roam, event entry, race completion and saved progress are unverified. |
| Underground 2 Sha_Do, Japan | No owner disc | Separate executable and tests pending. |
| Most Wanted, Europe v1.00, standard | SLES_535.59 | Cold launch on both mobile simulators. Strict ARM64 reached the career, alias-entry and Quick Race menus. Race and pursuit are under test. |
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

To reproduce the opening bend from cold boot, run the following from the checkout with the private directory and personal ISO set as in the README. Inspect the car and track in `strict-02700.ppm`. The second command replays the short segment from the private iPhone checkpoint supplied in this workspace.

```sh
mkdir -p "$PRIVATE/retail/finish-check"
(cd "$PRIVATE/retail/finish-check" && NFS_CHECK_WORLD_RACING=1 ../strict-macosx/hp2check ../boot.elf "$DISC" "$PWD/card.ps2" 2701)
(cd "$PRIVATE/retail/finish-check" && NFS_CHECK_LOAD="$PRIVATE/retail/finish-repro/iphone-7200.state" ../strict-macosx/hp2check ../boot.elf "$DISC" "$PWD/card.ps2" 7291)
```

**Two-disc library.** A fresh iPad test imported the redistributable diagnostic through Files, saved its steering setting, then imported and drove the retail game. After app termination the library retained both entries and the diagnostic restored its prior setting. The final touch-layout build repeated this test in 346.657 seconds with zero failures. Separate Files tests imported all three PAL titles on each mobile simulator, launched each, and retained the entries after restarting the app.

**Platform coverage.** The host was an Apple M5 Pro running macOS 27.0 and Xcode 27.2. The iPhone 17e and 11-inch M5 iPad Pro ran iOS/iPadOS 27.2 ARM64 simulators. The device IPA is unsigned and must be re-signed by the sideloader. The iPhone 16 Pro received a signed development build. Gameplay measurements use the simulators and the Mac.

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

On the desktop comparison, Underground and Underground 2 displayed a race, other cars, a lap counter and a speedometer by frame 4,800. Most Wanted reached its career-alias dialog. On fresh iPhone 17e and 11-inch iPad Pro simulators, Build 6 imported all four discs through Files, booted each through guest frame 1,000, returned to the library between titles, and retained all four after a cold relaunch. This also verified switching from Hot Pursuit 2 to Underground in one process after adding the relocated IOP sound driver. The earlier Build 5 stopped on that switch at guest frame 15, IOP PC `0x000B1EB0`, word `0x28A20020`.

Separate mobile driving tests captured the Underground circuit on iPhone 17e Simulator and the Underground 2 circuit on iPad Simulator. The first resumed the strict frame-2,900 checkpoint after a verified cold boot. The second started from the imported compact disc.

## MetalFX Temporal

The player supplies the GS depth surface and eight subpixel jitter positions. A Metal compute pass estimates screen motion from consecutive rendered frames. With the option enabled on an Apple M5 Pro, 15 consecutive Coastal Parklands frames passed through MetalFX Temporal at 512 × 444 input and 1,024 × 888 output. Two runs of the same sequence measured median GPU times of 1.145 and 1.562 ms. Each median covers 14 warm frames and includes motion estimation, scaling and test readback. CPU time spent producing each guest frame is additional. The shader profile still shows software pixel shading and texture fetches. The simulator SDK lacks MetalFX. [Apple temporal scaler](https://developer.apple.com/documentation/metalfx/mtlfxtemporalscaler)

## Package and comparison

| Measured private device archive | Compressed bytes |
| --- | ---: |
| Shared Apple launcher and artwork | 4,271,250 |
| Increment for the linked PS2SDK diagnostic | 27,711 |
| Increment for USA Hot Pursuit 2 | 5,543,367 |
| Increment for PAL Underground | 8,546,058 |
| Increment for PAL Underground 2 | 10,165,242 |
| Increment for PAL Most Wanted | 11,190,911 |
| Complete unsigned IPA, Build 6 | 39,744,539 |

The standalone diagnostic ISO is 116,736 bytes. The manifest in the private delivery lists the IPA members and their catalog fingerprints. The USA disc consumes 3,121,184,768 bytes in the imported library, plus its small receipt and separate memory card. The three PAL increments use cumulative device builds from the same generated objects.

The matching HP2 runtime was also built as a Debian 13 x86-64 ELF. Its restored-state comparison loaded the genuine Apple race-grid state at frame 2,200 and independently rendered the starting countdown at frame 2,209. The two grid captures matched at 174,664 of 227,328 pixels, with RGB root-mean-square difference 3.335 on a 0–255 scale. A longer x86-64 replay from that grid accelerated the Viper to 69 on the HUD and reached guest frame 2,511. In a separate Linux cold boot the full USA ISO reached the on-track camera sequence at frame 2,100, then reached the requested 2,350-frame limit after 11,550,797,460 guest cycles. These runs used the upstream headless renderer under x86-64 CPU emulation on the Mac.

## Sources

The [pinned Linux HP2 project](https://github.com/gabegm/nfshp2-recomp/tree/a0f22e12abd99a455d3e45c6c36beae37489df67) identifies the US ELF, builds from a personal ISO, and pins the [race comparison runtime](https://github.com/exoteric33/ps2-native-recomp/tree/5d1ebbcf133cb3c31df75a294dbe38e30734c1ce). The [Windows project](https://github.com/ZloiKILLER/nfshp2-port-win/tree/da838179be46821eb10c306326504320850733fc) distinguishes the European revisions. The diagnostic uses the [newer native toolchain](https://github.com/exoteric33/ps2-native-recomp/tree/74912bd8e57c327a02242cde4df36f12e986a2c0) and [PS2SDK](https://github.com/ps2dev/ps2sdk). The other evaluated recompiler documents its R3000A IRX interpreter in [ps2xIOP](https://github.com/ran-j/PS2Recomp/blob/e5636981a1c9de368f6b71e819c3dc188dfedbf4/ps2xIOP/README.md).

Disc identification, hardware behavior and Apple signing references are the [PCSX2 CD/DVD implementation](https://github.com/PCSX2/pcsx2/blob/master/pcsx2/CDVD/CDVD.cpp), [ps2tek](https://psi-rockin.github.io/ps2tek/index.html) and [Apple Platform Security](https://support.apple.com/guide/security/app-code-signing-process-sec7c917bf14/web).
