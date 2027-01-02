/// What a light is set to: its brightness, and white or colour. Its limits are applied here, where a value is made, so no
/// value outside what a light offers exists to be sent.
public struct LightSetting: Equatable, Sendable, Codable {
    public enum Mode: String, CaseIterable, Sendable, Codable { case white, colour }

    /// What the light gives. It keeps the white while it gives colour, and the colour while it gives white.
    public var mode: Mode
    public private(set) var brightness: Int
    /// The exact brightness behind the one shown, or at 0 the one before, which keeps the proportion between the lights.
    /// Nothing once a brightness was changed without this light, or a scene was chosen: the values shown count from then on.
    private(set) var level: Double?
    public private(set) var kelvin: Int
    public private(set) var tint: Int
    public private(set) var hue: Int
    public private(set) var strength: Int

    public init(brightness: Double = Double(Limits.defaultBrightness), kelvin: Double = Double(Limits.defaultKelvin),
                tint: Double = Double(Limits.defaultTint), hue: Double = Double(Limits.defaultHue),
                strength: Double = Double(Limits.defaultStrength), mode: Mode = .white) {
        self.mode = mode
        self.brightness = ControlID.Kind.brightness.whole(brightness)
        self.kelvin = ControlID.Kind.warmth.whole(kelvin)
        self.tint = ControlID.Kind.tint.whole(tint)
        self.hue = ControlID.Kind.hue.whole(hue)
        self.strength = ControlID.Kind.strength.whole(strength)
    }

    /// The first version saved the brightness and the warmth only.
    public init(from decoder: any Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        func value(_ key: CodingKeys, or start: Int) throws -> Double {
            try saved.decodeIfPresent(Double.self, forKey: key) ?? Double(start)
        }
        self.init(brightness: try saved.decode(Double.self, forKey: .brightness),
                  kelvin: try saved.decode(Double.self, forKey: .kelvin),
                  tint: try value(.tint, or: Limits.defaultTint), hue: try value(.hue, or: Limits.defaultHue),
                  strength: try value(.strength, or: Limits.defaultStrength),
                  mode: try saved.decodeIfPresent(Mode.self, forKey: .mode) ?? .white)
        if let level = try saved.decodeIfPresent(Double.self, forKey: .level), (0...100).contains(level),
           brightness == 0 || Proportion.shown(level) == brightness {
            self.level = level
        }
    }

    subscript(_ kind: ControlID.Kind) -> Int {
        switch kind {
        case .brightness: brightness
        case .warmth: kelvin
        case .tint: tint
        case .hue: hue
        case .strength: strength
        }
    }

    /// Sets one value, and white or colour with it if the value belongs to one of them.
    mutating func set(_ kind: ControlID.Kind, to value: Double) {
        let value = kind.whole(value)
        switch kind {
        case .brightness where value == brightness: break  // no change, so the proportion stays
        case .brightness: setBrightness(value, level: nil)
        case .warmth: (kelvin, mode) = (value, .white)
        case .tint: (tint, mode) = (value, .white)
        case .hue: (hue, mode) = (value, .colour)
        case .strength: (strength, mode) = (value, .colour)
        }
    }

    mutating func setBrightness(_ brightness: Int, level: Double?) {
        self.brightness = ControlID.Kind.brightness.whole(Double(brightness))
        self.level = level
    }

    mutating func forgetLevel() { level = nil }

    var output: Output {
        switch mode {
        case .white: .white(brightness: brightness, kelvin: kelvin, tint: tint)
        case .colour: .colour(brightness: brightness, hue: hue, strength: strength)
        }
    }
}

/// What a light is told to give. It takes white and colour as two commands, and shows the one it got last.
enum Output: Equatable {
    case white(brightness: Int, kelvin: Int, tint: Int)
    case colour(brightness: Int, hue: Int, strength: Int)
}

extension ControlID.Kind {
    var range: ClosedRange<Int> {
        switch self {
        case .brightness: Limits.brightness
        case .warmth: Limits.kelvin
        case .tint: Limits.tint
        case .hue: Limits.hue
        case .strength: Limits.strength
        }
    }

    /// The nearest value that the lights offer.
    func whole(_ value: Double) -> Int {
        let step = self == .warmth ? Limits.kelvinStep : 1
        let inside = min(max(value, Double(range.lowerBound)), Double(range.upperBound))
        return Int((inside / Double(step)).rounded()) * step
    }
}
