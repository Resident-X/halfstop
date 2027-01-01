@testable import HalfstopCore

/// The application with simulated lights, a simulated radio, and a clock that the test moves.
@MainActor final class Bench {
    let clock = SimulatedClock()
    let radio: SimulatedRadio
    let cameras: SimulatedCameras
    let pictures: SimulatedPictures
    let login: SimulatedLoginItem
    let store: MemoryStore
    let app: LightController
    private(set) var sent: [(light: LightID, bytes: [UInt8], at: Int)] = []
    private(set) var pages: [PanelAction] = []
    /// Called as a page or window opens, for what the application shows at that moment.
    var onPage: ((PanelAction) -> Void)?
    private(set) var changes: [PanelState] = []

    init(_ lights: [SimulatedLight] = [], added: [ManagedLight] = [], access: RadioAccess = .allowed,
         delays: SimulatedRadio.Delays = .init(), store: MemoryStore? = nil, isSimulated: Bool = false,
         cameras: SimulatedCameras = .init([.builtIn, .external]), room: MadeUpRoom? = nil,
         cameraAccess: CameraAccess = .notAsked, login: SimulatedLoginItem = .init()) throws {
        let store = try store ?? MemoryStore(added.isEmpty ? nil : Settings(lights: added).bytes())
        let radio = SimulatedRadio(lights, scheduler: clock, access: access, delays: delays)
        var open: (PanelAction) -> Void = { _ in }
        self.store = store
        self.radio = radio
        self.cameras = cameras
        self.login = login
        pictures = SimulatedPictures(lights, room: room, cameras: cameras, scheduler: clock, access: cameraAccess)
        app = LightController(radio: radio, cameras: cameras, pictures: pictures, login: login, scheduler: clock, store: store,
                              isSimulated: isSimulated, openPage: { open($0) })
        open = { [weak self] in
            self?.pages.append($0)
            self?.onPage?($0)
        }
        app.onChange = { [weak self] in self?.changes.append($0) }
        radio.onSend = { [weak self] light, bytes in
            guard let self else { return }
            sent.append((light, bytes, clock.milliseconds))
        }
    }

    /// Added lights with names "A", "B" and so on, connected, and the panel open.
    static func controlling(_ lights: [SimulatedLight], settings: [LightSetting?] = []) throws -> Bench {
        let added = lights.enumerated().map { index, light in
            ManagedLight(id: light.id, name: String(UnicodeScalar(UInt8(65 + index))),
                         setting: index < settings.count ? settings[index] : nil)
        }
        let bench = try Bench(lights, added: added)
        bench.app.panelOpened()
        bench.wait(1000)
        bench.forget()
        return bench
    }

    /// The panel open and looking for lights.
    static func adding(_ lights: [SimulatedLight]) throws -> Bench {
        let bench = try Bench(lights)
        bench.app.panelOpened()
        bench.app.perform(.addLight)
        bench.wait(0)
        return bench
    }

    func wait(_ milliseconds: Int) { clock.advance(milliseconds: milliseconds) }
    func forget() { sent = [] }
    func bytes(to light: SimulatedLight) -> [[UInt8]] { sent.filter { $0.light == light.id }.map(\.bytes) }
    /// What could change the light: everything but the question whether it is on.
    func commands(to light: SimulatedLight) -> [[UInt8]] { bytes(to: light).filter { $0 != Wire.question } }
    var hasSentCommands: Bool { sent.contains { $0.bytes != Wire.question } }

    var panel: PanelState { app.panel }
    var offers: [OfferRow] { panel.search?.offers ?? [] }
    var notices: [String] { panel.notices.map(\.text) }

    func row(_ light: SimulatedLight) -> LightRow? { panel.lights.first { $0.id == .light(light.id) } }
    func slider(_ control: ControlID) -> SliderState? {
        panel.rows.flatMap(\.sliders).first { $0.control == control }
    }
    /// The brightness shown for each light, in the order of the panel.
    var levels: [String] { panel.lights.map(\.brightness.valueText) }
}

extension Camera {
    static let builtIn = Camera(id: CameraID("camera-1"), name: "Built-in")
    static let external = Camera(id: CameraID("camera-2"), name: "External")
}

extension SimulatedLight {
    var brightnessControl: ControlID { ControlID(.light(id), .brightness) }
    var warmthControl: ControlID { ControlID(.light(id), .warmth) }
    var tintControl: ControlID { ControlID(.light(id), .tint) }
    var hueControl: ControlID { ControlID(.light(id), .hue) }
    var strengthControl: ControlID { ControlID(.light(id), .strength) }

    /// The brightness it was sent last.
    var brightness: Int? {
        switch output {
        case .white(let brightness, _, _), .colour(let brightness, _, _): brightness
        case nil: nil
        }
    }
}

/// What the lights were seen to accept in the owner's tests, tint from magenta at 0 to green at 100 included, written out
/// rather than taken from the code under test.
enum Wire {
    static let on: [UInt8] = [0x78, 0x81, 0x01, 0x01, 0xFB]
    static let off: [UInt8] = [0x78, 0x81, 0x01, 0x02, 0xFC]
    static let question: [UInt8] = [0x78, 0x85, 0x00, 0xFD]
    static func white(_ brightness: Int, _ kelvin: Int, tint: Int = 0) -> [UInt8] {
        let sum = 0x78 + 0x87 + 4 + brightness + kelvin / 100 + 50 - tint
        return [0x78, 0x87, 4, UInt8(brightness), UInt8(kelvin / 100), UInt8(50 - tint), 0, UInt8(sum % 256)]
    }
    static func colour(_ brightness: Int, _ hue: Int, _ strength: Int) -> [UInt8] {
        let sum = 0x78 + 0x86 + 4 + hue & 0xFF + hue >> 8 + strength + brightness
        return [0x78, 0x86, 4, UInt8(hue & 0xFF), UInt8(hue >> 8), UInt8(strength), UInt8(brightness), UInt8(sum % 256)]
    }
}
