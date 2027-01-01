@testable import HalfstopCore
import Testing

/// What the panel says about a switch that a light has not confirmed.
@MainActor struct ConfirmingTests {
    private let low = LightSetting(brightness: 20, kelvin: 4000), high = LightSetting(brightness: 60, kelvin: 5000)

    private func pair(_ one: Bool, _ two: Bool) throws -> (Bench, SimulatedLight, SimulatedLight) {
        let lights = [SimulatedLight("1", isOn: one), SimulatedLight("2", isOn: two)]
        return (try Bench.controlling(lights, settings: [low, high]), lights[0], lights[1])
    }

    private func isPower(_ bytes: [UInt8]) -> Bool { bytes == Wire.on || bytes == Wire.off }
    /// From now on the light does not do as it is told, and answers what it is.
    private func makeStubborn(_ light: SimulatedLight) { light.loses = { $0 == Wire.on || $0 == Wire.off } }

    private func says(_ bench: Bench, _ light: SimulatedLight) -> String? { bench.row(light)?.status }

    /// Nothing is said one step before the time, and the words are there at it.
    private func expectWords(_ bench: Bench, _ light: SimulatedLight, sinceSwitchAt start: Int) {
        bench.wait(start + 1499 - bench.clock.milliseconds)
        #expect(says(bench, light) == nil)
        bench.wait(1)
        #expect(says(bench, light) == "Hasn't confirmed on or off yet")
    }

    // MARK: When the words come

    enum Asker: CaseIterable { case hand, allLights, call, endOfCall, switchWhileAway, backDuringACall }

    // REQ-LIGHT-STATUS.C2: whoever asked for the switch, a light that has not confirmed it says so at 1.5 seconds and not a
    // millisecond earlier. The time runs from the switch, or from when the light is back in reach.
    @Test(arguments: Asker.allCases) func aLightThatDoesNotConfirmSaysSo(asker: Asker) throws {
        let (bench, light, other) = try pair(false, true)
        switch asker {
        case .hand:
            makeStubborn(light)
            bench.app.setSwitch(.light(light.id), on: true)
        case .allLights:
            makeStubborn(light)
            bench.app.setSwitch(.all, on: true)
        case .call:
            makeStubborn(light)
            bench.cameras.use()
            bench.wait(0)
        case .endOfCall:
            bench.cameras.use()
            bench.wait(2000)
            #expect(light.isOn)
            makeStubborn(light)
            bench.cameras.use(false)
            bench.wait(10_000)
        case .switchWhileAway, .backDuringACall:
            if asker == .backDuringACall {
                bench.cameras.use()
                bench.wait(2000)
            }
            bench.radio.move(light, inRange: false)
            bench.wait(100)
            if asker == .switchWhileAway { bench.app.setSwitch(.all, on: true) }
            makeStubborn(light)
            light.isOn = false
            bench.wait(5000)
            bench.radio.move(light, inRange: true)
            bench.wait(0)
        }
        #expect(bench.row(light)?.power.isEnabled == true)
        expectWords(bench, light, sinceSwitchAt: bench.clock.milliseconds)
        #expect(says(bench, other) == nil && bench.panel.all?.status == nil)
        #expect(bench.row(light)?.power.isOn == (asker != .endOfCall))
    }

    // REQ-LIGHT-STATUS.C2, OBL-ACCESSIBLE-CONTROLS.C2: the words name the light for the screen reader, and so does the
    // switch. Nothing else in the panel changes with them, and so no single value carries a mark.
    @Test(arguments: [true, false]) func theWordsAreSpokenWithTheName(isOn: Bool) throws {
        let (bench, light, other) = try pair(!isOn, true)
        makeStubborn(light)
        bench.app.setSwitch(.light(light.id), on: isOn)
        bench.wait(1499)
        let before = bench.panel
        bench.wait(1)
        let row = try #require(bench.row(light)), old = try #require(before.lights.first)
        #expect(row.spokenStatus == "A hasn't confirmed on or off yet")
        #expect(row.power.spokenName == "A" && row.power.spokenValue == (isOn ? "On, not confirmed yet" : "Off, not confirmed yet"))
        #expect(row.sliders == old.sliders && row.choice == old.choice && row.remove == old.remove)
        #expect(bench.panel.all == before.all && bench.row(other) == before.lights.last)
        #expect(bench.panel.confirming == before.confirming)
    }

    // REQ-LIGHT-STATUS.C2: a light that confirms in time never says so, also when a command or an answer was lost.
    @Test(arguments: [Wire.on, Wire.question, []]) func aLightThatConfirmsInTimeSaysNothing(lost: [UInt8]) throws {
        let (bench, light, _) = try pair(false, true)
        bench.radio.delays = .lifelike
        var losses = lost.isEmpty ? 0 : 1
        light.loses = { bytes in
            guard bytes == lost, losses > 0 else { return false }
            losses -= 1
            return true
        }
        bench.app.setSwitch(.light(light.id), on: true)
        for _ in 1...4000 {
            bench.wait(1)
            #expect(says(bench, light) == nil)
        }
        #expect(light.isOn && losses == 0)
    }

    // REQ-LIGHT-STATUS.C2, REQ-CALL-LIGHTS-ON.C5: a light that answers the opposite is shown as it was asked to be, without
    // changing back and forth, and so is the line about the call. The words stay as long as that lasts, and go with the
    // answer that confirms.
    @Test(arguments: [true, false]) func aLightThatAnswersTheOpposite(inACall: Bool) throws {
        let light = SimulatedLight("1")
        let bench = try Bench.controlling([light], settings: [low])
        makeStubborn(light)
        if inACall { bench.cameras.use() } else { bench.app.setSwitch(.light(light.id), on: true) }
        bench.wait(1500)
        for _ in 1...3000 {
            bench.wait(10)
            #expect(says(bench, light) == Texts.unconfirmed && bench.row(light)?.power.isOn == true)
            #expect((bench.panel.calls?.onForCall != nil) == inACall)
        }
        light.loses = nil
        for _ in 1...500 where !light.isOn { bench.wait(1) }
        #expect(light.isOn && says(bench, light) == Texts.unconfirmed)
        bench.wait(200)
        #expect(says(bench, light) == nil && bench.row(light)?.power.spokenValue == "On")
    }

    // REQ-LIGHT-STATUS.C1, REQ-LIGHT-STATUS.C2: a light that is shown as out of reach says only that, at once when its
    // connection ends, and after five seconds if it says nothing.
    @Test(arguments: [true, false]) func aLightOutOfReachSaysOnlyThat(staysConnected: Bool) throws {
        let (bench, light, _) = try pair(false, true)
        light.loses = { _ in true }
        bench.app.setSwitch(.light(light.id), on: true)
        bench.wait(2000)
        #expect(says(bench, light) == Texts.unconfirmed)
        if staysConnected {
            bench.wait(2900)
            #expect(says(bench, light) == Texts.unconfirmed)
            bench.wait(200)
        } else {
            bench.radio.move(light, inRange: false)
            bench.wait(0)
        }
        #expect(says(bench, light) == Texts.lookingForLight)
        #expect(bench.row(light)?.spokenStatus == Texts.lookingForLight && bench.row(light)?.power.spokenValue == "On")
    }

    // MARK: A switch that is given up, goes on or is replaced

    /// One light that the user keeps off for calls and has switched on since.
    private func keptOff() throws -> (Bench, SimulatedLight) {
        let (bench, light, _) = try pair(false, true)
        bench.app.perform(.keepForCalls)
        bench.app.setSwitch(.light(light.id), on: true)
        bench.wait(1000)
        return (bench, light)
    }

    // REQ-LIGHT-STATUS.C2, REQ-CALL-LIGHTS-ON.C8: a light is being switched off, for a call or at its end, and answers that
    // it is on. The user sets a value: the switch is given up and the words go. The light is then shown as on, and has the
    // value the panel shows.
    @Test(arguments: [true, false]) func aValueGivesUpSwitchingOff(atTheEnd: Bool) throws {
        let (bench, light) = atTheEnd ? try { let it = try pair(false, true); return (it.0, it.1) }() : try keptOff()
        if atTheEnd {
            bench.cameras.use()
            bench.wait(2000)
            makeStubborn(light)
            bench.cameras.use(false)
            bench.wait(10_000)
        } else {
            makeStubborn(light)
            bench.cameras.use()
        }
        bench.wait(1700)
        #expect(says(bench, light) == Texts.unconfirmed && bench.row(light)?.power.isOn == false)
        bench.app.change(light.brightnessControl, to: 71)
        #expect(says(bench, light) == nil)
        bench.app.change(light.brightnessControl, to: 72)
        bench.wait(500)
        #expect(says(bench, light) == nil && bench.row(light)?.power.isOn == true)
        #expect(light.isOn && light.brightness == 72)
        bench.wait(5000)
        #expect(says(bench, light) == nil)
    }

    // REQ-LIGHT-STATUS.C2, DEC-RETURNING-LIGHT: the same, and the light did switch off although its answer was lost. It is
    // shown as off and is sent no value, as it might blink.
    @Test func aValueDoesNotReachALightThatIsOffAfterAll() throws {
        let (bench, light) = try keptOff()
        light.loses = { $0 == Wire.question }
        bench.cameras.use()
        bench.wait(1000)
        #expect(!light.isOn)
        bench.app.change(light.brightnessControl, to: 70)
        light.loses = nil
        bench.wait(3000)
        #expect(bench.row(light)?.power.isOn == false && says(bench, light) == nil)
        #expect(!light.isOn && light.outputsWhileOff == 0 && light.brightness != 70)
    }

    // REQ-LIGHT-STATUS.C2, DEC-RETURNING-LIGHT: a switch is given up by a value, and the light is not as it was last asked to
    // be. It answers that it is off although it was to come on again: it is shown so and is sent no value. Or it has said
    // nothing since it was to go off: it is shown as on once it says so, and then gets the value.
    @Test(arguments: [true, false]) func aValueGoesByWhatTheLightSays(wasToComeOn: Bool) throws {
        let (bench, light) = wasToComeOn ? try { let it = try pair(true, true); return (it.0, it.1) }() : try keptOff()
        if wasToComeOn {
            bench.cameras.use()
            bench.wait(1000)
            bench.app.setSwitch(.light(light.id), on: false)
            bench.wait(1000)
            makeStubborn(light)
            bench.cameras.use(false)
            bench.wait(10_000)
        } else {
            light.loses = { _ in true }
            bench.cameras.use()
        }
        bench.wait(700)
        #expect(bench.row(light)?.power.isOn == wasToComeOn && light.isOn == !wasToComeOn)
        bench.forget()
        bench.app.change(light.brightnessControl, to: 71)
        bench.wait(100)
        light.loses = nil
        bench.wait(3000)
        #expect(light.isOn == !wasToComeOn && bench.row(light)?.power.isOn == light.isOn && says(bench, light) == nil)
        #expect(bench.commands(to: light).isEmpty == wasToComeOn && (light.brightness == 71) == light.isOn)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1, DEC-RETURNING-LIGHT: a value that had to wait for the light to say that it is on goes out
    // with that answer, also from a light that takes longer to answer than commands are apart.
    @Test func aValueGoesOutWithTheAnswer() throws {
        let (bench, light) = try keptOff()
        makeStubborn(light)
        bench.radio.delays.answering = 0.1
        bench.cameras.use()
        bench.wait(1700)
        bench.app.change(light.brightnessControl, to: 71)
        bench.wait(300)
        #expect(light.isOn && light.brightness == 71)
    }

    // REQ-LIGHT-STATUS.C2: switching off the lights for calls gives up what the call asked for. The words go, the light is
    // shown as it next answers and is sent nothing more.
    @Test(arguments: [true, false]) func switchingOffTheLightsForCallsGivesUpTheSwitch(staysOff: Bool) throws {
        let (bench, light) = staysOff ? try keptOff() : try { let it = try pair(false, true); return (it.0, it.1) }()
        makeStubborn(light)
        bench.cameras.use()
        bench.wait(1700)
        #expect(says(bench, light) == Texts.unconfirmed && bench.row(light)?.power.isOn == !staysOff)
        bench.app.setAutomatic(false)
        bench.forget()
        #expect(says(bench, light) == nil)
        bench.wait(5000)
        #expect(says(bench, light) == nil && bench.row(light)?.power.isOn == light.isOn && light.isOn == staysOff)
        #expect(bench.commands(to: light).isEmpty)
    }

    // REQ-LIGHT-STATUS.C2, DEC-RETURNING-LIGHT: a light that a call is switching on goes on being switched on when the user
    // sets a value, and its time does not start anew.
    @Test func aValueDoesNotGiveUpSwitchingOn() throws {
        let (bench, light, _) = try pair(false, true)
        makeStubborn(light)
        bench.cameras.use()
        bench.wait(1000)
        for step in 1...4 {
            bench.app.change(light.brightnessControl, to: Double(40 + step))
            bench.wait(100)
        }
        bench.wait(99)
        #expect(says(bench, light) == nil)
        bench.wait(1)
        #expect(says(bench, light) == Texts.unconfirmed)
        bench.app.change(light.brightnessControl, to: 50)
        #expect(says(bench, light) == Texts.unconfirmed)
        light.loses = nil
        bench.wait(1000)
        #expect(says(bench, light) == nil && light.isOn && light.brightness == 50)
    }

    // REQ-LIGHT-STATUS.C2: a newer switch takes the words away and has its own time, also if it asks for the same.
    @Test(arguments: [1400, 1600], [true, false]) func aNewerSwitchHasItsOwnTime(after: Int, on: Bool) throws {
        let (bench, light, _) = try pair(!on, true)
        light.loses = { _ in true }
        bench.app.setSwitch(.light(light.id), on: true)
        bench.wait(after)
        #expect(says(bench, light) == (after < 1500 ? nil : Texts.unconfirmed))
        bench.app.setSwitch(.all, on: on)
        #expect(says(bench, light) == nil)
        expectWords(bench, light, sinceSwitchAt: bench.clock.milliseconds)
    }

    // REQ-LIGHT-STATUS.C2: the end of a call is a newer switch than its start, also if it asks for the very same: the words
    // go and have their own time. So it is where the user has set a value in between, which goes on with the call's switch.
    @Test(arguments: [(30, 5600), (70, 5600), (70, 3200)], [true, false])
    func theEndOfACallHasItsOwnTime(own: (brightness: Double, kelvin: Double), isSetMeanwhile: Bool) throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light], settings: [LightSetting(brightness: own.brightness, kelvin: own.kelvin)])
        bench.cameras.use()
        bench.wait(0)
        makeStubborn(light)
        light.isOn = false
        expectWords(bench, light, sinceSwitchAt: bench.clock.milliseconds)
        if isSetMeanwhile { bench.app.change(light.brightnessControl, to: 50) }
        bench.cameras.use(false)
        bench.wait(9999)
        #expect(says(bench, light) == Texts.unconfirmed && bench.row(light)?.power.isOn == true)
        bench.wait(1)
        #expect(says(bench, light) == nil && bench.row(light)?.power.isOn == true)
        expectWords(bench, light, sinceSwitchAt: bench.clock.milliseconds)
    }

    // REQ-LIGHT-STATUS.C2: a call that starts while the user's switch is not confirmed is a newer switch, from its start and
    // not only from when the light has had its time to say how it is.
    @Test(arguments: [true, false]) func theStartOfACallTakesTheWordsAway(answers: Bool) throws {
        let (bench, light, _) = try pair(false, true)
        if answers { makeStubborn(light) } else { light.loses = { _ in true } }
        bench.app.setSwitch(.light(light.id), on: true)
        expectWords(bench, light, sinceSwitchAt: bench.clock.milliseconds)
        bench.forget()
        bench.cameras.use()
        #expect(says(bench, light) == nil)
        if answers { while !bench.bytes(to: light).contains(Wire.question) { bench.wait(1) } } else { bench.wait(500) }
        expectWords(bench, light, sinceSwitchAt: bench.clock.milliseconds)
    }

    // REQ-LIGHT-STATUS.C2: what asks for the same switch once more without being a new one does not start its time anew:
    // automatic lighting switched on where it is on, and sleep while a light is still returning.
    @Test(arguments: [true, false]) func theSameRequestKeepsItsTime(isReturn: Bool) throws {
        let (bench, light, _) = try pair(false, true)
        if isReturn {
            bench.cameras.use()
            bench.wait(1000)
        }
        makeStubborn(light)
        bench.cameras.use(!isReturn)
        bench.wait(isReturn ? 10_000 : 0)
        let start = bench.clock.milliseconds
        bench.wait(1000)
        if isReturn { bench.app.prepareToSleep {} } else { bench.app.setAutomatic(true) }
        expectWords(bench, light, sinceSwitchAt: start)
    }

    // REQ-LIGHT-STATUS.C2: the answer to an older switch does not end the words for the newest one, also if it says what
    // the newest one asks for.
    @Test func anOlderAnswerConfirmsNothing() throws {
        let (bench, light, _) = try pair(true, true)
        bench.radio.delays.answering = 0.3
        bench.app.setSwitch(.light(light.id), on: false)
        bench.wait(130)
        bench.app.setSwitch(.light(light.id), on: true)
        bench.wait(70)
        #expect(light.isOn)
        makeStubborn(light)
        bench.app.setSwitch(.light(light.id), on: false)
        expectWords(bench, light, sinceSwitchAt: bench.clock.milliseconds)
        #expect(light.isOn && bench.row(light)?.power.isOn == false)
    }

    // MARK: A light that is being added

    // REQ-LIGHT-STATUS.C2: the flash of a light is no such switch, also once it has been added. A switch of the user
    // during it is one, and its time runs from then.
    @Test(arguments: [true, false]) func aFlashIsNoSwitch(isSwitched: Bool) throws {
        let light = SimulatedLight("1")
        let bench = try Bench.adding([light])
        bench.app.perform(.flash(light.id))
        bench.wait(300)
        #expect(light.isOn)
        makeStubborn(light)
        bench.app.perform(.add(light.id))
        bench.wait(1000)
        #expect(bench.row(light)?.power.isEnabled == true)
        if isSwitched {
            bench.app.setSwitch(.light(light.id), on: false)
            expectWords(bench, light, sinceSwitchAt: bench.clock.milliseconds)
        } else {
            for _ in 1...150 {
                bench.wait(100)
                #expect(says(bench, light) == nil)
            }
        }
    }

    // MARK: The line for the whole panel

    // REQ-LIGHT-STATUS.C2: one line says what the lights confirm, while at least one added light can be reached.
    @Test func oneLineSaysWhatTheLightsConfirm() throws {
        let adding = try Bench.adding([SimulatedLight("3")])
        #expect(!adding.offers.isEmpty && adding.panel.confirming == nil)
        let (bench, one, two) = try pair(true, true)
        let words = "Your lights confirm only on and off, not brightness or colour."
        #expect(bench.panel.confirming == words)
        bench.radio.move(one, inRange: false)
        bench.wait(10)
        #expect(bench.panel.confirming == words)
        bench.radio.move(two, inRange: false)
        bench.wait(10)
        #expect(bench.panel.confirming == nil)
        bench.radio.move(two, inRange: true)
        bench.wait(2000)
        #expect(bench.panel.confirming == words)
    }

    // MARK: While the user is moving a control

    // REQ-LIGHT-STATUS.C2: nothing comes or goes for this reason while the user is moving a control. What changed is shown
    // when they let go.
    @Test func nothingChangesUnderTheUsersHand() throws {
        let (bench, stubborn, moved) = try pair(false, true)
        makeStubborn(stubborn)
        bench.app.setSwitch(.light(stubborn.id), on: true)
        bench.app.beginDrag(moved.brightnessControl)
        for step in 1...30 {
            bench.app.change(moved.brightnessControl, to: Double(60 - step))
            bench.wait(100)
            #expect(says(bench, stubborn) == nil && bench.row(stubborn)?.power.spokenValue == "On")
        }
        bench.app.endDrag(moved.brightnessControl)
        #expect(says(bench, stubborn) == Texts.unconfirmed)

        bench.app.beginDrag(moved.brightnessControl)
        stubborn.loses = nil
        bench.wait(1000)
        #expect(stubborn.isOn && says(bench, stubborn) == Texts.unconfirmed)
        for light in [stubborn, moved] { bench.radio.move(light, inRange: false) }
        bench.wait(1000)
        #expect(says(bench, stubborn) == Texts.unconfirmed && bench.panel.confirming != nil)
        bench.app.endDrag(moved.brightnessControl)
        #expect(says(bench, stubborn) == Texts.lookingForLight && bench.panel.confirming == nil)
    }
}
