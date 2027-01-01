@testable import Halfstop
@testable import HalfstopCore
import Testing

/// What macOS finds in a picture, for which the other tests put their own answer.
struct FaceFindingTests {
    // REQ-LOOK-LIGHT-RESPONSE.C1: the eyes are found whatever the skin is and wherever the light comes from, and the side
    // that it comes from is read as the brighter one.
    @Test(arguments: DrawnHead.Light.allCases, MadeUpRoom.tones)
    func theEyesAreFoundInEveryLightAndForEverySkin(light: DrawnHead.Light, skin: [Double]) throws {
        let picture = DrawnHead.picture(light, skin: skin)
        let found = FaceFinder.eyes(in: picture)
        #expect(found.count == 1 && found[0].isStill(from: DrawnHead.eyes))
        var reader = PictureReader()
        let parts = try #require(FaceFinder.read(picture, with: &reader)).parts
        try #require(!parts.isEmpty)
        let left = parts[FacePart.upperLeft.rawValue], right = parts[FacePart.upperRight.rawValue]
        switch light {
        case .front: #expect(max(left, right) < 1.2 * min(left, right))
        case .picturesLeft: #expect(right > 1.5 * left)
        case .picturesRight: #expect(left > 1.5 * right)
        }
    }
}
