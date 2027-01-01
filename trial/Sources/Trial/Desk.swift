import Foundation

/// The configured times, in milliseconds.
enum Limits {
  static let glance = 1_000  // brief observation: this much of pictures
  static let every = 10_000  // brief observation: from one start to the next
  static let watch = 60_000
  static let beforeLeaving = 20_000
  static let notice = 10_000
  static let release = 5_000
  static let average = 1_000
  static let settled = 15_000
  static let noPicture = 5_000
  static let ownRelease = 2_000  // until the guide's own use no longer shows in "running at all"
  static let tries = 2  // not counted this often in a row: the step can be given up
}

/// A camera as the system lists it. The identifier is only used to find the camera again, and is never kept.
public struct Listed: Equatable, Sendable {
  public enum Kind: Sendable { case builtIn, external, other }
  public var id: String
  public var kind: Kind
  public var isPhone: Bool
  public var transport: String
  public init(id: String, kind: Kind, isPhone: Bool, transport: String) {
    (self.id, self.kind, self.isPhone, self.transport) = (id, kind, isPhone, transport)
  }

  func isOf(_ wanted: CameraKind) -> Bool {
    switch wanted {
    case .builtIn: kind == .builtIn && !isPhone
    // A virtual camera is also listed as external, so only a real connection counts.
    case .external: kind == .external && !isPhone && ["usb ", "thun", "1394", "pci "].contains(transport)
    }
  }
}

public enum Permission: Sendable { case given, notAsked, refused }

/// Everything outside the guide: time, terminal, cameras and the kept file. It holds no rule.
public protocol Desk: AnyObject {
  var now: Int { get }  // milliseconds
  func wait()  // lets a tenth of a second pass
  var stopped: Bool { get }

  func say(_ text: String)
  func typed() -> String?  // the next line the owner typed, if any

  var permission: Permission { get }
  func askPermission()
  func cameras() -> [Listed]
  func start(_ camera: Listed)
  func stop()
  func colours() -> [Colour]  // the average colour of each picture since the last call
  func reads(_ sign: Sign, _ camera: Listed) -> Bool

  func claim() throws -> Bool  // false when another guide is running
  var keptPath: String { get }
  func kept() throws -> Data?
  func keep(_ data: Data) throws
}
