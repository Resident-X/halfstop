import Testing
@testable import HalfstopCore

/// One light is measured, with readings that are made up one by one.
@MainActor private final class Run {
    let clock = SimulatedClock()
    /// Whether the light confirms at once what it is told.
    var obeys = true
    private(set) var hasBorrowed = false
    private(set) var problem: MeasuringProblem?
    private(set) lazy var measurement = Measurement(
        lights: ["A"], scheduler: clock, borrow: { self.hasBorrowed = true },
        set: { _, _, done in if self.obeys { done() } }, changed: {},
        ended: { if case .failure(let failure) = $0 { self.problem = failure.problem } })

    init() { _ = measurement }

    var picturesDone: Int? { measurement.picturesDone }

    func take(_ brightness: [Double], face: PictureReading.Face = .seen, overall: Double = 0.2) {
        for brightness in brightness {
            measurement.take(PictureReading(overall: overall, face: face, place: face == .missing ? nil : Eyes((1, 1), (3, 1)),
                                            parts: [brightness], isTooBright: [false]))
        }
    }

    /// A picture every 200 ms, which shows no face unless it is said, up to the given time.
    func wait(until milliseconds: Int, face: PictureReading.Face? = nil) {
        while clock.milliseconds < milliseconds {
            if let face { take([0.2], face: face) }
            clock.advance(milliseconds: min(200, milliseconds - clock.milliseconds))
        }
    }
}

@MainActor struct MeasurementTests {
    private static let steady = [Double](repeating: 0.2, count: 6)

    // DEC-STARTING-LIMITS: a picture counts only what the camera gives a second after the light has changed.
    @Test func theLightHasASecondToSettle() {
        let run = Run()
        run.take([0.2])
        run.wait(until: 999)
        run.take(Self.steady)
        #expect(run.picturesDone == 0)
        run.wait(until: 1000)
        run.take(Self.steady.dropLast())
        #expect(run.picturesDone == 0)
        run.take([0.2])
        #expect(run.picturesDone == 1)
    }

    // DEC-STARTING-LIMITS: a camera that still adjusts by 2% is waited for, for up to four seconds after the change.
    @Test(arguments: [(0.981, true), (0.979, false)]) func theCameraHasTimeToSettle(later: Double, isSteady: Bool) {
        let run = Run()
        run.take([0.2])
        run.wait(until: 1000)
        run.take([0.2, 0.2, 0.2, 0.2 * later, 0.2 * later, 0.2 * later])
        #expect(run.picturesDone == (isSteady ? 1 : 0))
        run.wait(until: 3999)
        #expect(run.picturesDone == (isSteady ? 1 : 0))
        run.wait(until: 4000)
        #expect(run.picturesDone == 1)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2: a camera that gives no pictures, no face to be seen and a light that does not answer are
    // each waited for, but only for five seconds.
    @Test func nothingIsWaitedForMoreThanFiveSeconds() {
        let silent = Run(), faceless = Run(), disobeyed = Run()
        disobeyed.obeys = false
        for (run, face, problem) in [(silent, nil, .noPicture), (faceless, .missing, .noFace), (disobeyed, .seen, .light("A"))]
            as [(Run, PictureReading.Face?, MeasuringProblem)] {
            run.wait(until: 4999, face: face)
            #expect(run.problem == nil)
            run.wait(until: 5000, face: face)
            #expect(run.problem == problem)
        }
        #expect(!silent.hasBorrowed && !faceless.hasBorrowed && disobeyed.hasBorrowed)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C3: before a picture has shown a face, lights change only if it was too dark for one.
    @Test(arguments: [(0.019, true), (0.02, false)]) func withoutAFaceTheLightsChangeOnlyInTheDark(overall: Double, changes: Bool) {
        let run = Run()
        run.take([0.01], face: .missing, overall: overall)
        #expect(run.hasBorrowed == changes)
    }
}
