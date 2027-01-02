import Testing
@testable import HalfstopCore

/// One light is measured, with readings that are made up one by one.
@MainActor private final class Run {
    let clock = SimulatedClock()
    /// Whether the light confirms at once what it is told.
    var obeys = true
    private(set) var hasBorrowed = false
    private(set) var problem: MeasuringProblem?
    private(set) var effects: [LightEffect]?
    /// For each step so far, what the light calls once it has done as told.
    private(set) var confirm: [() -> Void] = []
    private(set) lazy var measurement = Measurement(
        lights: ["A"], scheduler: clock, borrow: { self.hasBorrowed = true },
        set: { _, _, done in
            self.confirm.append(done)
            if self.obeys { done() }
        }, changed: {},
        ended: {
            switch $0 {
            case .success(let effects): self.effects = effects
            case .failure(let failure): self.problem = failure.problem
            }
        })

    init() { _ = measurement }

    var picturesDone: Int? { measurement.picturesDone }

    func take(_ brightness: [Double], face: PictureReading.Face = .seen, overall: Double = 0.2, isElsewhere: Bool = false,
              background: [Double] = [], tooBright: Int? = nil) {
        let place = isElsewhere ? Eyes((5, 1), (7, 1)) : Eyes((1, 1), (3, 1))
        for brightness in brightness {
            let parts = [brightness, brightness, brightness, brightness] + background
            measurement.take(PictureReading(overall: overall, face: face, place: face == .missing ? nil : place, parts: parts,
                                            isTooBright: parts.indices.map { $0 == tooBright }))
        }
    }

    /// Goes on to where the picture with this number, from 0, is taken. Those before show a steady room.
    func begin(picture: Int, background: [Double] = []) {
        if picturesDone == nil { take([0.2], background: background) }
        for step in (picturesDone ?? 0)..<picture {
            clock.advance(milliseconds: 1000)
            take(Array(repeating: Self.steadyRoom[step], count: 6), background: background)
        }
        clock.advance(milliseconds: 1000)
    }
    /// What one light gives at the whole level, at half, off and at the whole level again.
    static let steadyRoom = [0.2, 0.15, 0.1, 0.2]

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
    @Test(arguments: [(0.981, true), (0.979, false), (1.02, true), (1.021, false)])
    func theCameraHasTimeToSettle(later: Double, isSteady: Bool) {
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

    // REQ-LOOK-LIGHT-RESPONSE.C2: the face has to be seen in the first and the last picture, where all lights are on. In between
    // it may be too dark for that.
    @Test(arguments: [(0, false), (1, true), (2, true), (3, false)]) func theFaceIsSeenWhereAllLightsAreOn(picture: Int, mayBeDark: Bool) {
        let run = Run()
        run.begin(picture: picture)
        run.take(Array(repeating: Run.steadyRoom[picture], count: 6), face: .tooDarkToSee)
        #expect(run.picturesDone == (mayBeDark ? picture + 1 : picture))
        run.wait(until: run.clock.milliseconds + 3000)
        #expect(run.problem == (mayBeDark ? nil : .noFace))
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2: someone who sits down elsewhere during the first picture is measured there. Later the pictures
    // would no longer belong together.
    @Test func aNewPlaceCountsOnlyDuringTheFirstPicture() {
        let run = Run()
        run.begin(picture: 0)
        run.take([0.2, 0.2, 0.2])
        run.take([0.2, 0.2, 0.2], isElsewhere: true)
        #expect(run.picturesDone == 0)
        run.take([0.2, 0.2, 0.2], isElsewhere: true)
        #expect(run.picturesDone == 1 && run.problem == nil)
        run.take([0.2])
        #expect(run.problem == .moved)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2: a face that has moved does not count for a picture. Six readings that all came, but are of no
    // use, are the user's moving. Fewer are the camera's doing.
    @Test(arguments: [(5, MeasuringProblem.noPicture), (6, .moved), (7, .moved)])
    func aMovedFaceIsNotMeasured(readings: Int, problem: MeasuringProblem) {
        let run = Run()
        run.begin(picture: 1)
        run.take(Array(repeating: 0.15, count: 4))
        run.take(Array(repeating: 0.15, count: readings - 4), face: .moved)
        #expect(run.picturesDone == 1)
        run.wait(until: run.clock.milliseconds + 3000)
        #expect(run.problem == problem)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2: a part is too bright if it is so in most of a picture, and not in half of it. On the face that
    // ends the measurement. In the background the part is left out of every picture, here one that would not fit the rest.
    @Test(arguments: [(3, false), (4, true), (5, true)]) func aPartIsTooBrightIfItMostlyIs(readings: Int, isTooBright: Bool) {
        let room = [0.3, 0.3]
        for part in [0, 5] {
            let run = Run()
            run.begin(picture: 1, background: room)
            let background = part == 5 ? [0.3, 0.9] : room
            run.take(Array(repeating: 0.15, count: readings), background: background, tooBright: part)
            run.take(Array(repeating: 0.15, count: 6 - readings), background: background)
            if part == 0 {
                #expect(run.problem == (isTooBright ? .tooBright : nil))
            } else {
                run.begin(picture: 4, background: room)
                #expect((run.effects != nil) == isTooBright && (run.problem == .roomLight) != isTooBright)
            }
        }
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2: a camera that changes its picture, so that other parts of the background show, ends the
    // measurement, in the middle of a picture or between two.
    @Test(arguments: [1, 6]) func otherPartsEndTheMeasurement(readings: Int) {
        let run = Run()
        run.begin(picture: 1, background: [0.3, 0.3])
        run.take(Array(repeating: 0.15, count: 6 - readings), background: [0.3, 0.3])
        run.take(Array(repeating: 0.15, count: readings), background: [0.6])
        #expect(run.problem == .moved)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2: a light that says late that it has done the step before has not done this one.
    @Test func aLateConfirmationDoesNotCount() {
        let run = Run()
        run.begin(picture: 1)
        run.obeys = false
        run.take(Array(repeating: 0.15, count: 6))
        run.confirm[1]()
        run.clock.advance(milliseconds: 1000)
        run.take(Array(repeating: 0.15, count: 6))
        #expect(run.picturesDone == 2)
        run.confirm[2]()
        run.clock.advance(milliseconds: 1000)
        run.take(Array(repeating: 0.1, count: 6))
        #expect(run.picturesDone == 3)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C3: before a picture has shown a face, lights change only if it was too dark for one.
    @Test(arguments: [(0.019, true), (0.02, false)]) func withoutAFaceTheLightsChangeOnlyInTheDark(overall: Double, changes: Bool) {
        let run = Run()
        run.take([0.01], face: .missing, overall: overall)
        #expect(run.hasBorrowed == changes)
    }
}
