import AppKit
import HalfstopCore

/// Real time.
@MainActor final class MainScheduler: Scheduler {
    private final class Item: Cancellable {
        let work: DispatchWorkItem
        init(_ work: DispatchWorkItem) { self.work = work }
        func cancel() { work.cancel() }
    }

    func after(_ seconds: Double, _ action: @escaping @MainActor () -> Void) -> any Cancellable {
        let work = DispatchWorkItem { MainActor.assumeIsolated(action) }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
        return Item(work)
    }
}

/// Keeps the settings in a file in the application's own folder.
@MainActor final class SettingsFile: SettingsStore {
    nonisolated static let folder = URL.applicationSupportDirectory.appending(path: "Halfstop")
    private let file: URL

    init(name: String = "settings.json", folder: URL = SettingsFile.folder) {
        file = folder.appending(path: name)
    }

    func read() throws -> [UInt8]? {
        do {
            return [UInt8](try Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    func write(_ bytes: [UInt8]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(bytes).write(to: file, options: .atomic)
    }

    func setAside() throws {
        let name = file.deletingPathExtension().lastPathComponent
        for number in 1... {
            let other = file.deletingLastPathComponent().appending(path: "\(name) (unreadable \(number)).json")
            if FileManager.default.fileExists(atPath: other.path) { continue }
            return try FileManager.default.moveItem(at: file, to: other)
        }
    }
}

enum SystemSettings {
    @MainActor static func open(_ action: PanelAction) {
        let page = switch action {
        case .openBluetoothPrivacy: "com.apple.preference.security?Privacy_Bluetooth"
        case .openCameraPrivacy: "com.apple.preference.security?Privacy_Camera"
        case .openLoginItems: "com.apple.LoginItems-Settings.extension"
        default: "com.apple.BluetoothSettings"
        }
        if let url = URL(string: "x-apple.systempreferences:\(page)") { NSWorkspace.shared.open(url) }
    }
}
