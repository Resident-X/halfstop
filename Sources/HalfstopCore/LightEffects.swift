import Foundation

// What each light does, worked out from pictures (DEC-RESPONSE-FROM-ONE-ROOM). No input, output or clock.

/// The parts of the face, named from the user's own point of view. In every list of parts they come first, in this order.
enum FacePart: Int, CaseIterable { case upperLeft, upperRight, lowerLeft, lowerRight }

/// What one light does, with all lights on at the measuring level.
struct LightEffect: Equatable, Sendable {
    enum Lights: Equatable, Sendable {
        case mostlyLeft, mostlyRight, bothSides, behind, hardlyAnything

        /// From its larger share of the light on a side of the face, how bright it makes each side, and its share of the
        /// light on the background. Without much on the face, only known figures say anything.
        init?(onFace: Double, left: Double, right: Double, behind: Double, isKnown: Bool) {
            if onFace >= Limits.noticeableShare {
                self = left >= right * Limits.favouredSide ? .mostlyLeft
                    : right >= left * Limits.favouredSide ? .mostlyRight : .bothSides
            } else if isKnown {
                self = behind >= Limits.noticeableShare ? .behind : .hardlyAnything
            } else {
                return nil
            }
        }
    }

    /// Its share of the light on the left and on the right side of the face. Nothing where the pictures cannot settle it.
    var left: Double?
    var right: Double?
    /// The side is its best guess where no share is known. Nothing if even that cannot be told.
    var lights: Lights?
}

/// The pictures of one measurement: how far each light was on, and how bright each part was, in linear light.
struct MeasuredPictures {
    /// How strongly the camera's own noise shows, as a part of the brightness and as a floor below it.
    private static let noise = 0.005, floor = 0.0005
    private static let rounds = 3
    private static let noisyAnswers = 10

    /// For each picture, for each light: 0 for off, 0.5 for half and 1 for the whole measuring level.
    var levels: [[Double]]
    /// For each picture, the parts of the face and then those of the background.
    var parts: [[Double]]

    /// The steps of a measurement: all lights, each by itself at half and then whole, none, and all again. For one light,
    /// all lights is that light by itself.
    static func plan(lights: Int) -> [[Double]] {
        let all = [Double](repeating: 1, count: lights)
        let alone: [[Double]] = (0..<lights).flatMap { light in
            (lights == 1 ? [0.5] : [0.5, 1]).map { level in (0..<lights).map { $0 == light ? level : 0.0 } }
        }
        return [all] + alone + [all.map { _ in 0 }, all]
    }

    /// Nothing if one steady room cannot explain the pictures.
    func effects() -> [LightEffect]? {
        guard changeOfTheRoom <= Limits.unexplained else { return nil }
        let room = explain()
        guard room.unexplained <= Limits.unexplained else { return nil }
        let shares = room.shares
        // The same pictures, with the half level and the camera's exposure taken to be somewhat different.
        let others = Limits.halfLevels.map { explain(half: $0).shares } + Limits.exposureFreedoms.map { explain(freedom: $0).shares }
        var noise = Noise(seed: 11)
        let noisy = (0..<Self.noisyAnswers).map { _ in disturbed(as: room.unexplained, by: &noise).explain() }
        let noisyShares = noisy.map(\.shares)
        let pairs = Set(([room] + noisy).flatMap(\.alike))

        func share(_ light: Int, _ side: Int) -> Double? {
            guard !pairs.contains(where: { $0.contains(light) }) else { return nil }
            let share = shares[light][side]
            let moved = others.map { abs($0[light][side] - share) }.max() ?? 0
            let variance = noisyShares.map { ($0[light][side] - share) * ($0[light][side] - share) }.reduce(0, +)
                / Double(Self.noisyAnswers)
            return moved + 2 * variance.squareRoot() <= Limits.shareTolerance ? share : nil
        }
        return shares.indices.map { light in
            let (left, right) = (share(light, 0), share(light, 1))
            // Two that look alike favour the same side, also when the answer gives all of it to one of them.
            let group = pairs.filter { $0.contains(light) }.reduce(into: Set([light])) { $0.formUnion($1) }
            return LightEffect(left: left, right: right, lights: room.lights(group, isKnown: left != nil && right != nil))
        }
    }

    /// How far the first and the last picture differ, which have the same lights on, apart from how much the camera brightened
    /// each. The pictures together leave a changed room many ways to pass for a steady one. These two leave it none.
    private var changeOfTheRoom: Double {
        let changes = zip(parts[0], parts[parts.count - 1]).filter { max($0, $1) > 10 * Self.floor }.map { $1 / max($0, Self.floor) }
        let usual = changes.reduce(0, +) / Double(changes.count)
        let squares = changes.map { ($0 / usual - 1) * ($0 / usual - 1) }
        return changes.isEmpty ? 0 : (squares.reduce(0, +) / Double(changes.count)).squareRoot()
    }

    /// One steady room: what the room itself and each light give each part, as bright as in the first picture.
    private struct Room {
        /// The room's own light comes first.
        var glow: [[Double]]
        /// The largest part of any picture's brightness that this room leaves unexplained.
        var unexplained: Double

        private func onSide(_ source: Int, _ side: Int) -> Double {
            max(0, glow[source][side] + glow[source][side + 2])
        }

        /// For each light its share of the light on the left and on the right side of the face.
        var shares: [[Double]] {
            (1..<glow.count).map { light in
                (0..<2).map { side in
                    onSide(light, side) / max(1e-9, glow.indices.map { onSide($0, side) }.reduce(0, +))
                }
            }
        }

        /// The pairs of lights whose patterns cannot be told apart. Two lights alone are told apart by their levels.
        var alike: [Set<Int>] {
            guard glow.count > 3 else { return [] }
            func product(_ one: [Double], _ other: [Double]) -> Double {
                zip(one, other).map { max(0, $0) * max(0, $1) }.reduce(0, +)
            }
            return (1..<glow.count).flatMap { one in
                (one + 1..<glow.count).compactMap { other in
                    let (a, b) = (glow[one], glow[other])
                    let likeness = product(a, b) / (product(a, a) * product(b, b) + 1e-18).squareRoot()
                    return likeness > Limits.likeness ? [one - 1, other - 1] : nil
                }
            }
        }

        func lights(_ group: Set<Int>, isKnown: Bool) -> LightEffect.Lights? {
            func sum(_ value: (Int) -> Double) -> Double { group.map { value($0 + 1) }.reduce(0, +) }
            func behind(_ source: Int) -> Double { glow[source].dropFirst(FacePart.allCases.count).map { max(0, $0) }.reduce(0, +) }
            return LightEffect.Lights(onFace: group.flatMap { shares[$0] }.max() ?? 0,
                                      left: sum { onSide($0, 0) }, right: sum { onSide($0, 1) },
                                      behind: sum(behind) / max(1e-9, glow.indices.map(behind).reduce(0, +)), isKnown: isKnown)
        }
    }

    /// Finds the room, and how much the camera brightened each picture, by least squares. Every value counts by how well it
    /// can be read. `freedom` is how far the exposure may have moved, compared with how far it seems to have.
    private func explain(half: Double = 0.5, freedom: Double = 1) -> Room {
        let sources = levels.map { [1] + $0.map { $0 == 0.5 ? half : $0 } }
        let pictures = parts.indices, sourceCount = sources[0].count
        let trust = exposurePriors().map { 1 / ($0 * $0 * freedom * freedom) }
        var gains = pictures.map { _ in 1.0 }

        func weights(_ part: Int) -> [Double] {
            pictures.map { picture in
                let value = parts[picture][part], spread = Self.noise * value, gain = gains[picture]
                return 1 / (gain * gain * (spread * spread + Self.floor * Self.floor))
            }
        }
        func normal(_ weights: [Double]) -> [[Double]] {
            var sums = [[Double]](repeating: [Double](repeating: 0, count: sourceCount), count: sourceCount)
            for picture in pictures {
                for (row, level) in sources[picture].enumerated() where level != 0 {
                    sums[row].add(sources[picture], times: weights[picture] * level)
                }
            }
            return sums
        }

        for _ in 0..<Self.rounds {
            // What is left unexplained by the best room, as a function of the gains.
            var system = pictures.map { picture in pictures.map { $0 == picture ? trust[picture] : 0 } }
            for part in parts[0].indices {
                let weights = weights(part)
                let bright = pictures.map { weights[$0] * parts[$0][part] }
                let fits = solve(normal(weights), (0..<sourceCount).map { source in pictures.map { sources[$0][source] } })
                for row in pictures {
                    // What the best room gives this picture, from what every picture says.
                    var given = [Double](repeating: 0, count: pictures.count)
                    for (source, level) in sources[row].enumerated() where level != 0 {
                        given.add(fits[source], times: level)
                    }
                    for column in pictures { given[column] *= bright[column] }
                    system[row].add(given, times: -bright[row])
                    system[row][row] += bright[row] * parts[row][part]
                }
            }
            let found = solve(system, trust.map { [$0] }).map { max($0[0], 1e-4) }
            gains = found.map { $0 / found[0] }
        }

        var glow = [[Double]](repeating: [], count: sourceCount)
        for part in parts[0].indices {
            let weights = weights(part)
            let sums = (0..<sourceCount).map { source in
                [pictures.map { weights[$0] * sources[$0][source] * gains[$0] * parts[$0][part] }.reduce(0, +)]
            }
            for (source, value) in solve(normal(weights), sums).enumerated() { glow[source].append(value[0]) }
        }
        return Room(glow: glow, unexplained: unexplained(glow, sources, gains))
    }

    /// How far the camera may have moved its exposure for each picture: as far as the parts moved apart from the first and
    /// the last picture. Parts too dark to read do not say.
    private func exposurePriors() -> [Double] {
        let usual = zip(parts[0], parts[parts.count - 1]).map { ($0 + $1) / 2 }
        return parts.map { picture in
            let moves = zip(picture, usual).filter { max($0, $1) > 10 * Self.floor }
                .map { log(max($0, Self.floor) / max($1, Self.floor)) }
            return max(0.02, (moves.max() ?? 1) - (moves.min() ?? 0))
        }
    }

    /// Compared with the brightest that each part gets, as a part that is dark in one picture would otherwise count most.
    private func unexplained(_ glow: [[Double]], _ sources: [[Double]], _ gains: [Double]) -> Double {
        let brightest = parts[0].indices.map { part in parts.indices.map { gains[$0] * parts[$0][part] }.max() ?? 0 }
        return parts.indices.map { picture in
            let gain = gains[picture]
            let squares = parts[picture].indices.map { part in
                let explained = glow.indices.map { sources[picture][$0] * glow[$0][part] }.reduce(0, +)
                let rest = max(0, abs(gain * parts[picture][part] - explained) - 2 * gain * Self.floor)
                let share = rest / max(brightest[part], 1e-9)
                return share * share
            }
            return (squares.reduce(0, +) / Double(squares.count)).squareRoot()
        }.max() ?? 0
    }

    /// The same pictures with the noise that is expected at their brightness, or as much as they turned out to have.
    private func disturbed(as unexplained: Double, by noise: inout Noise) -> MeasuredPictures {
        let strength = max(Self.noise, min(unexplained, 0.02))
        var other = self
        for picture in parts.indices {
            for part in parts[picture].indices {
                let value = parts[picture][part], spread = strength * value
                other.parts[picture][part] = max(0, value + (spread * spread + Self.floor * Self.floor).squareRoot() * noise.next())
            }
        }
        return other
    }
}

/// Noise that is the same each time, so that the same pictures always give the same answer.
struct Noise {
    private var state: UInt64
    init(seed: UInt64) { state = seed }

    /// Evenly spread from 0 to 1.
    mutating func even() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(state >> 33) / Double(1 << 31)
    }

    /// Around 0, mostly within 1 of it.
    mutating func next() -> Double {
        var sum = -6.0
        for _ in 0..<12 { sum += even() }
        return sum
    }
}

/// Solves a system of linear equations for several right sides at once.
private func solve(_ equations: [[Double]], _ rightSides: [[Double]]) -> [[Double]] {
    let count = equations.count
    var rows = zip(equations, rightSides).map { $0 + $1 }
    for pivot in 0..<count {
        let best = (pivot..<count).max { abs(rows[$0][pivot]) < abs(rows[$1][pivot]) } ?? pivot
        rows.swapAt(pivot, best)
        let lead = rows[pivot]
        for row in 0..<count where row != pivot { rows[row].add(lead, times: -rows[row][pivot] / lead[pivot]) }
    }
    return (0..<count).map { row in rows[row][count...].map { $0 / rows[row][row] } }
}

extension [Double] {
    /// By far the most of the work, so it is written for speed also where the compiler does not optimise.
    fileprivate mutating func add(_ other: [Double], times factor: Double) {
        var index = 0
        while index < count {
            self[index] += factor * other[index]
            index += 1
        }
    }
}
