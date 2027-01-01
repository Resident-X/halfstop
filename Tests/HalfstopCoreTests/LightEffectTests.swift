import Foundation
import Testing
@testable import HalfstopCore

extension MadeUpRoom {
    /// The ten tones of the Monk Skin Tone scale. It gives them as they look on a screen, which makes the darkest 50 times
    /// darker than the lightest. Skin itself is taken to give back 8 times less light, with the tones in between in step.
    static let tones = [0xf6ede4, 0xf3e7db, 0xf7ead0, 0xeadaba, 0xd7bd96, 0xa07e56, 0x825c43, 0x604134, 0x3a312a, 0x292420]
        .map { hex in
            let colour = [16, 8, 0].map { pow((Double(hex >> $0 & 0xFF) / 255 + 0.055) / 1.055, 2.4) }
            return colour.map { $0 * pow(0.2126 * colour[0] + 0.7152 * colour[1] + 0.0722 * colour[2], 0.55 - 1) }
        }
    /// Nearly the same place as another, and partly behind, so that it is like neither.
    static let between = zip(fromTheLeft, fromBehind).map { 0.6 * $0 + 0.3 * $1 }
    static let lit = daylight, dark = daylight.map { $0 * 0.02 }
    static let brightWindow = [0.10, 0.05, 0.10, 0.05, 0.50, 0.06, 0.30, 0.05].map { $0 * 3 }

    /// The true share of each light on the user's left and right.
    var truth: [[Double]] {
        lights.map { light in
            (0..<2).map { side in
                func sum(_ glow: Glow) -> Double { glow[side] + glow[side + 2] }
                return sum(light) / (sum(ambient) + lights.map(sum).reduce(0, +))
            }
        }
    }

    /// The pictures of a whole measurement, drawn and read as in a simulated run.
    func pictures() -> MeasuredPictures {
        var room = self, reader = PictureReader()
        let levels = MeasuredPictures.plan(lights: lights.count)
        return MeasuredPictures(levels: levels, parts: levels.map { room.read(levels: $0) { reader.read($0, faces: $1) }.parts })
    }
}

struct LightEffectTests {
    private static let left = MadeUpRoom.fromTheLeft, right = MadeUpRoom.fromTheRight, behind = MadeUpRoom.fromBehind

    private struct Case {
        var room: MadeUpRoom
        var isBeforeWindow = false
        /// One light on either side, with or without a third behind.
        var isOnEitherSide = false
        var effects: [LightEffect]?

        /// For every figure in the window, how far it is off, or nothing where it is said to be unknown.
        var errors: [Double?] {
            zip(effects ?? [], room.truth).flatMap { effect, truth in
                zip(Texts.effect(LightID("1"), "", effect).sides, truth).map { side, truth in side.share.map { abs($0 - truth) } }
            }
        }
    }

    /// Lit, dark and before a bright window; the camera adjusting not at all, by half and fully; all ten tones of skin; one,
    /// two and three lights, also in the same place; and lights that do not dim quite as told. Where a light is on either
    /// side, every tone is seen with everything else. The rest take the tones in turn, to be quick.
    private static func measureAll() async -> [Case] {
        func part(_ glow: MadeUpRoom.Glow, _ share: Double) -> MadeUpRoom.Glow { glow.map { $0 * share } }
        let eitherSide = [[left, right], [left, right, behind]]
        let others = [[left], [left, part(left, 0.9)], [left, part(left, 0.5), right], [left, right, part(right, 0.7)],
                      [left, MadeUpRoom.between, right]]
        return await withTaskGroup(of: Case.self) { group in
            var turn = 0
            for ambient in [MadeUpRoom.lit, MadeUpRoom.dark, MadeUpRoom.brightWindow] {
                for (lights, dimming) in (eitherSide + others).map({ ($0, 1) }) + eitherSide.map({ ($0, 1.15) }) {
                    let isOnEitherSide = eitherSide.contains(lights)
                    for exposure in [0, 0.5, 1] {
                        for index in MadeUpRoom.tones.indices where isOnEitherSide || (index + turn) % 3 == 0 {
                            var room = MadeUpRoom(lights: lights)
                            (room.ambient, room.exposure, room.skin) = (ambient, exposure, MadeUpRoom.tones[index])
                            room.dimming = dimming
                            let made = Case(room: room, isBeforeWindow: ambient == MadeUpRoom.brightWindow,
                                            isOnEitherSide: isOnEitherSide)
                            group.addTask {
                                var made = made
                                let pictures = made.room.pictures()
                                // Without a face in the first picture there is nothing to work out.
                                if !pictures.parts.contains([]) { made.effects = pictures.effects() }
                                return made
                            }
                        }
                        turn += 1
                    }
                }
            }
            return await group.reduce(into: []) { $0.append($1) }
        }
    }

    // REQ-LOOK-LIGHT-RESPONSE.C1, DEC-RESPONSE-FROM-ONE-ROOM, DEC-STARTING-LIMITS: what is shown for each light is true in
    // the room, whatever the room, the camera and the skin are.
    @Test func theFiguresShownAreTrueInEveryRoomAndForEverySkin() async {
        let cases = await Self.measureAll()
        let shown = cases.flatMap(\.errors).compactMap { $0 }
        #expect(shown.count > 1500)
        #expect(shown.filter { $0 > 0.1 }.count * 100 <= shown.count)
        #expect(shown.filter { $0 > 0.15 }.count * 1000 <= shown.count)

        let usual = cases.filter { $0.isOnEitherSide && !$0.isBeforeWindow }
        #expect(usual.allSatisfy { $0.effects != nil })
        #expect(usual.filter { $0.room.exposure > 0 }.allSatisfy { !$0.errors.contains(nil) })
        let fixed = usual.filter { $0.room.exposure == 0 }.flatMap(\.errors)
        #expect(fixed.compactMap { $0 }.count * 10 >= fixed.count * 8)
        #expect(usual.allSatisfy { ($0.effects ?? []).map(\.lights).starts(with: [.mostlyLeft, .mostlyRight]) })
        #expect(usual.filter { $0.room.lights.count == 3 }.allSatisfy { $0.effects?.last?.lights == .behind })
    }

    /// The pictures of a camera without noise, which evens out their brightness as far as said.
    private static func exact(_ ambient: MadeUpRoom.Glow, _ lights: [MadeUpRoom.Glow], exposure: Double = 0) -> MeasuredPictures {
        let levels = MeasuredPictures.plan(lights: lights.count)
        let parts = levels.map { levels in
            ambient.indices.map { part in ambient[part] + zip(levels, lights).map { $0 * $1[part] }.reduce(0, +) }
        }
        return MeasuredPictures(levels: levels, parts: parts.map { picture in
            picture.map { $0 * pow(parts[0].reduce(0, +) / picture.reduce(0, +), exposure) }
        })
    }

    private static let noRoomLight = MadeUpRoom.daylight.map { _ in 0.0 }

    // REQ-LOOK-LIGHT-RESPONSE.C1, DEC-RESPONSE-FROM-ONE-ROOM: of three lights, two in the same place cannot be told apart.
    // Both say so and still say which side they light, and the third keeps its figures.
    @Test(arguments: [MadeUpRoom.lit, MadeUpRoom.dark], MadeUpRoom.tones)
    func twoLightsInTheSamePlaceAreUnknownAndTheThirdIsNot(ambient: MadeUpRoom.Glow, skin: [Double]) {
        var room = MadeUpRoom(lights: [Self.left, Self.left.map { $0 / 2 }, Self.right])
        (room.ambient, room.skin) = (ambient, skin)
        let effects = room.pictures().effects() ?? []
        #expect(effects.map { $0.left == nil && $0.right == nil } == [true, true, false])
        #expect(effects.map(\.lights) == [.mostlyLeft, .mostlyLeft, .mostlyRight])
        #expect(abs((effects.last?.right ?? 0) - room.truth[2][1]) <= 0.1)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C1, DEC-RESPONSE-FROM-ONE-ROOM: the two are judged together for the side, as the answer may give
    // nearly all of their light to one of them.
    @Test func twoLightsInTheSamePlaceFavourTheSameSide() {
        let effects = Self.exact(Self.noRoomLight, [Self.left, Self.left.map { $0 / 50 }, Self.right]).effects()
        #expect(effects?.map(\.lights) == [.mostlyLeft, .mostlyLeft, .mostlyRight])
    }

    // DEC-STARTING-LIMITS: two lights count as alike from an agreement of 0.97 on.
    @Test(arguments: [(0.24, true), (0.245, false)])
    func twoLightsThatAreNearlyAlikeAreToldApartFromTheLimitOn(apart: Double, areAlike: Bool) {
        let other = zip(Self.left, Self.behind).map { $0 + apart * $1 }
        let effects = Self.exact(Self.noRoomLight, [Self.left, other, Self.right]).effects()
        #expect(effects?.map { $0.left == nil } == [areAlike, areAlike, false])
    }

    // DEC-STARTING-LIMITS: a figure is shown as long as it is sure to 0.1, here with a half level of 0.45 or 0.55.
    @Test(arguments: [(0.175, true), (0.179, false)])
    func aFigureThatCannotBeSettledIsUnknown(roomLight: Double, isKnown: Bool) {
        let effect = Self.exact(MadeUpRoom.daylight.map { $0 * roomLight }, [Self.left]).effects()?.first
        #expect((effect?.right != nil) == isKnown)
        #expect(effect?.left != nil)
        #expect(effect?.lights == .mostlyLeft)
    }

    // DEC-STARTING-LIMITS: nor is a figure shown for the side that a light favours if the light looks almost the same as the
    // camera adjusting itself.
    @Test func aLightThatCouldBeTheCameraAdjustingIsUnknown() {
        let wave = Self.left.indices.map { $0 % 2 == 0 ? 0.012 : -0.012 }
        let pictures = Self.exact(wave.map { _ in 0.1 }, [wave.map { 0.1 + $0 }, wave.map { 0.1 - $0 }], exposure: 1)
        let effects = pictures.effects()
        #expect(effects != nil)
        #expect(effects?.first?.left == nil)
        #expect(effects?.last?.right == nil)
    }

    // DEC-STARTING-LIMITS: two rooms made up by chance, each with one figure or more that the lower half level, or an exposure
    // that moved less than it seems, leaves open.
    @Test(arguments: [(65, 0.4, 0.0, 0.5, [false, true, true, true]), (195, 0.02, 2.5, 1, [true, true, false, false])])
    func everyDoubtCounts(seed: UInt64, roomLight: Double, evenness: Double, exposure: Double, areKnown: [Bool]) {
        var chance = Noise(seed: seed * 977)
        _ = chance.even()
        func glow(_ most: Double) -> MadeUpRoom.Glow { (0..<8).map { _ in most * (evenness + chance.even()) / (evenness + 1) } }
        let effects = Self.exact(glow(roomLight), [glow(0.15), glow(0.15)], exposure: exposure).effects() ?? []
        #expect(effects.flatMap { [$0.left != nil, $0.right != nil] } == areKnown)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2, DEC-STARTING-LIMITS: nothing is shown when the room light changed for good, as the last
    // picture shows, or for a while, as with a cloud. Each pair is just below and just above 0.06 left unexplained.
    @Test(arguments: [(6, 0.127, true), (6, 0.128, false), (3, 0.428, true), (3, 0.429, false)])
    func aChangeOfTheRoomLightIsNoticed(picture: Int, change: Double, isShown: Bool) {
        var pictures = Self.exact(MadeUpRoom.daylight, [Self.left, Self.right])
        for part in [0, 2, 4, 6] { pictures.parts[picture][part] *= 1 + change }
        #expect((pictures.effects() != nil) == isShown)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2: a curtain or a ceiling light, between any two pictures, with a camera that evens it out.
    @Test(arguments: [0.25, 0.5, 2, 4], [0, 0.5, 1])
    func aRoomThatGetsBrighterOrDarkerIsNoticed(change: Double, exposure: Double) {
        for lights in [[Self.left], [Self.left, Self.right], [Self.left, Self.right, Self.behind]] {
            var before = MadeUpRoom(lights: lights)
            before.exposure = exposure
            var after = before
            after.ambient = before.ambient.map { $0 * change }
            let pictures = before.pictures(), later = after.pictures()
            for step in 1..<pictures.parts.count {
                var mixed = pictures
                mixed.parts.replaceSubrange(step..., with: later.parts[step...])
                #expect(mixed.effects() == nil)
            }
        }
    }

    // REQ-LOOK-LIGHT-RESPONSE.C1: in words, what a light does for the face.
    @Test(arguments: [(1.26, LightEffect.Lights.mostlyLeft), (1.24, .bothSides), (1 / 1.24, .bothSides), (1 / 1.26, .mostlyRight)])
    func aLightFavoursASideOnlyIfThatGetsMuchMore(ratio: Double, lights: LightEffect.Lights) {
        let light = Self.left.indices.map { $0 < 4 ? ($0 % 2 == 0 ? 0.1 * ratio : 0.1) : 0.01 }
        #expect(Self.exact(Self.noRoomLight, [light]).effects()?.first?.lights == lights)
    }

    @Test(arguments: [(0.102, LightEffect.Lights.bothSides), (0.098, .behind)])
    func aLightThatTheFaceHardlyGetsIsBehind(share: Double, lights: LightEffect.Lights) {
        let front = Self.left.indices.map { $0 < 4 ? 0.1 : 0.01 + 0.002 * Double($0) }
        let back = Self.left.indices.map { $0 < 4 ? 0.1 * share / (1 - share) : 0.1 }
        #expect(Self.exact(Self.noRoomLight, [front, back]).effects()?.last?.lights == lights)
    }

    // DEC-STARTING-LIMITS: just below, at and just above a tenth of the light on the face, a tenth of that on the background, and
    // 1.25 times as much on one side as on the other.
    @Test(arguments: [
        (0.1, 1.24, 1.0, 1.0, true, LightEffect.Lights.bothSides), (0.1, 1.25, 1, 1, false, .mostlyLeft),
        (0.101, 1.26, 1, 1, true, .mostlyLeft), (0.1, 1, 1.24, 1, true, .bothSides), (0.1, 1, 1.25, 1, true, .mostlyRight),
        (0.1, 1, 1.26, 1, false, .mostlyRight), (0.099, 2, 1, 0.099, true, .hardlyAnything), (0.099, 2, 1, 0.1, true, .behind),
        (0.099, 2, 1, 0.101, true, .behind), (0.099, 2, 1, 0.101, false, nil),
    ])
    func inWordsFromTheLimitsOn(onFace: Double, left: Double, right: Double, behind: Double, isKnown: Bool,
                                lights: LightEffect.Lights?) {
        #expect(LightEffect.Lights(onFace: onFace, left: left, right: right, behind: behind, isKnown: isKnown) == lights)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C1: two lights in the same place behind the user cannot be told apart, and next to nothing of them
    // reaches the face. No guess is given for them.
    @Test func whereNothingIsKnownNoGuessIsGiven() {
        let back = Self.behind.enumerated().map { $0 < 4 ? 0 : $1 }
        let effects = Self.exact(MadeUpRoom.daylight, [back, back, Self.left]).effects() ?? []
        #expect(effects.map(\.lights) == [nil, nil, .mostlyLeft])
        #expect(effects.map { $0.left == nil } == [true, true, false])
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2: a part that is as good as black, where the camera shows only its own noise, is no change of the
    // room.
    @Test func whatIsTooDarkToReadIsNoChange() {
        var pictures = Self.exact(MadeUpRoom.daylight, [Self.left, Self.right])
        for picture in pictures.parts.indices { pictures.parts[picture].append(picture == 0 ? 0.0001 : 0.0012) }
        #expect(pictures.effects() != nil)
    }

    @Test func aLightThatNobodySeesDoesHardlyAnything() {
        #expect(Self.exact(MadeUpRoom.daylight, [Self.left, Self.noRoomLight]).effects()?.last
            == LightEffect(left: 0, right: 0, lights: .hardlyAnything))
    }
}
