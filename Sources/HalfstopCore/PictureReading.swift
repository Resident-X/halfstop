import Foundation

// How bright the parts of a picture are. Only these numbers and the place of the eyes go any further, never the picture
// (OBL-CAMERA-PRIVACY).

/// Where the two eyes are in the picture, in points from its top left.
public struct Eyes: Equatable, Sendable {
    struct Point: Equatable { var x, y: Double }

    /// By their place in the picture, which is not mirrored: the user's right eye is on its left.
    var onPictureLeft, onPictureRight: Point

    public init(_ one: (x: Double, y: Double), _ other: (x: Double, y: Double)) {
        let (left, right) = one.x <= other.x ? (one, other) : (other, one)
        onPictureLeft = Point(x: left.x, y: left.y)
        onPictureRight = Point(x: right.x, y: right.y)
    }

    var distance: Double { hypot(onPictureRight.x - onPictureLeft.x, onPictureRight.y - onPictureLeft.y) }
    var middle: Point {
        Point(x: (onPictureLeft.x + onPictureRight.x) / 2, y: (onPictureLeft.y + onPictureRight.y) / 2)
    }

    /// Small movements do not count, as nobody sits quite still and the eyes are not found to the point.
    func isStill(from other: Eyes) -> Bool {
        hypot(middle.x - other.middle.x, middle.y - other.middle.y) <= Limits.moving * other.distance
            && abs(distance - other.distance) <= Limits.resizing * other.distance
    }
}

/// What one picture of the camera says.
public struct PictureReading: Equatable, Sendable {
    enum Face { case seen, moved, missing, tooDarkToSee }

    /// The brightness of the whole picture, in linear light from 0 to 1.
    var overall: Double
    var face: Face
    /// The face that the parts are counted from. Nothing as long as none has been seen.
    var place: Eyes?
    /// The parts of the face and then those of the background. Empty without a place.
    var parts: [Double]
    var isTooBright: [Bool]
}

/// A picture as the camera gives it: blue, green, red and one unused byte for each point.
public struct PicturePoints {
    var bytes: UnsafeRawBufferPointer
    var width, height, bytesPerRow: Int

    public init(bytes: UnsafeRawBufferPointer, width: Int, height: Int, bytesPerRow: Int) {
        (self.bytes, self.width, self.height, self.bytesPerRow) = (bytes, width, height, bytesPerRow)
    }
}

/// Reads one picture after another and remembers only where the face was.
public struct PictureReader {
    private static let columns = 4, rows = 3
    private static let faceParts = FacePart.allCases.count
    /// Enough points to read a brightness, however large the picture is.
    private static let sampledWidth = 320
    /// A face that stays somewhere else for this many pictures is where the user sits now.
    private static let picturesToSettle = 5
    private static let linear: [Double] = (0...255).map {
        let value = Double($0) / 255
        return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }

    private var place: Eyes?
    private var last: Eyes?
    private var picturesMoved = 0

    public init() {}

    /// `faces` are all that were found. The largest is the user's.
    public mutating func read(_ picture: PicturePoints, faces: [Eyes]) -> PictureReading {
        let found = faces.filter { $0.distance > 0 }.max { $0.distance < $1.distance }
        if let found, place == nil { (place, last) = (found, found) }
        guard let first = place else {
            let all = means(picture, count: 1) { _, _ in 0 }
            return PictureReading(overall: all.brightness[0], face: .missing, place: nil, parts: [], isTooBright: [])
        }

        let spot = measure(picture, eyes: last ?? first, first: first)
        guard let found, found.isStill(from: first) else {
            // Where it is too dark to see a face, one need not be found, and one found elsewhere is not believed.
            guard !spot.isFaceDark, found != nil else {
                picturesMoved = 0
                return spot.reading(spot.isFaceDark ? .tooDarkToSee : .missing, place: first)
            }
            picturesMoved += 1
            guard let found, picturesMoved >= Self.picturesToSettle else { return spot.reading(.moved, place: first) }
            (place, last, picturesMoved) = (found, found, 0)
            return measure(picture, eyes: found, first: found).reading(.seen, place: found)
        }
        picturesMoved = 0
        guard found != last else { return spot.reading(.seen, place: first) }
        last = found
        return measure(picture, eyes: found, first: first).reading(.seen, place: first)
    }

    private struct Measured {
        var overall: Double
        var parts: [Double]
        var isTooBright: [Bool]
        var isFaceDark: Bool

        func reading(_ face: PictureReading.Face, place: Eyes) -> PictureReading {
            PictureReading(overall: overall, face: face, place: place, parts: parts, isTooBright: isTooBright)
        }
    }

    /// The parts of the face follow the eyes. The background is a coarse grid without the first face, with room around it,
    /// and everything below it.
    private func measure(_ picture: PicturePoints, eyes: Eyes, first: Eyes) -> Measured {
        let (middle, unit) = (eyes.middle, eyes.distance), (away, room) = (first.middle, first.distance)
        let cells = Self.columns * Self.rows
        let all = means(picture, count: Self.faceParts + cells) { x, y in
            let across = (x - middle.x) / unit, down = (y - middle.y) / unit
            if (0.15...0.85).contains(abs(across)) {
                let isLeft = across > 0
                if (-0.85 ... -0.35).contains(down) { return (isLeft ? FacePart.upperLeft : .upperRight).rawValue }
                if (0.3...1.3).contains(down) { return (isLeft ? FacePart.lowerLeft : .lowerRight).rawValue }
            }
            guard abs(x - away.x) > 1.8 * room || y < away.y - 1.8 * room else { return nil }
            let column = min(Self.columns - 1, Int(x * Double(Self.columns) / Double(picture.width)))
            let row = min(Self.rows - 1, Int(y * Double(Self.rows) / Double(picture.height)))
            return Self.faceParts + row * Self.columns + column
        }
        // A part with next to nothing of it in the picture would only add noise. It is the same ones each time.
        let enough = (all.counts.reduce(0, +) / all.counts.count) / 10
        let kept = all.counts.indices.filter { $0 < Self.faceParts || all.counts[$0] > enough }
        let parts = kept.map { all.brightness[$0] }
        let face = parts.prefix(Self.faceParts).reduce(0, +) / Double(Self.faceParts)
        let background = parts.dropFirst(Self.faceParts)
        let around = background.reduce(0, +) / Double(max(1, background.count))
        return Measured(overall: all.overall, parts: parts, isTooBright: kept.map { all.clipped[$0] > Limits.clipped },
                        isFaceDark: face < Limits.darkestFace || face < around * Limits.darkestAgainstBackground)
    }

    /// The mean brightness of each part, and how much of it is as bright as the camera can show.
    private func means(_ picture: PicturePoints, count: Int, part: (Double, Double) -> Int?)
        -> (overall: Double, brightness: [Double], clipped: [Double], counts: [Int]) {
        var sums = [Double](repeating: 0, count: count), counts = [Int](repeating: 0, count: count), full = counts
        var total = 0.0, points = 0
        let step = max(1, picture.width / Self.sampledWidth)
        for y in stride(from: 0, to: picture.height, by: step) {
            for x in stride(from: 0, to: picture.width, by: step) {
                let at = y * picture.bytesPerRow + x * 4
                let blue = picture.bytes[at], green = picture.bytes[at + 1], red = picture.bytes[at + 2]
                let brightness = 0.0722 * Self.linear[Int(blue)] + 0.7152 * Self.linear[Int(green)]
                    + 0.2126 * Self.linear[Int(red)]
                total += brightness
                points += 1
                guard let part = part(Double(x), Double(y)) else { continue }
                sums[part] += brightness
                counts[part] += 1
                if max(blue, green, red) >= 250 { full[part] += 1 }
            }
        }
        return (total / Double(max(1, points)), zip(sums, counts).map { $0 / Double(max(1, $1)) },
                zip(full, counts).map { Double($0) / Double(max(1, $1)) }, counts)
    }
}
