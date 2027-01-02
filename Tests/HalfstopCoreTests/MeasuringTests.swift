@testable import Halfstop
@testable import HalfstopCore
import Foundation
import Testing

/// Measuring what each light does, from the button to the return of the lights, in a made-up room.
@MainActor struct MeasuringTests {
    private static let low = LightSetting(brightness: 20, kelvin: 4000), high = LightSetting(brightness: 60, kelvin: 5000)
    private static let lowWhite = Wire.white(20, 4000), highWhite = Wire.white(60, 5000), callWhite = Wire.white(30, 5600)
    /// Long enough for every picture of three lights.
    private static let long = 60_000

    /// The first light is on, at 20%, and the second off, last at 60%.
    private func pair(access: CameraAccess = .allowed, isAutomatic: Bool = true) throws -> (Bench, SimulatedLight, SimulatedLight) {
        let lights = [SimulatedLight("1", isOn: true), SimulatedLight("2")]
        let bench = try Bench(lights, added: [ManagedLight(id: lights[0].id, name: "A", setting: Self.low),
                                              ManagedLight(id: lights[1].id, name: "B", setting: Self.high)],
                              cameraAccess: access)
        bench.app.panelOpened()
        bench.app.setAutomatic(isAutomatic)
        bench.app.setSwitch(.light(lights[0].id), on: false)
        bench.wait(500)
        bench.app.setSwitch(.light(lights[0].id), on: true)  // now it really is at its setting
        bench.wait(1000)
        bench.forget()
        return (bench, lights[0], lights[1])
    }

    private func start(_ bench: Bench) {
        bench.app.perform(.openMeasuring)
        bench.app.perform(.startMeasuring)
    }

    private func window(_ bench: Bench) throws -> MeasuringState { try #require(bench.app.measuringWindow) }

    private func isMeasuring(_ bench: Bench) -> Bool { bench.app.measuringWindow?.cancel != nil }

    /// Moves the time on until the lights have changed for so many pictures.
    private func waitForPicture(_ number: Int, _ bench: Bench) throws {
        for _ in 0..<600 where bench.app.measuringWindow?.progress?.text.contains("Picture \(number) ") != true { bench.wait(100) }
        try #require(bench.app.measuringWindow?.progress?.text.contains("Picture \(number) ") == true)
    }

    private func expectAsBefore(_ one: SimulatedLight, _ two: SimulatedLight, _ comment: Comment? = nil) {
        #expect(one.isOn && one.output == Self.low.output && !two.isOn, comment)
    }

    // MARK: The result

    // REQ-LOOK-LIGHT-RESPONSE.C1: without being asked where the lights are, the window says what each does to which side of
    // the face, and how much of the light there is its own. A light that cannot be reached is named and left out.
    @Test func theWindowShowsWhatEachLightDoes() throws {
        let lights = (1...4).map { SimulatedLight("\($0)", isOn: $0 == 1, isInRange: $0 != 4) }
        let bench = try Bench.controlling(lights)
        bench.app.perform(.openMeasuring)
        #expect(try window(bench).notes.first == Texts.willBeLeftOut("D") && window(bench).results.isEmpty)
        bench.app.perform(.startMeasuring)
        bench.wait(Self.long)
        let results = try window(bench).results
        #expect(try window(bench).resultsNote == Texts.restIsRoom)
        #expect(results.map(\.name) == ["A", "B", "C", "D"])
        #expect(results[0].text.hasPrefix("Mostly lights the left side"))
        #expect(results[1].text.hasPrefix("Mostly lights the right side"))
        #expect(results[2].text.hasPrefix("Lights what is behind you"))
        #expect(results[3].text.contains("Left out") && results[3].sides.isEmpty)
        var room = bench.pictures.room
        room.lights.removeLast()
        for (light, truth) in room.truth.enumerated() {
            for (side, share) in zip(results[light].sides, truth) { #expect(abs(try #require(side.share) - share) <= 0.1) }
        }
        #expect(!isMeasuring(bench) && bench.cameras.inOwnUse == nil)
    }

    // SOL-SEE-WHAT-LIGHTS-DO.C7: the window has its name from the moment it opens, for the title and the screen reader, and
    // does so each time.
    @Test func theWindowHasItsNameAsItOpens() throws {
        let (bench, _, _) = try pair()
        var shown: MeasuringState?, names: [String?] = []
        bench.app.onMeasuringChange = { shown = $0 }
        bench.onPage = { if $0 == .openMeasuring { names.append(shown?.title) } }
        for _ in 0..<2 {
            bench.app.perform(.openMeasuring)
            bench.app.measuringWindowClosed()
        }
        #expect(names == ["See What Each Light Does", "See What Each Light Does"])
    }

    // REQ-LOOK-LIGHT-RESPONSE.C1: the result stays when the window is closed and opened again, until the next measurement.
    @Test func theResultStaysUntilTheNextMeasurement() throws {
        let (bench, _, _) = try pair()
        start(bench)
        bench.wait(Self.long)
        let results = try window(bench).results
        #expect(results.count == 2 && results.allSatisfy { !$0.sides.isEmpty })
        #expect(try window(bench).start?.title == Texts.measureAgain)
        bench.app.measuringWindowClosed()
        #expect(bench.app.measuringWindow == nil)
        bench.wait(Self.long)
        bench.app.perform(.openMeasuring)
        #expect(try window(bench).results == results)
        bench.app.perform(.startMeasuring)
        #expect(try window(bench).results.isEmpty)
        bench.app.perform(.cancelMeasuring)
        #expect(try window(bench).results.isEmpty && window(bench).problem == nil)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C1, .C3: a light tells only whether it is on. Any one level that it does not hear leads to the
    // same figures as if it had, and the light returns to its own level.
    @Test func aLevelThatIsLostChangesNoFigure() throws {
        var levels = 0
        func results(losing lost: Int?) throws -> [EffectRow] {
            let (bench, one, two) = try pair()
            levels = 0
            for light in [one, two] {
                light.loses = { bytes in
                    guard bytes[1] == 0x87 else { return false }
                    levels += 1
                    return levels == lost
                }
            }
            start(bench)
            bench.wait(Self.long)
            expectAsBefore(one, two)
            return try window(bench).results
        }
        let all = try results(losing: nil)
        #expect(levels > 10)
        for lost in 1...levels { #expect(try results(losing: lost) == all) }
    }

    // REQ-LOOK-LIGHT-RESPONSE.C1: with more than one camera the user chooses. Before that it is the first that is selected for
    // calls, or the first of all.
    @Test func theCameraIsTheUsersChoice() throws {
        let (bench, _, _) = try pair()
        bench.app.select(Camera.builtIn.id, false)
        bench.app.perform(.openMeasuring)
        #expect(try window(bench).cameras?.chosen == Camera.external.id)
        bench.app.measure(with: Camera.builtIn.id)
        #expect(try window(bench).cameras?.chosen == Camera.builtIn.id)
        bench.app.perform(.startMeasuring)
        #expect(bench.cameras.inOwnUse == Camera.builtIn.id)
        bench.app.measuringWindowClosed()
        bench.app.select(Camera.external.id, false)
        bench.cameras.list = [.builtIn]
        bench.wait(3000)
        bench.app.perform(.openMeasuring)
        #expect(try window(bench).cameras == nil && window(bench).start?.isEnabled == true)
    }

    // SOL-SEE-WHAT-LIGHTS-DO.C1: a camera that is connected while the window is open does not take the place of the one shown.
    // A choice counts until the window is closed: the next one starts again with the first camera that is selected for calls.
    @Test func theCameraShownStaysUntilTheWindowIsClosed() throws {
        let (bench, _, _) = try pair()
        func expectChosen(_ camera: Camera) throws { #expect(try window(bench).cameras?.chosen == camera.id) }
        let another = Camera(id: CameraID("camera-3"), name: "Another")
        bench.app.perform(.openMeasuring)
        bench.cameras.list.insert(another, at: 0)
        bench.wait(2000)
        try expectChosen(.builtIn)
        bench.app.measuringWindowClosed()
        bench.app.perform(.openMeasuring)
        try expectChosen(another)
        bench.app.measure(with: Camera.external.id)
        try expectChosen(.external)
        bench.app.measuringWindowClosed()
        bench.app.select(another.id, false)
        bench.app.perform(.openMeasuring)
        try expectChosen(.builtIn)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C3: the window says beforehand how long the lights will change, and that is enough.
    @Test(arguments: 1...3) func itTakesNoLongerThanItSays(count: Int) throws {
        let bench = try Bench.controlling((1...count).map { SimulatedLight("\($0)") })
        bench.app.perform(.openMeasuring)
        let said = try #require([10, 20, 25].first { try window(bench).explanation.contains(Texts.howToSit(seconds: $0)) })
        bench.app.perform(.startMeasuring)
        bench.wait(said * 1000 / 2)
        #expect(isMeasuring(bench))
        bench.wait(said * 1000 / 2)
        #expect(try window(bench).results.count == count)
    }

    private func remove(_ light: SimulatedLight, from bench: Bench) {
        bench.app.perform(.askToRemove(light.id))
        bench.app.perform(.remove(light.id))
    }

    // REQ-LIGHT-STATUS.C2: what a measurement asks of a light is not how the panel shows it. The panel does not say that the
    // light has not confirmed a switch that the user never made, however long it takes.
    @Test func thePanelDoesNotSpeakOfTheMeasurementsSwitches() throws {
        let (bench, one, two) = try pair()
        start(bench)
        try waitForPicture(1, bench)
        for light in [one, two] { light.loses = { $0 != Wire.question } }
        var steps = 0
        while isMeasuring(bench) {
            bench.wait(100)
            steps += 1
            if isMeasuring(bench) { #expect(bench.row(one)?.status == nil && bench.row(two)?.status == nil) }
        }
        #expect(steps > 20)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C1, DEC-MEASURING-GIVES-WAY: a removed light leaves the result that is shown. The figures of
    // the others are then of more light than there is, and the window says so, but not for a light that was left out.
    @Test func aRemovedLightLeavesTheResult() throws {
        let lights = (1...4).map { SimulatedLight("\($0)", isInRange: $0 != 4) }
        let bench = try Bench.controlling(lights)
        start(bench)
        bench.wait(Self.long)
        let results = try window(bench).results
        bench.app.perform(.askToRemove(lights[3].id))
        #expect(results.count == 4 && bench.app.measuringWindow?.results == results)
        bench.app.perform(.remove(lights[3].id))
        #expect(try window(bench).results == Array(results[...2]) && window(bench).resultsNote == Texts.restIsRoom)
        remove(lights[1], from: bench)
        #expect(try window(bench).results == [results[0], results[2]] && window(bench).resultsNote == Texts.lightRemovedSince)
        #expect(try window(bench).problem == nil && window(bench).start?.title == Texts.measureAgain)
        #expect(try window(bench).spoken == Texts.lightRemovedSince)
        bench.app.perform(.startMeasuring)
        bench.wait(Self.long)
        #expect(try window(bench).results.map(\.name) == ["A", "C"] && window(bench).resultsNote == Texts.restIsRoom)
        for light in [lights[0], lights[2]] { remove(light, from: bench) }
        #expect(try window(bench).results.isEmpty && window(bench).resultsNote == nil)
        #expect(try window(bench).obstacle?.text == Texts.noLightAdded && window(bench).start?.isEnabled == false)
        #expect(bench.panel.measure == nil)
    }

    // MARK: Ends without a result

    // DEC-MEASURING-GIVES-WAY, DEC-REMOVED-LIGHT: removing a light, measured or left out, ends the measurement. Nothing more
    // is sent to it, and the others return. The question whether to remove it does not end it.
    @Test(arguments: [0, 1, 2], [1, 2, 5]) func removingALightEndsIt(removed: Int, picture: Int) throws {
        let lights = [SimulatedLight("1", isOn: true), SimulatedLight("2"), SimulatedLight("3", isInRange: false)]
        let bench = try Bench.controlling(lights, settings: [Self.low, Self.high, Self.high])
        bench.app.change(lights[0].brightnessControl, to: 20)
        bench.wait(500)
        start(bench)
        try waitForPicture(picture, bench)
        bench.wait(300)
        bench.app.perform(.askToRemove(lights[removed].id))
        #expect(isMeasuring(bench))
        bench.forget()
        let (isOn, output) = (lights[removed].isOn, lights[removed].output)
        bench.app.perform(.remove(lights[removed].id))
        #expect(try !isMeasuring(bench) && window(bench).problem == Texts.problem(.removedLight))
        bench.radio.move(lights[2], inRange: true)
        bench.wait(30_000)
        #expect(bench.bytes(to: lights[removed]) == [] && bench.cameras.inOwnUse == nil)
        #expect(lights[removed].isOn == isOn && lights[removed].output == output)
        if removed != 0 { #expect(lights[0].isOn && lights[0].output == Self.low.output) }
        if removed != 1 { #expect(!lights[1].isOn) }
        #expect(try isOwedNothing(bench))
    }

    // OBL-CAMERA-PRIVACY.C3: the window and the panel say that the camera runs until it is let go, also when the last light
    // has just been removed.
    @Test func theLastLightRemovedMeanwhile() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light])
        bench.pictures.leaving = 0.4
        start(bench)
        bench.wait(2000)
        remove(light, from: bench)
        for (wait, isOn) in [(300, true), (200, false)] {
            bench.wait(wait)
            #expect((bench.cameras.inOwnUse != nil) == isOn && (bench.panel.measure?.title == Texts.measuringNow) == isOn)
            #expect(try (window(bench).cameraNote != nil) == isOn)
        }
    }

    private enum End: String, CaseIterable {
        case cancelled, closed, quit, sleep, cameraUsed, cameraGone, lightLost, lightSilent, noPicture, faceGone, faceMoved
        case roomLight, tooBright, flashing, adding
    }

    private func end(_ end: End, _ bench: Bench, _ light: SimulatedLight) {
        switch end {
        case .cancelled: bench.app.perform(.cancelMeasuring)
        case .closed: bench.app.measuringWindowClosed()
        case .quit: bench.app.prepareToQuit {}
        case .sleep: bench.app.prepareToSleep {}
        case .cameraUsed: bench.cameras.use()
        case .cameraGone: bench.cameras.list = [.external]
        case .lightLost: bench.radio.move(light, inRange: false)
        case .lightSilent: light.answersPower = false
        case .noPicture: bench.pictures.givesPictures = false
        case .faceGone: bench.pictures.room.eyes = nil
        case .faceMoved: bench.pictures.room.eyes = Eyes((20, 13), (28, 13))
        case .roomLight: bench.pictures.room.ambient = MadeUpRoom.daylight.map { $0 * 4 }
        case .tooBright: bench.pictures.room.ambient[0] = 5  // the sun on one cheek
        case .flashing, .adding:
            bench.app.perform(.addLight)
            bench.wait(0)
            bench.app.perform(end == .adding ? .add(LightID("3")) : .flash(LightID("3")))
        }
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2, DEC-MEASURING-GIVES-WAY: whatever ends a measurement, and whenever, no result is shown, the
    // camera is let go and the lights are as they were. What the user did not do themselves is explained, with what to do,
    // and they can try again.
    @Test(arguments: End.allCases, [1, 2, 5]) private func whateverEndsItTheLightsReturn(end: End, picture: Int) throws {
        // Before the first picture is taken, another place or other light is as good as what was there.
        if picture == 1, [.faceMoved, .roomLight].contains(end) { return }
        let lights = [SimulatedLight("1", isOn: true), SimulatedLight("2"), SimulatedLight("3")]
        let bench = try Bench(lights, added: [ManagedLight(id: lights[0].id, name: "A", setting: Self.low),
                                              ManagedLight(id: lights[1].id, name: "B", setting: Self.high)],
                              cameraAccess: .allowed)
        bench.app.setAutomatic(false)
        bench.app.panelOpened()
        bench.app.setSwitch(.light(lights[0].id), on: false)
        bench.wait(500)
        bench.app.setSwitch(.light(lights[0].id), on: true)
        bench.wait(1000)
        start(bench)
        try waitForPicture(picture, bench)
        bench.wait(300)
        self.end(end, bench, lights[0])
        bench.wait(1000)
        if ![.lightSilent, .noPicture, .faceGone, .faceMoved, .roomLight, .tooBright].contains(end) { #expect(!isMeasuring(bench)) }
        bench.wait(24_000)
        #expect(!isMeasuring(bench) && bench.cameras.inOwnUse == nil)
        lights[0].answersPower = true
        bench.radio.move(lights[0], inRange: true)
        bench.wait(12_000)
        expectAsBefore(lights[0], lights[1])
        bench.forget()
        bench.wait(30_000)
        #expect(!bench.hasSentCommands)
        if [.closed, .quit].contains(end) { return #expect(bench.app.measuringWindow == nil) }
        #expect(try window(bench).results.isEmpty)
        let expected: MeasuringProblem? = switch end {
        case .cancelled, .closed, .quit: nil
        case .sleep: .slept
        case .cameraUsed: .cameraUsed
        case .cameraGone: .cameraGone
        case .lightLost, .lightSilent: .light("A")
        case .noPicture: .noPicture
        case .faceGone, .faceMoved: .moved
        case .roomLight: .roomLight
        case .tooBright: .tooBright
        case .flashing, .adding: .anotherLight
        }
        let problem = try window(bench).problem
        #expect(problem == expected.map(Texts.problem))
        if end != .cancelled { #expect(try window(bench).start?.title == Texts.tryAgain) }
        bench.app.measuringWindowClosed()
        bench.app.perform(.openMeasuring)
        #expect(try window(bench).problem == nil && window(bench).start?.title == Texts.startMeasuring)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2: trying again after a failure shows the result alone.
    @Test func aResultReplacesTheReasonBefore() throws {
        let (bench, _, _) = try pair()
        bench.pictures.givesPictures = false
        start(bench)
        bench.wait(10_000)
        #expect(try window(bench).problem == Texts.problem(.noPicture))
        bench.pictures.givesPictures = true
        bench.app.perform(.startMeasuring)
        bench.wait(Self.long)
        #expect(try window(bench).problem == nil && window(bench).results.count == 2)
    }

    // REQ-CALL-LIGHTS-RETURN.C5, DEC-MEASURING-GIVES-WAY: after a crash in the middle of a measurement, the next start gives the lights back.
    @Test(arguments: [1, 3, 5]) func theLightsReturnAfterACrash(picture: Int) throws {
        let (bench, one, two) = try pair()
        start(bench)
        try waitForPicture(picture, bench)
        bench.wait(500)
        let next = try Bench([one, two], store: MemoryStore(bench.store.bytes))
        next.wait(5000)
        expectAsBefore(one, two)
        #expect(next.pictures.starts == 0)
    }

    /// The second light was off. Measured, it is switched on and set to 45%, and hears and says nothing.
    private func setUnheard(_ bench: Bench, _ two: SimulatedLight) throws {
        start(bench)
        try waitForPicture(1, bench)
        bench.wait(500)
        two.loses = { _ in true }
        bench.app.setSwitch(.light(two.id), on: true)
        bench.app.change(two.brightnessControl, to: 45)
        bench.wait(300)
    }

    private func isOwedNothing(_ bench: Bench) throws -> Bool {
        try Settings(bytes: #require(bench.store.bytes)).calls?.notes.isEmpty == true
    }

    enum Meanwhile: CaseIterable { case crash, lostAndBack, call }

    // REQ-CALL-LIGHTS-RETURN.C5, DEC-RETURNING-LIGHT: what the user chose for a measured light counts, whatever comes between
    // that and the light: a crash, a lost connection or a call.
    @Test(arguments: Meanwhile.allCases) func aLightSetByHandKeepsThatAlsoAfterACrash(meanwhile: Meanwhile) throws {
        var (bench, one, two) = try pair()
        try setUnheard(bench, two)
        switch meanwhile {
        case .crash:
            two.loses = nil
            bench = try Bench([one, two], store: MemoryStore(bench.store.bytes))
        case .lostAndBack:
            bench.radio.move(two, inRange: false)
            bench.wait(1000)
            two.loses = nil
            bench.radio.move(two, inRange: true)
        case .call:
            bench.cameras.use()
            two.loses = nil
            bench.wait(3000)
            #expect(two.brightness == 30)
            bench.cameras.use(false)
            bench.wait(10_000)
        }
        bench.wait(5000)
        #expect(two.isOn && two.brightness == 45)
        #expect(one.isOn && one.output == Self.low.output)
        #expect(try isOwedNothing(bench))
        // It is over: switched off at the light itself, it is shown so.
        bench.app.panelOpened()
        two.isOn = false
        bench.wait(5000)
        #expect(bench.row(two)?.power.isOn == false)
    }

    enum NextCall: CaseIterable { case goesOn, crashInCall, crashAfterCall, confirmedInCall }

    // REQ-CALL-LIGHTS-RETURN.C5, DEC-RETURNING-LIGHT: a light is lost while it is measured. All lights are switched during the
    // next call, before that could light it. It is then as switched, with its own setting, also after a crash.
    @Test(arguments: NextCall.allCases, [true, false]) func aSwitchInTheNextCallCountsForALightStillOwed(next: NextCall, isOn: Bool) throws {
        var (bench, one, two) = try pair()
        start(bench)
        try waitForPicture(1, bench)
        bench.wait(500)
        #expect(two.isOn && two.brightness == 30)
        bench.radio.move(two, inRange: false)
        bench.cameras.use()
        bench.wait(1000)
        bench.app.setSwitch(.all, on: !isOn)
        bench.app.setSwitch(.all, on: isOn)
        bench.wait(1000)
        if next == .confirmedInCall {
            bench.radio.move(two, inRange: true)
            bench.wait(3000)
            #expect(two.isOn == isOn)
            two.isOn = !isOn  // at the light itself, which counts now
        }
        if next != .crashInCall {
            bench.cameras.use(false)
            bench.wait(11_000)
        }
        if [.crashInCall, .crashAfterCall].contains(next) { bench = try Bench([one, two], store: MemoryStore(bench.store.bytes)) }
        bench.radio.move(two, inRange: true)
        bench.wait(15_000)
        #expect(two.isOn == (next == .confirmedInCall ? !isOn : isOn))
        if isOn { #expect(two.output == Self.high.output) }
        #expect(one.isOn && one.output == Self.low.output)
        #expect(try isOwedNothing(bench))
    }

    // REQ-LIGHT-MANUAL-CONTROL.C2, DEC-RETURNING-LIGHT: after the switch, a drag reaches the light while it goes on.
    @Test func aDragAfterTheSwitchReachesTheLight() throws {
        let (bench, _, two) = try pair()
        try setUnheard(bench, two)
        bench.radio.delays = .lifelike
        two.loses = nil
        bench.app.beginDrag(two.brightnessControl)
        for level in 46...75 {
            bench.app.change(two.brightnessControl, to: Double(level))
            bench.wait(50)
        }
        #expect(two.isOn && (two.brightness ?? 0) > 60)
        bench.app.endDrag(two.brightnessControl)
        bench.wait(2000)
        #expect(two.isOn && two.brightness == 75)
        #expect(try isOwedNothing(bench))
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2: a light keeps the value that it did not do as told: nothing is put down to the face.
    @Test func aLightThatDoesNotGoOnIsNamed() throws {
        let (bench, one, two) = try pair()
        two.loses = { $0 == Wire.on }
        start(bench)
        bench.wait(Self.long)
        #expect(try window(bench).problem == Texts.problem(.light("B")) && window(bench).results.isEmpty)
        expectAsBefore(one, two)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2: small movements do no harm, and neither does a face further away. The largest counts.
    @Test func sittingAlmostStillIsEnough() throws {
        let (bench, one, two) = try pair()
        bench.pictures.room.others = [Eyes((5, 5), (9, 5))]
        start(bench)
        for step in 0..<300 {
            let sway = [0.0, 0.5, 1, 0.5][step / 3 % 4]
            bench.pictures.room.eyes = Eyes((28 + sway, 13), (36 + sway, 13.3))
            bench.wait(100)
        }
        bench.wait(Self.long)
        #expect(try window(bench).results.count == 2)
        expectAsBefore(one, two)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2: in a dark room a face may be seen only once the lights are on, and with fewer lights on it
    // may be too dark for that. Neither means that nobody is there.
    @Test func aDarkRoomIsNoObstacle() throws {
        let (bench, one, _) = try pair()
        bench.app.setSwitch(.light(one.id), on: false)
        bench.wait(1000)
        bench.pictures.room.ambient = MadeUpRoom.daylight.map { $0 * 0.005 }
        bench.pictures.room.exposure = 0
        bench.pictures.room.lights[1] = MadeUpRoom.fromBehind
        start(bench)
        bench.wait(Self.long)
        let window = try window(bench)
        #expect(window.problem == nil && window.results.count == 2)
    }

    // DEC-MEASURING-GIVES-WAY, REQ-LOOK-LIGHT-RESPONSE.C3, OBL-CAMERA-PRIVACY.C1: whatever happens, in whatever order, no
    // camera runs unless the window says so, no call is made up, and in the end each light is as it was or as the user set it.
    @Test(arguments: 1...20) func anyOrderOfEventsEndsWell(seed: UInt64) throws {
        var chance = Noise(seed: seed &* 7919)
        func pick(_ count: Int) -> Int { min(count - 1, Int(chance.even() * Double(count))) }
        for _ in 0..<5 { _ = chance.even() }

        var (bench, one, two) = try pair(access: seed % 3 == 0 ? .notAsked : .allowed)
        let lights = [one, two]
        var (isOn, settings) = ([true, false], [Self.low, Self.high])
        var (log, lastUse) = ([String](), -60_000)
        var scene: (isOn: [Bool], settings: [LightSetting])?
        func isUsed() -> Bool { bench.cameras.list.contains(where: \.isInUse) }
        func setUp() {
            bench.pictures.asking = [0, 0.3, 4][pick(3)]
            bench.pictures.leaving = [0, 0.4][pick(2)]
        }
        func check() {
            let note: Comment = "seed \(seed): \(log.suffix(25).joined(separator: ", "))"
            if isUsed() { lastUse = bench.clock.milliseconds }
            if let window = bench.app.measuringWindow {
                if bench.clock.milliseconds - lastUse > 15_000 { #expect(window.obstacle?.text != Texts.inCall, note) }
                #expect((window.cameraNote != nil) == (bench.cameras.inOwnUse != nil), note)
            }
            #expect((bench.panel.measure?.title == Texts.measuringNow) == (bench.cameras.inOwnUse != nil), note)
        }
        func wait(_ milliseconds: Int) {
            for _ in 0..<max(1, milliseconds / 100) {
                bench.wait(min(100, milliseconds))
                check()
            }
        }
        setUp()
        for _ in 0..<50 {
            let light = pick(2), row = bench.row(lights[light])
            // What a change by hand does during a call, and just after, is for the tests of calls.
            let isCalm = bench.clock.milliseconds - lastUse > 15_000 && !isUsed() && lights[light].answersPower && row?.power.isEnabled == true
            let areAllCalm = isCalm && lights.allSatisfy { $0.answersPower && bench.row($0)?.power.isEnabled == true }
            switch pick(27) {
            case 0...4: log.append("start"); start(bench)
            case 5: log.append("cancel"); bench.app.perform(.cancelMeasuring)
            case 6: log.append("close"); bench.app.measuringWindowClosed()
            case 7: log.append("call"); if !bench.cameras.list.isEmpty { bench.cameras.use(pick(3) < 2, 0) }
            case 8: log.append("hang up"); for index in bench.cameras.list.indices { bench.cameras.use(false, index) }
            case 9 where isCalm:
                log.append("switch \(light)")
                isOn[light].toggle()
                bench.app.setSwitch(.light(lights[light].id), on: isOn[light])
            case 10 where isCalm:
                let brightness = 10 + pick(80)
                log.append("brightness \(light)")
                settings[light] = LightSetting(brightness: Double(brightness), kelvin: [4000, 5000][light])
                bench.app.beginDrag(lights[light].brightnessControl)
                wait([0, 300, 3000][pick(3)])
                bench.app.change(lights[light].brightnessControl, to: Double(brightness))
                bench.app.endDrag(lights[light].brightnessControl)
            case 11: log.append("touch \(light)"); bench.app.beginDrag(lights[light].brightnessControl); bench.app.endDrag(lights[light].brightnessControl)
            case 12: log.append("lost \(light)"); bench.radio.move(lights[light], inRange: false)
            case 13, 14: log.append("back"); lights.forEach { bench.radio.move($0, inRange: true) }
            case 15: log.append("silent \(light)"); lights[light].answersPower = false
            case 16: log.append("answers"); lights.forEach { $0.answersPower = true }
            case 17: log.append("pictures"); bench.pictures.givesPictures = pick(3) > 0
            case 18: log.append("face"); bench.pictures.room.eyes = pick(3) > 0 ? MadeUpRoom.sitting : nil
            case 19: log.append("camera"); bench.cameras.list = pick(3) > 0 ? [.builtIn, .external] : [.external]
            case 20:
                log.append("sleep")
                bench.app.prepareToSleep {}
                wait(pick(2) * 2000)
                bench.app.woke()
            case 21:
                log.append("crash")
                bench = try Bench(lights, store: MemoryStore(bench.store.bytes), cameraAccess: .allowed)
                lastUse = bench.clock.milliseconds - 60_000
                bench.app.panelOpened()
                setUp()
            case 22: log.append("panel"); bench.app.panelClosed(); bench.app.panelOpened()
            case 23 where areAllCalm && isOn.contains(true):
                log.append("save")
                saveScene(bench)
                scene = (isOn, settings)
            case 24, 25:
                guard areAllCalm, let scene else { break }
                log.append("scene")
                bench.app.perform(.chooseScene("Evening"))
                isOn = scene.isOn
                for index in lights.indices where isOn[index] { settings[index] = scene.settings[index] }
            default: break
            }
            check()
            let pause = [0, 100, 700, 2500, 6000, 15_000][pick(6)]
            log.append("\(pause)")
            wait(pause)
        }
        bench.app.measuringWindowClosed()
        for index in bench.cameras.list.indices { bench.cameras.use(false, index) }
        for light in lights {
            light.answersPower = true
            bench.radio.move(light, inRange: true)
        }
        log.append("end")
        wait(30_000)
        #expect(bench.cameras.inOwnUse == nil)
        for (index, light) in lights.enumerated() {
            let note: Comment = "light \(index), seed \(seed): \(log.joined(separator: ", "))"
            #expect(light.isOn == isOn[index] && bench.row(light)?.power.isOn == isOn[index], note)
            if isOn[index] { #expect(light.output == settings[index].output, note) }
        }
        bench.forget()
        wait(30_000)
        #expect(!bench.hasSentCommands)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2, DEC-MEASURING-GIVES-WAY: no light changes before a picture has shown a face. The advice
    // then includes switching the lights on.
    @Test func withoutAFaceNoLightChanges() throws {
        let (bench, _, _) = try pair()
        bench.pictures.room.eyes = nil
        start(bench)
        bench.wait(Self.long)
        #expect(!bench.hasSentCommands)
        let problem = try #require(try window(bench).problem)
        #expect(problem == Texts.problem(.noFace) && problem.contains("switch your lights on"))
    }

    // MARK: The lights are only borrowed

    // DEC-MEASURING-GIVES-WAY: a control that is held and not moved does not keep a light from returning.
    @Test func aHeldLightReturnsToo() throws {
        let (bench, one, two) = try pair()
        start(bench)
        try waitForPicture(3, bench)
        bench.app.beginDrag(one.brightnessControl)
        bench.app.perform(.cancelMeasuring)
        bench.wait(3000)
        expectAsBefore(one, two)
        bench.app.endDrag(one.brightnessControl)
        bench.wait(3000)
        expectAsBefore(one, two)
    }

    // DEC-MEASURING-GIVES-WAY: a light that has not returned yet when the next measurement starts still returns to what it was
    // before the first. Here it does not hear that it is to go off.
    @Test func aLightThatHasNotReturnedKeepsItsOlderNote() throws {
        let (bench, one, two) = try pair()
        start(bench)
        try waitForPicture(1, bench)
        bench.wait(500)
        two.loses = { $0 == Wire.off }
        bench.app.perform(.cancelMeasuring)
        bench.wait(3000)
        #expect(two.isOn)
        bench.app.perform(.startMeasuring)
        try waitForPicture(1, bench)
        two.loses = nil
        bench.app.perform(.cancelMeasuring)
        bench.wait(3000)
        expectAsBefore(one, two)
    }

    // DEC-MEASURING-GIVES-WAY, DEC-RETURNING-LIGHT: a light with no setting, measured before it has confirmed its return from a
    // call, gets the one shown for it, and not a level of the measurement.
    @Test func aLightWithoutASettingJustAfterACall() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light])
        bench.cameras.use()
        bench.wait(3000)
        light.isOn = false  // switched off at the light, which then does not hear that it is to go on
        light.loses = { $0 == Wire.on }
        bench.cameras.use(false)
        bench.wait(10_000)
        start(bench)
        try waitForPicture(1, bench)
        light.loses = nil
        try waitForPicture(2, bench)
        bench.wait(1000)
        #expect(light.brightness == 15)
        bench.app.perform(.cancelMeasuring)
        bench.wait(3000)
        #expect(light.isOn && light.output == .white(brightness: 30, kelvin: 5600, tint: 0))
    }

    // DEC-MEASURING-GIVES-WAY: a switch that the light has not confirmed when measuring starts is carried out at the end. Until
    // then the light follows the measurement, also when it misses a level.
    @Test func aSwitchJustBeforeMeasuringWaits() throws {
        let (bench, one, two) = try pair()
        var levels = 0
        one.loses = { bytes in
            levels += bytes[1] == 0x87 ? 1 : 0
            return bytes == Wire.off || bytes[1] == 0x87 && levels == 1
        }
        bench.app.perform(.openMeasuring)
        bench.app.setSwitch(.light(one.id), on: false)
        bench.app.perform(.startMeasuring)
        try waitForPicture(1, bench)
        bench.wait(1000)
        one.loses = nil
        #expect(one.isOn && one.brightness == 30)
        bench.app.perform(.cancelMeasuring)
        bench.wait(3000)
        #expect(!one.isOn && !two.isOn)
    }

    // REQ-LIGHT-STATUS.C2, DEC-MEASURING-GIVES-WAY: a light that is lost while it is measured, and then waits for a call, is
    // shown as it was, also after the camera has stopped and until the call has ended.
    @Test func aLightThatWaitsForACallIsShownAsItWas() throws {
        let (bench, _, two) = try pair()
        start(bench)
        try waitForPicture(1, bench)
        bench.wait(500)
        #expect(two.isOn)
        bench.radio.move(two, inRange: false)
        bench.cameras.use()
        bench.wait(3000)
        #expect(bench.row(two)?.power.isOn == false)
        bench.cameras.use(false)
        bench.wait(Int(Limits.hold * 1000) - 1)
        #expect(bench.row(two)?.power.isOn == false)
    }

    /// Measures until the light is switched the other way than it was. If it does not hear that, it hears nothing any more.
    private func switchedByMeasuring(wasOn: Bool, hears: Bool = true) throws -> (Bench, SimulatedLight, other: SimulatedLight) {
        let (bench, one, two) = try pair()
        let light = wasOn ? one : two
        var isSwitched = false
        light.loses = {
            isSwitched = isSwitched || $0 == (wasOn ? Wire.off : Wire.on)
            return isSwitched && !hears
        }
        start(bench)
        for _ in 0..<600 where !isSwitched { bench.wait(100) }
        bench.wait(500)
        try #require(isMeasuring(bench) && isSwitched && light.isOn == (hears ? !wasOn : wasOn))
        return (bench, light, wasOn ? two : one)
    }

    /// The light is as it was, and was sent only what that takes. Straight from a measurement, its white is sent once more.
    private func expectReturned(_ light: SimulatedLight, wasOn: Bool, whites: Int = 2, _ bench: Bench) {
        #expect(light.isOn == wasOn && bench.row(light)?.power.isOn == wasOn)
        #expect(bench.commands(to: light) == (wasOn ? [Wire.on] + Array(repeating: Self.lowWhite, count: whites) : [Wire.off]))
    }

    // REQ-LIGHT-STATUS.C2, DEC-SCENE-SET-BY-HAND, DEC-RETURNING-LIGHT: a light is lost while the measurement has it switched
    // the other way. It is shown as it was before while it is still to return to that. Once automatic lighting is switched
    // off during a call, it gets no return and is shown as it is, and a scene keeps it so. It still returns after the call.
    @Test(arguments: [true, false]) func aLightThatGetsNoReturnIsShownAsItIs(wasOn: Bool) throws {
        let (bench, light, other) = try switchedByMeasuring(wasOn: wasOn)
        bench.radio.move(light, inRange: false)
        bench.wait(1000)
        #expect(bench.row(light)?.power.isOn == wasOn)
        bench.cameras.use()
        bench.wait(1000)
        #expect(bench.row(light)?.power.isOn == wasOn)
        bench.forget()
        bench.app.setAutomatic(false)
        bench.radio.move(light, inRange: true)
        bench.wait(5000)
        try #require(light.isOn != wasOn && other.isOn)
        #expect(bench.row(light)?.status == nil && bench.row(light)?.power.isOn == light.isOn)
        saveScene(bench)
        let part = try Settings(bytes: #require(bench.store.bytes)).scenes?.first?.part(light.id)
        #expect(part != nil && (part?.setting != nil) == light.isOn)
        // With the other light off, the row for all lights says what this one does.
        bench.app.setSwitch(.light(other.id), on: false)
        bench.wait(1000)
        #expect(!other.isOn && bench.panel.all?.power.isOn == light.isOn)
        // It takes what is shown for it if it is on, as every light that is back, and is not switched.
        #expect(bench.commands(to: light) == (wasOn ? [] : [Self.highWhite]) && bench.commands(to: other) == [Wire.off])
        bench.forget()
        bench.cameras.use(false)
        bench.wait(Int(Limits.hold * 1000) + 5000)
        expectReturned(light, wasOn: wasOn, bench)
        #expect(other.isOn != wasOn && bench.commands(to: other) == (wasOn ? [Wire.off] : [Wire.on, Self.lowWhite]))
    }

    // REQ-LIGHT-STATUS.C2, DEC-LIGHT-STATE-SHOWN: the same light while it is still away. It is shown as it was last switched,
    // whether or not it heard that, and as out of reach. Once the call has ended it is to return, and is shown as before.
    @Test(arguments: [true, false], [true, false]) func aLightStillAwayIsShownAsLastSwitched(wasOn: Bool, hears: Bool) throws {
        let (bench, light, _) = try switchedByMeasuring(wasOn: wasOn, hears: hears)
        bench.radio.move(light, inRange: false)
        light.loses = nil
        bench.cameras.use()
        bench.wait(1000)
        #expect(bench.row(light)?.power.isOn == wasOn)
        bench.forget()
        bench.app.setAutomatic(false)
        bench.wait(1000)
        #expect(bench.row(light)?.status == Texts.lookingForLight && bench.row(light)?.power.isEnabled == false)
        #expect(bench.row(light)?.power.isOn == !wasOn)
        bench.cameras.use(false)
        bench.wait(Int(Limits.hold * 1000) - 1)
        #expect(bench.row(light)?.power.isOn == !wasOn)
        bench.wait(1)
        #expect(bench.row(light)?.power.isOn == wasOn)
        bench.wait(5000)
        #expect(bench.row(light)?.power.isEnabled == false && bench.row(light)?.power.isOn == wasOn)
        #expect(bench.commands(to: light).isEmpty)
        bench.radio.move(light, inRange: true)
        bench.wait(5000)
        expectReturned(light, wasOn: wasOn, bench)
    }

    // REQ-LIGHT-STATUS.C2, DEC-LIGHT-STATE-SHOWN: a light that gets no return, and did not hear the measurement's last switch,
    // is back in reach during the call. It is shown as it answers, and not as it was last switched.
    @Test(arguments: [true, false]) func aLightThatMissedItsSwitchIsShownAsItAnswers(wasOn: Bool) throws {
        let (bench, light, _) = try switchedByMeasuring(wasOn: wasOn, hears: false)
        bench.radio.move(light, inRange: false)
        bench.cameras.use()
        bench.wait(1000)
        bench.app.setAutomatic(false)
        bench.wait(1000)
        #expect(bench.row(light)?.power.isOn == !wasOn)
        light.loses = nil
        bench.radio.move(light, inRange: true)
        bench.wait(5000)
        try #require(light.isOn == wasOn)
        #expect(bench.row(light)?.status == nil && bench.row(light)?.power.isOn == light.isOn)
    }

    // REQ-LIGHT-STATUS.C2, DEC-RETURNING-LIGHT: a light in reach is still being asked how it is, for the call that ended the
    // measurement, when automatic lighting is switched off. It is shown as it is, and as it was before from when automatic
    // lighting is switched on again until the call lights it.
    @Test(arguments: [true, false]) func aLightStillBeingAskedIsShownAsItIs(wasOn: Bool) throws {
        let (bench, light, _) = try switchedByMeasuring(wasOn: wasOn)
        bench.radio.delays.answering = 0.3
        bench.forget()
        bench.cameras.use()
        bench.wait(100)
        try #require(!isMeasuring(bench) && bench.bytes(to: light) == [Wire.question])
        #expect(bench.row(light)?.power.isOn == wasOn)
        bench.app.setAutomatic(false)
        #expect(bench.row(light)?.power.isOn == !wasOn)
        bench.wait(5000)
        try #require(light.isOn != wasOn && bench.commands(to: light).isEmpty)
        #expect(bench.row(light)?.status == nil && bench.row(light)?.power.isOn == light.isOn)
        bench.app.setAutomatic(true)
        bench.wait(100)
        try #require(light.isOn != wasOn && bench.commands(to: light).isEmpty)
        #expect(bench.row(light)?.power.isOn == wasOn)
        bench.wait(3000)
        #expect(light.isOn && bench.row(light)?.power.isOn == true)
        #expect(bench.commands(to: light) == [Wire.on, Self.callWhite])
        bench.forget()
        bench.cameras.use(false)
        bench.wait(Int(Limits.hold * 1000) + 5000)
        expectReturned(light, wasOn: wasOn, whites: 1, bench)
    }

    // DEC-MEASURING-GIVES-WAY: while it measures, and until the lights have returned, the panel shows them as they were. "Keep
    // for Calls" keeps that too.
    @Test func thePanelShowsTheLightsAsTheyWere() throws {
        let (bench, one, two) = try pair()
        let before = (bench.panel.lights, bench.panel.all)
        bench.app.onChange = { panel in
            #expect(panel.lights == before.0 && panel.all == before.1)
        }
        start(bench)
        for picture in 1...5 {
            try waitForPicture(picture, bench)
            #expect(bench.panel.measure?.title == Texts.measuringNow)
        }
        bench.wait(Self.long)
        expectAsBefore(one, two)
        #expect(bench.panel.measure?.title == Texts.measure)
        bench.app.onChange = nil
        start(bench)
        try waitForPicture(2, bench)
        bench.app.perform(.keepForCalls)
        bench.app.perform(.cancelMeasuring)
        bench.wait(5000)
        bench.app.measuringWindowClosed()
        bench.cameras.use()
        bench.wait(5000)
        #expect(one.isOn && one.output == Self.low.output && !two.isOn)
    }

    private enum Touch: CaseIterable { case brightness, off, on, all }

    // DEC-MEASURING-GIVES-WAY: what the user changes while it measures, or just after, stays as they set it, on or off as the
    // panel showed. It ends the measurement, and the other light returns.
    @Test(arguments: Touch.allCases, [1, 2, 5, nil]) private func aLightSetByHandKeepsThat(touch: Touch, picture: Int?) throws {
        let (bench, one, two) = try pair()
        start(bench)
        try waitForPicture(picture ?? 3, bench)
        if picture == nil { bench.app.perform(.cancelMeasuring) }
        bench.app.beginDrag(one.brightnessControl)  // touched, and not moved yet
        bench.app.endDrag(one.brightnessControl)
        switch touch {
        case .brightness: bench.app.change(one.brightnessControl, to: 45)
        case .off: bench.app.setSwitch(.light(one.id), on: false)
        case .on: bench.app.setSwitch(.light(two.id), on: true)
        case .all: bench.app.setSwitch(.all, on: false)
        }
        #expect(!isMeasuring(bench))
        bench.wait(10_000)
        switch touch {
        case .brightness: #expect(one.isOn && one.brightness == 45 && !two.isOn)
        case .off, .all: #expect(!one.isOn && !two.isOn)
        case .on:
            #expect(one.isOn && one.output == Self.low.output && two.isOn && two.output == Self.high.output)
        }
        #expect(bench.row(one)?.power.isOn == one.isOn && bench.row(two)?.power.isOn == two.isOn)
        if picture != nil { #expect(try window(bench).problem == Texts.problem(.setByHand)) }
    }

    /// Saves the lights as the panel shows them, as the scene "Evening".
    private func saveScene(_ bench: Bench) {
        bench.app.perform(.askToSaveScene)
        bench.app.nameScene("Evening")
        bench.app.perform(.saveScene)
    }

    // REQ-LIGHT-SCENES.C1, DEC-SCENE-SET-BY-HAND: a scene saved while it measures, or while the lights return, keeps them as
    // the panel shows them. Neither saving nor deleting one ends the measurement.
    @Test(arguments: [1, 2, 5, nil]) func aSceneSavedMeanwhileKeepsWhatThePanelShows(picture: Int?) throws {
        let (bench, one, two) = try pair()
        start(bench)
        if let picture {
            try waitForPicture(picture, bench)
            bench.wait(300)
            saveScene(bench)
            bench.app.perform(.askToDeleteScene("Evening"))
            bench.app.perform(.deleteScene("Evening"))
            #expect(bench.panel.scenes?.scenes.isEmpty == true && isMeasuring(bench))
            saveScene(bench)
            bench.wait(Self.long)
            #expect(try window(bench).problem == nil && window(bench).results.count == 2)
        } else {
            try waitForPicture(3, bench)
            bench.app.perform(.cancelMeasuring)
            saveScene(bench)
            bench.wait(5000)
        }
        expectAsBefore(one, two)
        bench.app.setSwitch(.light(two.id), on: true)
        bench.app.change(one.brightnessControl, to: 70)
        bench.wait(2000)
        bench.app.perform(.chooseScene("Evening"))
        bench.wait(2000)
        expectAsBefore(one, two)
    }

    enum AfterChoice: CaseIterable { case nothing, crash, lostAndBack }

    // REQ-LIGHT-SCENES.C1, DEC-SCENE-SET-BY-HAND, DEC-MEASURING-GIVES-WAY: a scene chosen while the first picture is looked
    // at, while the lights are measured or while they return counts at once. Its lights are as in the scene, the other one as
    // it was, whatever comes between the choice and the lights.
    @Test(arguments: [0, 1, 2, 5, nil], AfterChoice.allCases)
    func aSceneChosenMeanwhileCounts(picture: Int?, next: AfterChoice) throws {
        var (bench, one, two) = try pair()
        bench.app.setSwitch(.light(one.id), on: false)
        bench.app.setSwitch(.light(two.id), on: true)
        bench.wait(1000)
        saveScene(bench)
        // Added later, so it is not in the scene.
        let other = SimulatedLight("3", isOn: true)
        var settings = try Settings(bytes: #require(bench.store.bytes))
        settings.lights.append(ManagedLight(id: other.id, name: "C", setting: Self.low))
        bench = try Bench([one, two, other], store: MemoryStore(settings.bytes()), cameraAccess: .allowed)
        bench.app.panelOpened()
        bench.wait(1000)
        bench.app.setSwitch(.light(one.id), on: true)
        bench.app.setSwitch(.light(two.id), on: false)
        bench.app.change(other.brightnessControl, to: 25)
        bench.wait(1000)

        start(bench)
        if picture == 0 { #expect(isMeasuring(bench)) } else { try waitForPicture(picture ?? 3, bench) }
        if picture == nil { bench.app.perform(.cancelMeasuring) }
        if next != .nothing { [one, two].forEach { $0.loses = { _ in true } } }
        bench.app.perform(.chooseScene("Evening"))
        #expect(!isMeasuring(bench))
        #expect(bench.row(one)?.power.isOn == false && bench.row(two)?.power.isOn == true && bench.row(other)?.power.isOn == true)
        if picture != nil { #expect(try window(bench).problem == Texts.problem(.setByHand)) }
        bench.wait(500)
        [one, two].forEach { $0.loses = nil }
        switch next {
        case .nothing: break
        case .crash: if picture != 0 { bench = try Bench([one, two, other], store: MemoryStore(bench.store.bytes)) }
        case .lostAndBack:
            [one, two].forEach { bench.radio.move($0, inRange: false) }
            bench.wait(1000)
            [one, two].forEach { bench.radio.move($0, inRange: true) }
        }
        bench.wait(10_000)
        #expect(!one.isOn && two.isOn && two.output == Self.high.output)
        #expect(other.isOn && other.brightness == 25)
        #expect(try isOwedNothing(bench))
    }

    // DEC-MEASURING-GIVES-WAY: a light whose setting is not known gets the default one, and the window says so beforehand.
    @Test func aLightWithoutASettingGetsTheDefault() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light])
        bench.app.perform(.openMeasuring)
        #expect(try window(bench).notes == [Texts.willGetDefault("A")])
        bench.app.perform(.startMeasuring)
        bench.wait(Self.long)
        #expect(light.isOn && bench.row(light)?.brightness.valueText == "30%" && bench.bytes(to: light).last { $0[1] == 0x87 } == Self.callWhite)
        #expect(try window(bench).notes.isEmpty)
    }

    // DEC-MEASURING-GIVES-WAY, DEC-RETURNING-LIGHT: a light that is reached while the others are measured waits for the end.
    // It then takes what the panel shows for it, as ever.
    @Test func aLightThatComesBackMeanwhileWaits() throws {
        let (bench, one, two) = try pair()
        bench.radio.move(one, inRange: false)
        bench.wait(1000)
        start(bench)
        try waitForPicture(2, bench)
        bench.forget()
        bench.radio.move(one, inRange: true)
        bench.wait(1000)
        #expect(isMeasuring(bench) && bench.commands(to: one).isEmpty)
        bench.wait(Self.long)
        #expect(bench.commands(to: one) == [Self.lowWhite])
        expectAsBefore(one, two)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C2: a light that flashes to be found stops when a measurement starts, as it would change the
    // room, also when the flash began while macOS asked for the permission.
    @Test(arguments: [CameraAccess.allowed, .notAsked]) func nothingFlashesMeanwhile(access: CameraAccess) throws {
        let light = SimulatedLight("1"), other = SimulatedLight("2")
        let bench = try Bench([light, other], added: [ManagedLight(id: light.id, name: "A", setting: Self.low)], cameraAccess: access)
        bench.pictures.asking = 1
        bench.app.panelOpened()
        bench.app.perform(.addLight)
        bench.wait(1000)
        if access == .notAsked { start(bench) }
        bench.app.perform(.flash(other.id))
        bench.wait(300)
        #expect(other.isOn && !isMeasuring(bench))
        if access == .allowed { start(bench) } else { bench.wait(700) }
        bench.wait(300)
        #expect(isMeasuring(bench) && !other.isOn)
        bench.forget()
        bench.wait(Self.long)
        #expect(bench.commands(to: other).isEmpty)
    }

    // REQ-LOOK-COMFORT.C6, DEC-STARTING-LIMITS: no light is ever brighter than the default limit for it.
    @Test func measuringIsNeverTooBright() throws {
        let (bench, _, _) = try pair()
        start(bench)
        try waitForPicture(5, bench)
        let levels = bench.sent.filter { $0.bytes[1] == 0x87 }.map { Int($0.bytes[3]) }
        #expect(levels.max() == 30 && levels.contains(15))
    }

    // MARK: Calls

    private enum Call: CaseIterable { case withTheSameCamera, withAnother, notSaid }

    // REQ-LOOK-LIGHT-RESPONSE.C3: a call that starts while it measures gets its lights at once, with no return in between.
    // After the call they are as they were before the measurement.
    @Test(arguments: Call.allCases, [1, 2, 5]) private func aCallTakesTheLightsAtOnce(call: Call, picture: Int) throws {
        let (bench, one, two) = try pair()
        bench.pictures.tellsOfOthers = call != .notSaid
        start(bench)
        try waitForPicture(picture, bench)
        bench.forget()
        bench.cameras.use(true, call == .withAnother ? 1 : 0)
        if call == .notSaid { bench.app.perform(.cancelMeasuring) }
        #expect(!isMeasuring(bench))
        bench.wait(call == .notSaid ? 3000 : 1000)
        for light in [one, two] {
            #expect(light.isOn && light.output == .white(brightness: 30, kelvin: 5600, tint: 0))
            if call != .notSaid { #expect(!bench.commands(to: light).contains { [Wire.off, Self.lowWhite, Self.highWhite].contains($0) }) }
        }
        if call != .notSaid { #expect(try window(bench).problem == Texts.problem(.cameraUsed)) }
        #expect(try window(bench).obstacle?.text == Texts.inCall && window(bench).start?.isEnabled == false)
        bench.cameras.use(false, call == .withAnother ? 1 : 0)
        bench.wait(15_000)
        expectAsBefore(one, two)
    }

    // REQ-CALL-LIGHTS-RETURN.C3, DEC-MEASURING-GIVES-WAY: its own use of the camera is no call, for two seconds after
    // it has let go. From then on a camera in use is one.
    @Test(arguments: [(1999, false), (2000, true)]) func itsOwnUseOfTheCameraIsNoCall(after: Int, isCall: Bool) throws {
        let (bench, one, two) = try pair()
        bench.pictures.leaving = 0.5
        start(bench)
        bench.wait(Self.long)
        #expect(!bench.app.panel.rows.isEmpty && bench.panel.calls?.onForCall == nil)
        bench.pictures.tellsOfOthers = false
        bench.app.perform(.startMeasuring)
        bench.wait(1000)
        bench.app.perform(.cancelMeasuring)
        bench.wait(500)
        bench.cameras.use()
        bench.wait(after)
        #expect((try window(bench).obstacle?.text == Texts.inCall) == isCall)
        if !isCall {
            bench.cameras.use(false)
            bench.wait(30_000)
            expectAsBefore(one, two)
            #expect(bench.panel.calls?.onForCall == nil)
        }
    }

    // REQ-CALL-LIGHTS-RETURN.C3, DEC-MEASURING-GIVES-WAY: nor is it one while the camera is still going off after the end.
    @Test func aCameraThatIsStillLeavingIsNoCall() throws {
        let (bench, one, two) = try pair()
        bench.pictures.leaving = 1.5
        start(bench)
        bench.wait(3000)
        bench.app.perform(.cancelMeasuring)
        for _ in 1...150 {
            bench.wait(100)
            #expect(bench.panel.calls?.onForCall == nil)
        }
        expectAsBefore(one, two)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C3, DEC-MEASURING-GIVES-WAY: no measurement starts before the camera is off and has been read
    // again. The window says so, and a start pressed meanwhile is not made up for later.
    @Test func aStartWaitsUntilTheCameraIsReadAgain() throws {
        let (bench, one, two) = try pair()
        bench.pictures.leaving = 0.53  // so that the cameras are not read just then anyway
        start(bench)
        bench.wait(3000)
        bench.app.perform(.cancelMeasuring)
        for pause in [100, 430, 1999] {  // still leaving, off, and just before the two seconds are over
            bench.wait(pause)
            bench.app.perform(.startMeasuring)
            #expect(bench.pictures.starts == 1 && !isMeasuring(bench))
            #expect(try window(bench).obstacle?.text == Texts.cameraJustUsed && window(bench).start?.isEnabled == false)
            #expect(try window(bench).spoken == Texts.cameraJustUsed)
        }
        bench.wait(1)
        #expect(try window(bench).obstacle == nil && window(bench).start?.isEnabled == true && !isMeasuring(bench))
        bench.app.perform(.startMeasuring)
        bench.app.perform(.startMeasuring)  // a double click
        #expect(bench.pictures.starts == 2)
        bench.wait(Self.long)
        #expect(try window(bench).results.count == 2 && window(bench).spoken?.hasPrefix(Texts.measured) == true)
        expectAsBefore(one, two)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C3: a call that macOS did not tell of during a measurement stops the next one from starting.
    @Test(arguments: [true, false]) func aCallThatMacOSDidNotTellOfStopsTheNextStart(isAutomatic: Bool) throws {
        let (bench, one, two) = try pair(isAutomatic: isAutomatic)
        bench.pictures.tellsOfOthers = false
        start(bench)
        bench.wait(3000)
        bench.cameras.use()
        bench.wait(500)
        bench.app.perform(.cancelMeasuring)
        bench.app.perform(.startMeasuring)
        for _ in 0..<300 where try window(bench).obstacle?.text == Texts.cameraJustUsed { bench.wait(10) }
        #expect(try window(bench).obstacle?.text == (isAutomatic ? Texts.inCall : Texts.cameraInUse("Built-in")))
        bench.app.perform(.startMeasuring)
        #expect(bench.pictures.starts == 1 && !isMeasuring(bench))
        bench.wait(3000)
        if isAutomatic { #expect(one.isOn && two.isOn && one.brightness == 30) } else { expectAsBefore(one, two) }
    }

    // SOL-SEE-WHAT-LIGHTS-DO.C4: a camera that is not selected for calls matters if it is the one to measure with, and only then.
    @Test(arguments: [true, false], [true, false])
    func aCameraLeftOutOfCallsMattersOnlyIfItMeasures(measures: Bool, isFirst: Bool) throws {
        let (bench, _, _) = try pair()
        bench.app.select(Camera.external.id, false)
        bench.app.perform(.openMeasuring)
        if measures { bench.app.measure(with: Camera.external.id) }
        if isFirst {
            bench.cameras.use(true, 1)
            bench.wait(1000)
            #expect(try window(bench).obstacle?.text == (measures ? Texts.cameraInUse("External") : nil))
            bench.app.perform(.startMeasuring)
        } else {
            bench.app.perform(.startMeasuring)
            try waitForPicture(2, bench)
            bench.cameras.use(true, 1)
            bench.wait(1000)
            #expect(try window(bench).problem == (measures ? Texts.problem(.cameraUsed) : nil))
        }
        #expect(isMeasuring(bench) != measures)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C3: the cameras are read when Start is pressed, and again when the permission is given, so that a
    // call which began that very moment is seen.
    @Test(arguments: [true, false]) func aCallThatHasJustBegunStopsAStart(whileAsking: Bool) throws {
        let (bench, _, _) = try pair(access: whileAsking ? .notAsked : .allowed)
        bench.pictures.asking = 5.05
        bench.cameras.announces = false
        bench.app.perform(.openMeasuring)
        bench.wait(50)
        if whileAsking {
            bench.app.perform(.startMeasuring)
            bench.wait(5049)
        }
        bench.cameras.use()
        if whileAsking { bench.wait(1) } else { bench.app.perform(.startMeasuring) }
        #expect(bench.pictures.access == .allowed && bench.pictures.starts == 0)
        #expect(try window(bench).obstacle?.text == Texts.inCall && window(bench).spoken == Texts.inCall)
    }

    // DEC-MEASURING-GIVES-WAY: macOS can still say that another application uses the camera when that has long stopped. Only a
    // change to that counts.
    @Test func whatMacOSSaysFromBeforeIsNoCall() throws {
        let (bench, one, two) = try pair()
        bench.pictures.staysTold = true
        start(bench)
        bench.wait(Self.long)
        #expect(try window(bench).results.count == 2)
        expectAsBefore(one, two)
    }

    // REQ-LOOK-LIGHT-RESPONSE.C3: nothing starts during a call, while a camera that matters is in use, or without a camera or a
    // light. The window says why, and no camera and no light is touched.
    @Test func whatStandsInTheWay() throws {
        func expectObstacle(_ text: String, isAutomatic: Bool = true, button: PanelAction? = nil, access: CameraAccess = .allowed,
                            _ prepare: (Bench, [SimulatedLight]) -> Void) throws {
            let (bench, one, two) = try pair(access: access, isAutomatic: isAutomatic)
            prepare(bench, [one, two])
            bench.wait(1000)
            bench.app.perform(.openMeasuring)
            #expect(try window(bench).obstacle?.text == text && window(bench).start?.isEnabled == false)
            #expect(try window(bench).obstacle?.button?.action == button)
            bench.app.perform(.startMeasuring)
            #expect(bench.pictures.starts == 0 && bench.pictures.questions == 0 && !isMeasuring(bench))
        }
        try expectObstacle(Texts.inCall) { bench, _ in bench.cameras.use() }
        try expectObstacle(Texts.callJustOver) { bench, _ in
            bench.cameras.use()
            bench.wait(1000)
            bench.cameras.use(false)
        }
        try expectObstacle(Texts.cameraInUse("External"), isAutomatic: false) { bench, _ in bench.cameras.use(true, 1) }
        try expectObstacle(Texts.noCameraToMeasure) { bench, _ in bench.cameras.list = [] }
        try expectObstacle(Texts.noLightToMeasure) { bench, lights in lights.forEach { bench.radio.move($0, inRange: false) } }
        try expectObstacle(Texts.cameraDeclined, button: .openCameraPrivacy, access: .declined) { _, _ in }
    }

    // REQ-LOOK-LIGHT-RESPONSE.C3: with automatic lighting off, another application using the camera ends it just the same.
    @Test func anotherApplicationEndsItAlsoWithoutCallLighting() throws {
        let (bench, one, two) = try pair(isAutomatic: false)
        start(bench)
        try waitForPicture(3, bench)
        bench.cameras.announces = false
        bench.cameras.use()
        bench.wait(1000)
        #expect(!isMeasuring(bench) && bench.cameras.inOwnUse == nil)
        bench.wait(3000)
        expectAsBefore(one, two)
    }

    // MARK: The permission

    // OBL-LEAST-ACCESS.C1, REQ-PERMISSION-DECLINED.C1: macOS asks for the camera only once the user starts, below a text that
    // says what for. Until then, and without it, lights and calls work as ever.
    @Test func thePermissionIsAskedForOnlyOnStart() throws {
        let (bench, one, two) = try pair(access: .notAsked)
        bench.pictures.answer = .declined
        bench.app.perform(.openMeasuring)
        let text = try window(bench).explanation
        #expect(text.contains(Texts.whatCameraIsFor) && text.contains(Texts.willAskForCamera))
        bench.wait(10_000)
        #expect(bench.pictures.questions == 0)
        for _ in 1...2 { bench.app.perform(.startMeasuring) }
        bench.wait(0)
        #expect(bench.pictures.questions == 1 && bench.pictures.starts == 0)
        #expect(try window(bench).obstacle?.button?.action == .openCameraPrivacy)
        bench.app.change(one.brightnessControl, to: 45)
        bench.wait(1000)
        #expect(one.brightness == 45)
        bench.cameras.use()
        bench.wait(1000)
        #expect(one.isOn && two.isOn && one.brightness == 30)
    }

    // OBL-LEAST-ACCESS.C1: an answer that comes when the user has closed the window starts nothing, also not in the window
    // opened anew.
    @Test(arguments: [true, false]) func aLateAnswerStartsNothing(opensAgain: Bool) throws {
        let (bench, _, _) = try pair(access: .notAsked)
        bench.pictures.asking = 5
        start(bench)
        #expect(try window(bench).start?.isEnabled == false)
        bench.app.measuringWindowClosed()
        if opensAgain { bench.app.perform(.openMeasuring) }
        bench.wait(10_000)
        #expect(bench.pictures.starts == 0 && !bench.hasSentCommands)
        if opensAgain {
            bench.app.perform(.startMeasuring)
            #expect(bench.pictures.starts == 1 && bench.pictures.questions == 1)
        }
    }

    // DEC-MEASURING-GIVES-WAY: a Mac that goes to sleep starts nothing, neither then nor with an answer that comes later.
    @Test func sleepEndsAStartThatWaitsForTheAnswer() throws {
        let (bench, _, _) = try pair(access: .notAsked)
        bench.pictures.asking = 5
        start(bench)
        bench.wait(1000)
        bench.app.prepareToSleep {}
        bench.app.perform(.startMeasuring)
        #expect(bench.pictures.questions == 1)
        bench.wait(1000)
        bench.app.woke()
        bench.wait(10_000)
        #expect(bench.pictures.starts == 0 && !bench.hasSentCommands)
    }

    // REQ-PERMISSION-DECLINED.C2: a simulated run can start with the camera declined, and then shows what that costs.
    @Test func aSimulatedRunWithoutTheCamera() throws {
        let run = Simulation.cameraDeclined, clock = SimulatedClock(), lights = Simulation.lights(), cameras = Simulation.cameras()
        let pictures = run.pictures(clock, lights, cameras)
        let app = LightController(radio: run.radio(clock, lights), cameras: cameras, pictures: pictures, login: run.login(),
                                  scheduler: clock, store: run.store())
        app.panelOpened()
        clock.advance(milliseconds: 5000)
        app.perform(.openMeasuring)
        #expect(app.measuringWindow?.obstacle?.text == Texts.cameraDeclined)
        #expect(app.panel.lights.map(\.power.isEnabled) == [true])
    }

    private enum Ending: CaseIterable { case done, cancelled, closed }

    // OBL-CAMERA-PRIVACY.C3: the camera runs only from Start to the end, and the window and the panel say so for as long as it is
    // on, also while it is still going off.
    @Test(arguments: Ending.allCases) private func theCameraRunsOnlyWhileMeasuring(ending: Ending) throws {
        let (bench, _, _) = try pair()
        bench.pictures.leaving = 0.4
        bench.app.perform(.startMeasuring)  // there is no window that could say so
        bench.app.perform(.openMeasuring)
        bench.wait(10_000)
        #expect(bench.pictures.starts == 0)
        bench.app.perform(.startMeasuring)
        var time = 0
        while bench.cameras.inOwnUse != nil {
            #expect(try window(bench).cameraNote == Texts.cameraRuns && bench.panel.measure?.title == Texts.measuringNow)
            bench.wait(100)
            time += 100
            guard time == 3000, ending != .done else { continue }
            bench.app.perform(try #require(try window(bench).cancel).action)
            if ending == .closed {
                bench.app.measuringWindowClosed()
                #expect(bench.panel.measure?.title == Texts.measuringNow)
                bench.app.perform(.openMeasuring)
            }
            #expect(!isMeasuring(bench) && bench.cameras.inOwnUse != nil)
        }
        #expect(ending == .done ? time > 10_000 : time == 3400)
        #expect(try window(bench).cameraNote == nil && bench.panel.measure?.title == Texts.measure && bench.pictures.starts == 1)
    }

    // OBL-ACCESSIBLE-CONTROLS.C2: whoever cannot see the window hears that it measures, that half is done, and the result.
    @Test func progressAndResultAreSpoken() throws {
        let (bench, _, _) = try pair()
        var spoken: [String] = []
        bench.app.onMeasuringChange = { if let text = $0?.spoken, text != spoken.last { spoken.append(text) } }
        start(bench)
        bench.wait(Self.long)
        #expect(spoken.count == 4 && spoken[0] == Texts.lookingForFace && spoken[2] == Texts.spokenHalfDone)
        #expect(spoken[3].contains("A: Mostly lights the left side of your face. Left side, "))
    }

    private enum Refusal: CaseIterable { case declined, call, noLight }

    // OBL-ACCESSIBLE-CONTROLS.C2: whoever cannot see the window also hears why a start came to nothing.
    @Test(arguments: Refusal.allCases) private func aStartThatIsRefusedSaysWhy(refusal: Refusal) throws {
        let (bench, one, two) = try pair(access: refusal == .declined ? .notAsked : .allowed)
        bench.pictures.answer = .declined
        bench.app.perform(.openMeasuring)
        #expect(try window(bench).spoken == nil)
        if refusal == .call { bench.cameras.use() }
        if refusal == .noLight { [one, two].forEach { bench.radio.move($0, inRange: false) } }
        bench.wait(100)
        #expect(try window(bench).spoken == nil)
        bench.app.perform(.startMeasuring)
        bench.wait(100)
        let expected = [.declined: Texts.cameraDeclined, .call: Texts.inCall, .noLight: Texts.noLightToMeasure][refusal]
        #expect(try window(bench).spoken == expected && window(bench).obstacle?.text == expected)
        bench.app.measuringWindowClosed()
        bench.app.perform(.openMeasuring)
        #expect(try window(bench).spoken == nil)
    }

    // OBL-ACCESSIBLE-CONTROLS.C2: that the camera was just used is not worth hearing in place of the result or of a reason.
    @Test(arguments: [true, false]) func theOutcomeIsNotTalkedOver(hasResult: Bool) throws {
        let (bench, _, _) = try pair()
        start(bench)
        if hasResult {
            for _ in 0..<600 where try window(bench).results.isEmpty { bench.wait(100) }
        } else {
            bench.wait(3000)
            bench.cameras.list = [.external]
            bench.wait(1000)
        }
        let spoken = try #require(try window(bench).spoken)
        #expect(spoken == Texts.problem(.cameraGone) || hasResult && spoken.hasPrefix(Texts.measured))
        #expect(try window(bench).obstacle?.text == Texts.cameraJustUsed)
        bench.app.perform(.startMeasuring)
        #expect(try window(bench).spoken == spoken)
    }
}
