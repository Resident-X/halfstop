import Foundation

/// A made-up room with someone in front of the camera. It gives pictures, drawn in memory, that are read in the same way as
/// those of a real camera. The same levels one after another always give the same pictures.
public struct MadeUpRoom: Sendable {
    /// How bright something makes the four parts of the face, in the order of `FacePart`, and four parts of the background:
    /// above and then below, each on the user's left and then on the right.
    public typealias Glow = [Double]

    public static let daylight: Glow = [0.10, 0.08, 0.09, 0.07, 0.06, 0.05, 0.07, 0.05]
    public static let fromTheLeft: Glow = [0.12, 0.04, 0.10, 0.03, 0.01, 0.01, 0.012, 0.01]
    public static let fromTheRight: Glow = [0.03, 0.10, 0.03, 0.11, 0.012, 0.008, 0.01, 0.01]
    public static let fromBehind: Glow = [0.002, 0.001, 0.001, 0.001, 0.10, 0.02, 0.15, 0.03]
    /// One after another, for as many lights as there are.
    static let places = [fromTheLeft, fromTheRight, fromBehind]
    static let sitting = Eyes((28, 13), (36, 13))

    private static let width = 64, height = 36

    /// The light in the room that is not from the lights.
    public var ambient = daylight
    public var lights: [Glow]
    /// How much of the red, green and blue light the skin gives back.
    var skin = [0.62, 0.46, 0.36]
    /// How far the camera evens out the brightness of its pictures: 0 for not at all, 1 for fully. It is set for all lights on.
    var exposure = 1.0
    /// A light at half its level gives half its light to this power.
    var dimming = 1.0
    /// Where the eyes are. Nothing while nobody sits there.
    var eyes: Eyes? = sitting
    /// More faces, which change nothing else in the picture.
    var others: [Eyes] = []
    private var noise = Noise(seed: 5)

    public init(lights: [Glow]) { self.lights = lights }

    /// Draws the picture with each light as far on as said, and passes on the faces that can be seen in it. A face with too
    /// little light on it cannot: half as much as one that can always be seen.
    mutating func read<Result>(levels: [Double], _ use: (PicturePoints, [Eyes]) -> Result) -> Result {
        let light = light(levels), usual = brightness(self.light(lights.map { _ in 1 }))
        let brightness = brightness(light)
        func mean(_ parts: [Double]) -> Double { parts.reduce(0, +) / Double(parts.count) }
        let gain = min(20, 0.18 / mean(usual) * pow(mean(usual) / mean(brightness), exposure))
        let face = brightness[..<4].reduce(0, +) * gain / 4, background = brightness[4...].reduce(0, +) * gain / 4
        let isFaceLit = 2 * face >= Limits.darkestFace && 2 * face >= background * Limits.darkestAgainstBackground
        let codes = light.indices.map { part in
            (0..<3).map { colour in
                let value = light[part] * gain * (part < 4 ? skin[colour] : 1)
                return 255 * (value <= 0.0031308 ? 12.92 * value : 1.055 * pow(value, 1 / 2.4) - 0.055)
            }
        }

        var bytes = [UInt8](repeating: 255, count: Self.width * Self.height * 4)
        for y in 0..<Self.height {
            for x in 0..<Self.width {
                let code = codes[part(Double(x), Double(y))], at = (y * Self.width + x) * 4
                // Uneven by chance, as is every step to a whole number.
                let chance = noise.even(), dither = noise.even()
                for offset in 0..<3 {
                    bytes[at + offset] = UInt8(min(255, code[2 - offset] * (0.99 + 0.02 * chance) + dither))
                }
            }
        }
        return bytes.withUnsafeBytes {
            use(PicturePoints(bytes: $0, width: Self.width, height: Self.height, bytesPerRow: Self.width * 4),
                (isFaceLit ? eyes.map { [$0] } ?? [] : []) + others)
        }
    }

    /// The light on each part, as if every surface were white.
    private func light(_ levels: [Double]) -> Glow {
        zip(lights, levels).reduce(into: ambient) { sum, one in
            for part in sum.indices { sum[part] += pow(one.1, dimming) * one.0[part] }
        }
    }

    private func brightness(_ light: Glow) -> [Double] {
        let onSkin = 0.2126 * skin[0] + 0.7152 * skin[1] + 0.0722 * skin[2]
        return light.enumerated().map { $0 < 4 ? $1 * onSkin : $1 }
    }

    /// The picture is not mirrored: what is on the user's left is on its right.
    private func part(_ x: Double, _ y: Double) -> Int {
        if let eyes {
            let across = (x - eyes.middle.x) / eyes.distance, down = (y - eyes.middle.y) / eyes.distance
            if abs(across) < 1.1, down > -1.2, down < 1.7 { return (down < 0 ? 0 : 2) + (across > 0 ? 0 : 1) }
        }
        return (y < Double(Self.height / 2) ? 4 : 6) + (x >= Double(Self.width / 2) ? 0 : 1)
    }
}
