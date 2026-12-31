import AVFAudio
import Foundation
import GameController
import SwiftUI
import PSTouchLauncher
import PSTouchSaves
import PSTouchSavesUI
#if (os(iOS) || os(tvOS)) && HP2_NATIVE
import PSTouchUI
#endif
#if PS2_ONDEVICE
import PSTouchCodeSignUI
#endif
import UniformTypeIdentifiers

private func readDiscSectors(_ context:UnsafeMutableRawPointer?,_ offset:UInt64,_ out:UnsafeMutableRawPointer?,_ length:Int) -> Int {
    guard let context,let out,offset <= Int.max else { return 0 }
    let disc = Unmanaged<Disc>.fromOpaque(context).takeUnretainedValue()
    guard let bytes = try? disc.read(offset:Int(offset),count:length) else { return 0 }
    bytes.copyBytes(to:out.assumingMemoryBound(to:UInt8.self),count:bytes.count)
    return bytes.count
}

struct DiagnosticSave: Codable {
    let steering: Int
}

@MainActor
final class Player: ObservableObject {
    let library = Library()
    #if HP2_NATIVE
    func disableTemporal() { hp2_temporal_enable(0) }
    #endif
    @Published var installed: [Install] = []
    @Published var message = "Choose a personal PS2 disc image to import it."
    @Published var busy = false
    @Published var fraction = 0.0
    @Published var current: Install?
    @Published var vertices: [NFSVertex] = []
    @Published var steering = 0
    @Published var stats = ""
    @Published var presented = false
    private var elf = Data()
    private var save: URL?
    #if HP2_NATIVE
    private var buttons:UInt16=0
    private var axis:UInt8=128
    private var retailRunning=false
    func key(_ value:UInt16,_ held:Bool) {
        if held { buttons |= value } else { buttons &= ~value }
        hp2_input(buttons,axis)
    }
    func analog(_ value:Float) {
        axis=UInt8(clamping:Int((max(-1,min(1,value))+1)*127.5))
        hp2_input(buttons,axis)
    }
    #endif
    private var controllerObserver: NSObjectProtocol?

    func refresh() async {
        do { installed = try await library.installed() } catch { message = error.localizedDescription }
    }
    /// Every disc folder on this device for the launcher's Storage rows, including discs this build
    /// cannot play, so an older import never hides its space. Memory cards (MemoryCards/) are not touched.
    var storedGames: [StoredGame] {
        let fm = FileManager.default, discs = library.root.appendingPathComponent("Discs")
        let folders = (try? fm.contentsOfDirectory(at: discs, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return folders.map { folder in
            let receipt = (try? Data(contentsOf: folder.appendingPathComponent("receipt.json")))
                .flatMap { try? JSONDecoder().decode(Install.self, from: $0) }
            let playable = installed.contains { $0.imageSHA256 == folder.lastPathComponent }
            return StoredGame(id: folder.lastPathComponent, title: receipt?.title ?? "Unknown disc",
                              folders: [folder], playable: playable, savesKept: true)
        }
    }
    func pick(_ result: Result<URL,Error>) {
        guard !busy else { return }
        guard case let .success(url) = result else {
            if case let .failure(error) = result, (error as NSError).code != NSUserCancelledError { message = error.localizedDescription }
            return
        }
        busy = true
        fraction = 0
        message = "Checking the disc…"
        Task {
            do {
                let receipt = try await library.importDisc(url) { fraction in
                    Task { @MainActor in self.fraction = fraction }
                }
                await refresh()
                if receipt.importOnly == true { message = "Imported "+receipt.title+"." }
                else { try await launch(receipt) }
            } catch { message = error.localizedDescription }
            busy = false
        }
    }
    func play(_ disc: Install) {
        guard !busy else { return }
        busy = true
        Task {
            do { try await launch(disc) } catch { message = error.localizedDescription }
            busy = false
        }
    }
    private func launch(_ disc: Install) async throws {
        let data = try await library.start(disc)
        #if HP2_NATIVE
        if disc.id != "sdk-fixture" && disc.importOnly != true {
            guard !retailRunning else { throw DiscError("The previous session is closing.") }
            #if PS2_ONDEVICE
            // The game's code is made on this device and has to be signed with the player's certificate, or iOS will not run it.
            guard PSTouchSigningCertificate.canSign || OnDevice.macSignTest else {
                PSTouchSigningCertificate.present(from: nil) { _ in }
                throw DiscError("This app makes the game's code on your device and signs it with your certificate. Add it under Signing certificate, then start the game again.")
            }
            #endif
            let iso=await library.imageURL(disc)
            // Maintainer test (Build 24): NFS_PS2_TEST_CARD=new with NFS_PS2_TEST_DRIVE=1 boots with a new, empty memory card in the
            // app's temporary folder (a new name each start; iOS clears that folder itself), so a cold boot on a device follows the
            // empty-card menus of the Mac checks. The player's own card is not opened.
            let env=ProcessInfo.processInfo.environment
            let card = env["NFS_PS2_TEST_DRIVE"]=="1" && env["NFS_PS2_TEST_CARD"]=="new"
                ? FileManager.default.temporaryDirectory.appendingPathComponent("test-card-\(UUID().uuidString).ps2")
                : data.1.appendingPathComponent("card.ps2")
            if card.path.hasPrefix(FileManager.default.temporaryDirectory.path) { NSLog("PS2DRIVE new empty test card %@", card.lastPathComponent) }
            // Cross-device saves: bring in newer saves from another device before the game opens its card, then
            // send this card out while it plays (when it has settled) and when the session ends. Test cards stay local.
            let saveSlot = "ps2.\(disc.id)", syncing = !card.path.hasPrefix(FileManager.default.temporaryDirectory.path)
            if syncing {
                stats = "Syncing saves…"
                let synced = await PSTouchSaveSync.shared.prepareAsking(slot: saveSlot, directory: data.1)
                NSLog("PSTouchSaves %@: %@", saveSlot, synced.message)
            }
            let compact = disc.compressed == true ? try Disc(iso) : nil
            buttons=0; axis=128; retailRunning=true; current=disc; message=""; stats="Booting from disc…"
            let sixty=RetailOutput.applySixtyHz(disc.serial)
            RetailOutput.applyWidescreen(disc.serial)
            do { try RetailOutput.shared.reset(pal:disc.serial.hasPrefix("SLES") && !sixty) } catch { message="Audio output: "+error.localizedDescription }
            connect()
            disableTemporal()
            RetailOutput.applyRenderer()
            RetailOutput.applyScale()
            // The guest gets its own thread: top scheduling class and a large stack,
            // outside Swift's shared task pool (which it would hold for the whole session).
            let reasonTask=Task { () -> String in
                await withCheckedContinuation { (done:CheckedContinuation<String,Never>) in
                    let thread=Thread {
                        let readSectors: HP2Read = readDiscSectors
                        #if PS2_ONDEVICE
                        // No game code in this app: the runtime translates the disc's code and keeps the result here.
                        OnDevice.setUp()
                        #endif
                        var detail=[CChar](repeating:0,count:320)
                        #if !targetEnvironment(simulator)
                        hp2_defer_display(1)
                        defer { hp2_defer_display(0) }
                        #endif
                        data.0.withUnsafeBytes { bytes in
                            _=hp2_play_reader(bytes.bindMemory(to:UInt8.self).baseAddress,bytes.count,iso.path,card.path,0,
                                { p,w,h,n in RetailOutput.shared.show(p,w,h,n) },
                                { p,frames in if let p { RetailOutput.shared.push(p,frames) } },&detail,detail.count,UInt64(disc.bytes),
                                compact.map { Unmanaged.passUnretained($0).toOpaque() },compact == nil ? nil : readSectors,disc.serial)
                        }
                        done.resume(returning:withExtendedLifetime(compact) { String(cString:detail) })
                    }
                    thread.name="PS2 EE"
                    thread.qualityOfService = .userInteractive
                    thread.stackSize=16<<20
                    thread.start()
                }
            }
            if syncing { PSTouchSaveSync.shared.watch(slot: saveSlot, directory: data.1) }
            Task {
                let reason=await reasonTask.value
                if syncing { PSTouchSaveSync.shared.stopWatching(slot: saveSlot, directory: data.1) }
                retailRunning=false
                RetailOutput.shared.close()
                if current?.id==disc.id { message=reason; stats="Session ended" }
            }
            return
        }
        #endif
        guard disc.id=="sdk-fixture" else { throw DiscError("Missing native entrypoint for this revision.") }
        elf = data.0
        save = data.1.appendingPathComponent("diagnostic.json")
        steering = 0
        if let save, FileManager.default.fileExists(atPath: save.path) {
            let state = try JSONDecoder().decode(DiagnosticSave.self, from: Data(contentsOf:save))
            steering = max(-1,min(1,state.steering))
        }
        current = disc
        presented = false
        message = ""
        draw()
        connect()
    }
    private func connect() {
        attachController()
        if controllerObserver == nil {
            controllerObserver = NotificationCenter.default.addObserver(forName: .GCControllerDidConnect,object:nil,queue:.main) { [weak self] _ in
                Task { @MainActor in self?.attachController() }
            }
        }
    }
    private func attachController() {
        for controller in GCController.controllers() {
            #if HP2_NATIVE
            #if os(iOS) || os(tvOS)
            if current != nil && current?.id != "sdk-fixture" { continue }
            #else
            if current != nil && current?.id != "sdk-fixture",let pad=controller.extendedGamepad {
                let mapping:[(GCControllerButtonInput,UInt16)]=[(pad.buttonA,0x4000),(pad.buttonB,0x2000),(pad.buttonX,0x8000),(pad.buttonY,0x1000),(pad.buttonMenu,8),(pad.dpad.up,0x10),(pad.dpad.right,0x20),(pad.dpad.down,0x40),(pad.dpad.left,0x80),(pad.rightTrigger,0x4000),(pad.leftTrigger,0x8000)]
                for (button,mask) in mapping {
                    button.pressedChangedHandler={ [weak self] _,_,held in Task { @MainActor in self?.key(mask,held) } }
                }
                pad.leftThumbstick.valueChangedHandler={ [weak self] _,x,_ in Task { @MainActor in self?.analog(x) } }
                continue
            }
            #endif
            #endif
            controller.extendedGamepad?.leftThumbstick.valueChangedHandler = { [weak self] _,x,_ in
                Task { @MainActor in
                    guard self?.current?.id == "sdk-fixture" else { return }
                    self?.move(x < -0.3 ? -1 : (x > 0.3 ? 1 : 0))
                }
            }
        }
    }
    func move(_ new: Int) {
        guard new != steering else { return }
        steering = new
        draw()
    }
    private func draw() {
        var frame = NFSFrame()
        let ok = elf.withUnsafeBytes { nfs_fixture_frame($0.bindMemory(to: UInt8.self).baseAddress,$0.count,Int32(steering),&frame) }
        if ok == 0 {
            message = withUnsafeBytes(of: &frame.error) { String(decoding: $0.prefix(while: {$0 != 0}),as: UTF8.self) }
            current = nil
            return
        }
        vertices = [frame.vertices.0,frame.vertices.1,frame.vertices.2]
        stats = "EE \(frame.eeResult) · IOP \(frame.iopResult) · VU1 \(frame.vuResult) · \(frame.dispatchMisses) misses"
    }
    private var audio: AVAudioPlayer?
    func sound() {
        do {
            let player = try AVAudioPlayer(data:DiagnosticAudio.wav())
            audio = player
            guard player.play() else { throw DiscError("The audio output could not start.") }
            message = "Playing SPU2 audio"
        } catch { message = error.localizedDescription }
    }
    func store() {
        do {
            guard let save else { return }
            try JSONEncoder().encode(DiagnosticSave(steering:steering)).write(to:save,options:.atomic)
            message = "Diagnostic saved"
        } catch { message = error.localizedDescription }
    }
    func back() {
        #if HP2_NATIVE
        if current != nil && current?.id != "sdk-fixture" { hp2_stop(); RetailOutput.shared.setPaused(false) }
        #endif
        current = nil
        elf.removeAll()
        message = "Choose an installed disc or import another ISO."
    }
}

struct LibraryView: View {
    @StateObject private var player = Player()
    @AppStorage("temporalUpscaling") private var temporal = true
    @AppStorage("internalScale") private var scale = 2
    @AppStorage("ps2Output") private var output = 0
    @AppStorage("ps2SixtyHz") private var sixty = false
    @State private var picking = false
    @State private var pickingFolder = false
    @ObservedObject private var storage = GameStorage.shared
    #if (os(iOS) || os(tvOS)) && HP2_NATIVE
    @ObservedObject private var settingsMenu = SettingsMenu.shared
    #endif
    var body: some View {
        Group {
            #if (os(iOS) || os(tvOS)) && HP2_NATIVE
            if player.current != nil && player.current?.id != "sdk-fixture" { MobileGame(player:player) }
            else { libraryContent }
            #else
            libraryContent
            #endif
        }
        .task {
            #if (os(iOS) || os(tvOS)) && HP2_NATIVE
            PS2Settings.register(player: player)
            #endif
            await player.refresh()
            if ProcessInfo.processInfo.arguments.contains("--verify-library") {
                do { try await player.library.verifyInstalledImages() }
                catch { player.message = error.localizedDescription }
            }
            #if os(iOS) || os(tvOS)
            if ProcessInfo.processInfo.environment["NFS_PS2_TEST_DRIVE"]=="1",player.current==nil,!player.busy {
                let selected=ProcessInfo.processInfo.environment["NFS_PS2_TEST_REVISION"] ?? "hp2-us-v100"
                if let disc=player.installed.first(where:{$0.id==selected}) { player.play(disc) }
                else {
                    let name=ProcessInfo.processInfo.environment["NFS_PS2_TEST_IMAGE"] ?? "Owner.iso"
                    let url=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent(name)
                    if FileManager.default.fileExists(atPath:url.path) { player.pick(.success(url)) }
                }
            }
            #else
            // Maintainer test (25 Nov, Mac 120 Hz pacing check): NFS_PS2_TEST_DRIVE=1 starts the installed disc
            // NFS_PS2_TEST_REVISION at launch, as on iOS (no pad script on the Mac). Off by default.
            if ProcessInfo.processInfo.environment["NFS_PS2_TEST_DRIVE"]=="1",player.current==nil,!player.busy {
                let selected=ProcessInfo.processInfo.environment["NFS_PS2_TEST_REVISION"] ?? "hp2-us-v100"
                if let disc=player.installed.first(where:{$0.id==selected}) { player.play(disc) }
            }
            #endif
        }
        .onOpenURL { url in if url.isFileURL { player.pick(.success(url)) } }
        #if os(iOS)
        .background(DiscPicker(showing:$picking,folder:pickingFolder,result:player.pick).frame(width:0,height:0))
        #elseif os(macOS)
        .fileImporter(isPresented:$picking,allowedContentTypes:pickingFolder ? [.folder] : [.data],onCompletion:player.pick)
        #endif
    }
    @ViewBuilder private var libraryContent: some View {
        if player.current == nil {
            ConsoleLauncher(.ps2, items: entries, message: player.message,
                            progress: player.busy ? player.fraction : nil, busy: picking || player.busy)
        } else { gameDetails }
    }

    private var entries: [LauncherItem] {
        let discs = player.library.root.appendingPathComponent("Discs")
        var rows = player.installed.map { disc in
            (disc.importOnly == true
                ? LauncherItem(disc.imageSHA256, disc.title, detail: "Disc imported · Native gameplay in development")
                : LauncherItem(disc.imageSHA256, "Play " + disc.title, detail: disc.serial + (disc.preview == true ? " · Preview" : ""), playable: true) { player.play(disc) })
                .picture(from: discs.appendingPathComponent(disc.imageSHA256))
        }
        #if !os(tvOS)  // tvOS has no document picker: discs come in another way (not built yet)
        rows.append(LauncherItem("image", "Choose disc image", icon: "opticaldiscdrive") { pickingFolder = false; picking = true })
        rows.append(LauncherItem("folder", "Choose extracted folder", icon: "folder") { pickingFolder = true; picking = true })
        #endif
        #if HP2_NATIVE && (os(iOS) || os(tvOS))
        // Picture settings, 60 Hz, performance stats and touch controls; the game menu shows the same list.
        rows += LauncherItem.settings(title: nil, inGame: false)
        if let row = LauncherItem.syncSavesFolder { rows.append(row) }  // saves on other devices
        #if PS2_ONDEVICE
        rows.append(LauncherItem("signing-certificate", "Signing certificate", detail: PSTouchSigningCertificate.statusText,
                                 icon: "checkmark.seal", group: "System") {
            PSTouchSigningCertificate.present(from: nil) { _ in Task { await player.refresh() } }
        })
        #endif
        #elseif HP2_NATIVE
        rows.append(LauncherItem("scale", "Render resolution", detail: RetailOutput.renderName(scale)
                                 + (RetailOutput.activeScale > 0 && RetailOutput.activeScale != scale ? " · after the app restarts" : ""),
                                 icon: "arrow.up.left.and.arrow.down.right", group: "System") {
            let list = RetailOutput.renderChoices
            scale = list[((list.firstIndex(of: scale) ?? -1) + 1) % list.count]
        })
        if DiscSpatialScaler.supported {
            rows.append(LauncherItem("temporal", "MetalFX", detail: temporal ? "Spatial" : "Off", icon: "wand.and.stars", group: "System") { temporal.toggle() })
            if temporal {
                rows.append(LauncherItem("output", "Output resolution", detail: RetailOutput.outputName(output), icon: "display", group: "System") {
                    let list = RetailOutput.outputChoices
                    output = list[((list.firstIndex(of: output) ?? -1) + 1) % list.count]
                })
            }
        }
        // 60 Hz for Europe discs with a known 60 Hz mode (Most Wanted). Saved, used from the next game start.
        if player.installed.contains(where: { RetailOutput.sixtyHzDisc($0.serial) }) {
            rows.append(LauncherItem("sixty", "60 Hz (Europe discs)", detail: sixty ? "On (60 a second, like the USA game)" : "Off (50 a second, as the disc)",
                                     icon: "speedometer", group: "System") { sixty.toggle() })
        }
        #endif
        // Each disc's size and a Delete button (asks first; memory cards stay).
        rows += storage.rows(for: player.storedGames, freeSpaceAt: player.library.root) { _ in Task { await player.refresh() } }
        return rows
    }

    private var gameDetails: some View {
        ScrollView {
            VStack(alignment: .leading,spacing:16) {
                if let current = player.current {
                    Button("Library") { player.back() }.buttonStyle(.borderless)
                    Text(current.title).font(.title.bold())
                    if current.id=="sdk-fixture" {
                    Screen(vertices:player.vertices) { error in
                        if let error { player.message = error }
                        else if !player.presented { player.presented = true }
                    }.aspectRatio(16/9,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:10))
                    Text(player.stats).font(.footnote.monospacedDigit())
                    Text("Steering \(player.steering) · \(player.presented ? "Metal frame presented" : "Drawing")")
                        .font(.footnote).accessibilityIdentifier("frameState")
                    Button("Test sound") { player.sound() }.buttonStyle(.bordered)
                    HStack {
                        Button("Left") { player.move(-1) }
                        #if !os(tvOS)
                            .keyboardShortcut(.leftArrow,modifiers:[])
                        #endif
                        Button("Center") { player.move(0) }
                        Button("Right") { player.move(1) }
                        #if !os(tvOS)
                            .keyboardShortcut(.rightArrow,modifiers:[])
                        #endif
                        Spacer()
                        Button("Save") { player.store() }.buttonStyle(.borderedProminent)
                    }.buttonStyle(.bordered)
                    }
                    #if os(macOS) && HP2_NATIVE
                    if current.id != "sdk-fixture" {
                        DiscScreen { player.message=$0 }.modifier(GamePictureShape())
                        HStack { PadKey(label:"Left") { player.key(0x80,$0); player.analog($0 ? -1:0) }; PadKey(label:"Right") { player.key(0x20,$0); player.analog($0 ? 1:0) }
                            PadKey(label:"Brake □") { player.key(0x8000,$0) }; PadKey(label:"Gas ×") { player.key(0x4000,$0) } }
                        HStack { PadKey(label:"Up") { player.key(0x10,$0) }; PadKey(label:"Down") { player.key(0x40,$0) }
                            PadKey(label:"Back △") { player.key(0x1000,$0) } }
                        HStack { PadKey(label:"Help ○") { player.key(0x2000,$0) }
                            PadKey(label:"Start") { player.key(8,$0) } }
                        TimelineView(.periodic(from:.now,by:1)) { _ in
                            if let f=RetailOutput.shared.picture() {
                                Text("Guest frame \(f.number)").font(.caption.monospacedDigit()).accessibilityIdentifier("guestFrame")
                            } else { Text(player.stats).font(.caption) }
                        }
                    }
                    #endif
                }
                if !player.message.isEmpty {
                    Text(player.message).font(.callout).foregroundStyle(.secondary)
                    #if !os(tvOS)
                        .textSelection(.enabled)
                    #endif
                }
            }.frame(maxWidth:560,alignment:.leading).padding(24).frame(maxWidth:.infinity)
        }
    }
}

@main
struct NFSApp: App {
    init() {
        let d = UserDefaults.standard
        // Build 29: the 60 Hz row (Europe discs) is on by default on iPad. Its 120 Hz screen cannot show 50 pictures a
        // second evenly (2 of every 5 stay 25 ms, 3 stay 16.7 ms); 60 is even there.
        // Build 31: on by default on iPhone too. Build 30 on the iPhone 16 Pro, 2x, 60 Hz, link 60: MW pursuit 60.0 fields/s
        // for 3 min, 0 sound gaps; MW race held 60 until about 9 min (about 100 s at "serious" heat), then 52-56 for a few s.
        // Only the default changes: a saved choice (the row was tapped) still wins over a registered default.
        #if os(iOS) || os(tvOS)
        let sixtyDefault = true
        // Widescreen (the game's own option, Most Wanted, Underground 2, Carbon, Undercover): on by default on iPhone, whose screen is wider
        // than 16:9; off on iPad, whose screen is near 4:3. A saved choice wins, as for 60 Hz.
        let wideDefault = UIDevice.current.userInterfaceIdiom == .phone
        #else
        let sixtyDefault = false
        let wideDefault = false
        #endif
        d.register(defaults:["temporalUpscaling":true,"internalScale":2,"ps2Output":0,"ps2SixtyHz":sixtyDefault,
                             "ps2Widescreen":wideDefault])
        // Test only: NFS_PS2_TEST_WIDESCREEN=0 or 1 saves that Widescreen choice first.
        if let t = ProcessInfo.processInfo.environment["NFS_PS2_TEST_WIDESCREEN"] { d.set(t == "1",forKey:"ps2Widescreen") }
        NSLog("[settings] 60 Hz default %@, saved %@", sixtyDefault ? "on" : "off",
              d.persistentDomain(forName:Bundle.main.bundleIdentifier ?? "")?["ps2SixtyHz"].map { "\($0)" } ?? "none")
        // Test only: NFS_PS2_TEST_STORED_SCALE=N saves Render N first, as an older build could have left it.
        if let t = ProcessInfo.processInfo.environment["NFS_PS2_TEST_STORED_SCALE"], let v = Int(t) { d.set(v,forKey:"internalScale") }
        // Build 20: 2x is the default. A saved 1x moves to 2x once; a later 1x choice is kept.
        if !d.bool(forKey:"ps2RenderDefault2") {
            if d.object(forKey:"internalScale") != nil && d.integer(forKey:"internalScale") == 1 { d.set(2,forKey:"internalScale") }
            d.set(true,forKey:"ps2RenderDefault2")
        }
        // The menu offers Render 1x-3x. 19g kept GS scale 1x-4x under the same name, so a saved 4 (or anything
        // else outside 1-3) moves to the 2x default.
        let saved = d.integer(forKey:"internalScale")
        if saved < 1 || saved > 3 {
            d.set(2,forKey:"internalScale")
            NSLog("[settings] saved Render %d is not a menu choice (1x-3x), now 2x", saved)
        }
    }
    #if os(iOS) && HP2_NATIVE
    @UIApplicationDelegateAdaptor(GameOrientation.self) var orientation
    #endif
    var body: some Scene {
        WindowGroup {
            LibraryView()
            #if os(macOS)
                .frame(minWidth:510,minHeight:450)
            #endif
        }
    }
}
