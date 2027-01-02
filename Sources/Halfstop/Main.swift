import AppKit
import Carbon.HIToolbox
import HalfstopCore
import SwiftUI

@main enum Main {
    static func main() {
        #if DEBUG
        if PanelPicture.writeIfAsked() { return }
        #endif
        HalfstopApp.main()
    }
}

struct HalfstopApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra("Halfstop", systemImage: "lightbulb") {
            PanelView(model: delegate.model)
                .background(WindowWatcher(opened: delegate.model.controller.panelOpened,
                                          closed: delegate.model.controller.panelClosed,
                                          escaped: MenuBarPanel.close))
        }
        .menuBarExtraStyle(.window)
    }
}

/// Hands the library's panel, and its window for measuring, to SwiftUI.
@MainActor @Observable final class PanelModel {
    let controller: LightController
    private(set) var panel: PanelState
    private(set) var measuring: MeasuringState?

    init(_ controller: LightController) {
        self.controller = controller
        panel = controller.panel
        measuring = controller.measuringWindow
        controller.onChange = { [weak self] in self?.panel = $0 }
        controller.onMeasuringChange = { [weak self] in self?.measuring = $0 }
    }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
    let model: PanelModel
    private let isSimulated: Bool
    private var sleepWatch: SleepWatch?

    override init() {
        let scheduler = MainScheduler()
        let simulation = Simulation.fromCommandLine()
        let pretended = simulation.map { _ in Simulation.cameras() }
        let lights = Simulation.lights(), window = MeasuringWindow()
        isSimulated = simulation != nil
        model = PanelModel(LightController(
            radio: simulation?.radio(scheduler, lights) ?? BluetoothRadio(),
            cameras: pretended ?? CameraWatch(),
            pictures: pretended.flatMap { simulation?.pictures(scheduler, lights, $0) } ?? CameraPictures(),
            login: simulation?.login() ?? SystemLoginItem(),
            scheduler: scheduler,
            store: simulation?.store() ?? SettingsFile(),
            isSimulated: simulation != nil,
            openPage: { $0 == .openMeasuring ? window.show() : SystemSettings.open($0) },
            quit: { NSApplication.shared.terminate(nil) },
            pretendCall: pretended.map { cameras in { cameras.use(!cameras.list[0].isInUse) } }))
        window.model = model
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Info.plist says the same; this covers a run without the bundle.
        NSApplication.shared.setActivationPolicy(.accessory)
        // Otherwise macOS opens it after login if it was open at logout, also for a user who has not chosen that.
        NSApplication.shared.disableRelaunchOnLogin()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let controller = model.controller
        if !isSimulated { sleepWatch = SleepWatch(controller) }
        controller.hasShortcut = PanelShortcut.register {
            if !controller.isQuitting { MenuBarPanel.toggle() }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        var isDone = false
        var isWaiting = false
        model.controller.prepareToQuit {
            isDone = true
            if isWaiting { sender.reply(toApplicationShouldTerminate: true) }
        }
        isWaiting = !isDone
        return isDone ? .terminateNow : .terminateLater
    }
}

/// Tells when the panel's window appears and disappears, and when Escape is pressed in it. SwiftUI's own `onAppear` is
/// not called for every opening, and its `onExitCommand` only while a control has the keyboard.
struct WindowWatcher: NSViewRepresentable {
    let opened: () -> Void
    let closed: () -> Void
    let escaped: () -> Void

    func makeNSView(context: Context) -> NSView { Watcher(opened: opened, closed: closed, escaped: escaped) }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Watcher: NSView {
        private let opened: () -> Void
        private let closed: () -> Void
        private let escaped: () -> Void
        private var observation: NSKeyValueObservation?
        private var notifications: [any NSObjectProtocol] = []

        init(opened: @escaping () -> Void, closed: @escaping () -> Void, escaped: @escaping () -> Void) {
            self.opened = opened
            self.closed = closed
            self.escaped = escaped
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        /// The window offers Escape to the views in it whichever of them has the keyboard, also when none has. While letters
        /// are being composed in a name, as in Japanese, Escape belongs to them.
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            let isComposing = (window?.firstResponder as? NSTextView)?.hasMarkedText() ?? false
            guard event.keyCode == UInt16(kVK_Escape), modifiers.isEmpty, !isComposing else {
                return super.performKeyEquivalent(with: event)
            }
            escaped()
            return true
        }

        /// Several signs lead to one question, whether the window is visible. Told again that it is, the library only asks
        /// for the login item again, which the user may have changed in System Settings meanwhile.
        override func viewDidMoveToWindow() {
            notifications.forEach(NotificationCenter.default.removeObserver)
            notifications = []
            observation = window?.observe(\.isVisible, options: [.initial, .new]) { [weak self] _, _ in self?.reportSoon() }
            guard let window else { return closed() }
            for sign in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                         NSWindow.didChangeOcclusionStateNotification] {
                notifications.append(NotificationCenter.default.addObserver(forName: sign, object: window, queue: nil) {
                    [weak self] _ in self?.reportSoon()
                })
            }
        }

        /// After the current event, so that a view being drawn is not changed meanwhile.
        nonisolated private func reportSoon() {
            DispatchQueue.main.async { [weak self] in self?.report() }
        }

        private func report() {
            if window?.isVisible == true { opened() } else { closed() }
        }
    }
}
