@testable import HalfstopCore
import Testing

@MainActor struct ControlTests {
    private let low = LightSetting(brightness: 20, kelvin: 4000), high = LightSetting(brightness: 61, kelvin: 5000)

    // REQ-LIGHT-MANUAL-CONTROL.C1: each setting the panel offers, across the whole range, reaches the light as the bytes it
    // understands. There is time for a question between two values.
    @Test func everySettingIsSentExactly() throws {
        let light = SimulatedLight("1")
        let bench = try Bench.controlling([light], settings: [LightSetting(brightness: 7, kelvin: 2500)])
        bench.app.setSwitch(.light(light.id), on: true)
        bench.wait(200)
        #expect(bench.commands(to: light) == [Wire.on, Wire.white(7, 2500)])
        bench.forget()
        var expected: [[UInt8]] = []
        let brightnesses = try #require(bench.slider(light.brightnessControl)?.range)
        let warmths = try #require(bench.slider(light.warmthControl)?.range)
        #expect(brightnesses == 0...100 && warmths == 2500...8500)
        for brightness in Int(brightnesses.lowerBound)...Int(brightnesses.upperBound) {
            bench.app.change(light.brightnessControl, to: Double(brightness))
            bench.wait(120)
            expected.append(Wire.white(brightness, 2500))
        }
        for kelvin in stride(from: Int(warmths.lowerBound) + 100, through: Int(warmths.upperBound), by: 100) {
            bench.app.change(light.warmthControl, to: Double(kelvin))
            bench.wait(120)
            expected.append(Wire.white(100, kelvin))
        }
        // Beyond the range, and between two steps.
        bench.app.change(light.warmthControl, to: 99_999)
        bench.app.change(light.brightnessControl, to: 250)
        bench.app.change(light.brightnessControl, to: -3)
        bench.app.change(light.warmthControl, to: 2449)
        bench.app.change(light.brightnessControl, to: 41.6)
        bench.wait(120)
        bench.app.setSwitch(.light(light.id), on: false)
        bench.wait(200)
        #expect(bench.commands(to: light) == expected + [Wire.white(100, 8500), Wire.white(42, 2500), Wire.off])
        #expect(light.notUnderstood == 0)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: the first change of one value fills in the other, and the panel shows it at once.
    @Test func theFirstChangeFillsInTheOther() throws {
        let light = SimulatedLight("1", isOn: true), other = SimulatedLight("2", isOn: true)
        let bench = try Bench.controlling([light, other])
        #expect(bench.slider(light.brightnessControl)?.valueText == Texts.notSet)
        bench.app.change(light.brightnessControl, to: 55)
        #expect(bench.slider(light.warmthControl)?.valueText == "5600 K")
        bench.app.change(other.warmthControl, to: 3200)
        #expect(bench.slider(other.brightnessControl)?.valueText == "30%")
        #expect(bench.bytes(to: light) == [Wire.white(55, 5600)])
        #expect(bench.bytes(to: other) == [Wire.white(30, 3200)])
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: a light that is off keeps a change until it is switched on, power first.
    @Test func aLightThatIsOffIsSentNoBrightness() throws {
        let light = SimulatedLight("1")
        let bench = try Bench.controlling([light])
        bench.app.beginDrag(light.brightnessControl)
        bench.app.change(light.brightnessControl, to: 70)
        bench.app.endDrag(light.brightnessControl)
        bench.app.change(light.warmthControl, to: 3000)
        bench.wait(500)
        #expect(bench.sent.isEmpty)
        #expect(bench.slider(light.brightnessControl)?.value == 70)
        bench.app.setSwitch(.light(light.id), on: true)
        // Switched off before the values went out: they wait again.
        bench.app.setSwitch(.light(light.id), on: false)
        bench.wait(500)
        bench.app.setSwitch(.light(light.id), on: true)
        bench.wait(500)
        #expect(bench.commands(to: light) == [Wire.on, Wire.off, Wire.on, Wire.white(70, 3000)])
        #expect(light.outputsWhileOff == 0)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: one switch and one brightness for the lights that can be reached.
    @Test func allLightsTogether() throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2"), three = SimulatedLight("3")
        let away = SimulatedLight("4", isOn: true, isInRange: false)
        let bench = try Bench.controlling([one, two, three, away], settings: [low, high, nil, LightSetting(brightness: 99, kelvin: 2500)])
        let all = ControlID(.all, .brightness)
        #expect(bench.slider(all)?.valueText == "61%")
        #expect(bench.slider(all)?.range == 0...100)
        #expect(bench.panel.all?.power.isOn == true)

        bench.app.change(all, to: 50)
        bench.wait(200)
        #expect(bench.slider(all)?.valueText == "50%")
        #expect(bench.bytes(to: one) == [Wire.white(16, 4000)])
        #expect(bench.bytes(to: two).isEmpty && bench.bytes(to: three).isEmpty)
        #expect(bench.slider(away.brightnessControl)?.valueText == "99%")

        bench.forget()
        bench.app.setSwitch(.all, on: false)
        bench.wait(200)
        #expect(bench.panel.all?.power.isOn == false)
        #expect(!one.isOn)
        bench.app.setSwitch(.all, on: true)
        bench.wait(200)
        #expect(one.isOn && two.isOn && three.isOn)
        #expect(bench.commands(to: two) == [Wire.off, Wire.on, Wire.white(50, 5000)])
        #expect(bench.commands(to: three) == [Wire.off, Wire.on, Wire.white(50, 5600)])
        #expect(bench.bytes(to: away).isEmpty)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: one of two known, and none known.
    @Test func allLightsWhenSomeValuesAreNotKnown() throws {
        let one = SimulatedLight("1"), two = SimulatedLight("2")
        let some = try Bench.controlling([one, two], settings: [low, nil])
        #expect(some.slider(ControlID(.all, .brightness))?.valueText == "20%")
        let none = try Bench.controlling([SimulatedLight("1"), SimulatedLight("2")])
        #expect(none.slider(ControlID(.all, .brightness))?.valueText == Texts.notSet)
        let single = try Bench.controlling([SimulatedLight("1")])
        #expect(single.panel.all == nil)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: a bright light that is lit and a dimmer one that is off, then the
    // bright one is lost: only those in reach count.
    @Test func allLightsCountsThoseInReach() throws {
        let lit = SimulatedLight("1", isOn: true), dark = SimulatedLight("2")
        let bench = try Bench.controlling([lit, dark], settings: [high, low])
        let all = ControlID(.all, .brightness)
        #expect(bench.slider(all)?.valueText == "61%")
        #expect(bench.panel.all?.power.isOn == true)

        bench.radio.move(lit, inRange: false)
        bench.wait(0)
        #expect(bench.slider(all)?.valueText == "20%")
        #expect(bench.panel.all?.power.isOn == false && bench.panel.all?.power.isEnabled == true)
        #expect(bench.row(lit)?.sliders.contains(where: \.isEnabled) == false)
        #expect(bench.slider(all)?.isEnabled == true && bench.slider(dark.warmthControl)?.isEnabled == true)

        bench.radio.move(dark, inRange: false)
        bench.wait(0)
        #expect(bench.panel.all?.power.isEnabled == false && bench.slider(all)?.isEnabled == false)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: a drag keeps the spacing, and the value the user ends on always arrives.
    @Test func aDragKeepsTheSpacingAndSendsTheLastValue() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light])
        bench.app.beginDrag(light.brightnessControl)
        bench.app.change(light.brightnessControl, to: 1)
        bench.app.change(light.brightnessControl, to: 2)
        bench.wait(59)
        #expect(bench.bytes(to: light) == [Wire.white(1, 5600)])
        bench.wait(1)
        #expect(bench.bytes(to: light) == [Wire.white(1, 5600), Wire.white(2, 5600)])
        for value in 3...97 {
            bench.app.change(light.brightnessControl, to: Double(value))
            bench.wait(7)
        }
        bench.app.endDrag(light.brightnessControl)
        bench.app.setSwitch(.light(light.id), on: true)
        bench.wait(500)
        #expect(zip(bench.sent, bench.sent.dropFirst()).allSatisfy { $1.at - $0.at >= 60 })
        #expect(light.brightness == 97)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: quitting in the middle of a drag still sends its last value, and never hangs.
    @Test func quittingInTheMiddleOfADrag() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light])
        bench.app.beginDrag(light.brightnessControl)
        for value in [10, 20, 30] { bench.app.change(light.brightnessControl, to: Double(value)) }
        var hasQuit = false
        bench.app.prepareToQuit { hasQuit = true }
        #expect(!hasQuit)
        bench.wait(200)
        #expect(hasQuit)
        #expect(light.brightness == 30)
        #expect(try Settings(bytes: #require(bench.store.bytes)).lights.first?.setting?.brightness == 30)

        let lost = SimulatedLight("2")
        let stuck = try Bench.adding([lost])
        stuck.app.perform(.flash(lost.id))
        stuck.wait(100)
        stuck.radio.move(lost, inRange: false)
        var hasGivenUp = false
        stuck.app.prepareToQuit { hasGivenUp = true }
        stuck.wait(1_499)
        #expect(!hasGivenUp)
        stuck.wait(1)
        #expect(hasGivenUp)
    }

    // DEC-LIGHTS-LEFT-AS-FOUND: once the application is quitting, opening the panel or pressing a button starts nothing.
    @Test(arguments: [true, false]) func nothingStartsWhileQuitting(wasAdding: Bool) throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try wasAdding ? Bench.adding([light]) : Bench([light])
        bench.app.panelOpened()
        bench.app.prepareToQuit {}
        let panel = bench.panel, starts = bench.radio.starts
        bench.app.perform(.addLight)
        bench.app.perform(.flash(light.id))
        bench.app.panelOpened()
        bench.wait(2000)
        #expect(bench.panel == panel)
        #expect(bench.radio.starts == starts)
        #expect(!bench.radio.isLooking)
        #expect(light.received.isEmpty)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: the keyboard can close the panel in the middle of a drag, which still sends its last value.
    @Test func closingInTheMiddleOfADrag() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light])
        bench.app.beginDrag(light.brightnessControl)
        for value in [10, 20, 30] { bench.app.change(light.brightnessControl, to: Double(value)) }
        bench.app.panelClosed()
        bench.wait(200)
        #expect(light.brightness == 30)
        #expect(try Settings(bytes: #require(bench.store.bytes)).lights.first?.setting?.brightness == 30)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: nothing but the user's hand moves a control being dragged, or reorders the lights.
    // DEC-WHITE-OR-COLOUR: a light found meanwhile waits, and what the user does with the keyboard shows at once.
    @Test func aDraggedControlStaysPut() throws {
        let light = SimulatedLight("1", isOn: true), other = SimulatedLight("2", isOn: true), new = SimulatedLight("3")
        let bench = try Bench([light, other, new], added: [ManagedLight(id: light.id, name: "A", setting: low),
                                                           ManagedLight(id: other.id, name: "B", setting: high)])
        bench.app.panelOpened()
        bench.wait(1000)
        bench.app.beginDrag(light.brightnessControl)
        bench.app.change(light.brightnessControl, to: 33)
        func check(_ what: String) {
            bench.wait(200)
            #expect(bench.slider(light.brightnessControl)?.value == 33, "\(what)")
            #expect(bench.slider(light.brightnessControl)?.isEnabled == true, "\(what)")
            #expect(bench.panel.lights.map(\.name).prefix(2) == ["A", "B"], "\(what)")
        }
        bench.radio.onEvent?(.received(light.id, [0x78, 0x02, 0x01, 0x02, 0x7D]))
        check("power answer")
        bench.radio.onEvent?(.received(light.id, [0x78, 0x02, 0x01, 0x01, 0x7C]))
        bench.app.change(other.brightnessControl, to: 80)
        check("another light changed")
        bench.app.change(ControlID(.all, .brightness), to: 90)
        check("all lights changed")
        bench.app.perform(.addLight)
        bench.wait(0)
        #expect(bench.panel.search != nil && bench.offers.isEmpty)
        bench.app.rename(new.id, to: "Shelf")
        #expect(bench.offers.map(\.name) == ["Shelf"])
        bench.app.perform(.add(new.id))
        #expect(bench.offers.isEmpty && bench.panel.lights.map(\.name) == ["A", "B", "Shelf"])
        check("a light added")
        bench.radio.move(light, inRange: false)
        check("lost")
        bench.app.change(light.brightnessControl, to: 33)
        bench.radio.move(light, inRange: true)
        bench.wait(1000)
        check("returned")
        bench.app.endDrag(light.brightnessControl)
        bench.wait(200)
        #expect(light.brightness == 33)
    }

    // REQ-LIGHT-RECONNECT.C2: a value still waiting when the light is lost is shown, and sent when it returns. So is one
    // that the user moves on to in a drag that the loss interrupted.
    @Test func aLightLostWhileAValueWaits() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light], settings: [low])
        bench.app.change(light.brightnessControl, to: 50)
        bench.app.change(light.brightnessControl, to: 60)
        bench.app.beginDrag(light.warmthControl)
        bench.radio.move(light, inRange: false)
        bench.wait(1000)
        #expect(bench.row(light)?.power.isEnabled == false)
        bench.app.change(light.warmthControl, to: 3000)
        bench.app.endDrag(light.warmthControl)
        bench.forget()
        bench.radio.move(light, inRange: true)
        bench.wait(1000)
        #expect(bench.bytes(to: light) == [Wire.question, Wire.white(60, 3000)])
        #expect(bench.slider(light.brightnessControl)?.value == 60)
        #expect(bench.slider(light.warmthControl)?.value == 3000)
        #expect(bench.row(light)?.power.isEnabled == true)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: the light has a switch of its own, so its power is read each time the panel opens.
    @Test func powerIsReadEachTimeThePanelOpens() throws {
        let light = SimulatedLight("1")
        let bench = try Bench.controlling([light])
        for isOn in [true, false] {
            bench.app.panelClosed()
            light.isOn = isOn
            bench.wait(1000)
            #expect(bench.row(light)?.power.isOn == !isOn)
            bench.app.panelOpened()
            bench.wait(0)
            #expect(bench.row(light)?.power.isOn == isOn)
        }
        #expect(bench.bytes(to: light) == [Wire.question, Wire.question])
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: an answer that was on its way when the user switched the light does not switch it back.
    @Test func aLateAnswerDoesNotUndoTheUser() throws {
        let light = SimulatedLight("1")
        let bench = try Bench.controlling([light])
        bench.radio.delays.answering = 0.04
        bench.app.panelClosed()
        bench.app.panelOpened()
        bench.app.setSwitch(.light(light.id), on: true)
        bench.wait(50)
        #expect(bench.row(light)?.power.isOn == true)
        bench.wait(500)
        #expect(bench.row(light)?.power.isOn == true)
        #expect(light.isOn)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: a light found to be off is not sent a value that was waiting, as it may light it.
    @Test func aWaitingValueIsNotSentToALightFoundToBeOff() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light], settings: [low])
        bench.radio.delays.answering = 0.03
        bench.app.panelClosed()
        light.isOn = false
        bench.app.panelOpened()
        bench.app.change(light.brightnessControl, to: 50)
        bench.wait(500)
        #expect(bench.bytes(to: light) == [Wire.question])
        #expect(bench.slider(light.brightnessControl)?.value == 50)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: when an answer is lost, the light is asked again until it answers, and then left alone
    // for a while.
    @Test func aLostAnswerIsAskedForAgain() throws {
        let light = SimulatedLight("1", isOn: true)
        light.answersPower = false
        let bench = try Bench([light], added: [ManagedLight(id: light.id, name: "A")])
        bench.app.panelOpened()
        bench.wait(60)
        let asked = try #require(bench.sent.last).at
        bench.forget()
        light.answersPower = true
        bench.wait(asked + 1_999 - bench.clock.milliseconds)
        #expect(bench.sent.isEmpty)
        #expect(bench.row(light)?.power.isEnabled == false)
        bench.wait(1)
        #expect(bench.row(light)?.power.isEnabled == true)
        bench.wait(2_999)
        #expect(bench.bytes(to: light) == [Wire.question])
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: a light that refuses or is lost is tried again after a pause, once, until it works.
    @Test func aRefusedOrLostLightIsTriedAgainAfterAPause() throws {
        let light = SimulatedLight("1")
        light.refusals = 3
        let bench = try Bench([light], added: [ManagedLight(id: light.id, name: "A")])
        func expectOneAttemptAfterThePause() {
            let refusals = light.refusals
            bench.wait(999)
            #expect(light.refusals == refusals)
            bench.wait(1)
            #expect(light.refusals == refusals - 1)
        }
        bench.wait(0)
        expectOneAttemptAfterThePause()
        // Bluetooth off and on: tried at once, and the attempt that was waiting is forgotten.
        light.refusals = 2
        bench.wait(500)
        bench.radio.change(to: .off)
        bench.radio.change(to: .ready)
        bench.wait(0)
        expectOneAttemptAfterThePause()
        #expect(!light.isConnected)
        bench.wait(1000)
        bench.app.setSwitch(.light(light.id), on: true)
        bench.wait(100)
        #expect(light.isOn)

        bench.radio.move(light, inRange: false)
        bench.wait(0)
        bench.radio.move(light, inRange: true)
        light.refusals = 3
        expectOneAttemptAfterThePause()
        // The refusal is reported a second time, later: still one attempt, and the next a whole pause after it.
        bench.wait(500)
        bench.radio.onEvent?(.disconnected(light.id))
        bench.wait(500)
        #expect(light.refusals == 1)
        expectOneAttemptAfterThePause()
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: a light lost right after it joined is shown as not found, even if a refusal was
    // wrongly reported while it was joining.
    @Test func aLightLostRightAfterItJoinedIsNoticed() throws {
        let light = SimulatedLight("1")
        let bench = try Bench([light], added: [ManagedLight(id: light.id, name: "A")], delays: .init(connecting: 0.5))
        bench.wait(200)
        bench.radio.onEvent?(.disconnected(light.id))
        bench.wait(400)
        #expect(light.isConnected)
        bench.radio.move(light, inRange: false)
        bench.wait(20_000)
        #expect(bench.row(light)?.status == Texts.notFound)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: a light that is lost with a question open is sent nothing until it is back.
    @Test func aLostLightIsSentNothing() throws {
        let light = SimulatedLight("1")
        light.answersPower = false
        let bench = try Bench.controlling([light])
        bench.radio.move(light, inRange: false)
        bench.wait(10_000)
        #expect(bench.sent.isEmpty)
    }

    // REQ-LIGHT-ADD.C2: a light nobody wants any more is neither asked nor tried again, however long letting go takes.
    @Test(arguments: [0, 2]) func anUnwantedLightIsLeftAlone(refusals: Int) throws {
        let light = SimulatedLight("1")
        light.answersPower = false
        light.refusals = refusals
        let bench = try Bench.adding([light])
        bench.radio.delays.leaving = 5
        bench.app.perform(.flash(light.id))
        bench.wait(100)
        bench.app.perform(.finishAdding)
        bench.forget()
        bench.wait(4_000)
        #expect(bench.sent.isEmpty)
        #expect(light.refusals == max(0, refusals - 1))
    }

    // REQ-LIGHT-RECONNECT.C2: Bluetooth off and on again gives the lights back with what is shown for them.
    @Test func bluetoothOffAndOnAgain() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light], settings: [low])
        bench.radio.change(to: .off)
        bench.wait(20_000)
        #expect(bench.notices == [Texts.off])
        #expect(bench.row(light)?.status == Texts.waitingForBluetooth)
        #expect(bench.row(light)?.power.isEnabled == false)
        bench.radio.change(to: .ready)
        bench.wait(200)
        #expect(bench.notices.isEmpty)
        #expect(bench.row(light)?.power.isEnabled == true)
        #expect(bench.bytes(to: light) == [Wire.question, Wire.white(20, 4000)])
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: reports that come twice, late or about an unknown light change nothing.
    @Test func confusedReportsAreIgnored() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light], settings: [low])
        let before = bench.panel
        let stranger = LightID("stranger")
        let report = { (event: RadioEvent) in bench.radio.onEvent?(event) }
        report(.connected(light.id))
        report(.connected(stranger))
        report(.received(stranger, [0x78, 0x02, 0x01, 0x01, 0x7C]))
        report(.disconnected(stranger))
        report(.found(light.id, name: light.name))
        report(.found(stranger, name: light.name))
        for bytes in [[], [0x78], [0x78, 0x02, 0x01, 0x02, 0x00], [0x78, 0x02, 0x01, 0x07, 0x82]] as [[UInt8]] {
            report(.received(light.id, bytes))
        }
        bench.wait(1000)
        #expect(bench.panel == before)
        #expect(bench.sent.isEmpty)

        bench.radio.move(light, inRange: false)
        report(.disconnected(light.id))
        report(.received(light.id, [0x78, 0x02, 0x01, 0x01, 0x7C]))
        #expect(bench.row(light)?.power.isEnabled == false)
    }

    // OBL-ACCESSIBLE-CONTROLS.C2: every control says which light it is for, what it is and how it stands.
    @Test func everyControlHasANameAndAValue() throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2"), new = SimulatedLight("3")
        let bench = try Bench.controlling([one, two, new].dropLast(), settings: [low, nil])
        let rows = [try #require(bench.panel.all)] + bench.panel.lights
        #expect(rows.map(\.power.spokenName) == ["All Lights", "A", "B"])
        #expect(rows.map(\.power.spokenValue) == ["On", "On", "Off"])
        let sliders = rows.flatMap(\.sliders)
        #expect(sliders.map(\.spokenName) == ["All Lights, brightness", "All Lights, warmth", "All Lights, tint", "A, brightness", "A, warmth", "A, tint",
                                                "B, brightness", "B, warmth", "B, tint"])
        #expect(sliders[4].lowEnd == "Warm" && sliders[4].highEnd == "Cool")
        #expect(sliders.map(\.spokenValue) == ["20 percent", "Mixed", "Mixed", "20 percent", "4000 kelvin", "Neutral",
                                                 "Not set", "Not set", "Not set"])

        let adding = try Bench.adding([new])
        let offer = try #require(adding.offers.first)
        #expect([offer.spokenFieldName, offer.flash.spokenName, offer.add.spokenName]
            == ["Name for Light 1", "Flash Light 1", "Add Light 1"])
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: nobody takes a simulated run for control of real lights.
    @Test func aSimulatedRunSaysSo() throws {
        #expect(try Bench(isSimulated: true).panel.simulationNote == Texts.simulated)
        #expect(try Bench().panel.simulationNote == nil)
    }
}
