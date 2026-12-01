#if os(iOS) && HP2_NATIVE
import GameController
import SwiftUI
import RecompLauncherUI
import RecompGamepadUI
import RecompGamepadCore
import UIKit

final class GameOrientation: NSObject, UIApplicationDelegate {
    static var allowed: UIInterfaceOrientationMask = .all
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.allowed
    }
    @MainActor static func set(_ mask: UIInterfaceOrientationMask) {
        allowed = mask
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            if !mask.contains(.portrait) {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask))
            }
        }
    }
}

@MainActor
private final class HardwarePad: ObservableObject {
    @Published private(set) var connected = false
    private var gamepad: GCExtendedGamepad?
    var suspended = false {
        didSet { publish() }
    }
    func attach(menu: @escaping () -> Void) {
        detach()
        guard let pad = GCController.controllers().compactMap(\.extendedGamepad).first else { return }
        gamepad = pad
        connected = true
        pad.controller?.handlerQueue = .main
        pad.leftThumbstick.valueChangedHandler = nil
        pad.valueChangedHandler = { [weak self] _, _ in
            Task { @MainActor in self?.publish() }
        }
        pad.buttonHome?.pressedChangedHandler = { _, _, pressed in
            if pressed { Task { @MainActor in menu() } }
        }
        publish()
    }
    func detach() {
        gamepad?.valueChangedHandler = nil
        gamepad?.buttonHome?.pressedChangedHandler = nil
        gamepad = nil
        connected = false
        publish()
    }
    private func publish() {
        guard let pad = gamepad, !suspended else {
            hp2_controller_input(0,128,128,128,128)
            return
        }
        let mapping: [(GCControllerButtonInput?, UInt16)] = [
            (pad.buttonOptions,1),(pad.leftThumbstickButton,2),(pad.rightThumbstickButton,4),(pad.buttonMenu,8),
            (pad.dpad.up,0x10),(pad.dpad.right,0x20),(pad.dpad.down,0x40),(pad.dpad.left,0x80),
            (pad.leftTrigger,0x100),(pad.rightTrigger,0x200),(pad.leftShoulder,0x400),(pad.rightShoulder,0x800),
            (pad.buttonY,0x1000),(pad.buttonB,0x2000),(pad.buttonA,0x4000),(pad.buttonX,0x8000)
        ]
        var buttons: UInt16 = 0
        for (key, mask) in mapping where key?.isPressed == true { buttons |= mask }
        func axis(_ value: Float) -> UInt8 { UInt8(clamping: Int((128 + value * 127.5).rounded())) }
        hp2_controller_input(buttons,axis(pad.leftThumbstick.xAxis.value),axis(-pad.leftThumbstick.yAxis.value),
                             axis(pad.rightThumbstick.xAxis.value),axis(-pad.rightThumbstick.yAxis.value))
    }
}

struct MobileGame: View {
    @ObservedObject var player: Player
    @Environment(\.scenePhase) private var phase
    @StateObject private var hardware = HardwarePad()
    @State private var menu = false
    @AppStorage("internalScale") private var scale = 2
    @AppStorage("temporalUpscaling") private var metalFX = true
    @AppStorage("ps2Output") private var output = 0
    @AppStorage("ps2SixtyHz") private var sixty = false
    @AppStorage(PerformanceStats.settingKey) private var showStats = false
    @ObservedObject private var touchLayouts = TouchLayouts.shared
    // NFS_PERF_STATS=1 (tests): show the stats without changing the saved setting.
    private static let forceStats = ProcessInfo.processInfo.environment["NFS_PERF_STATS"] == "1"
    // The disc serial picks the saved touch layout and the racing controls.
    private var serial: String? { player.current?.serial }
    private var scaleText: String {
        let now = RetailOutput.renderName(scale)
        let running = RetailOutput.activeScale
        return running > 0 && running != scale ? now + " · after the app restarts (now \(running)×)" : now
    }
    private func next(_ list: [Int], after value: Int) -> Int { list[((list.firstIndex(of: value) ?? -1) + 1) % list.count] }
    // The Picture choices in the game menu. The test plan below uses the same three.
    private func nextScale() { scale = next(RetailOutput.renderChoices, after: scale) }
    private func toggleMetalFX() { if DiscSpatialScaler.supported { metalFX.toggle() } }
    private func nextOutput() { output = next(RetailOutput.outputChoices, after: output) }
    // 60 Hz: only for a Europe disc with a known 60 Hz mode. Saved now, used from the next game start.
    private var sixtyDisc: Bool { player.current.map { RetailOutput.sixtyHzDisc($0.serial) } ?? false }
    private var sixtyText: String {
        let now = sixty ? "On (60 a second, like the USA game)" : "Off (50 a second, as the disc)"
        return sixty != RetailOutput.activeSixty ? now + " · from the next game start" : now
    }
    // Test only: NFS_PS2_TEST_MENU="SECONDS:STEP,..." works the game menu at those seconds after the game shows.
    // Steps: open, close, scale, metalfx, output, sixty, reset (2x, MetalFX on, full screen, 60 Hz off). Each is logged as
    // "[menu-test]" so a screen capture can follow it.
    private func runMenuTest() async {
        guard let plan = ProcessInfo.processInfo.environment["NFS_PS2_TEST_MENU"] else { return }
        let start = Date()
        for item in plan.split(separator: ",") {
            let parts = item.split(separator: ":")
            guard parts.count == 2, let at = Double(parts[0]) else { continue }
            let wait = at - Date().timeIntervalSince(start)
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            switch parts[1] {
            case "open": menu = true
            case "close": menu = false
            case "scale": nextScale()
            case "metalfx": toggleMetalFX()
            case "output": nextOutput()
            case "sixty": sixty.toggle()
            case "reset": scale = 2; metalFX = true; output = 0; sixty = false
            default: continue
            }
            NSLog("[menu-test] t=%.1f step=%@ menu=%d render=%d metalfx=%d output=%d running=%d sixty=%d sixty-running=%d",
                  Date().timeIntervalSince(start), String(parts[1]), menu ? 1 : 0, scale, metalFX ? 1 : 0, output,
                  RetailOutput.activeScale, sixty ? 1 : 0, RetailOutput.activeSixty ? 1 : 0)
        }
    }
    private func hideTouchControls(separate: Bool) -> Bool {
        switch ProcessInfo.processInfo.environment["TOUCH_PAD"] {
        case "0": return true
        case "1": return false
        default: return !separate && hardware.connected
        }
    }

    private func connect() { hardware.attach { menu = true } }
    // Hold the game (and its sound and drawing) while the menu is open or the app is not in front.
    // Pass the new values: inside onChange the view's own properties can still hold the old ones,
    // which left the game paused at launch when the scene became active.
    private func holdGuest(menu: Bool, phase: ScenePhase) { RetailOutput.shared.setPaused(menu || phase != .active) }

    var body: some View {
        ZStack {
            GameControllerSurface {
                DiscScreen { player.message = $0 }
                    .aspectRatio(4/3, contentMode: .fit)
            } controls: { separate in
                TouchController(separatePanel: separate,
                                inactive: hideTouchControls(separate: separate) || menu || phase != .active,
                                labels: ["Triangle": "Back △", "Circle": "Help ○", "Cross": "Gas ×", "Square": "Brake □"],
                                layout: touchLayouts.layout(for: serial), title: serial,
                                onInput: { buttons, lx, ly, rx, ry in
                    hp2_touch_input(RGPPlayStationButtons(buttons), RGPPlayStationAxis(lx), RGPPlayStationAxis(ly),
                                    RGPPlayStationAxis(rx), RGPPlayStationAxis(ry))
                }) { menu = true }
            }
            if player.stats == "Session ended" {
                VStack {
                    Text(player.message)
                    Button("Library") { player.back() }
                }.padding().background(.regularMaterial)
            }
        }
        .ignoresSafeArea()
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            // A game controller does not count as touching the screen: keep the device awake while playing.
            UIApplication.shared.isIdleTimerDisabled = true
            if UIDevice.current.userInterfaceIdiom == .pad { GameOrientation.set(.landscape) }
            connect()
        }
        .task { await runMenuTest() }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            hardware.detach()
            GameOrientation.set(.all)
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in connect() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in connect() }
        // Belt and braces: when the app is truly in front, the game runs unless the menu is open.
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            hardware.suspended = menu; holdGuest(menu: menu, phase: .active)
        }
        .onChange(of: phase) { hardware.suspended = $0 != .active || menu; holdGuest(menu: menu, phase: $0) }
        .onChange(of: menu) { hardware.suspended = $0 || phase != .active; holdGuest(menu: $0, phase: phase) }
        .overlay {
            if showStats || Self.forceStats { PerformanceStats().allowsHitTesting(false) }
        }
        .overlay {
            if menu {
                ConsoleLauncher(.ps2, title: player.current?.title ?? "Game", items: [
                    LauncherItem("resume", "Return to game", icon: "play.fill") { menu = false },
                    LauncherItem("scale", "Render resolution", detail: scaleText, icon: "arrow.up.left.and.arrow.down.right") {
                        nextScale()
                    },
                    LauncherItem("metalfx", "MetalFX", detail: DiscSpatialScaler.supported ? (metalFX ? "Spatial" : "Off") : "Not on this device",
                                 icon: "wand.and.stars") { toggleMetalFX() }
                ] + (DiscSpatialScaler.supported && metalFX ? [
                    LauncherItem("output", "Output resolution", detail: RetailOutput.outputName(output), icon: "display") {
                        nextOutput()
                    }
                ] : []) + (sixtyDisc ? [
                    LauncherItem("sixty", "60 Hz", detail: sixtyText, icon: "speedometer") { sixty.toggle() }
                ] : []) + [
                    LauncherItem("stats", "Performance stats", detail: showStats ? "On (top-left corner)" : "Off",
                                 icon: "chart.bar.xaxis") { showStats.toggle() }
                ] + (serial.map { serial in [
                    LauncherItem("touch", "Touch controls", detail: touchLayouts.detail(for: serial),
                                 icon: "gamecontroller") { touchLayouts.cycle(title: serial) }
                ] } ?? []) + [
                    LauncherItem("library", "Library", icon: "rectangle.stack") { menu = false; player.back() }
                ], message: player.message, menu: true)
            }
        }
    }
}
#endif
