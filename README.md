<h1 align="center">NFS PS2 for iPad and iPhone</h1>

<p align="center">
  <strong>Need for Speed PS2 games on your iPad and iPhone, running natively.</strong><br>
  Each game's PS2 code is recompiled ahead of time into native Apple Silicon code and drawn with Metal. Not an emulator.
</p>

<p align="center">
  <a href="#install">Install</a> ·
  <a href="#add-your-game">Add your game</a> ·
  <a href="#playing">Playing</a> ·
  <a href="#status">Status</a> ·
  <a href="#performance">Performance</a> ·
  <a href="#build-it-yourself">Build it yourself</a>
</p>

## What is this?

One app for several Need for Speed games from the PS2. Each game's code is recompiled ahead of time into native ARM code, so it runs as a normal app. The PS2's graphics chip is drawn with PCSX2's Metal renderer. No BIOS needed.

- **Works now:** Hot Pursuit 2 (USA)
- **Preview:** Underground, Underground 2 and Most Wanted (Europe). They start and race, but not everything has been checked (see [Status](#status))
- **Starting:** Carbon Collector's Edition (USA) reaches its menus on the Mac
- **Not tried yet:** ProStreet and Undercover (Europe)
- **Game files are not included.** You choose your own copy of each game in the app. The app copies what it needs from it

## Install

1. Download `NFS-PS2-Recomps.ipa` from the [Releases](https://github.com/username-promised-to-me-3000-years-ago/NFS-PS2-AppleSilicon/releases) page
2. Install it with [SideStore](https://sidestore.io), [AltStore](https://altstore.io) or [Sideloadly](https://sideloadly.io)
   - With a free Apple ID you must refresh the app every 7 days. The tool does this for you
3. Open **NFS PS2** and [add your game](#add-your-game)

You need iPadOS or iOS 16 or newer. The app needs no special permissions, so a free Apple ID works.

## Add your game

You need your own copy of the game. Only these discs work, because each one is checked against the disc it was made from:

| Game | Region | Serial | Disc version |
| --- | --- | --- | --- |
| Hot Pursuit 2 | USA | `SLUS_203.62` | 1.00 |
| Underground | Europe, Australia | `SLES_519.67` | 1.01 |
| Underground 2 | Europe, Australia | `SLES_527.25` | 2.00 |
| Most Wanted | Europe (standard edition) | `SLES_535.59` | 1.00 |

Your copy can be one of these:

- a disc image (`.iso`)
- a compressed disc image (`.cso`, CISO version 1). It stays compressed in the app
- a folder with the disc's files

Then:

1. Put your copy on the device first, or on a USB drive. Use the Files app, or Finder → your device → Files
2. In the app, tap **Choose disc image** (or **Choose extracted folder**) and pick your copy
3. Wait while it copies the disc into the app. From iCloud Drive this can take several minutes. If it stops, try again
4. The game shows in the list. Tap it to play

Your own file isn't changed. After this the app doesn't need it, so you can delete it.

- **Wrong disc?** The app shows the disc's serial. It's probably a different region or version. Only the discs in the table work for now
- **Most Wanted Black Edition:** the bonus DVD is a video disc, not the game. The Black Edition game disc hasn't been tested

## Playing

- Connect a controller: MFi, Xbox, DualShock 4 and DualSense should all work. Press Home on the controller to open the menu
- Touch controls show up when no controller is connected. Pick the layout (PlayStation, Xbox or Racing) in the settings
- **iPhone:** turn it to portrait to put the game at the top and the full controller below it
- **Hot Pursuit 2:** START pauses. ✕ accelerates and confirms, □ brakes, △ goes back and ○ opens the game's help. Steer with the left stick or the D-pad
- **In-game menu:** tap MENU on the touch controls. It pauses the game
- **Settings** are in the library and in the in-game menu:
  - **Render resolution:** 1×, 2× (default) or 3× the PS2's own size
  - **MetalFX:** Spatial (default) or Off
  - **Output resolution:** full screen, or 2×, 3× or 4× the PS2's size
  - **60 Hz (Europe discs):** On (default on iPhone and iPad) runs at 60 frames a second, like the USA game. Off runs at 50, as on the disc
  - **Widescreen (Most Wanted and Underground 2):** On (default on iPhone) turns on the game's own Widescreen option and shows the picture at 16:9. Off (default on iPad) keeps 4:3. Changing it in the game's own menu changes this setting too
  - **Performance stats:** shows the frame rate in the top-left corner
- Memory card saves are kept inside the app. Deleting the app deletes them

## Status

Checked on 23 December 2026. Every PS2 Need for Speed game, oldest first, with each region it came out in. Disc codes are as printed on the case, from Redump's disc list (libretro database copy, November 2026). "(ours)" marks the disc the port is built from. Each disc code needs its own build, so every other code is not tested yet.

| Year | Game | Region | Disc code | Status |
| --- | --- | --- | --- | --- |
| 2002 | Hot Pursuit 2 | USA | `SLUS-20362` (ours) | Playable |
|  |  | Europe and Australia | `SLES-50731` | Not tested (no disc) |
|  |  | Asia | `SLPM-65181` | Not tested (no disc) |
|  |  | Korea | `SLPM-67527` | Not tested (no disc) |
| 2003 | Underground | Europe and Australia | `SLES-51967` (ours) | Preview: races |
|  |  | USA and Canada | `SLUS-20811` | Not tested (no disc) |
|  |  | Japan | `SLPM-65471` | Not tested (no disc) |
|  |  | Asia | `SLAJ-25024` | Not tested (no disc) |
|  |  | Korea | `SLKA-25136`, `SLKA-25192` | Not tested (no disc) |
|  |  | Japan, Underground J | `SLPM-65614` | Not tested (no disc) |
| 2004 | Underground 2 | Europe and Australia | `SLES-52725` (ours) | Preview: races |
|  |  | USA and Canada | `SLUS-21065` | Not tested (no disc) |
|  |  | Japan | `SLPM-65766` | Not tested (no disc) |
|  |  | Asia | `SLAJ-25054` | Not tested (no disc) |
|  |  | Korea | `SLKA-25241` | Not tested (no disc) |
|  |  | Japan, SHA_DO edition | `SLPM-66051`, `SLPM-66960` | Not tested (no disc) |
| 2005 | Most Wanted | Europe | `SLES-53559` (ours) | Preview: races |
|  |  | Europe | `SLES-53558` | Not tested (no disc) |
|  |  | USA and Canada | `SLUS-21267` | Not tested (no disc) |
|  |  | Europe and Australia | `SLES-53557` | Not tested (no disc) |
|  |  | Japan | `SLPM-66232`, `SLPM-66562` | Not tested (no disc) |
|  |  | Korea | `SLKA-25334` | Not tested (no disc) |
|  |  | USA, Black Edition | `SLUS-21351` | Not tested (no disc) |
|  |  | Europe and Australia, Black Edition | `SLES-53857` | Not tested (no disc) |
| 2006 | Carbon | USA, Collector's Edition | `SLUS-21494` (ours) | Menus only, on Mac |
|  |  | USA and Canada | `SLUS-21493` | Not tested (no disc) |
|  |  | Europe | `SLES-54322`, `SLES-54323`, `SLES-54493` | Not tested (no disc) |
|  |  | Europe and Australia | `SLES-54321` | Not tested (no disc) |
|  |  | Russia | `SLES-54324` | Not tested (no disc) |
|  |  | Japan | `SLPM-55061`, `SLPM-66617`, `SLPM-66869` | Not tested (no disc) |
|  |  | Europe and Australia, Collector's Edition | `SLES-54492` | Not tested (no disc) |
|  |  | France, Collector's Edition | `SLES-54402` | Not tested (no disc) |
|  |  | Asia, Collector's Edition | `SLAJ-25091` | Not tested (no disc) |
|  |  | Korea, Collector's Edition | `SLKA-25185` | Not tested (no disc) |
| 2007 | ProStreet | Europe | `SLES-55005` (ours) | Not tried yet |
|  |  | Europe | `SLES-55003`, `SLES-55004` | Not tested (no disc) |
|  |  | USA and Canada | `SLUS-21658` | Not tested (no disc) |
|  |  | Europe and Australia | `SLES-55002` | Not tested (no disc) |
|  |  | Russia | `SLES-55006` | Not tested (no disc) |
|  |  | Japan | `SLPM-55151`, `SLPM-66932` | Not tested (no disc) |
|  |  | Korea | `SLKA-25411` | Not tested (no disc) |
| 2008 | Undercover | Europe | `SLES-55353` (ours) | Not tried yet |
|  |  | Europe | `SLES-55350`, `SLES-55351` | Not tested (no disc) |
|  |  | USA and Canada | `SLUS-21801` | Not tested (no disc) |
|  |  | Europe and Australia | `SLES-55349` | Not tested (no disc) |
|  |  | Scandinavia | `SLES-55352` | Not tested (no disc) |
|  |  | Japan | `SLPM-55127` | Not tested (no disc) |
|  |  | Korea | `SLKA-25446` | Not tested (no disc) |

Our discs:

- **Hot Pursuit 2** (`SLUS-20362`): playable. Menus, Quick Race in Hot Pursuit and World Racing, police chase with bust. 3 minutes of racing at full speed on iPad Pro M4 (22 Dec 2026)
- **Underground** (`SLES-51967`): preview. Races and saves work. Reached a race again for the new four-game app (23 Dec 2026). Finishing a race not checked yet
- **Underground 2** (`SLES-52725`): preview. Quick Race and free roam work. Reached a race again for the new four-game app (23 Dec 2026). Career events not checked yet
- **Most Wanted** (`SLES-53559`): preview. Quick Race, saves and a police chase work. Reached a race again for the new four-game app (23 Dec 2026). Finishing a race or escaping not checked yet
- **Carbon, Collector's Edition** (`SLUS-21494`): boots and reaches its menus in a Mac test (23 Dec 2026). No race yet
- **ProStreet** (`SLES-55005`) and **Undercover** (`SLES-55353`): not tried yet. Discs added 23 Dec 2026, first runs come after Carbon
- **Missing discs:** none. Every game has one disc

Known issues:

- Hot Pursuit 2 (Europe) and the Japanese releases don't work yet. They need their own build
- Hot Pursuit 2: small yellow sparkles on one stone wall, still to check
- The device gets slower when it's hot

## Performance

| Game | Device | Render resolution | MetalFX | Refresh | Average fps |
| --- | --- | --- | --- | --- | --- |
| Hot Pursuit 2 (USA) | iPad Pro M4 | 2× (1024×888) | On | 60 Hz | 60.0 |
| Hot Pursuit 2 (USA) | iPad Pro M4 | 3× (1536×1332) | On | 60 Hz | 60.0 |
| Most Wanted (Europe) | iPad Pro M4 | 2× (1024×1016) | On | 50 Hz | 50.0 |
| Most Wanted (Europe) | iPad Pro M4 | 3× (1536×1332) | On | 60 Hz | 59.6 |
| Underground 2 (Europe) | iPad Pro M4 | 2× (1024×888) | On | 60 Hz | 60.0 |
| Underground 2 (Europe) | iPad Pro M4 | 3× (1536×1332) | On | 60 Hz | 60.0 |
| Underground (Europe) | iPad Pro M4 | 2× (1024×888) | On | 60 Hz | 60.0 |
| Hot Pursuit 2 (USA) | iPhone 16 Pro | 2× | Off | 60 Hz | 59.9 |
| Most Wanted (Europe) | iPhone 16 Pro | 2× | Off | 50 Hz | 50.0 |
| Most Wanted (Europe) | iPhone 16 Pro | 2× | Off | 60 Hz | 60.0 |
| Most Wanted (Europe) | iPhone 16 Pro | 3× | Off | 50 Hz | 50.0 |
| Underground 2 (Europe) | iPhone 16 Pro | 2× | Off | 50 Hz | 50.0 |
| Underground (Europe) | iPhone 16 Pro | 2× | Off | 50 Hz | 50.0 |

Measured on 2 December 2026 with the release build, in a race, over 20 to 120 seconds each. On iPhone and iPad the 60 Hz option is on by default for Europe discs. The 50 Hz row has it switched off. The device was cool.

The iPhone rows come from earlier builds: build 20 (24 November 2026) at 50 Hz, and build 30 (26 November) for Most Wanted at 60 Hz. MetalFX was off by default then. Most Wanted at 60 Hz held 60.0 for about 9 minutes, then dipped to about 53 once the phone was hot. At 3× the graphics chip was nearly full.

## Build it yourself

See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) and [COMPATIBILITY.md](COMPATIBILITY.md).

## Legal

Our code is under the MIT licence: see [LICENSE](LICENSE). The [pcsx2gs](pcsx2gs) folder holds code from PCSX2 and is under GPL 3 or later: see [pcsx2gs/LICENSE](pcsx2gs/LICENSE). The app uses that code by default, so a built app is covered by GPL 3 as a whole.

This project has no connection to Electronic Arts or Sony. It contains no game data and no BIOS. You need your own copy of each game. Third-party licenses are in the [Notices](Notices) folder.
