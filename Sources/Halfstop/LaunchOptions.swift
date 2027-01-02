import Foundation
import HalfstopCore

/// Options for running without a real light, camera or sleep, as in `dist/Halfstop.app/Contents/MacOS/Halfstop
/// --simulated`. The plain one keeps its lights in a file of its own. Each of the others starts the same way every time
/// and keeps nothing.
enum Simulation: String, CaseIterable {
    /// Two simulated lights, allowed to use Bluetooth.
    case ready = "--simulated"
    /// The permission has not been asked for yet, and no light is added.
    case notAsked = "--simulated=not-asked"
    /// A light is added, and macOS has forgotten the permission.
    case reset = "--simulated=reset"
    /// A light is added, and the permission is declined.
    case declined = "--simulated=declined"
    /// A light is added, and Bluetooth is off.
    case off = "--simulated=off"
    /// A light is added, and the permission for the camera is declined.
    case cameraDeclined = "--simulated=camera-declined"

    struct UnknownOption: Error { let option: String }

    /// Nothing for a normal run. Whatever looks like a mistyped option is refused, as it must never lead to real lights:
    /// anything else that starts with two dashes or contains "sim". Other arguments are left alone, because macOS adds
    /// some of its own, with one dash.
    static func chosen(in arguments: some Sequence<String>) throws -> Simulation? {
        try arguments.filter { $0.hasPrefix("--") || $0.lowercased().contains("sim") }.map { option in
            guard let simulation = Simulation(rawValue: option) else { throw UnknownOption(option: option) }
            return simulation
        }.last
    }

    static func fromCommandLine() -> Simulation? {
        do {
            return try chosen(in: CommandLine.arguments.dropFirst())
        } catch {
            let option = (error as? UnknownOption)?.option ?? ""
            FileHandle.standardError.write(Data("Halfstop: unknown option \(option)\n".utf8))
            exit(2)
        }
    }

    private var access: RadioAccess {
        switch self {
        case .ready, .cameraDeclined: .allowed
        case .notAsked, .reset: .notAsked
        case .declined: .declined
        case .off: .off
        }
    }

    @MainActor static func lights() -> [SimulatedLight] {
        [SimulatedLight("simulated-1", isOn: true), SimulatedLight("simulated-2"),
         SimulatedLight("simulated-3", name: "Another maker's lamp")]
    }

    @MainActor static func cameras() -> SimulatedCameras {
        SimulatedCameras([Camera(id: CameraID("simulated"), name: "Simulated camera")])
    }

    @MainActor func radio(_ scheduler: any Scheduler, _ lights: [SimulatedLight] = lights()) -> SimulatedRadio {
        SimulatedRadio(lights, scheduler: scheduler, access: access, delays: .lifelike)
    }

    /// The first light stands to the left of the face, the second to the right and the third behind.
    @MainActor func pictures(_ scheduler: any Scheduler, _ lights: [SimulatedLight],
                             _ cameras: SimulatedCameras) -> SimulatedPictures {
        SimulatedPictures(lights, cameras: cameras, scheduler: scheduler,
                          access: self == .cameraDeclined ? .declined : .notAsked, asking: 1.5, leaving: 0.1)
    }

    @MainActor func login() -> any LoginItem { SimulatedLoginItem() }

    @MainActor func store(in folder: URL = SettingsFile.folder) -> any SettingsStore {
        switch self {
        case .ready: SettingsFile(name: "simulated-settings.json", folder: folder)
        case .notAsked: MemoryStore()
        case .reset, .declined, .off, .cameraDeclined:
            MemoryStore(try? Settings(lights: [ManagedLight(id: LightID("simulated-1"), name: "Light 1")]).bytes())
        }
    }
}
