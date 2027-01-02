import CoreVideo
import Foundation
@testable import HalfstopCore
import simd

/// A head drawn by the computer from a few round shapes, real enough for macOS to find its eyes. It looks like nobody, and is
/// the same left and right. The picture is only ever in memory.
struct DrawnHead {
    enum Light: CaseIterable { case front, picturesLeft, picturesRight }

    private typealias Point = SIMD3<Double>
    private enum Stuff { case skin, eye, hair, clothes }
    /// What is seen at one point of the picture.
    private struct Spot {
        var stuff: Stuff
        var place: Point
        /// How much light comes from the front and from the side of this half.
        var front, near, far: Double
    }

    static let width = 240, height = 136
    /// Where the eyes are drawn.
    static let eyes = Eyes((108, 60), (132, 60))
    private static let spots: [[Spot?]] = draw()

    /// As bright as a camera makes it, whatever the light and the skin are.
    static func picture(_ light: Light, skin: [Double]) -> CVPixelBuffer {
        let skin = Point(skin[0], skin[1], skin[2])
        let colours: [Point] = (0..<height * width).map { index in
            let (x, row) = (index % width, spots[index / width])
            let isLeft = x < width / 2
            guard let spot = row[isLeft ? x : width - 1 - x] else { return Point(0.16, 0.17, 0.19) }
            let light = switch light {
            case .front: spot.front
            case .picturesLeft: isLeft ? spot.near : spot.far
            case .picturesRight: isLeft ? spot.far : spot.near
            }
            return colour(spot, skin) * light
        }
        let mean = colours.map { ($0.x + $0.y + $0.z) / 3 }.reduce(0, +) / Double(colours.count)

        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &made)
        let picture = made!
        CVPixelBufferLockBaseAddress(picture, [])
        defer { CVPixelBufferUnlockBaseAddress(picture, []) }
        let bytes = CVPixelBufferGetBaseAddress(picture)!.assumingMemoryBound(to: UInt8.self)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(picture)
        for y in 0..<height {
            for x in 0..<width {
                let colour = colours[y * width + x] * 0.18 / mean
                bytes[y * bytesPerRow + x * 4 + 3] = 255
                for (offset, value) in [colour.z, colour.y, colour.x].enumerated() {
                    let shown = value <= 0.0031308 ? 12.92 * value : 1.055 * pow(value, 1 / 2.4) - 0.055
                    bytes[y * bytesPerRow + x * 4 + offset] = UInt8(255 * min(1, shown))
                }
            }
        }
        return picture
    }

    private static func colour(_ spot: Spot, _ skin: Point) -> Point {
        let (x, y) = (abs(spot.place.x), spot.place.y)
        switch spot.stuff {
        case .hair: return Point(0.025, 0.018, 0.014)
        case .clothes: return Point(0.06, 0.08, 0.15)
        case .eye:
            let fromMiddle = hypot(x - 0.28, y - 0.035)
            return fromMiddle < 0.06 ? Point(0.05, 0.03, 0.02) : Point(0.75, 0.73, 0.7)
        case .skin:
            guard spot.place.z > 0.4 else { return skin }
            let brow = 0.295 - 1.5 * (x - 0.28) * (x - 0.28)
            if (0.1...0.46).contains(x), abs(y - brow) < 0.035 { return skin * 0.12 }
            if x < 0.2, abs(y + 0.53) < 0.1 { return abs(y + 0.53) < 0.012 ? skin * 0.15 : skin * Point(0.75, 0.42, 0.42) }
            return skin
        }
    }

    // MARK: The shapes. The middle of the head is at 0, it is 2 high, and y goes up and z to the camera.

    private static func draw() -> [[Spot?]] {
        let unit = 3.6 / Double(height)
        var spots = [[Spot?]](repeating: [], count: height)
        spots.withUnsafeMutableBufferPointer { spots in
            nonisolated(unsafe) let spots = spots
            DispatchQueue.concurrentPerform(iterations: height) { row in
                spots[row] = (0..<width / 2).map { column in
                    spot(x: (Double(column - width / 2) + 0.5) * unit, y: (0.45 * Double(height) - Double(row)) * unit)
                }
            }
        }
        return spots
    }

    private static func spot(x: Double, y: Double) -> Spot? {
        let camera = Point(0, 0, 7), direction = normalize(Point(x, y, 0) - camera)
        var place = camera + direction * 5
        for _ in 0..<60 {
            let (distance, stuff) = nearest(place)
            if distance < 0.004 { return lit(place, stuff) }
            place += direction * distance * 0.8
            if place.z < -1.5 { return nil }
        }
        return nil
    }

    private static func lit(_ place: Point, _ stuff: Stuff) -> Spot {
        let step = 0.005
        func slope(_ along: Point) -> Double { nearest(place + along * step).0 - nearest(place - along * step).0 }
        let outward = normalize(Point(slope(Point(1, 0, 0)), slope(Point(0, 1, 0)), slope(Point(0, 0, 1))))
        func light(_ from: Point) -> Double {
            let from = normalize(from)
            var (open, along) = (1.0, 0.05)
            while along < 1.5, open > 0 {
                let distance = nearest(place + from * along).0
                open = min(open, 10 * max(distance, 0) / along)
                along += max(distance, 0.06)
            }
            return 0.4 + max(0, dot(outward, from)) * open
        }
        return Spot(stuff: stuff, place: place, front: light(Point(0, 0.5, 1)), near: light(Point(-1, 0.2, 0.6)),
                    far: light(Point(1, 0.2, 0.6)))
    }

    private static func nearest(_ place: Point) -> (Double, Stuff) {
        let p = Point(abs(place.x), place.y, place.z)
        let eye = length(p - Point(0.28, 0.04, 0.55))
        let lid = max(abs(eye - 0.15) - 0.012, -ball(p, Point(0.28, 0.035, 0.7), Point(0.125, 0.055, 0.3)))
        let hair = max(ball(p, Point(0, 0.32, -0.18), Point(0.84, 0.9, 0.95)),
                       -ball(p, Point(0, -0.15, 0.75), Point(0.66, 0.85, 0.62)))
        let body = join(rod(p, Point(0, -0.7, -0.25), Point(0, -1.6, -0.3), 0.38),
                        ball(p, Point(0, -2.1, -0.35), Point(1.6, 0.65, 0.5)), 0.2)
        let all = [(head(p), Stuff.skin), (eye - 0.135, .eye), (lid, .skin), (hair, .hair), (body, p.y < -1.45 ? .clothes : .skin)]
        return all.min { $0.0 < $1.0 }!
    }

    private static func head(_ p: Point) -> Double {
        var head = ball(p, Point(0, 0.25, -0.12), Point(0.74, 0.82, 0.85))
        head = join(head, ball(p, Point(0, -0.35, 0.05), Point(0.56, 0.62, 0.62)), 0.25)      // jaw
        head = join(head, ball(p, Point(0, -0.78, 0.38), Point(0.24, 0.17, 0.2)), 0.25)       // chin
        head = join(head, rod(p, Point(0.12, 0.22, 0.66), Point(0.42, 0.2, 0.5), 0.07), 0.12)  // brow
        head = -join(-head, ball(p, Point(0.29, 0.04, 0.78), Point(0.17, 0.1, 0.14)), 0.12)   // hollow of the eye
        head = join(head, rod(p, Point(0, 0.12, 0.7), Point(0, -0.2, 0.86), 0.06), 0.1)       // nose
        head = join(head, ball(p, Point(0, -0.25, 0.82), Point(0.15, 0.08, 0.11)), 0.06)
        return join(head, rod(p, Point(0, -0.53, 0.68), Point(0.14, -0.53, 0.6), 0.07), 0.04)  // lips
    }

    /// How far a point is from a shape, and less than nothing inside it.
    private static func ball(_ p: Point, _ middle: Point, _ radius: Point) -> Double {
        let inside = length((p - middle) / radius)
        return inside * (inside - 1) / max(length((p - middle) / radius / radius), 1e-9)
    }

    private static func rod(_ p: Point, _ from: Point, _ to: Point, _ radius: Double) -> Double {
        let along = min(1, max(0, dot(p - from, to - from) / dot(to - from, to - from)))
        return length(p - from - (to - from) * along) - radius
    }

    /// Two shapes with a round edge between them.
    private static func join(_ one: Double, _ other: Double, _ round: Double) -> Double {
        let near = max(round - abs(one - other), 0) / round
        return min(one, other) - near * near * round / 4
    }
}
