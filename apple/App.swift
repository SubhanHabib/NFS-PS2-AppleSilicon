import AVFAudio
import Foundation
import GameController
import SwiftUI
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
            let iso=await library.imageURL(disc),card=data.1.appendingPathComponent("card.ps2")
            let compact = disc.compressed == true ? try Disc(iso) : nil
            buttons=0; axis=128; retailRunning=true; current=disc; message=""; stats="Booting from disc…"
            do { try RetailOutput.shared.reset(pal:disc.serial.hasPrefix("SLES")) } catch { message="Audio output: "+error.localizedDescription }
            connect()
            disableTemporal()
            let worker=Task.detached(priority:.userInitiated) { () -> String in
                let readSectors: HP2Read = readDiscSectors
                var detail=[CChar](repeating:0,count:320)
                data.0.withUnsafeBytes { bytes in
                    _=hp2_play_reader(bytes.bindMemory(to:UInt8.self).baseAddress,bytes.count,iso.path,card.path,0,
                        { p,w,h,n in if let p { RetailOutput.shared.show(p,w,h,n) } },
                        { p,frames in if let p { RetailOutput.shared.push(p,frames) } },&detail,detail.count,UInt64(disc.bytes),
                        compact.map { Unmanaged.passUnretained($0).toOpaque() },compact == nil ? nil : readSectors,disc.serial)
                }
                return withExtendedLifetime(compact) { String(cString:detail) }
            }
            Task {
                let reason=await worker.value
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
            #if os(iOS)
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
        if current != nil && current?.id != "sdk-fixture" { hp2_stop() }
        #endif
        current = nil
        elf.removeAll()
        message = "Choose an installed disc or import another ISO."
    }
}

struct LibraryView: View {
    @StateObject private var player = Player()
    @AppStorage("temporalUpscaling") private var temporal = false
    @State private var picking = false
    @State private var pickingFolder = false
    var body: some View {
        Group {
            #if os(iOS) && HP2_NATIVE
            if player.current != nil && player.current?.id != "sdk-fixture" { MobileGame(player:player) }
            else { libraryContent }
            #else
            libraryContent
            #endif
        }
        .task {
            await player.refresh()
            if ProcessInfo.processInfo.arguments.contains("--verify-library") {
                do { try await player.library.verifyInstalledImages() }
                catch { player.message = error.localizedDescription }
            }
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.environment["NFS_PS2_TEST_DRIVE"]=="1",player.current==nil,!player.busy {
                let selected=ProcessInfo.processInfo.environment["NFS_PS2_TEST_REVISION"] ?? "hp2-us-v100"
                if let disc=player.installed.first(where:{$0.id==selected}) { player.play(disc) }
                else {
                    let name=ProcessInfo.processInfo.environment["NFS_PS2_TEST_IMAGE"] ?? "Owner.iso"
                    let url=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent(name)
                    if FileManager.default.fileExists(atPath:url.path) { player.pick(.success(url)) }
                }
            }
            #endif
        }
        .onOpenURL { url in if url.isFileURL { player.pick(.success(url)) } }
        #if os(iOS)
        .background(DiscPicker(showing:$picking,folder:pickingFolder,result:player.pick).frame(width:0,height:0))
        #else
        .fileImporter(isPresented:$picking,allowedContentTypes:pickingFolder ? [.folder] : [.data],onCompletion:player.pick)
        #endif
    }
    private var libraryContent: some View {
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
                        Button("Left") { player.move(-1) }.keyboardShortcut(.leftArrow,modifiers:[])
                        Button("Center") { player.move(0) }
                        Button("Right") { player.move(1) }.keyboardShortcut(.rightArrow,modifiers:[])
                        Spacer()
                        Button("Save") { player.store() }.buttonStyle(.borderedProminent)
                    }.buttonStyle(.bordered)
                    }
                    #if os(macOS) && HP2_NATIVE
                    if current.id != "sdk-fixture" {
                        DiscScreen { player.message=$0 }.aspectRatio(4/3,contentMode:.fit)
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
                } else {
                    Text("NFS PS2 Recomps").font(.largeTitle.bold())
                    if !player.installed.isEmpty {
                        ForEach(player.installed,id:\.imageSHA256) { disc in
                            if disc.importOnly == true {
                                VStack(alignment:.leading,spacing:3) {
                                    Text(disc.title).font(.headline)
                                    Text("Disc imported · Native gameplay in development").font(.caption).foregroundStyle(.secondary)
                                }.accessibilityElement(children:.combine)
                            } else {
                            Button { player.play(disc) } label: {
                                VStack(alignment:.leading) {
                                    Text("Play \(disc.title)").font(.headline)
                                    Text(disc.preview == true ? disc.serial+" · Startup preview" : disc.serial).font(.caption.monospaced()).foregroundStyle(.secondary)
                                }
                            }.buttonStyle(.bordered).disabled(player.busy)
                            }
                        }
                    }
                    Button("Choose disc image") { pickingFolder = false; picking = true }
                        .buttonStyle(.borderedProminent).disabled(player.busy)
                    Button("Choose extracted folder") { pickingFolder = true; picking = true }.disabled(player.busy)
                    #if HP2_NATIVE
                    if DiscTemporalScaler.supported {
                        Toggle("MetalFX Temporal upscaling",isOn:$temporal).toggleStyle(.switch)

                    }
                    #endif
                    if player.busy { ProgressView(value:player.fraction) }
                }
                if !player.message.isEmpty { Text(player.message).font(.callout).foregroundStyle(.secondary).textSelection(.enabled) }
            }.frame(maxWidth:560,alignment:.leading).padding(24).frame(maxWidth:.infinity)
        }
    }
}

@main
struct NFSApp: App {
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
