// What a scene keeps and gives back. No input or output: what the lights give is passed in.

/// The light that the user has saved under a name, which no other scene has (DEC-SCENE-SET-BY-HAND).
struct LightScene: Equatable, Sendable, Codable {
    struct Part: Equatable, Sendable, Codable {
        let light: LightID
        /// What the light gives in the scene. Nothing if it is off.
        let setting: LightSetting?
    }

    let name: String
    var parts: [Part]

    /// A scene in which no light is on could only switch lights off.
    var isLit: Bool { parts.contains { $0.setting != nil } }

    func part(_ light: LightID) -> Part? { parts.first { $0.light == light } }

    /// Neither capitals nor spaces at the ends make another name.
    func isCalled(_ name: String) -> Bool {
        self.name.trimmingWhitespace().lowercased() == name.trimmingWhitespace().lowercased()
    }
}

extension [LightScene] {
    func named(_ name: String) -> LightScene? { first { $0.isCalled(name) } }

    /// The first name that is free, used where the user types none.
    var unusedName: String { (1...).lazy.map(Texts.suggestedScene).first { named($0) == nil }! }

    /// A scene of the same name gives its place to the new one.
    mutating func keep(_ scene: LightScene) {
        if let index = firstIndex(where: { $0.isCalled(scene.name) }) { self[index] = scene } else { append(scene) }
    }

    /// Only these lights stay in the scenes, and only the scenes stay in which one of them is on.
    func with(_ lights: [LightID]) -> [LightScene] {
        map { LightScene(name: $0.name, parts: $0.parts.filter { lights.contains($0.light) }) }.filter(\.isLit)
    }

    /// As read from a file, put right: of two scenes with one name the first counts.
    func putRight(for lights: [LightID]) -> [LightScene] {
        with(lights).reduce(into: []) { scenes, scene in
            if scenes.named(scene.name) == nil { scenes.append(scene) }
        }
    }
}

extension LightSetting {
    /// What a light is set to once it gives what it gave in a scene, without the comfort limit. `last` keeps its white if the
    /// scene gives colour, and its colour if the scene gives white.
    static func inScene(_ own: LightSetting, after last: LightSetting?) -> LightSetting {
        var setting = last ?? own
        let kinds: [ControlID.Kind] = own.mode == .white ? [.warmth, .tint] : [.hue, .strength]
        for kind in kinds + [.brightness] { setting.set(kind, to: Double(own[kind])) }
        setting.forgetLevel()  // what it shows counts from now on
        return setting
    }
}

extension String {
    func trimmingWhitespace() -> String {
        String(drop { $0.isWhitespace }.reversed().drop { $0.isWhitespace }.reversed())
    }
}
