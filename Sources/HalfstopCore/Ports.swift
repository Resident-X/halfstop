// What the application passes in: the radio, the cameras and their pictures, the time, the storage and the system's login items.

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

/// Names one camera on this Mac. Like a light's, it is never shown or logged.
public struct CameraID: Hashable, Sendable, Codable, CustomStringConvertible, CustomDebugStringConvertible {
    public let value: String
    public init(_ value: String) { self.value = value }
    public init(from decoder: any Decoder) throws { value = try decoder.singleValueContainer().decode(String.self) }
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
    public var description: String { "a camera" }
    public var debugDescription: String { "a camera" }
}

public struct Camera: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let id: CameraID
    public let name: String
    public var isInUse: Bool
    public init(id: CameraID, name: String?, isInUse: Bool = false) {
        self.id = id
        self.name = name ?? Texts.unnamedCamera
        self.isInUse = isInUse
    }
    public var description: String { "a camera" }
    public var debugDescription: String { "a camera" }
}

/// Says which cameras there are and whether each is in use, and nothing else about them.
@MainActor public protocol Cameras: AnyObject {
    /// Called when something may have changed. It is a hint only: the cameras are read at an interval as well.
    var onChange: (() -> Void)? { get set }
    /// Whether changes matter at present, so that macOS has to let the application notice them in time.
    var isWatched: Bool { get set }
    /// The cameras connected now. One whose state cannot be read counts as not in use.
    func read() -> [Camera]
}

public enum CameraAccess: Sendable {
    /// macOS has not asked the user yet, or has forgotten the answer.
    case notAsked
    case declined, allowed
}

/// Takes pictures with one camera at a time. Each is read in memory and thrown away, and only what was read goes any
/// further (OBL-CAMERA-PRIVACY).
@MainActor public protocol Pictures: AnyObject {
    /// Reading this never makes macOS ask for anything.
    var access: CameraAccess { get }
    /// macOS asks the user now, if it has not before. `answered` is called in any case.
    func ask(_ answered: @escaping @MainActor () -> Void)
    /// Starts the camera and reads a picture at the configured interval. Without the camera there are no readings.
    func start(_ camera: CameraID, _ take: @escaping @MainActor (PictureReading) -> Void)
    /// Lets go of the camera, and calls `stopped` when it has.
    func stop(_ stopped: @escaping @MainActor () -> Void)
    /// What macOS says about it, which can be late, and can stay true after the other application has stopped.
    func isUsedByAnother(_ camera: CameraID) -> Bool
}

public enum LoginStatus: Sendable {
    case on, off
    /// The user has to allow it in System Settings, or has switched it off there.
    case awaitingApproval
}

/// Whether the system opens the application after login. The system keeps that, and the user can change it there too.
@MainActor public protocol LoginItem: AnyObject {
    var status: LoginStatus { get }
    /// Asks the system for it. What came of that is seen in `status`.
    func setOn(_ isOn: Bool)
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
