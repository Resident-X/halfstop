@testable import HalfstopCore
import Testing

/// Removing a light: it stays as it is, is let go and forgotten, and nothing else changes.
@MainActor struct RemovingTests {
    private let settings = [60, 30, 20].map { LightSetting(brightness: $0, kelvin: 4000) }

    /// Three lights "A", "B" and "C" at 60%, 30% and 20%, the first and the last switched on.
    private func three() throws -> (Bench, [SimulatedLight]) {
        let lights = [SimulatedLight("1", isOn: true), SimulatedLight("2"), SimulatedLight("3", isOn: true)]
        return (try Bench.controlling(lights, settings: settings), lights)
    }

    private func remove(_ light: SimulatedLight, from bench: Bench) {
        bench.app.perform(.askToRemove(light.id))
        bench.app.perform(.remove(light.id))
    }

    // MARK: From the confirmation on

    enum Situation: CaseIterable {
        case inReach, connecting, away, notFound, silent, beingLetGo, withoutBluetooth
        case movedByItself, movedWithAll, unconfirmedSwitch
        case aboutToBeLit, lit, setDuringCall, held, setAfterStop, owed, measured
    }

    /// Brings the light "1" into a situation, and checks that it is in it.
    private func arrange(_ situation: Situation, _ bench: Bench, _ light: SimulatedLight) {
        let (app, all) = (bench.app, ControlID(.all, .brightness))
        func status() -> String? { bench.row(light)?.status }
        switch situation {
        case .inReach:
            #expect(light.isConnected && bench.row(light)?.power.isEnabled == true)
        case .connecting, .away, .notFound:
            bench.radio.move(light, inRange: false)
            bench.wait(situation == .notFound ? 12_000 : 1500)
            if situation == .connecting {
                bench.radio.delays.connecting = 3
                bench.radio.move(light, inRange: true)
                bench.wait(2000)
            }
            #expect(!light.isConnected)
            #expect(status() == (situation == .notFound ? Texts.notFound : Texts.lookingForLight))
        case .silent, .beingLetGo:
            light.isStuck = true
            bench.radio.delays.leaving = 3
            app.setSwitch(.light(light.id), on: false)
            bench.wait(situation == .silent ? 4900 : 5100)
            #expect(light.isConnected == (situation == .silent))
        case .withoutBluetooth:
            bench.radio.change(to: .off)
            #expect(status() == Texts.waitingForBluetooth)
        case .movedByItself:
            app.beginDrag(light.warmthControl)
            app.change(light.warmthControl, to: 5000)
            app.change(light.warmthControl, to: 5100)
            #expect(bench.bytes(to: light) == [Wire.white(60, 5000)])  // and one more waits
        case .movedWithAll:
            app.beginDrag(all)
            app.change(all, to: 80)
            app.change(all, to: 81)
            #expect(bench.bytes(to: light) == [Wire.white(80, 4000)])
        case .unconfirmedSwitch:
            light.loses = { $0 == Wire.off }
            app.setSwitch(.light(light.id), on: false)
            bench.wait(1600)
            #expect(status() == Texts.unconfirmed)
        case .aboutToBeLit:
            bench.radio.delays.answering = 0.3
            bench.cameras.use()
            bench.wait(100)
            #expect(bench.bytes(to: light) == [Wire.question])
        case .measured:
            app.perform(.openMeasuring)
            app.perform(.startMeasuring)
            for _ in 0..<100 where light.brightness != 30 { bench.wait(100) }
            #expect(light.isOn && light.brightness == 30 && app.measuringWindow?.cancel != nil)
        case .lit, .setDuringCall, .held, .setAfterStop, .owed:
            bench.cameras.use()
            bench.wait(1000)
            #expect(light.brightness == 30)
            if situation == .setDuringCall { app.change(light.brightnessControl, to: 44) }
            if situation == .lit || situation == .setDuringCall { break }
            bench.cameras.use(false)
            bench.wait(1000)
            if situation == .setAfterStop { app.change(light.brightnessControl, to: 44) }
            if situation != .owed { break }
            light.loses = { $0 != Wire.question }
            light.isOn = false
            bench.wait(9500)
            let kept = bench.store.bytes.flatMap { try? Settings(bytes: $0) }?.calls?.notes
            #expect(kept?.first { $0.light == light.id }?.stand == .owed)
        }
    }

    /// Everything that could make the application turn to a light again.
    private func aftermath(_ bench: Bench, _ light: SimulatedLight, isMovingAll: Bool) {
        let (app, all) = (bench.app, ControlID(.all, .brightness))
        light.loses = nil
        light.isStuck = false
        app.change(light.warmthControl, to: 5300)
        app.endDrag(light.warmthControl)
        if isMovingAll { app.change(all, to: 50) }  // begun now, it would start from the brightest light that is left
        app.endDrag(all)
        app.change(ControlID(.all, .warmth), to: 4600)
        bench.wait(700)
        for inRange in [false, true] {
            bench.radio.move(light, inRange: inRange)
            bench.wait(2500)
        }
        for access in [RadioAccess.off, .ready] {
            bench.radio.change(to: access)
            bench.wait(1500)
        }
        app.setSwitch(.all, on: false)
        app.setSwitch(.light(light.id), on: true)
        bench.wait(1000)
        for isInUse in [true, false] {
            bench.cameras.use(isInUse)
            bench.wait(12_000)
        }
        app.panelClosed()
        app.prepareToSleep {}
        bench.wait(2000)
        app.woke()
        app.panelOpened()
        bench.wait(5000)
    }

    // REQ-LIGHT-REMOVE.C1, DEC-REMOVED-LIGHT: in whatever state a light is removed, nothing is sent to it from then on, not
    // even what was waiting, whatever happens next. It stays as it is and its connection is let go. The other lights are sent
    // the same at the same times as if it had not been removed.
    @Test(arguments: Situation.allCases) func aRemovedLightIsLeftAlone(situation: Situation) throws {
        var others: [[String]] = []
        for isRemoved in [true, false] {
            let (bench, lights) = try three()
            let light = lights[0]
            arrange(situation, bench, light)
            bench.forget()
            let (isOn, output, count) = (light.isOn, light.output, light.received.count)
            if isRemoved { remove(light, from: bench) }
            #expect((bench.row(light) == nil) == isRemoved)
            aftermath(bench, light, isMovingAll: situation == .movedWithAll)
            if isRemoved {
                #expect(bench.bytes(to: light) == [] && light.received.count == count)
                #expect(light.isOn == isOn && light.output == output && !light.isConnected)
                let next = try Bench(lights, store: bench.store)
                next.app.panelOpened()
                next.cameras.use()
                next.wait(3000)
                #expect(next.panel.lights.map(\.name) == ["B", "C"])
                #expect(next.bytes(to: light) == [] && !light.isConnected)
            } else {
                #expect(!bench.commands(to: light).isEmpty)  // so there was something to keep back
            }
            others.append(lights.dropFirst().flatMap { other in
                bench.sent.filter { $0.light == other.id }.map { "\($0.light) \($0.at) \($0.bytes)" }
            })
        }
        #expect(others[0] == others[1] && !others[0].isEmpty)
    }

    // REQ-LIGHT-REMOVE.C1, DEC-REMOVED-LIGHT: a light added while it flashes, or while it is being put back, and removed at
    // once stays as the flash has left it. Nothing is said about a flash that was not put back.
    @Test(arguments: [200, 700, 3200, 9000]) func aFlashEndsWithTheLight(after time: Int) throws {
        let light = SimulatedLight("1")
        let bench = try Bench.adding([light])
        bench.app.perform(.flash(light.id))
        bench.wait(100)
        if time > 3000 { light.loses = { $0 == Wire.off } }
        bench.wait(time - 100)
        bench.app.perform(.add(light.id))
        let isOn = light.isOn
        bench.forget()
        remove(light, from: bench)
        bench.wait(20_000)
        #expect(bench.bytes(to: light) == [] && light.isOn == isOn && !light.isConnected)
        #expect(bench.notices == [] && bench.panel.lights.isEmpty)
    }

    // REQ-LIGHT-REMOVE.C1: sleep and quitting wait for a light that has not done what it was told, and not for one that is
    // removed.
    @Test(arguments: [true, false], [Situation.unconfirmedSwitch, .owed, .movedByItself, .beingLetGo])
    func sleepAndQuittingDoNotWaitForIt(isQuitting: Bool, situation: Situation) throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light], settings: settings)
        arrange(situation, bench, light)
        remove(light, from: bench)
        var isDone = false
        if isQuitting { bench.app.prepareToQuit { isDone = true } } else { bench.app.prepareToSleep { isDone = true } }
        #expect(isDone)
    }

    // MARK: The question

    enum No: CaseIterable { case cancel, closing, anotherLight, sleep, quitting, notAsked }

    // REQ-LIGHT-REMOVE.C1, DEC-REMOVED-LIGHT: a light is removed only by the answer to the question about that light. Every
    // other way out changes nothing.
    @Test(arguments: No.allCases) func aLightIsRemovedOnlyByTheAnswer(no: No) throws {
        let (bench, lights) = try three()
        let light = lights[0], before = (bench.panel, bench.store.bytes)
        if no != .notAsked {
            bench.app.perform(.askToRemove(light.id))
            #expect(bench.row(light)?.removal != nil)
        }
        switch no {
        case .cancel: bench.app.perform(.keepLight(light.id))
        case .closing: bench.app.panelClosed()
        case .anotherLight: bench.app.perform(.askToRemove(lights[1].id))
        case .sleep: bench.app.prepareToSleep {}
        case .quitting: bench.app.prepareToQuit {}
        case .notAsked: break
        }
        #expect(bench.row(light)?.removal == nil)
        bench.app.perform(.remove(light.id))
        if no == .anotherLight {
            #expect(bench.row(lights[1])?.removal != nil)
            bench.app.perform(.keepLight(light.id))  // the answer to a question that is gone
            #expect(bench.row(lights[1])?.removal != nil)
            bench.app.perform(.keepLight(lights[1].id))
        }
        #expect(bench.panel == before.0 && bench.store.bytes == before.1 && !bench.hasSentCommands)
    }

    // REQ-LIGHT-REMOVE.C1: the question stays open, above the controls of the light, whatever happens to the light meanwhile,
    // and the answer still counts.
    @Test func theQuestionStaysOpen() throws {
        let (bench, lights) = try three()
        let light = lights[0], kinds = bench.row(light)?.sliders.map(\.control)
        bench.app.perform(.askToRemove(light.id))
        let question = bench.row(light)?.removal
        func expectOpen() {
            let row = bench.row(light)
            #expect(row?.removal == question && row?.sliders.map(\.control) == kinds && row?.remove?.isEnabled == false)
            #expect(bench.panel.lights.filter { $0.removal != nil }.count == 1)
        }
        expectOpen()
        for event: () -> Void in [
            { bench.radio.move(light, inRange: false) }, { bench.wait(11_000) }, { bench.radio.move(light, inRange: true) },
            { bench.radio.change(to: .off) }, { bench.radio.change(to: .ready) },
            { bench.cameras.use() }, { bench.cameras.use(false) }, { bench.wait(11_000) },
            { bench.app.setSwitch(.light(light.id), on: false) }, { bench.app.change(light.brightnessControl, to: 12) },
        ] {
            event()
            bench.wait(1200)
            expectOpen()
        }
        bench.app.perform(.remove(light.id))
        #expect(bench.panel.lights.map(\.name) == ["B", "C"])
    }

    // OBL-ACCESSIBLE-CONTROLS.C2, REQ-LIGHT-REMOVE.C1: the question says what happens to the light, and each control names
    // its light for the screen reader.
    @Test func everyControlNamesItsLight() throws {
        let (bench, lights) = try three()
        #expect(bench.panel.all?.remove == nil)
        #expect(bench.panel.lights.map(\.remove?.spokenName) == ["Remove A", "Remove B", "Remove C"])
        #expect(bench.row(lights[1])?.remove?.title == "Remove…")
        bench.app.perform(.askToRemove(lights[1].id))
        let question = try #require(bench.row(lights[1])?.removal)
        #expect(question.text == "Remove B? The light stays as it is now, and Halfstop leaves it alone.")
        #expect(question.cancel.title == "Cancel" && question.cancel.spokenName == "Cancel, do not remove B")
        #expect(question.remove.title == "Remove" && question.remove.spokenName == "Remove B")
    }

    // MARK: The other lights

    // REQ-LIGHT-REMOVE.C1, REQ-LIGHT-MANUAL-CONTROL.C4: while all lights are being moved, the brightest is removed. The
    // others are sent nothing for that, go on in their proportion, and are shown as they are.
    @Test func theMovementGoesOnForTheOthers() throws {
        let (bench, lights) = try three()
        let all = ControlID(.all, .brightness)
        bench.app.setSwitch(.all, on: true)
        bench.wait(1000)
        bench.app.beginDrag(all)
        bench.app.change(all, to: 90)
        bench.wait(100)
        #expect(lights.map(\.brightness) == [90, 45, 30])
        bench.forget()
        remove(lights[0], from: bench)
        bench.wait(100)
        #expect(bench.sent.isEmpty && bench.slider(all)?.value == 90)
        bench.app.change(all, to: 88)
        bench.wait(100)
        #expect(lights.map(\.brightness) == [90, 44, 29])
        bench.app.change(all, to: 30)
        bench.app.endDrag(all)
        bench.wait(100)
        #expect(lights.map(\.brightness) == [90, 15, 10])
        #expect(bench.levels == ["15%", "10%"] && bench.slider(all)?.value == 15)
    }

    // REQ-LIGHT-REMOVE.C1: a control that goes with the light takes no more values, and the panel no longer keeps still for it.
    @Test(arguments: [ControlID.Kind.brightness, .warmth, nil]) func aControlThatIsGoneTakesNothing(ofAll: ControlID.Kind?) throws {
        let lights = [SimulatedLight("1", isOn: true), SimulatedLight("2", isOn: true)]
        let bench = try Bench.controlling(lights, settings: settings)
        let control = ofAll.map { ControlID(.all, $0) } ?? lights[0].warmthControl
        bench.app.beginDrag(control)
        bench.app.change(control, to: control.kind == .brightness ? 70 : 6000)
        bench.wait(100)
        remove(lights[0], from: bench)
        #expect(bench.panel.all == nil)
        for (inRange, time, status) in [(false, 0, Texts.lookingForLight), (true, 2000, nil)] {
            bench.radio.move(lights[1], inRange: inRange)
            bench.wait(time)
            #expect(bench.row(lights[1])?.status == status)
        }
        bench.forget()
        let row = bench.row(lights[1])
        bench.app.change(control, to: control.kind == .brightness ? 10 : 3000)
        bench.app.endDrag(control)
        bench.wait(100)
        #expect(!bench.hasSentCommands && bench.row(lights[1]) == row)
    }

    // MARK: Added again

    // REQ-LIGHT-REMOVE.C1, DEC-REMOVED-LIGHT: a removed light is found again like any other, at once if a search is running
    // and also while its connection is still being let go. Nothing of it is remembered.
    @Test(arguments: [true, false], [true, false]) func aRemovedLightComesBackAsNew(isSearching: Bool, isSlow: Bool) throws {
        let light = SimulatedLight("1")
        let bench = try Bench.adding([light])
        bench.app.rename(light.id, to: "Desk")
        bench.app.perform(.add(light.id))
        bench.app.perform(.finishAdding)
        bench.wait(100)
        for control in [light.brightnessControl, light.warmthControl] { bench.app.change(control, to: 70) }
        bench.app.perform(.keepForCalls)
        bench.cameras.use()
        bench.wait(1000)
        bench.app.change(light.brightnessControl, to: 12)
        light.loses = { $0 == Wire.off }
        bench.app.setSwitch(.light(light.id), on: false)
        if isSearching { bench.app.perform(.addLight) }
        if isSlow { bench.radio.delays.leaving = 3 }
        bench.wait(2000)
        bench.cameras.use(false)
        #expect(bench.row(light)?.status == Texts.unconfirmed)

        remove(light, from: bench)
        if isSlow, isSearching {  // the search is opened anew, so that the light is found before it is let go
            bench.app.perform(.finishAdding)
        }
        if !isSearching || isSlow { bench.app.perform(.addLight) }
        bench.wait(0)
        #expect(bench.offers.map(\.name) == ["Light 1"])
        light.loses = nil
        bench.forget()
        bench.app.perform(.add(light.id))
        bench.app.perform(.finishAdding)
        bench.wait(20_000)

        let fresh = try Bench.adding([SimulatedLight("1", isOn: light.isOn)])
        fresh.app.perform(.add(light.id))
        fresh.app.perform(.finishAdding)
        fresh.wait(20_000)
        #expect(bench.row(light) == fresh.row(light) && bench.store.bytes == fresh.store.bytes)
        #expect(!bench.hasSentCommands && light.isConnected)
    }

    // REQ-LIGHT-REMOVE.C1, DEC-REMOVED-LIGHT: a light that was on is removed during a call, switched off at the light, and
    // added again while its connection is still being let go. That it was on is forgotten: it is not switched on again.
    @Test func aRemovedLightIsNotSwitchedOnAgain() throws {
        let light = SimulatedLight("1", isOn: true), other = SimulatedLight("2", isOn: true)
        let bench = try Bench.controlling([light, other], settings: settings)
        bench.cameras.use()
        bench.wait(1000)
        #expect(bench.row(light)?.power.isOn == true)
        bench.radio.delays.leaving = 3
        remove(light, from: bench)
        light.isOn = false
        bench.forget()
        bench.app.perform(.addLight)
        bench.wait(0)
        bench.app.perform(.add(light.id))
        #expect(!light.isConnected)
        bench.wait(20_000)
        #expect(bench.row(light)?.power.isEnabled == true && bench.row(light)?.power.isOn == false)
        #expect(!light.isOn && bench.commands(to: light).isEmpty)
    }

    // REQ-LIGHT-REMOVE.C1: how long a light was out of reach before it was removed does not count once it is added again,
    // and nothing is shown of how it was.
    @Test(arguments: [8000, 12_000]) func aLightAddedAgainIsLookedForAnew(away: Int) throws {
        func add(_ light: SimulatedLight, _ bench: Bench) {
            bench.radio.delays.connecting = 60
            bench.app.perform(.addLight)
            bench.wait(0)
            bench.app.perform(.add(light.id))
        }
        let light = SimulatedLight("1", isOn: true), same = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light], settings: settings), fresh = try Bench([same])
        fresh.app.panelOpened()
        bench.radio.move(light, inRange: false)
        bench.wait(away)
        bench.radio.delays.leaving = 3
        bench.radio.delays.connecting = 60
        bench.radio.move(light, inRange: true)
        remove(light, from: bench)
        add(light, bench)
        add(same, fresh)
        #expect(bench.row(light) == fresh.row(same) && bench.row(light)?.status == Texts.lookingForLight)
        bench.wait(9999)
        #expect(bench.row(light)?.status == Texts.lookingForLight)
        bench.wait(1)
        #expect(bench.row(light)?.status == Texts.notFound)
    }

    // REQ-LIGHT-REMOVE.C1: what was still to be said about a light goes with it, and a light that cannot be taken out of the
    // saved settings is left alone in this run all the same.
    @Test func nothingIsSaidOfItAnyMore() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.adding([light])
        bench.app.perform(.flash(light.id))
        bench.wait(700)
        bench.app.perform(.add(light.id))
        light.loses = { $0 == Wire.on }
        bench.radio.move(light, inRange: false)
        bench.wait(20_000)
        #expect(bench.notices == [Texts.couldNotPutBack("Light 1", wasOn: true)])
        bench.store.canWrite = false
        bench.forget()
        remove(light, from: bench)
        #expect(bench.notices == [Texts.cannotSave] && bench.panel.lights.isEmpty)
        bench.radio.move(light, inRange: true)
        bench.wait(5000)
        #expect(bench.sent.isEmpty && !light.isConnected)
    }

    // MARK: The last light

    enum Moment: CaseIterable { case noCall, call, hold, stillInUse }

    // REQ-LIGHT-REMOVE.C1, DEC-REMOVED-LIGHT: without its last light the panel is as it was before the first, also during a
    // call or just after one. The next light takes part in the next call, and the choices of the user are kept.
    @Test(arguments: Moment.allCases) func theLastLightGoes(moment: Moment) throws {
        let light = SimulatedLight("1")
        let bench = try Bench([light])
        bench.app.panelOpened()
        let before = bench.panel
        func addIt() {
            bench.app.perform(.addLight)
            bench.wait(0)
            bench.app.perform(.add(light.id))
            bench.app.perform(.finishAdding)
            bench.wait(100)
        }
        addIt()
        bench.app.perform(.declineLoginOffer)
        bench.app.select(Camera.external.id, false)
        if moment != .noCall {
            bench.cameras.use()
            bench.wait(1000)
            #expect(light.isOn && bench.panel.calls?.onForCall != nil)
        }
        if moment == .hold {
            bench.cameras.use(false)
            bench.wait(6000)
        }
        remove(light, from: bench)
        #expect(bench.panel == before)
        bench.wait(1000)
        #expect(!bench.cameras.isWatched)
        light.isOn = false
        if moment == .call { bench.cameras.use(false) }
        addIt()
        #expect(bench.panel.calls?.cameras.map(\.isSelected) == [true, false] && bench.panel.login?.offer == nil)
        #expect(bench.panel.calls?.isAutomatic == true && !light.isOn)
        if moment == .stillInUse {
            bench.wait(3000)
            #expect(!light.isOn)  // added during a call, it is left to the user
            bench.cameras.use(false)
            bench.wait(11_000)
        }
        bench.cameras.use()
        bench.wait(1000)
        #expect(light.isOn && light.brightness == 30)
        bench.wait(12_000)  // past the end of the hold of the call before
        #expect(light.isOn && bench.panel.calls?.onForCall != nil)
        bench.cameras.use(false)
        bench.wait(9000)
        #expect(light.isOn)
        bench.wait(2000)
        #expect(!light.isOn)
    }

    // REQ-LIGHT-REMOVE.C1, REQ-CALL-LIGHTS-RETURN.C1: nothing is left of the call that the last light was held for. A short
    // call for the next light is held for its whole time, and a camera that has gone meanwhile is not listed.
    @Test func nothingIsLeftOfTheCall() throws {
        let light = SimulatedLight("1")
        let bench = try Bench.controlling([light], settings: settings)
        bench.cameras.use()
        bench.wait(1000)
        bench.cameras.use(false)
        bench.wait(6000)
        remove(light, from: bench)
        light.isOn = false
        bench.cameras.list.removeLast()
        bench.app.perform(.addLight)
        bench.wait(0)
        bench.app.perform(.add(light.id))
        bench.wait(100)
        #expect(bench.panel.calls?.cameras.map(\.name) == ["Built-in"])
        bench.cameras.use()
        bench.wait(150)
        #expect(light.isOn)
        bench.cameras.use(false)
        bench.wait(9900)
        #expect(light.isOn)
        bench.wait(200)
        #expect(!light.isOn)
    }
}
