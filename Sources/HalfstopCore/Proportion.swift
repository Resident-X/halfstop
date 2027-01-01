/// How one brightness for several lights is shared between them, so that each keeps its proportion to the others
/// (DEC-ALL-LIGHTS-PROPORTION).
enum Proportion {
    /// The lights dimmed or raised until the brightest stands at the given percentage. A light that has never been set
    /// gets the same as the brightest.
    static func setting(_ lights: [LightSetting?], brightestTo value: Int) -> [LightSetting] {
        let weights = weights(of: lights)
        let most = weights.compactMap(\.self).max() ?? 0
        return zip(lights, weights).map { light, weight in
            var light = light ?? LightSetting()
            let weight = weight ?? most
            let level = Double(value) * (most > 0 ? weight / most : 1)
            // At 0 the lights are all alike, so what is remembered is the proportion they had until then.
            light.setBrightness(shown(level), level: value == 0 ? weight : level)
            return light
        }
    }

    /// The exact levels, unless a brightness was changed without one of these lights: then what they show. With all at 0,
    /// nothing shown tells them apart, and the levels remembered count: only then, as a call may give one light its 0 back
    /// while another keeps what the user gave it. A light without one rises with the brightest, like
    /// one never set, as the user could not see why it stays dark.
    private static func weights(of lights: [LightSetting?]) -> [Double?] {
        let known = lights.compactMap(\.self)
        let isExact = known.allSatisfy { $0.level != nil }
        let areAllAtZero = known.allSatisfy { $0.brightness == 0 }
        return lights.map { light in
            guard let light else { return nil }
            return areAllAtZero || (isExact && light.brightness > 0) ? light.level : Double(light.brightness)
        }
    }

    /// The whole percentage for an exact level: never 0 for a light that is not at 0. What counting in fractions adds or
    /// takes off is removed first, or 12.499999999999998 would be shown as 12 instead of 13.
    static func shown(_ level: Double) -> Int {
        guard level > 0 else { return 0 }
        return max(1, Int(((level * 1e9).rounded() / 1e9).rounded()))
    }
}
