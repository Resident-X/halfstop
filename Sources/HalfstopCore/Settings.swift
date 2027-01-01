import Foundation

/// White light as the lights take it: brightness and warmth together. Its limits are applied here, where a value is
/// made, so no value outside what a light offers exists to be sent.
public struct White: Equatable, Sendable, Codable {
    public let brightness: Int
    public let kelvin: Int

    public init(brightness: Double, kelvin: Double) {
        self.brightness = Self.whole(brightness, in: Limits.brightness, step: 1)
        self.kelvin = Self.whole(kelvin, in: Limits.kelvin, step: Limits.kelvinStep)
    }

    public init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        self.init(brightness: try saved.decode(Double.self, forKey: .brightness),
                  kelvin: try saved.decode(Double.self, forKey: .kelvin))
    }

    static func whole(_ value: Double, in range: ClosedRange<Int>, step: Int) -> Int {
        let inside = min(max(value, Double(range.lowerBound)), Double(range.upperBound))
        return Int((inside / Double(step)).rounded()) * step
    }
}

/// A light the user has added.
public struct ManagedLight: Equatable, Sendable, Codable {
    public let id: LightID
    public var name: String
    /// Nothing until the application has set it.
    public var white: White?

    public init(id: LightID, name: String, white: White? = nil) {
        self.id = id
        self.name = name
        self.white = white
    }
}

/// What is kept between runs.
public struct Settings: Equatable, Sendable, Codable {
    static let currentVersion = 1
    private var version = Settings.currentVersion
    public var lights: [ManagedLight]
    /// Nothing in a file from before calls were followed. Parts added later have to be optional too.
    var calls: KeptCalls?

    public init(lights: [ManagedLight] = []) { self.lights = lights }

    init(lights: [ManagedLight], calls: KeptCalls) {
        self.lights = lights
        self.calls = calls
    }

    public init(bytes: [UInt8]) throws {
        self = try JSONDecoder().decode(Settings.self, from: Data(bytes))
        var seen = Set<LightID>()
        guard version == Self.currentVersion, lights.allSatisfy({ seen.insert($0.id).inserted }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    public func bytes() throws -> [UInt8] {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return [UInt8](try encoder.encode(self))
    }
}
