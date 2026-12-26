<h1 align="center">NFS PS2 for iPad and iPhone</h1>

<p align="center">
  <strong>Need for Speed PS2 games on your iPad and iPhone, running natively.</strong><br>
  Each game's PS2 code is recompiled ahead of time into native Apple Silicon code and drawn with Metal. Not an emulator.
</p>

<p align="center">
  <a href="#pictures">Pictures</a> ·
  <a href="#install">Install</a> ·
  <a href="#add-your-game">Add your game</a> ·
  <a href="#playing">Playing</a> ·
  <a href="#status">Status</a> ·
  <a href="#performance">Performance</a> ·
  <a href="#build-it-yourself">Build it yourself</a>
</p>

## What is this?

One app for several Need for Speed games from the PS2. Each game's code is recompiled ahead of time into native ARM code, so it runs as a normal app. The PS2's graphics chip is drawn with PCSX2's Metal renderer. No BIOS needed.

- **Works now:** Hot Pursuit 2 (USA), and Underground, Underground 2 and Most Wanted (Europe)
- **Races, not fully checked:** Carbon Collector's Edition (USA), ProStreet and Undercover (Europe). They race on the iPad, but saves and longer play are not checked yet (see [Status](#status))
- **Planned:** Apple TV 4K (2022 model and newer). Not built yet
- **Game files are not included.** You choose your own copy of each game in the app. The app copies what it needs from it

## Pictures

| | iPhone | iPad |
| --- | --- | --- |
| Main menu | <img src="docs/pictures/ps2-menu-iphone-sideways.jpg" alt="PS2 main menu on iPhone" width="400"> | <img src="docs/pictures/ps2-menu-ipad-sideways.jpg" alt="PS2 main menu on iPad" width="400"> |
| Game list | <img src="docs/pictures/ps2-games-iphone-sideways.jpg" alt="PS2 game list on iPhone" width="400"> | <img src="docs/pictures/ps2-games-ipad-sideways.jpg" alt="PS2 game list on iPad" width="400"> |
| Widescreen setting | <img src="docs/pictures/ps2-widescreen-iphone-sideways.jpg" alt="PS2 System Configuration with Widescreen set to On (16:9) on iPhone" width="400"> | <img src="docs/pictures/ps2-widescreen-ipad-sideways.jpg" alt="PS2 System Configuration with Widescreen set to On (16:9) on iPad" width="400"> |
| Menu during a game | <img src="docs/pictures/ps2-pause-iphone-sideways.jpg" alt="PS2 menu during a game on iPhone" width="400"> | <img src="docs/pictures/ps2-pause-ipad-sideways.jpg" alt="PS2 menu during a game on iPad" width="400"> |
| In a game, Racing touch controls | <img src="docs/pictures/racing-iphone-sideways.jpg" alt="Racing touch controls over a race track on iPhone" width="400"> | <img src="docs/pictures/racing-ipad-sideways.jpg" alt="Racing touch controls over a race track on iPad" width="400"> |

On an iPhone held upright the game sits at the top and the full controller below it:

<img src="docs/pictures/playstation-iphone-upright.jpg" alt="PlayStation touch controls on iPhone, upright" width="200">

The menus and touch controls are drawn on a Mac by the app's own code. The device frames are drawings. A photo stands in for the game and the game names are made up, so no game art is shown. Photo: "Curving asphalt race track" by Thomas De Giorgio on [Unsplash](https://unsplash.com/photos/5nEhKSKhnR0).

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
| Carbon | USA (Collector's Edition) | `SLUS_214.94` | 1.00 |
| ProStreet | Europe | `SLES_550.05` | 1.00 |
| Undercover | Europe | `SLES_553.53` | 1.00 |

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
  - **Widescreen (Underground 2, Most Wanted, Carbon and Undercover):** On (default on iPhone) turns on the game's own Widescreen option and shows the picture at 16:9. Off (default on iPad) keeps 4:3. Changing it in the game's own menu changes this setting too
  - **Performance stats:** shows the frame rate in the top-left corner
- Memory card saves are kept inside the app. Deleting the app deletes them

## Status

Checked on 26 December 2026. Every PS2 Need for Speed game, oldest first, with each region it came out in. Disc codes are as printed on the case, from Redump's disc list (libretro database copy, November 2026). "(ours)" marks the disc the port is built from. Each disc code needs its own build, so every other code is not tested yet.

| Year | Game | Region | Disc code | Status |
| --- | --- | --- | --- | --- |
| 2002 | Hot Pursuit 2 | USA | `SLUS-20362` (ours) | Playable |
|  |  | Europe and Australia | `SLES-50731` | Not tested (no disc) |
|  |  | Asia | `SLPM-65181` | Not tested (no disc) |
|  |  | Korea | `SLPM-67527` | Not tested (no disc) |
| 2003 | Underground | Europe and Australia | `SLES-51967` (ours) | Playable |
|  |  | USA and Canada | `SLUS-20811` | Not tested (no disc) |
|  |  | Japan | `SLPM-65471` | Not tested (no disc) |
|  |  | Asia | `SLAJ-25024` | Not tested (no disc) |
|  |  | Korea | `SLKA-25136`, `SLKA-25192` | Not tested (no disc) |
|  |  | Japan, Underground J | `SLPM-65614` | Not tested (no disc) |
| 2004 | Underground 2 | Europe and Australia | `SLES-52725` (ours) | Playable |
|  |  | USA and Canada | `SLUS-21065` | Not tested (no disc) |
|  |  | Japan | `SLPM-65766` | Not tested (no disc) |
|  |  | Asia | `SLAJ-25054` | Not tested (no disc) |
|  |  | Korea | `SLKA-25241` | Not tested (no disc) |
|  |  | Japan, SHA_DO edition | `SLPM-66051`, `SLPM-66960` | Not tested (no disc) |
| 2005 | Most Wanted | Europe | `SLES-53559` (ours) | Playable |
|  |  | Europe | `SLES-53558` | Not tested (no disc) |
|  |  | USA and Canada | `SLUS-21267` | Not tested (no disc) |
|  |  | Europe and Australia | `SLES-53557` | Not tested (no disc) |
|  |  | Japan | `SLPM-66232`, `SLPM-66562` | Not tested (no disc) |
|  |  | Korea | `SLKA-25334` | Not tested (no disc) |
|  |  | USA, Black Edition | `SLUS-21351` | Not tested (no disc) |
|  |  | Europe and Australia, Black Edition | `SLES-53857` | Not tested (no disc) |
| 2006 | Carbon | USA, Collector's Edition | `SLUS-21494` (ours) | Races |
|  |  | USA and Canada | `SLUS-21493` | Not tested (no disc) |
|  |  | Europe | `SLES-54322`, `SLES-54323`, `SLES-54493` | Not tested (no disc) |
|  |  | Europe and Australia | `SLES-54321` | Not tested (no disc) |
|  |  | Russia | `SLES-54324` | Not tested (no disc) |
|  |  | Japan | `SLPM-55061`, `SLPM-66617`, `SLPM-66869` | Not tested (no disc) |
|  |  | Europe and Australia, Collector's Edition | `SLES-54492` | Not tested (no disc) |
|  |  | France, Collector's Edition | `SLES-54402` | Not tested (no disc) |
|  |  | Asia, Collector's Edition | `SLAJ-25091` | Not tested (no disc) |
|  |  | Korea, Collector's Edition | `SLKA-25185` | Not tested (no disc) |
| 2007 | ProStreet | Europe | `SLES-55005` (ours) | Races |
|  |  | Europe | `SLES-55003`, `SLES-55004` | Not tested (no disc) |
|  |  | USA and Canada | `SLUS-21658` | Not tested (no disc) |
|  |  | Europe and Australia | `SLES-55002` | Not tested (no disc) |
|  |  | Russia | `SLES-55006` | Not tested (no disc) |
|  |  | Japan | `SLPM-55151`, `SLPM-66932` | Not tested (no disc) |
|  |  | Korea | `SLKA-25411` | Not tested (no disc) |
| 2008 | Undercover | Europe | `SLES-55353` (ours) | Races |
|  |  | Europe | `SLES-55350`, `SLES-55351` | Not tested (no disc) |
|  |  | USA and Canada | `SLUS-21801` | Not tested (no disc) |
|  |  | Europe and Australia | `SLES-55349` | Not tested (no disc) |
|  |  | Scandinavia | `SLES-55352` | Not tested (no disc) |
|  |  | Japan | `SLPM-55127` | Not tested (no disc) |
|  |  | Korea | `SLKA-25446` | Not tested (no disc) |

Our discs:

- **Hot Pursuit 2** (`SLUS-20362`): playable. Menus, Quick Race in Hot Pursuit and World Racing, cop mode, police chase with bust, saves. 3 minutes of racing at full speed on iPad Pro M4 (22 Dec 2026). Full speed at 3× on iPhone (26 Dec 2026). The game has no widescreen option
- **Underground** (`SLES-51967`): playable. Career races, save and load. 60 fps on iPad Pro M4 at 2× (25 Dec 2026). The game has no widescreen option
- **Underground 2** (`SLES-52725`): playable. Quick Race and free roam. 60 fps on iPad Pro M4 at 2× (25 Dec 2026). Career events not checked yet
- **Most Wanted** (`SLES-53559`): playable. Races, saves, and police chases with escape. 60 fps on iPad Pro M4 at 2× (25 Dec 2026). Some Quick Race tracks stopped while loading: fixed in build 45 (25 Dec 2026)
- **Carbon, Collector's Edition** (`SLUS-21494`): races at 60 fps on iPad Pro M4 with widescreen on (25 Dec 2026). Saves not checked yet
- **ProStreet** (`SLES-55005`): races at 50 fps on iPad Pro M4 (25 Dec 2026). Saves not checked yet. The game has no widescreen option
- **Undercover** (`SLES-55353`): races at 50 fps on iPad Pro M4 with widescreen on (25 Dec 2026). Saves not checked yet
- **Missing discs:** none. Every game has one disc

Known issues:

- Hot Pursuit 2 (Europe) and the Japanese releases don't work yet. They need their own build
- Hot Pursuit 2: small yellow sparkles on one stone wall, still to check
- Carbon, ProStreet and Undercover: only short races so far, on the iPad. Saves and the iPhone are not checked yet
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
| Carbon CE (USA) | iPad Pro M4 | not logged | On | 60 Hz | 60 |
| ProStreet (Europe) | iPad Pro M4 | not logged | On | not logged | 50 |
| Undercover (Europe) | iPad Pro M4 | not logged | On | not logged | 50 |
| Hot Pursuit 2 (USA) | iPhone | 3× | not logged | 60 Hz | full speed |
| Hot Pursuit 2 (USA) | iPhone 16 Pro | 2× | Off | 60 Hz | 59.9 |
| Most Wanted (Europe) | iPhone 16 Pro | 2× | Off | 50 Hz | 50.0 |
| Most Wanted (Europe) | iPhone 16 Pro | 2× | Off | 60 Hz | 60.0 |
| Most Wanted (Europe) | iPhone 16 Pro | 3× | Off | 50 Hz | 50.0 |
| Underground 2 (Europe) | iPhone 16 Pro | 2× | Off | 50 Hz | 50.0 |
| Underground (Europe) | iPhone 16 Pro | 2× | Off | 50 Hz | 50.0 |

The first seven rows were measured on 2 December 2026 with the release build, in a race, over 20 to 120 seconds each. On iPhone and iPad the 60 Hz option is on by default for Europe discs. The 50 Hz row has it switched off. The device was cool.

The Carbon, ProStreet and Undercover rows are short races on 25 December 2026 (builds 42 to 44). The 3× iPhone row is the owner's own test on 26 December 2026: the game ran at full speed, but the fps was not written down. The other iPhone rows come from earlier builds: build 20 (24 November 2026) at 50 Hz, and build 30 (26 November) for Most Wanted at 60 Hz. MetalFX was off by default then. Most Wanted at 60 Hz held 60.0 for about 9 minutes, then dipped to about 53 once the phone was hot. At 3× the graphics chip was nearly full.

## Build it yourself

See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) and [COMPATIBILITY.md](COMPATIBILITY.md).

## Legal

Our code is under the MIT licence: see [LICENSE](LICENSE). The [pcsx2gs](pcsx2gs) folder holds code from PCSX2 and is under GPL 3 or later: see [pcsx2gs/LICENSE](pcsx2gs/LICENSE). The app uses that code by default, so a built app is covered by GPL 3 as a whole.

This project has no connection to Electronic Arts or Sony. It contains no game data and no BIOS. You need your own copy of each game. Third-party licenses are in the [Notices](Notices) folder.
