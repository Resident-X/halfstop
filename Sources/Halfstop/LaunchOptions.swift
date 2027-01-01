import Foundation
import HalfstopCore

/// Options for running without a real light, as in `dist/Halfstop.app/Contents/MacOS/Halfstop --simulated`:
///
///     --simulated             two simulated lights, allowed to use Bluetooth; settings are kept in a file of their own
///     --simulated=not-asked   the permission has not been asked for yet
///     --simulated=reset       a light was added and macOS has forgotten the permission
///     --simulated=declined    the permission is declined
///     --simulated=off         Bluetooth is off
enum Simulation: String {
    case ready, notAsked = "not-asked", reset, declined, off

    /// Nothing for a normal run. An unknown option stops the application: it must never fall back to real lights.
    static func fromCommandLine(_ arguments: [String] = CommandLine.arguments) -> Simulation? {
        guard let option = arguments.dropFirst().first(where: { $0.hasPrefix("--simulated") }) else { return nil }
        if option == "--simulated" { return .ready }
        guard let simulation = Simulation(rawValue: String(option.dropFirst("--simulated=".count))) else {
            FileHandle.standardError.write(Data("Halfstop: unknown option \(option)\n".utf8))
            exit(2)
        }
        return simulation
    }

    private var access: RadioAccess {
        switch self {
        case .ready: .allowed
        case .notAsked, .reset: .notAsked
        case .declined: .declined
        case .off: .off
        }
    }

    @MainActor static func lights() -> [SimulatedLight] {
        [SimulatedLight("simulated-1", isOn: true), SimulatedLight("simulated-2"),
         SimulatedLight("simulated-3", name: "Another maker's lamp")]
    }

    @MainActor func radio(_ scheduler: any Scheduler) -> SimulatedRadio {
        SimulatedRadio(Self.lights(), scheduler: scheduler, access: access, delays: .lifelike)
    }

    /// A light is already added in a run that starts with the permission forgotten.
    @MainActor func store(in folder: URL = SettingsFile.folder) -> any SettingsStore {
        let store = SettingsFile(name: "simulated-settings.json", folder: folder)
        if self == .reset, (try? store.read()) == nil {
            let light = ManagedLight(id: LightID("simulated-1"), name: "Light 1")
            if let bytes = try? Settings(lights: [light]).bytes() { try? store.write(bytes) }
        }
        return store
    }
}
