// Lights, a radio, cameras, a clock and storage that are not real: for the tests, and for running the application without
// a light.

/// A clock that moves only when told to, in whole milliseconds.
@MainActor public final class SimulatedClock: Scheduler {
    private final class Entry: Cancellable {
        let due: Int
        let order: Int
        var action: (@MainActor () -> Void)?
        init(due: Int, order: Int, action: @escaping @MainActor () -> Void) {
            self.due = due
            self.order = order
            self.action = action
        }
        func cancel() { action = nil }
    }

    public private(set) var milliseconds = 0
    private var entries: [Entry] = []
    private var count = 0

    public init() {}

    public func after(_ seconds: Double, _ action: @escaping @MainActor () -> Void) -> any Cancellable {
        count += 1
        let entry = Entry(due: milliseconds + Int((seconds * 1000).rounded()), order: count, action: action)
        entries.append(entry)
        return entry
    }

    /// Moves the time on and runs everything that falls due, in order.
    public func advance(milliseconds step: Int) {
        let end = milliseconds + step
        while let next = entries.filter({ $0.due <= end }).min(by: { ($0.due, $0.order) < ($1.due, $1.order) }) {
            entries.removeAll { $0 === next }
            milliseconds = max(milliseconds, next.due)
            next.action?()
        }
        milliseconds = end
    }
}

/// A light that does what the bytes sent to it say.
@MainActor public final class SimulatedLight {
    public let id: LightID
    public let name: String
    public var isOn: Bool
    /// The white or the colour it was sent last.
    private(set) var output: Output?
    public var answersPower = true
    /// It stays connected, but neither hears nor answers until it is connected anew.
    public var isStuck = false
    /// Commands that will be lost on the way: of the next ones, those for which this says so.
    public var loses: (([UInt8]) -> Bool)?
    /// Every command, as it arrived.
    public private(set) var received: [[UInt8]] = []
    /// How often it was sent a white or a colour while off.
    public private(set) var outputsWhileOff = 0
    public private(set) var notUnderstood = 0
    /// How many attempts to connect it still refuses.
    public var refusals = 0
    fileprivate(set) public var isConnected = false
    fileprivate var isInRange: Bool

    public init(_ id: String, name: String = "NEEWER-TL97C-2", isOn: Bool = false, isInRange: Bool = true) {
        self.id = LightID(id)
        self.name = name
        self.isOn = isOn
        self.isInRange = isInRange
    }

    /// Takes a command and returns the light's answer, if it gives one.
    fileprivate func take(_ bytes: [UInt8]) -> [UInt8]? {
        if loses?(bytes) == true { return nil }
        received.append(bytes)
        guard bytes.count >= 4, bytes == LightProtocol.frame(bytes[1], Array(bytes[3..<(bytes.count - 1)])) else {
            notUnderstood += 1
            return nil
        }
        switch (bytes[1], Array(bytes[3..<(bytes.count - 1)])) {
        case (0x81, [1]): isOn = true
        case (0x81, [2]): isOn = false
        case (0x85, []): return answersPower ? LightProtocol.frame(0x02, [isOn ? 1 : 2]) : nil
        case (0x87, let white) where white.count == 4 && white[0] <= 100 && (25...85).contains(white[1]) && white[2] <= 100:
            show(.white(brightness: Int(white[0]), kelvin: Int(white[1]) * 100, tint: 50 - Int(white[2])))
        case (0x86, let colour) where colour.count == 4 && colour[1] <= 1 && colour[2] <= 100 && colour[3] <= 100:
            let hue = Int(colour[0]) + Int(colour[1]) * 256
            guard hue <= 360 else { notUnderstood += 1; break }
            show(.colour(brightness: Int(colour[3]), hue: hue, strength: Int(colour[2])))
        default: notUnderstood += 1
        }
        return nil
    }

    private func show(_ output: Output) {
        self.output = output
        if !isOn { outputsWhileOff += 1 }
    }
}

@MainActor public final class SimulatedRadio: Radio {
    /// How long each thing takes, in seconds.
    public struct Delays: Sendable {
        public var permission, start, finding, connecting, answering, leaving, losing: Double
        public init(permission: Double = 0, start: Double = 0, finding: Double = 0, connecting: Double = 0,
                    answering: Double = 0, leaving: Double = 0, losing: Double = 0) {
            self.permission = permission
            self.start = start
            self.finding = finding
            self.connecting = connecting
            self.answering = answering
            self.leaving = leaving
            self.losing = losing
        }
        /// About as long as real ones take.
        public static let lifelike = Delays(permission: 1.5, start: 0.2, finding: 1.5, connecting: 0.5, answering: 0.05,
                                            leaving: 0.1)
    }

    public var onEvent: ((RadioEvent) -> Void)?
    public private(set) var access: RadioAccess
    public var delays: Delays
    /// What the user answers when macOS asks; nothing while the question stays open.
    public var answer: RadioAccess? = .ready

    /// What the radio finds when it is opened with the permission already given.
    public var whenStarted = RadioAccess.ready

    public private(set) var starts = 0
    public private(set) var isLooking = false
    /// Every command with the time it was sent, for judging the spacing.
    public var onSend: ((LightID, [UInt8]) -> Void)?

    private let scheduler: any Scheduler
    private var lights: [SimulatedLight]
    private var wanted: Set<LightID> = []

    public init(_ lights: [SimulatedLight], scheduler: any Scheduler, access: RadioAccess = .allowed,
                delays: Delays = Delays()) {
        self.lights = lights
        self.scheduler = scheduler
        self.access = access
        self.delays = delays
    }

    public func start() {
        starts += 1
        switch access {
        case .notAsked:
            later(delays.permission) { radio in
                if let answer = radio.answer { radio.change(to: answer) }
            }
        case .allowed:
            access = .starting
            later(delays.start) { $0.change(to: $0.whenStarted) }
        default: break
        }
    }

    /// The user or macOS changes the permission, or switches Bluetooth on or off.
    public func change(to access: RadioAccess) {
        self.access = access
        if access != .ready {
            isLooking = false
            wanted = []
            for light in lights { light.isConnected = false }
        }
        onEvent?(.accessChanged)
    }

    public func look() {
        isLooking = true
        for light in lights { announce(light) }
    }

    public func stopLooking() { isLooking = false }

    public func connect(_ id: LightID) {
        wanted.insert(id)
        if let light = light(id) { join(light) }
    }

    public func disconnect(_ id: LightID) {
        wanted.remove(id)
        light(id)?.isConnected = false
        later(delays.leaving) { radio in
            radio.onEvent?(.disconnected(id))
            // It is heard again once it is let go, as real lights are while a search runs.
            if let light = radio.light(id), !radio.wanted.contains(id) { radio.announce(light) }
        }
    }

    public func send(_ bytes: [UInt8], to id: LightID) {
        onSend?(id, bytes)
        guard let light = light(id), light.isConnected, light.isInRange, !light.isStuck,
              let answer = light.take(bytes) else { return }
        later(delays.answering) { radio in
            if light.isConnected, light.isInRange, !light.isStuck { radio.onEvent?(.received(id, answer)) }
        }
    }

    /// Brings a light into range, or takes it out. It hears nothing from then on; the radio notices that later.
    public func move(_ light: SimulatedLight, inRange: Bool) {
        light.isInRange = inRange
        if inRange {
            announce(light)
            join(light)
        } else if light.isConnected {
            later(delays.losing) { radio in
                guard light.isConnected, !light.isInRange else { return }
                light.isConnected = false
                radio.wanted.remove(light.id)
                radio.onEvent?(.disconnected(light.id))
            }
        }
    }

    private func announce(_ light: SimulatedLight) {
        later(delays.finding) { radio in
            if radio.isLooking, light.isInRange { radio.onEvent?(.found(light.id, name: light.name)) }
        }
    }

    private func join(_ light: SimulatedLight) {
        later(delays.connecting) { radio in
            guard radio.access == .ready, light.isInRange, radio.wanted.contains(light.id) else { return }
            guard light.refusals == 0 else {
                light.refusals -= 1
                radio.wanted.remove(light.id)
                radio.onEvent?(.disconnected(light.id))
                return
            }
            if !light.isConnected { light.isStuck = false }
            light.isConnected = true
            radio.onEvent?(.connected(light.id))
        }
    }

    private func light(_ id: LightID) -> SimulatedLight? { lights.first { $0.id == id } }

    private func later(_ seconds: Double, _ action: @escaping @MainActor (SimulatedRadio) -> Void) {
        _ = scheduler.after(seconds) { [weak self] in
            if let self { action(self) }
        }
    }
}

/// Cameras that are in use when told so.
@MainActor public final class SimulatedCameras: Cameras {
    public var onChange: (() -> Void)?
    public var isWatched = false
    /// Whether a change is announced, as it was not seen to be for every real camera.
    public var announces = true
    public private(set) var readings = 0
    public var list: [Camera] { didSet { if announces, list != oldValue { onChange?() } } }

    public init(_ list: [Camera] = []) { self.list = list }

    public func read() -> [Camera] {
        readings += 1
        return list
    }

    public func use(_ isInUse: Bool = true, _ index: Int = 0) { list[index].isInUse = isInUse }
}

/// Settings that are gone when the run ends.
@MainActor public final class MemoryStore: SettingsStore {
    public private(set) var bytes: [UInt8]?
    public private(set) var aside: [UInt8]?
    public var canRead = true
    public var canSetAside = true
    public var canWrite = true
    /// Called with what is written.
    public var onWrite: (([UInt8]) -> Void)?
    private struct Refused: Error {}

    public init(_ bytes: [UInt8]? = nil) { self.bytes = bytes }
    public func read() throws -> [UInt8]? {
        guard canRead else { throw Refused() }
        return bytes
    }
    public func write(_ bytes: [UInt8]) throws {
        guard canWrite else { throw Refused() }
        self.bytes = bytes
        onWrite?(bytes)
    }
    public func setAside() throws {
        guard canSetAside else { throw Refused() }
        (aside, bytes) = (bytes, nil)
    }
}

/// A list of login items that only this run knows. It can refuse, as the system's can.
@MainActor public final class SimulatedLoginItem: LoginItem {
    public var status = LoginStatus.off
    /// What the status is after asking for it on, and after asking for it off.
    public var whenAskedOn = LoginStatus.on
    public var whenAskedOff = LoginStatus.off

    public init() {}
    public func setOn(_ isOn: Bool) { status = isOn ? whenAskedOn : whenAskedOff }
}
