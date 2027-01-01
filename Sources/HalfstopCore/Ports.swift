// What the application passes in: the radio, the time and the storage.

/// Names one light on this Mac. It is kept to find the light again, and never shown or logged.
public struct LightID: Hashable, Sendable, Codable, CustomStringConvertible, CustomDebugStringConvertible {
    public let value: String
    public init(_ value: String) { self.value = value }
    public init(from decoder: any Decoder) throws { value = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
    public var description: String { "a light" }
    public var debugDescription: String { "a light" }
}

public enum RadioAccess: Sendable {
    /// macOS has not asked the user yet, or has forgotten the answer.
    case notAsked
    case declined
    /// The user allows it, and the application has not opened the radio.
    case allowed
    /// Opened, and not yet known to be on.
    case starting
    case off
    case ready
}

public enum RadioEvent: Sendable {
    case accessChanged
    case found(LightID, name: String)
    case connected(LightID)
    /// A connection ended or could not be made.
    case disconnected(LightID)
    case received(LightID, [UInt8])
}

@MainActor public protocol Radio: AnyObject {
    /// Reading this never makes macOS ask for anything.
    var access: RadioAccess { get }
    var onEvent: ((RadioEvent) -> Void)? { get set }
    /// Opens the radio. If the user has not been asked for permission, macOS asks now.
    func start()
    func look()
    func stopLooking()
    /// Keeps trying until the light is connected or `disconnect` is called.
    func connect(_ id: LightID)
    /// Always followed by a `disconnected` event.
    func disconnect(_ id: LightID)
    func send(_ bytes: [UInt8], to id: LightID)
}

@MainActor public protocol Scheduler: AnyObject {
    /// Runs the action once, no sooner than the given time from now, unless it is cancelled.
    func after(_ seconds: Double, _ action: @escaping @MainActor () -> Void) -> any Cancellable
}

@MainActor public protocol Cancellable: AnyObject {
    func cancel()
}

@MainActor public protocol SettingsStore: AnyObject {
    /// The saved settings, or nothing at a first start.
    func read() throws -> [UInt8]?
    func write(_ bytes: [UInt8]) throws
    /// Renames the saved settings, so that they are kept and not read again.
    func setAside() throws
}
