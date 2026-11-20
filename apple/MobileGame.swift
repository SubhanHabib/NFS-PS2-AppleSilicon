#if os(iOS) && HP2_NATIVE
import GameController
import SwiftUI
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

private struct MobileTouchPad: UIViewRepresentable {
    let hidden: Bool
    let menu: () -> Void

    func makeUIView(context: Context) -> UIView { nfs_make_touch_pad(menu) }
    func updateUIView(_ pad: UIView, context: Context) {
        if pad.isHidden != hidden { pad.isHidden = hidden }
    }
    static func dismantleUIView(_ view: UIView, coordinator: ()) { view.isHidden = true }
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
    private var hideTouchControls: Bool {
        switch ProcessInfo.processInfo.environment["TOUCH_PAD"] {
        case "0": return true
        case "1": return false
        default: return hardware.connected
        }
    }
    private func connect() { hardware.attach { menu = true } }

    var body: some View {
        ZStack {
            Color.black
            DiscScreen { player.message = $0 }
                .aspectRatio(4/3,contentMode:.fit)
            MobileTouchPad(hidden: hideTouchControls || menu || phase != .active) { menu = true }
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
            GameOrientation.set(.landscape)
            connect()
        }
        .onDisappear {
            hardware.detach()
            GameOrientation.set(.all)
        }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in connect() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in connect() }
        .onChange(of: phase) { hardware.suspended = $0 != .active || menu }
        .onChange(of: menu) { hardware.suspended = $0 || phase != .active }
        .alert(player.current?.title ?? "Hot Pursuit 2",isPresented: $menu) {
            Button("Return to game",role:.cancel) {}
            Button("Library") { player.back() }
        } message: {
            if !player.message.isEmpty { Text(player.message) }
        }
    }
}
#endif
