import HalfstopCore

/// The application with simulated lights, a simulated radio, and a clock that the test moves.
@MainActor final class Bench {
    let clock = SimulatedClock()
    let radio: SimulatedRadio
    let store: MemoryStore
    let app: LightController
    private(set) var sent: [(light: LightID, bytes: [UInt8], at: Int)] = []
    private(set) var pages: [PanelAction] = []
    private(set) var changes: [PanelState] = []

    init(_ lights: [SimulatedLight] = [], added: [ManagedLight] = [], access: RadioAccess = .allowed,
         delays: SimulatedRadio.Delays = .init(), store: MemoryStore? = nil, isSimulated: Bool = false) throws {
        let store = try store ?? MemoryStore(added.isEmpty ? nil : Settings(lights: added).bytes())
        let radio = SimulatedRadio(lights, scheduler: clock, access: access, delays: delays)
        var open: (PanelAction) -> Void = { _ in }
        self.store = store
        self.radio = radio
        app = LightController(radio: radio, scheduler: clock, store: store, isSimulated: isSimulated, openPage: { open($0) })
        open = { [weak self] in self?.pages.append($0) }
        app.onChange = { [weak self] in self?.changes.append($0) }
        radio.onSend = { [weak self] light, bytes in
            guard let self else { return }
            sent.append((light, bytes, clock.milliseconds))
        }
    }

    /// Added lights with names "A", "B" and so on, connected, and the panel open.
    static func controlling(_ lights: [SimulatedLight], white: [White?] = []) throws -> Bench {
        let added = lights.enumerated().map { index, light in
            ManagedLight(id: light.id, name: String(UnicodeScalar(UInt8(65 + index))),
                         white: index < white.count ? white[index] : nil)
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

    var panel: PanelState { app.panel }
    var offers: [OfferRow] { panel.search?.offers ?? [] }
    var notices: [String] { panel.notices.map(\.text) }

    func row(_ light: SimulatedLight) -> LightRow? { panel.lights.first { $0.id == .light(light.id) } }
    func slider(_ control: ControlID) -> SliderState? {
        ([panel.all].compactMap { $0 } + panel.lights).flatMap(\.sliders).first { $0.control == control }
    }
}

@MainActor final class MemoryStore: SettingsStore {
    private(set) var bytes: [UInt8]?
    private(set) var aside: [UInt8]?
    var canSetAside = true
    private struct Refused: Error {}

    init(_ bytes: [UInt8]? = nil) { self.bytes = bytes }
    func read() throws -> [UInt8]? { bytes }
    func write(_ bytes: [UInt8]) throws { self.bytes = bytes }
    func setAside() throws {
        guard canSetAside else { throw Refused() }
        (aside, bytes) = (bytes, nil)
    }
}

extension SimulatedLight {
    var brightnessControl: ControlID { ControlID(.light(id), .brightness) }
    var warmthControl: ControlID { ControlID(.light(id), .warmth) }
}

/// What the lights were seen to accept in the owner's test, written out rather than taken from the code under test.
enum Wire {
    static let on: [UInt8] = [0x78, 0x81, 0x01, 0x01, 0xFB]
    static let off: [UInt8] = [0x78, 0x81, 0x01, 0x02, 0xFC]
    static let question: [UInt8] = [0x78, 0x85, 0x00, 0xFD]
    static func white(_ brightness: Int, _ kelvin: Int) -> [UInt8] {
        let sum = 0x78 + 0x87 + 4 + brightness + kelvin / 100 + 50
        return [0x78, 0x87, 4, UInt8(brightness), UInt8(kelvin / 100), 50, 0, UInt8(sum % 256)]
    }
}
