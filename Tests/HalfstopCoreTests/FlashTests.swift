@testable import HalfstopCore
import Testing

@MainActor struct FlashTests {
    private func powers(_ bench: Bench) -> [(on: Bool, at: Int)] {
        bench.sent.filter { $0.bytes == Wire.on || $0.bytes == Wire.off }.map { ($0.bytes == Wire.on, $0.at) }
    }

    // REQ-LIGHT-ADD.C2: three flashes, half a second each way, then as it was, and free for other applications.
    @Test(arguments: [true, false]) func aLightFlashesAndIsLeftAsItWas(isOn: Bool) throws {
        let light = SimulatedLight("1", isOn: isOn), other = SimulatedLight("2")
        let bench = try Bench.adding([light, other])
        bench.app.perform(.flash(light.id))
        bench.wait(100)
        #expect(bench.offers.first?.flash.isEnabled == false)
        // Asking again in the middle changes nothing.
        bench.wait(900)
        bench.app.perform(.flash(light.id))
        bench.wait(5000)
        let powers = powers(bench)
        #expect(powers.map(\.on) == [!isOn, isOn, !isOn, isOn, !isOn, isOn])
        #expect(zip(powers, powers.dropFirst()).allSatisfy { $1.at - $0.at == 500 })
        #expect(light.isOn == isOn)
        #expect(!light.isConnected)
        #expect(bench.offers.first?.flash.isEnabled == true)
        #expect(bench.bytes(to: other).isEmpty)
    }

    enum Ending: CaseIterable { case adding, finishing, closing, quitting }

    // DEC-LIGHTS-LEFT-AS-FOUND: whatever ends a flash, and whenever, the light is as it was.
    @Test(arguments: Ending.allCases, [true, false])
    func anInterruptedFlashIsPutBack(ending: Ending, isOn: Bool) throws {
        for moment in [0, 30, 61, 300, 530, 1000, 2490, 2510] {
            let light = SimulatedLight("1", isOn: isOn)
            let bench = try Bench.adding([light])
            bench.app.perform(.flash(light.id))
            bench.wait(moment)
            var hasQuit = false
            switch ending {
            case .adding: bench.app.perform(.add(light.id))
            case .finishing: bench.app.perform(.finishAdding)
            case .closing: bench.app.panelClosed()
            case .quitting: bench.app.prepareToQuit { hasQuit = true }
            }
            bench.wait(200)
            #expect(light.isOn == isOn, "after \(moment) ms")
            #expect(light.isConnected == (ending == .adding), "after \(moment) ms")
            #expect(hasQuit == (ending == .quitting))
            bench.forget()
            bench.wait(5000)
            #expect(!bench.hasSentCommands, "after \(moment) ms")
        }
    }

    // DEC-LIGHTS-LEFT-AS-FOUND: a light whose power cannot be read is not touched, and the panel says why.
    @Test func aLightThatDoesNotAnswerIsNotFlashed() throws {
        let light = SimulatedLight("1", isOn: true)
        light.answersPower = false
        let bench = try Bench.adding([light])
        bench.app.perform(.flash(light.id))
        bench.wait(9_999)
        #expect(bench.offers.first?.note == nil)
        bench.wait(1)
        #expect(bench.offers.first?.note == Texts.couldNotRead)
        #expect(powers(bench).isEmpty)
        #expect(!light.isConnected)
    }

    // REQ-LIGHT-ADD.C2: one lost answer only delays the flash.
    @Test func aFlashWaitsForALostAnswer() throws {
        let light = SimulatedLight("1", isOn: true)
        light.answersPower = false
        let bench = try Bench.adding([light])
        bench.app.perform(.flash(light.id))
        bench.wait(1000)
        light.answersPower = true
        bench.wait(10_000)
        #expect(powers(bench).count == 6)
        #expect(bench.offers.first?.note == nil)
        #expect(light.isOn)
    }

    // REQ-LIGHT-ADD.C2: a light nobody wants is let go, even if the radio's reports came late or twice.
    @Test(arguments: [0.0, 0.5]) func anUnwantedLightIsLetGo(connecting: Double) throws {
        let light = SimulatedLight("1")
        let bench = try Bench.adding([light])
        bench.radio.delays.connecting = connecting
        bench.app.perform(.flash(light.id))
        if connecting == 0 { bench.wait(100) }
        bench.radio.onEvent?(.disconnected(light.id))
        bench.radio.onEvent?(.disconnected(light.id))
        bench.app.perform(.finishAdding)
        bench.wait(20_000)
        #expect(!light.isConnected)

        // Connected although nobody asked for it.
        bench.radio.connect(light.id)
        bench.wait(1000)
        #expect(!light.isConnected)
    }

    // DEC-LIGHTS-LEFT-AS-FOUND: the user's own switch counts for more than how the light was before the flash.
    @Test(arguments: [true, false]) func theUsersSwitchWinsOverPuttingBack(isOn: Bool) throws {
        let light = SimulatedLight("1", isOn: isOn)
        let bench = try Bench.adding([light])
        bench.app.perform(.flash(light.id))
        bench.wait(100)
        bench.app.perform(.add(light.id))
        bench.app.setSwitch(.light(light.id), on: !isOn)
        bench.radio.move(light, inRange: false)
        light.isOn = isOn  // it may not have heard
        bench.wait(1000)
        bench.radio.move(light, inRange: true)
        bench.wait(1000)
        #expect(light.isOn == !isOn)
        #expect(bench.row(light)?.power.isOn == !isOn)
    }

    // DEC-LIGHTS-LEFT-AS-FOUND: a switch while a slow light is still being put back goes out at once. The light is not first
    // switched to how it was before the flash.
    @Test(arguments: [true, false]) func aSwitchDoesNotWaitForPuttingBack(wasOn: Bool) throws {
        let light = SimulatedLight("1", isOn: wasOn)
        let bench = try Bench.adding([light])
        bench.app.perform(.flash(light.id))
        bench.wait(100)
        bench.radio.delays.answering = 0.5
        bench.app.perform(.add(light.id))
        bench.wait(200)
        #expect(light.isOn == wasOn)
        bench.forget()
        bench.app.setSwitch(.light(light.id), on: !wasOn)
        bench.wait(100)
        #expect(light.isOn == !wasOn)
        bench.wait(5000)
        #expect(powers(bench).allSatisfy { $0.on == !wasOn } && light.isOn == !wasOn)
    }

    // DEC-LIGHTS-LEFT-AS-FOUND: a light lost in the middle is put back, and the user told unless it says so in time. It
    // says so 60 ms after its return.
    @Test(arguments: [true, false]) func aLightLostInTheMiddleIsPutBackOrReported(isOn: Bool) throws {
        for returnsAfter in [9_939, 9_940] {
            let light = SimulatedLight("1", isOn: isOn)
            let bench = try Bench.adding([light])
            bench.app.perform(.flash(light.id))
            bench.wait(100)
            #expect(light.isOn != isOn)
            bench.radio.move(light, inRange: false)
            bench.wait(returnsAfter - 1)
            #expect(bench.notices.isEmpty)
            bench.wait(1)
            bench.radio.move(light, inRange: true)
            bench.wait(1000)
            let isInTime = returnsAfter + 60 < 10_000
            #expect(light.isOn == isOn)
            #expect(bench.notices == (isInTime ? [] : [Texts.couldNotPutBack("Light 1", wasOn: isOn)]))
            #expect(!light.isConnected)
        }
    }

    // DEC-LIGHTS-LEFT-AS-FOUND: a light can stop hearing some time before the radio notices. It is never left changed in
    // silence, whether the flash runs to its end or the panel is closed.
    @Test(arguments: [0, 0.5, 4], [true, false])
    func aLightThatStoppedHearingIsPutBackOrReported(losing: Double, isOn: Bool) throws {
        for (closesPanel, returns) in [(false, true), (false, false), (true, true), (true, false)] {
            let light = SimulatedLight("1", isOn: isOn)
            let bench = try Bench.adding([light])
            bench.radio.delays.losing = losing
            bench.app.perform(.flash(light.id))
            bench.wait(closesPanel ? 300 : 2_550)
            bench.radio.move(light, inRange: false)
            if closesPanel { bench.app.panelClosed() }
            bench.wait(6_000)
            #expect(light.isOn != isOn)
            if returns { bench.radio.move(light, inRange: true) }
            bench.wait(6_000)
            bench.app.panelOpened()
            #expect((light.isOn == isOn) == returns)
            #expect(bench.notices == (returns ? [] : [Texts.couldNotPutBack("Light 1", wasOn: isOn)]))
            #expect(!light.isConnected)
        }
    }

    // DEC-LIGHTS-LEFT-AS-FOUND: a light that missed the last switch, and was never reported lost, is switched again.
    @Test(arguments: [true, false]) func aLightThatSaysItIsDifferentIsSwitchedAgain(isOn: Bool) throws {
        let light = SimulatedLight("1", isOn: isOn)
        let bench = try Bench.adding([light])
        bench.radio.delays.losing = 4
        bench.app.perform(.flash(light.id))
        bench.wait(2_550)
        bench.radio.move(light, inRange: false)
        bench.wait(100)
        bench.radio.move(light, inRange: true)
        #expect(light.isOn != isOn)
        bench.wait(3_000)
        #expect(light.isOn == isOn)
        #expect(bench.notices.isEmpty)
        #expect(!light.isConnected)
    }

    // DEC-LIGHTS-LEFT-AS-FOUND: a wrong report that the light is back does not pass for the light's own word.
    @Test(arguments: [true, false]) func aWrongReportOfAReturnDoesNotEndTheFlash(returns: Bool) throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.adding([light])
        bench.app.perform(.flash(light.id))
        bench.wait(100)
        bench.radio.move(light, inRange: false)
        bench.wait(0)
        bench.radio.onEvent?(.connected(light.id))
        if returns { bench.radio.move(light, inRange: true) }
        bench.wait(9_999)
        #expect(bench.notices.isEmpty)
        #expect(light.isOn == returns)
        bench.wait(1)
        #expect(bench.notices == (returns ? [] : [Texts.couldNotPutBack("Light 1", wasOn: true)]))
    }

    // DEC-LIGHTS-LEFT-AS-FOUND: a slider moved without rest does not keep the light from being asked.
    @Test func aDragDoesNotHoldUpPuttingBack() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.adding([light])
        bench.app.perform(.flash(light.id))
        bench.wait(100)
        bench.app.perform(.add(light.id))
        bench.app.beginDrag(light.brightnessControl)
        for step in 0..<300 {
            bench.app.change(light.brightnessControl, to: Double(step % 100))
            bench.wait(40)
        }
        #expect(bench.notices.isEmpty)
        #expect(light.isOn)
    }

    // DEC-LIGHTS-LEFT-AS-FOUND: the time runs from the start of putting back, and losing the light again adds none.
    @Test func aLightLostAgainWhileBeingPutBack() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.adding([light])
        bench.app.perform(.flash(light.id))
        bench.wait(100)
        bench.radio.move(light, inRange: false)
        bench.wait(9_000)
        bench.radio.move(light, inRange: true)
        bench.wait(10)
        bench.radio.move(light, inRange: false)
        bench.wait(989)
        #expect(bench.notices.isEmpty)
        bench.wait(1)
        #expect(bench.notices == [Texts.couldNotPutBack("Light 1", wasOn: true)])
        #expect(bench.offers.first?.flash.isEnabled == true)
    }

    // DEC-LIGHTS-LEFT-AS-FOUND: a light that is no longer offered is still called what the user had typed.
    @Test func aLostLightIsReportedByItsTypedName() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.adding([light])
        bench.app.rename(light.id, to: " Left ")
        bench.app.perform(.flash(light.id))
        bench.wait(100)
        bench.radio.move(light, inRange: false)
        bench.app.perform(.finishAdding)
        bench.wait(10_000)
        #expect(bench.notices == [Texts.couldNotPutBack("Left", wasOn: true)])
    }

    // DEC-LIGHTS-LEFT-AS-FOUND: what there is to tell waits while a control is moved, and is not lost if the panel closes
    // before the user lets go.
    @Test func aReportDuringADragIsStillTold() throws {
        let light = SimulatedLight("1", isOn: true), other = SimulatedLight("2")
        let bench = try Bench.adding([light, other])
        bench.app.perform(.add(other.id))
        bench.app.perform(.flash(light.id))
        bench.wait(100)
        bench.radio.move(light, inRange: false)
        bench.app.beginDrag(other.brightnessControl)
        bench.wait(10_000)
        #expect(bench.notices.isEmpty)
        bench.app.panelClosed()
        for notices in [[Texts.couldNotPutBack("Light 1", wasOn: true)], []] {
            bench.app.panelOpened()
            #expect(bench.notices == notices)
            bench.app.panelClosed()
        }
    }

    // DEC-LIGHTS-LEFT-AS-FOUND: Bluetooth going off in the middle is a loss like any other. A flash asked for while it is
    // off does not start later by itself.
    @Test func bluetoothOffInTheMiddleOfAFlash() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.adding([light])
        bench.app.perform(.flash(light.id))
        bench.wait(100)
        bench.radio.change(to: .off)
        bench.wait(3000)
        bench.radio.change(to: .ready)
        bench.wait(1000)
        #expect(light.isOn)
        #expect(!light.isConnected)

        bench.radio.change(to: .off)
        bench.forget()
        bench.app.perform(.flash(light.id))
        bench.radio.change(to: .ready)
        bench.wait(5000)
        #expect(bench.sent.isEmpty)
    }
}
