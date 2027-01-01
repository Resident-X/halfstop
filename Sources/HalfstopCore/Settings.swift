import Foundation

/// A light the user has added.
public struct ManagedLight: Equatable, Sendable, Codable {
    public let id: LightID
    public var name: String
    /// Nothing until the application has set it.
    public var setting: LightSetting?
    /// Its part of the user's own setting for calls. Nothing if it takes the default.
    var part: LightState?

    /// The first version saved white light only, under this name.
    private enum CodingKeys: String, CodingKey { case id, name, setting = "white", part }

    public init(id: LightID, name: String, setting: LightSetting? = nil) {
        self.id = id
        self.name = name
        self.setting = setting
    }
}

/// What is kept between runs.
public struct Settings: Equatable, Sendable, Codable {
    static let currentVersion = 1
    private var version = Settings.currentVersion
    public var lights: [ManagedLight]
    /// Nothing in a file from before calls were followed. Parts added later have to be optional too.
    var calls: KeptCalls?
    /// Nothing until the user has answered the offer to open the application after login. The system keeps the choice.
    var hasAnsweredLoginOffer: Bool?
    /// Nothing while there is none, as in a file from before scenes.
    var scenes: [LightScene]?

    public init(lights: [ManagedLight] = []) { self.lights = lights }

    init(lights: [ManagedLight], calls: KeptCalls, hasAnsweredLoginOffer: Bool, scenes: [LightScene]) {
        self.lights = lights
        self.calls = calls
        self.hasAnsweredLoginOffer = hasAnsweredLoginOffer ? true : nil
        self.scenes = scenes.isEmpty ? nil : scenes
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
