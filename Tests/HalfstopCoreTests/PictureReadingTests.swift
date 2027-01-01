import Testing
@testable import HalfstopCore

/// Reads grey pictures of 400 by 300 points, with the eyes 100 points apart.
private struct Reading {
    static let eyes = Eyes((150, 120), (250, 120))
    var reader = PictureReader()

    mutating func read(_ faces: [Eyes], grey: (Int, Int) -> UInt8) -> PictureReading {
        var bytes = [UInt8](repeating: 255, count: 400 * 300 * 4)
        for point in 0..<(400 * 300) {
            let grey = grey(point % 400, point / 400)
            for offset in 0..<3 { bytes[point * 4 + offset] = grey }
        }
        return bytes.withUnsafeBytes {
            reader.read(PicturePoints(bytes: $0, width: 400, height: 300, bytesPerRow: 1600), faces: faces)
        }
    }
    static func isOnFace(_ x: Int, _ y: Int) -> Bool { (90...310).contains(x) && y >= 20 }
}

struct PictureReadingTests {
    // REQ-LOOK-LIGHT-RESPONSE.C1: left and right are the user's own, and the picture is not mirrored.
    @Test func theUsersLeftIsOnTheRightOfThePicture() {
        var reading = Reading()
        let parts = reading.read([Reading.eyes]) { x, y in x > 200 ? (y < 120 ? 255 : 188) : 0 }.parts
        #expect(parts[FacePart.upperLeft.rawValue] > 0.99)
        #expect((0.49...0.51).contains(parts[FacePart.lowerLeft.rawValue]))
        #expect(parts[FacePart.upperRight.rawValue] == 0)
        #expect(parts[FacePart.lowerRight.rawValue] == 0)
    }

    // DEC-STARTING-LIMITS: small movements do not count, larger ones do.
    @Test(arguments: [(35.0, 0.0, true), (36, 0, false), (0, 15, true), (0, 16, false), (0, -15, true), (0, -16, false)])
    func onlyAClearMovementCounts(moved: Double, wider: Double, isStill: Bool) {
        var reading = Reading()
        _ = reading.read([Reading.eyes]) { _, _ in 128 }
        let eyes = Eyes((150 + moved - wider / 2, 120), (250 + moved + wider / 2, 120))
        #expect(reading.read([eyes]) { _, _ in 128 }.face == (isStill ? .seen : .moved))
    }

    // DEC-STARTING-LIMITS: a face may be missing where its place is darker than 0.02, here grey 38 and 39, or than a quarter
    // of the background, here grey 99 and 100 before grey 188.
    @Test(arguments: [(UInt8(38), UInt8(0), true), (39, 0, false), (99, 188, true), (100, 188, false)])
    func aFaceMayBeMissingOnlyWhereItIsTooDark(face: UInt8, background: UInt8, isTooDark: Bool) {
        var reading = Reading()
        _ = reading.read([Reading.eyes]) { _, _ in 128 }
        let missing = reading.read([]) { Reading.isOnFace($0, $1) ? face : background }
        #expect(missing.face == (isTooDark ? .tooDarkToSee : .missing))
        // Something taken for eyes in the dark is not the user moving.
        let elsewhere = reading.read([Eyes((10, 50), (40, 50))]) { Reading.isOnFace($0, $1) ? face : background }
        #expect(elsewhere.face == (isTooDark ? .tooDarkToSee : .moved))
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2: a part that is too bright to read is noticed, and a small shine on the skin is not.
    @Test(arguments: [(2, false), (3, true)])
    func aPartIsTooBrightOnlyIfMoreThanALittleOfItIs(rows: Int, isTooBright: Bool) {
        var reading = Reading()
        // The upper left part is 51 rows high, from row 35 on.
        let parts = reading.read([Reading.eyes]) { x, y in x > 200 && (35..<(35 + rows)).contains(y) ? 250 : 128 }.isTooBright
        #expect(parts[FacePart.upperLeft.rawValue] == isTooBright)
        #expect(!parts[FacePart.lowerLeft.rawValue])
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2: of several people, the one nearest to the camera is the user.
    @Test func theLargestFaceCounts() {
        var reading = Reading()
        let behind = Eyes((20, 60), (50, 60))
        #expect(reading.read([behind, Reading.eyes]) { _, _ in 128 }.place == Reading.eyes)
        #expect(reading.read([behind, Reading.eyes, behind]) { _, _ in 128 }.face == .seen)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2: whoever sits down somewhere else and stays there is found there.
    @Test func afterAMoveTheNewPlaceCounts() {
        var reading = Reading()
        _ = reading.read([Reading.eyes]) { _, _ in 128 }
        let new = Eyes((210, 120), (310, 120))
        #expect((1...4).allSatisfy { _ in reading.read([new]) { _, _ in 128 }.face == .moved })
        #expect(reading.read([new]) { _, _ in 128 }.place == new)
    }
}
