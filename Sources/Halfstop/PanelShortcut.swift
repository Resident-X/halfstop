import AppKit
import Carbon.HIToolbox

/// Control-Shift-Command-L, in any application. macOS reports this one combination and no other key, so it needs no
/// permission.
@MainActor enum PanelShortcut {
    private static var pressed: () -> Void = {}

    /// Says whether macOS accepted the shortcut. It lasts until the application ends.
    static func register(_ pressed: @escaping () -> Void) -> Bool {
        self.pressed = pressed
        var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let handled = InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { PanelShortcut.pressed() }
            return noErr
        }, 1, &event, nil, nil)
        guard handled == noErr else { return false }
        var key: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x4853_5450, id: 1)  // "HSTP"
        return RegisterEventHotKey(UInt32(kVK_ANSI_L), UInt32(controlKey | shiftKey | cmdKey), id,
                                   GetApplicationEventTarget(), 0, &key) == noErr
    }
}

/// The panel that a click on the menu bar icon opens. SwiftUI has no way to open or close it, so its icon is clicked
/// here. Where the icon or the panel is not found, nothing happens.
@MainActor enum MenuBarPanel {
    static func toggle() {
        guard let icon else { return }
        let wasOpen = openWindow != nil
        icon.performClick(nil)
        // Without this the panel opens and the keyboard stays with the other application.
        if !wasOpen { openWindow?.makeKey() }
    }

    static func close() {
        if openWindow != nil { icon?.performClick(nil) }
    }

    private static var icon: NSStatusBarButton? {
        NSApplication.shared.windows.lazy.compactMap { $0.contentView.flatMap(button) }.first
    }

    private static func button(in view: NSView) -> NSStatusBarButton? {
        view as? NSStatusBarButton ?? view.subviews.lazy.compactMap(button).first
    }

    private static var openWindow: NSWindow? {
        NSApplication.shared.windows.first { $0.isVisible && $0.className.contains("MenuBarExtraWindow") }
    }
}
