@testable import HalfstopCore
import Testing

/// Lights that are lost, fall silent or miss a command, and what they take once they are back.
@MainActor struct ReturningTests {
    private let low = LightSetting(brightness: 20, kelvin: 4000), high = LightSetting(brightness: 60, kelvin: 5000)
    private let lowWhite = Wire.white(20, 4000), highWhite = Wire.white(60, 5000), callWhite = Wire.white(30, 5600)

    /// Two lights, as they are at the light itself, with their values, and the panel open.
    private func pair(_ one: Bool, _ two: Bool) throws -> (Bench, SimulatedLight, SimulatedLight) {
        let lights = [SimulatedLight("1", isOn: one), SimulatedLight("2", isOn: two)]
        return (try Bench.controlling(lights, settings: [low, high]), lights[0], lights[1])
    }

    private func lose(_ bench: Bench, _ light: SimulatedLight) {
        bench.radio.move(light, inRange: false)
        bench.wait(100)
    }

    /// Back in reach and, like a light that had no power meanwhile, on or off whatever it was. Connecting is tried again
    /// a second after the loss.
    private func bringBack(_ bench: Bench, _ light: SimulatedLight, isOn: Bool) {
        light.isOn = isOn
        bench.radio.move(light, inRange: true)
        bench.wait(1500)
    }

    private func isInReach(_ bench: Bench, _ light: SimulatedLight) -> Bool {
        bench.row(light)?.power.isEnabled == true
    }

    /// Moves the time on until the light is asked, and says when that was.
    private func waitForQuestion(_ bench: Bench, _ light: SimulatedLight) throws -> Int {
        bench.forget()
        bench.wait(3000)
        return try #require(bench.sent.first { $0.light == light.id && $0.bytes == Wire.question }).at
    }

    private func waitUntil(_ bench: Bench, _ time: Int) { bench.wait(time - bench.clock.milliseconds) }

    // MARK: A light that no longer answers

    // REQ-LIGHT-STATUS.C1: every light is asked three seconds after its last answer while the panel is open. Being asked
    // changes no light and nothing in the panel.
    @Test func everyLightIsAskedWhileThePanelIsOpen() throws {
        let (bench, on, off) = try pair(true, false)
        let asked = try waitForQuestion(bench, on)
        let before = bench.panel
        bench.forget()
        waitUntil(bench, asked + 2999)
        #expect(bench.sent.isEmpty)
        waitUntil(bench, asked + 3000)
        #expect(bench.sent.count == 2 && Set(bench.sent.map(\.light)) == [on.id, off.id])
        bench.wait(30_000)
        #expect(!bench.hasSentCommands && bench.sent.count > 20)
        #expect(on.isOn && !off.isOn && bench.panel == before)
    }

    // DEC-LIGHT-STATE-SHOWN: with the panel closed nothing is asked regularly, and each light once when the computer wakes,
    // however often that is reported.
    @Test func lightsAreLeftInPeaceWhileThePanelIsClosed() throws {
        let (bench, on, off) = try pair(true, false)
        bench.app.panelClosed()
        bench.wait(60_000)
        #expect(bench.sent.isEmpty)
        for _ in 1...2 { bench.app.woke() }
        bench.wait(60_000)
        for light in [on, off] { #expect((1...2).contains(bench.bytes(to: light).count)) }
        #expect(!bench.hasSentCommands)
        bench.app.panelOpened()
        bench.wait(10_000)
        #expect(bench.sent.count > 6)
    }

    // REQ-LIGHT-STATUS.C1, REQ-LIGHT-RECONNECT.C1: a light that stays connected but reacts to nothing is out of reach five
    // seconds after the first question it leaves open, which is less than ten after its last answer. It is connected
    // anew and can be used again without the user doing anything.
    @Test func aSilentLightIsConnectedAnew() throws {
        let (bench, light, other) = try pair(true, true)
        _ = try waitForQuestion(bench, light)
        light.isStuck = true
        bench.radio.delays.connecting = 1
        let asked = try waitForQuestion(bench, light)
        waitUntil(bench, asked + 4999)
        #expect(isInReach(bench, light) && light.isConnected)
        waitUntil(bench, asked + 5000)
        #expect(!light.isConnected && isInReach(bench, other))
        let row = try #require(bench.row(light))
        #expect(row.status == Texts.lookingForLight)
        #expect(!row.power.isEnabled && !row.choice.isEnabled && row.sliders.allSatisfy { !$0.isEnabled })
        #expect(row.power.isOn && row.sliders.map(\.valueText) == ["20%", "4000 K", "Neutral"])
        #expect(bench.notices.isEmpty)
        bench.wait(1100)
        #expect(isInReach(bench, light) && bench.row(light)?.status == nil && light.isConnected)
    }

    // REQ-LIGHT-STATUS.C1: a light that does not come back is first being looked for, and not found after ten seconds. After
    // Bluetooth was off it is looked for anew. Found again later, it can be used at once.
    @Test func aLostLightIsLookedForAndThenNotFound() throws {
        let (bench, light, _) = try pair(true, true)
        bench.radio.move(light, inRange: false)
        bench.wait(9999)
        #expect(!isInReach(bench, light) && bench.row(light)?.status == Texts.lookingForLight)
        bench.wait(1)
        #expect(!isInReach(bench, light) && bench.row(light)?.status == Texts.notFound)
        bench.radio.change(to: .off)
        #expect(bench.row(light)?.status == Texts.waitingForBluetooth)
        bench.radio.change(to: .ready)
        #expect(bench.row(light)?.status == Texts.lookingForLight)
        bench.wait(600_000)
        #expect(bench.row(light)?.status == Texts.notFound)
        bringBack(bench, light, isOn: true)
        #expect(isInReach(bench, light) && bench.row(light)?.status == nil)
    }

    // REQ-LIGHT-STATUS.C1: an answer that is lost and made good by the next one changes nothing in the panel.
    @Test(arguments: [1, 2]) func aFewLostAnswersChangeNothing(lost: Int) throws {
        let (bench, light, _) = try pair(true, true)
        let changes = bench.changes.count
        var left = lost
        light.loses = { _ in
            left -= 1
            return left >= 0
        }
        bench.wait(20_000)
        #expect(left < 0 && bench.changes.count == changes)
        #expect(!bench.hasSentCommands && light.isConnected)
    }

    // REQ-LIGHT-RECONNECT.C1: a light lost in the middle of a silence gets its whole time to answer once it is connected
    // again, however slow it is.
    @Test func aLightLostDuringASilenceGetsItsWholeTime() throws {
        let (bench, light, _) = try pair(true, true)
        light.answersPower = false
        let asked = try waitForQuestion(bench, light)
        waitUntil(bench, asked + 3900)
        lose(bench, light)
        light.answersPower = true
        bench.radio.delays.answering = 1.5
        bench.radio.move(light, inRange: true)
        waitUntil(bench, asked + 4950)
        #expect(light.isConnected)
        bench.radio.delays.connecting = 1  // so that letting go of it once more would show
        waitUntil(bench, asked + 5100)
        #expect(light.isConnected && !isInReach(bench, light))
        waitUntil(bench, asked + 6450)
        #expect(light.isConnected && isInReach(bench, light))
    }

    // REQ-LIGHT-STATUS.C1: a slow light that is switched on and off all the time is not taken for silent.
    @Test func aBusySwitchIsNoSilence() throws {
        let (bench, light, _) = try pair(false, true)
        bench.radio.delays.answering = 0.9
        bench.radio.delays.connecting = 1
        for step in 0..<20 {
            bench.app.setSwitch(.light(light.id), on: step % 2 == 0)
            for _ in 0..<10 {
                bench.wait(50)
                #expect(light.isConnected, "at step \(step)")
            }
        }
    }

    enum Sent: CaseIterable { case switching, lighting }

    // REQ-LIGHT-RECONNECT.C1: with the panel closed a light that has fallen silent is noticed as soon as it is switched or
    // to be lit for a call, is connected anew and then does as it was told.
    @Test(arguments: Sent.allCases) func aSilentLightIsNoticedOnceItIsNeeded(sent: Sent) throws {
        let (bench, light, _) = try pair(false, false)
        light.isStuck = true
        if sent == .switching { bench.app.setSwitch(.light(light.id), on: true) }
        bench.app.panelClosed()
        if sent == .lighting { bench.cameras.use() }
        bench.wait(4900)
        #expect(!light.isOn && light.isConnected)
        bench.wait(600)
        #expect(light.isOn && light.brightness == (sent == .lighting ? 30 : 20))
        bench.wait(2000)
        bench.forget()
        bench.wait(60_000)
        #expect(bench.sent.isEmpty)
    }

    // REQ-LIGHT-RECONNECT.C1: a light lost while the computer slept is noticed after waking, also with the panel closed. It
    // gets its whole time to answer, whatever it had left open before the sleep.
    @Test func aLightLostDuringSleepIsConnectedAnew() throws {
        let (bench, light, _) = try pair(true, true)
        _ = try waitForQuestion(bench, light)
        light.isStuck = true
        bench.radio.delays.connecting = 1
        _ = try waitForQuestion(bench, light)
        bench.app.panelClosed()
        bench.app.prepareToSleep {}
        bench.wait(100)
        bench.forget()
        bench.app.woke()
        bench.app.woke()
        bench.wait(60)  // until the second question may be sent
        bench.wait(4999)
        #expect(light.isConnected)
        bench.wait(1)
        #expect(!light.isConnected && !isInReach(bench, light))
        bench.wait(1100)
        #expect(isInReach(bench, light))
    }

    // REQ-LIGHT-STATUS.C1, DEC-LIGHT-STATE-SHOWN: while the user moves a control, a light that is lost is greyed at once, and
    // nothing else appears, goes or moves until they let go.
    @Test func nothingShiftsUnderTheUsersHand() throws {
        let (bench, held, lost) = try pair(false, true)
        bench.cameras.use()
        bench.wait(500)
        bench.app.setSwitch(.light(held.id), on: false)
        bench.app.beginDrag(held.brightnessControl)
        let before = bench.panel
        func outline(_ panel: PanelState) -> [String?] {
            panel.rows.flatMap { [$0.name, $0.status] + $0.sliders.map(\.title) } + [panel.calls?.onForCall]
                + panel.notices.map(\.text)
        }
        #expect(before.calls?.onForCall != nil)
        bench.radio.move(lost, inRange: false)
        for time in [10, 15_000] {
            bench.wait(time)
            bench.app.change(held.brightnessControl, to: Double(50 + time / 1000))
            #expect(!isInReach(bench, lost))
            #expect(outline(bench.panel) == outline(before))
        }
        bench.app.endDrag(held.brightnessControl)
        #expect(bench.row(lost)?.status == Texts.notFound && bench.panel.calls?.onForCall == nil)
    }

    // MARK: What it takes outside a call

    enum Loss: CaseIterable { case outOfRange, bluetooth, silence, sleep }

    private func loseAndFind(_ bench: Bench, _ light: SimulatedLight, by loss: Loss, isOn: Bool) {
        switch loss {
        case .outOfRange: bench.radio.move(light, inRange: false)
        case .bluetooth: bench.radio.change(to: .off)
        case .silence: light.isStuck = true
        case .sleep:
            bench.app.prepareToSleep {}
            light.isStuck = true
        }
        bench.wait(100)
        light.isOn = isOn
        switch loss {
        case .outOfRange: bench.radio.move(light, inRange: true)
        case .bluetooth: bench.radio.change(to: .ready)
        case .silence: break
        case .sleep: bench.app.woke()
        }
        bench.wait(9000)
    }

    // REQ-LIGHT-RECONNECT.C2, DEC-RETURNING-LIGHT: however it was lost, a light that says it is on takes what is shown for
    // it. One that is off stays off, is sent nothing, and takes it when it is next switched on. No other light is changed.
    @Test(arguments: Loss.allCases, [true, false]) func aLightThatIsBackTakesWhatIsShown(loss: Loss, isOn: Bool) throws {
        let (bench, light, other) = try pair(true, true)
        loseAndFind(bench, light, by: loss, isOn: isOn)
        #expect(isInReach(bench, light) && light.isOn == isOn && bench.row(light)?.power.isOn == isOn)
        #expect(bench.commands(to: light) == (isOn ? [lowWhite] : []))
        #expect(bench.commands(to: other) == (loss == .bluetooth ? [highWhite] : []))
        if !isOn {
            bench.app.setSwitch(.light(light.id), on: true)
            bench.wait(500)
            #expect(bench.commands(to: light) == [Wire.on, lowWhite])
        }
    }

    // DEC-RETURNING-LIGHT: a light for which nothing is shown is sent nothing.
    @Test(arguments: Loss.allCases) func aLightWithoutValuesIsSentNone(loss: Loss) throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light])
        loseAndFind(bench, light, by: loss, isOn: true)
        #expect(isInReach(bench, light) && !bench.hasSentCommands)
    }

    // DEC-RETURNING-LIGHT: a light reached for the first time is sent only the question, also if Bluetooth went off and on
    // again before that.
    @Test func aLightNotReachedBeforeIsSentNothing() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench([light], added: [ManagedLight(id: light.id, name: "A", setting: low)],
                              delays: .init(connecting: 0.5))
        bench.app.panelOpened()
        for access in [RadioAccess.off, .ready] {
            bench.wait(100)
            #expect(!isInReach(bench, light))
            bench.radio.change(to: access)
        }
        bench.wait(3000)
        #expect(isInReach(bench, light) && !bench.hasSentCommands)
    }

    // DEC-RETURNING-LIGHT: a light found while the user moves the warmth for all lights takes the warmth they are at.
    @Test func aLightFoundDuringADragJoinsIt() throws {
        let (bench, light, _) = try pair(true, true)
        lose(bench, light)
        bench.app.beginDrag(ControlID(.all, .warmth))
        bench.app.change(ControlID(.all, .warmth), to: 7000)
        bringBack(bench, light, isOn: true)
        #expect(bench.commands(to: light) == [Wire.white(20, 7000)])
        bench.app.endDrag(ControlID(.all, .warmth))
        bench.wait(500)
        #expect(bench.commands(to: light).count == 1)
    }

    // MARK: A switch that the light has not confirmed

    // REQ-LIGHT-RECONNECT.C2, DEC-LIGHT-STATE-SHOWN: after a switch of one light or of all, the light is asked, and switched
    // again until it says the same. Meanwhile the panel shows what the user chose, whatever the light answers.
    @Test(arguments: [true, false], [true, false]) func aSwitchIsRepeatedUntilConfirmed(on: Bool, all: Bool) throws {
        let (bench, light, _) = try pair(!on, !on)
        light.loses = { $0 == (on ? Wire.on : Wire.off) }
        bench.app.setSwitch(all ? .all : .light(light.id), on: on)
        for _ in 1...10 {
            bench.wait(100)
            #expect(light.isOn != on && bench.row(light)?.power.isOn == on)
        }
        #expect((2...3).contains(bench.commands(to: light).count { $0 == (on ? Wire.on : Wire.off) }))
        #expect(bench.bytes(to: light).contains(Wire.question))
        light.loses = nil
        bench.wait(1000)
        #expect(light.isOn == on && bench.row(light)?.power.isOn == on)
        bench.forget()
        bench.wait(20_000)
        #expect(!bench.hasSentCommands)
        let times = bench.sent.filter { $0.light == light.id }.map(\.at)
        #expect(zip(times, times.dropFirst()).allSatisfy { $1 - $0 >= 60 })
    }

    // DEC-RETURNING-LIGHT: a switch that the light missed because it was just being lost is carried out on its return, on as
    // well as off. It does not hold up sleep meanwhile, and survives it.
    @Test(arguments: [true, false]) func aSwitchMissedByALightJustLost(on: Bool) throws {
        let (bench, light, _) = try pair(!on, !on)
        bench.radio.delays.losing = 0.3
        bench.radio.move(light, inRange: false)
        bench.app.setSwitch(.light(light.id), on: on)
        bench.wait(1000)
        #expect(!isInReach(bench, light))
        var isAsleep = false
        bench.app.prepareToSleep { isAsleep = true }
        #expect(isAsleep)
        bench.app.woke()
        bench.forget()
        bringBack(bench, light, isOn: !on)
        #expect(light.isOn == on)
        #expect(bench.commands(to: light) == (on ? [Wire.on, lowWhite] : [Wire.off]))
    }

    // REQ-LIGHT-RECONNECT.C2: only the newest switch is repeated.
    @Test func aNewerSwitchReplacesAnOlderOne() throws {
        let (bench, light, _) = try pair(false, true)
        light.loses = { $0 == Wire.on || $0 == Wire.off }
        bench.app.setSwitch(.light(light.id), on: true)
        bench.wait(600)
        bench.app.setSwitch(.light(light.id), on: false)
        bench.forget()
        light.isOn = true
        bench.wait(600)
        light.loses = nil
        bench.wait(1000)
        #expect(!light.isOn && Set(bench.commands(to: light)) == [Wire.off])
    }

    // DEC-LIGHT-STATE-SHOWN: an answer from before the switch that contradicts it changes neither the panel nor what is sent.
    @Test func anOlderAnswerDoesNotUndoASwitch() throws {
        let (bench, light, _) = try pair(false, true)
        _ = try waitForQuestion(bench, light)
        bench.app.panelClosed()
        bench.radio.delays.answering = 0.3
        bench.forget()
        bench.app.panelOpened()
        bench.wait(100)
        bench.app.setSwitch(.light(light.id), on: true)
        for _ in 1...20 {
            bench.wait(50)
            #expect(bench.row(light)?.power.isOn == true)
        }
        #expect(bench.commands(to: light) == [Wire.on, lowWhite])
    }

    /// A light with a question under way, whose answer takes the given time, and the panel open.
    private func asked(_ isOn: Bool, answering: Double, isInCall: Bool = false) throws -> (Bench, SimulatedLight) {
        let (bench, light, _) = try pair(isOn, true)
        if isInCall { bench.cameras.use() }
        bench.app.panelClosed()
        bench.wait(4000)
        bench.radio.delays.answering = answering
        bench.forget()
        bench.app.panelOpened()
        bench.wait(100)
        #expect(bench.bytes(to: light) == [Wire.question])
        return (bench, light)
    }

    // REQ-LIGHT-RECONNECT.C2, DEC-LIGHT-STATE-SHOWN: a light switched there and back before it has answered an older question
    // ends as it was switched last, also if it misses that once. The panel shows nothing else meanwhile, and the
    // brightness moved meanwhile reaches the light.
    @Test(arguments: [(0.3, 200), (0.6, 200), (0.6, 400), (0.9, 400), (0.9, 700)],
          [(true, false), (true, true), (false, false), (false, true)])
    func twoSwitchesWithinOneAnswer(time: (answering: Double, gap: Int), last: (isOn: Bool, isMissed: Bool)) throws {
        let (bench, light) = try asked(last.isOn, answering: time.answering)
        bench.app.setSwitch(.light(light.id), on: !last.isOn)
        bench.wait(time.gap)
        var misses = last.isMissed
        light.loses = { bytes in
            guard misses, bytes == (last.isOn ? Wire.on : Wire.off) else { return false }
            misses = false
            return true
        }
        bench.app.setSwitch(.light(light.id), on: last.isOn)
        for step in 1...150 {
            bench.wait(20)
            #expect(bench.row(light)?.power.isOn == last.isOn)
            if last.isOn { bench.app.change(light.brightnessControl, to: Double(30 + step % 2)) }
            if step == 75 { #expect(light.isOn == last.isOn) }
        }
        bench.wait(1000)
        #expect(light.isOn == last.isOn && !misses)
        if last.isOn { #expect(light.brightness == 30) }
        bench.forget()
        bench.wait(10_000)
        #expect(!bench.hasSentCommands)
    }

    // DEC-LIGHT-STATE-SHOWN: answers that were lost do not add up. Once their time has passed, also with the panel closed, a
    // switch is confirmed by the first answer and not repeated.
    @Test(arguments: [true, false]) func answersLostDuringASwitchDoNotAddUp(isOpen: Bool) throws {
        let (bench, light, _) = try pair(false, true)
        light.answersPower = false
        bench.app.setSwitch(.light(light.id), on: true)
        if !isOpen { bench.app.panelClosed() }
        bench.wait(1500)
        light.answersPower = true
        bench.wait(4500)
        bench.forget()
        bench.app.setSwitch(.light(light.id), on: false)
        bench.wait(3000)
        #expect(!light.isOn && bench.commands(to: light) == [Wire.off])
    }

    // DEC-LIGHT-STATE-SHOWN: the same for the regular questions, as soon as one is answered again.
    @Test func lostRegularAnswersDoNotAddUp() throws {
        let (bench, light, _) = try pair(false, true)
        var left = 2
        light.loses = { _ in
            left -= 1
            return left >= 0
        }
        while left >= 0 { bench.wait(10) }
        bench.wait(100)
        bench.forget()
        bench.app.setSwitch(.light(light.id), on: true)
        bench.wait(3000)
        #expect(bench.commands(to: light) == [Wire.on, lowWhite])
    }

    // DEC-LIGHT-STATE-SHOWN: a light that says it is on without being asked, before it was sent everything, still gets its
    // brightness.
    @Test func anUnaskedReportConfirmsNothing() throws {
        let (bench, light, _) = try pair(false, true)
        bench.app.panelClosed()
        bench.app.panelOpened()
        bench.wait(20)
        bench.app.setSwitch(.light(light.id), on: true)
        bench.radio.onEvent?(.received(light.id, [0x78, 0x02, 0x01, 0x01, 0x7C]))
        bench.wait(1000)
        #expect(light.isOn && light.brightness == 20)
    }

    enum Meanwhile: CaseIterable { case dimming, sleep, callNotReachingIt, dimmingBeforeACallLightsIt }

    // DEC-RETURNING-LIGHT: nothing but its confirmation, a newer switch, a call that lights the light, or quitting ends a
    // switch.
    @Test(arguments: Meanwhile.allCases) func whatDoesNotEndASwitch(meanwhile: Meanwhile) throws {
        let (bench, light, _) = try pair(true, true)
        light.loses = { $0 == Wire.off }
        bench.app.setSwitch(.light(light.id), on: false)
        bench.wait(100)
        switch meanwhile {
        case .dimming: bench.app.change(light.brightnessControl, to: 45)
        case .sleep:
            bench.app.prepareToSleep {}
            bench.wait(2000)
            bench.app.woke()
        case .callNotReachingIt:
            lose(bench, light)
            bench.cameras.use()
            bench.wait(1000)
            bench.cameras.use(false)
            bench.wait(11_000)
            bench.radio.move(light, inRange: true)
        case .dimmingBeforeACallLightsIt:
            bench.radio.delays.answering = 0.3
            bench.cameras.use()
            bench.wait(100)
            bench.app.change(light.brightnessControl, to: 45)
        }
        bench.wait(1000)
        #expect(light.isOn)
        light.loses = nil
        bench.wait(1000)
        #expect(!light.isOn && bench.row(light)?.power.isOn == false)
    }

    // DEC-RETURNING-LIGHT: a light switched while it is still being put back after a flash ends as the user switched it, also
    // if it misses that for longer than a flash is put back.
    @Test(arguments: [true, false], [500, 12_000]) func aSwitchDuringAFlashBeingPutBack(wasOn: Bool, missing: Int) throws {
        let light = SimulatedLight("1", isOn: wasOn)
        let bench = try Bench.adding([light])
        bench.app.perform(.flash(light.id))
        bench.wait(300)
        light.loses = { $0 == Wire.on || $0 == Wire.off }
        bench.app.perform(.add(light.id))
        bench.wait(100)
        light.isOn = wasOn
        bench.app.setSwitch(.light(light.id), on: !wasOn)
        bench.wait(missing)
        #expect(light.isOn == wasOn)
        light.loses = nil
        bench.wait(1000)
        #expect(light.isOn == !wasOn && bench.row(light)?.power.isOn == !wasOn)
        bench.forget()
        bench.wait(10_000)
        #expect(!bench.hasSentCommands)
    }

    // REQ-LIGHT-RECONNECT.C2: a value the user moves to while a switch is not confirmed reaches the light, and a repeated
    // switch brings no older one back. Moving it without a rest holds up neither the switch nor the values.
    @Test func aValueChangedWhileASwitchIsNotConfirmed() throws {
        let (bench, light, _) = try pair(false, true)
        var misses = true
        light.loses = { bytes in misses && bytes != Wire.question }
        bench.app.setSwitch(.light(light.id), on: true)
        bench.app.beginDrag(light.brightnessControl)
        for value in 30...60 {
            bench.app.change(light.brightnessControl, to: Double(value))
            bench.wait(20)
            if value == 40 { misses = false }
        }
        #expect(light.isOn && light.brightness ?? 0 > 50)
        bench.app.endDrag(light.brightnessControl)
        bench.wait(2000)
        #expect(light.brightness == 60 && light.outputsWhileOff <= 20)
        let values = bench.commands(to: light).filter { $0[1] == 0x87 }.map { $0[3] }
        #expect(values == values.sorted())
    }

    // DEC-RETURNING-LIGHT: sleep and quitting wait for a light in reach to confirm a switch, for as long as they may.
    @Test(arguments: [true, false]) func leavingWaitsForASwitchInReach(quits: Bool) throws {
        let (bench, light, _) = try pair(true, true)
        light.loses = { $0 == Wire.off }
        bench.app.setSwitch(.light(light.id), on: false)
        bench.wait(100)
        var isDone = false
        if quits { bench.app.prepareToQuit { isDone = true } } else { bench.app.prepareToSleep { isDone = true } }
        bench.wait(500)
        #expect(!isDone && light.isOn)
        light.loses = nil
        bench.wait(600)
        #expect(isDone && !light.isOn)
    }

    // MARK: Switching all lights with one away

    // DEC-RETURNING-LIGHT: switching all lights counts for one that is away, also if it was not reached since the
    // application opened. Only the last time counts, and only once: switched at the light itself and lost again, it is
    // left as it is.
    @Test(arguments: [true, false], [true, false]) func allLightsIncludesOneThatIsAway(on: Bool, wasReached: Bool) throws {
        let here = SimulatedLight("1", isOn: !on), away = SimulatedLight("2", isOn: !on, isInRange: wasReached)
        let bench = try Bench.controlling([here, away], settings: [low, high])
        lose(bench, away)
        bench.app.setSwitch(.all, on: !on)
        bench.wait(300)
        bench.app.setSwitch(.all, on: on)
        bench.wait(300)
        #expect(here.isOn == on && away.isOn != on && !isInReach(bench, away))
        #expect(bench.commands(to: away).isEmpty)
        bringBack(bench, away, isOn: !on)
        #expect(away.isOn == on)
        #expect(bench.commands(to: away) == (on ? [Wire.on, highWhite] : [Wire.off]))
        lose(bench, away)
        bench.forget()
        bringBack(bench, away, isOn: !on)
        #expect(away.isOn != on)
        #expect(bench.commands(to: away) == (on ? [] : [highWhite]))
    }

    // DEC-RETURNING-LIGHT: opening the application sends no light anything but the question, and a switch for all lights from
    // before it was quit is forgotten.
    @Test func quittingForgetsASwitch() throws {
        let (bench, _, away) = try pair(true, true)
        lose(bench, away)
        bench.app.setSwitch(.all, on: false)
        var hasQuit = false
        bench.app.prepareToQuit { hasQuit = true }
        bench.wait(200)
        #expect(hasQuit)
        let light = SimulatedLight("2", isOn: true)
        let next = try Bench([light], store: MemoryStore(bench.store.bytes))
        next.wait(2000)
        next.app.panelOpened()
        next.wait(2000)
        #expect(light.isOn && isInReach(next, light) && !next.hasSentCommands)
    }

    // DEC-RETURNING-LIGHT: everything else for all lights leaves out one that is away. All lights can be switched as long
    // as one of them is in reach.
    @Test func whatElseIsSetForAllLeavesOutOneThatIsAway() throws {
        let (bench, here, away) = try pair(true, true)
        lose(bench, away)
        let before = bench.row(away)?.sliders.map(\.valueText)
        bench.app.change(ControlID(.all, .brightness), to: 90)
        bench.app.change(ControlID(.all, .warmth), to: 7000)
        bench.app.change(ControlID(.all, .tint), to: 10)
        bench.app.choose(.all, .colour)
        bench.app.choose(.all, .white)
        #expect(bench.row(away)?.sliders.map(\.valueText) == before)
        #expect(bench.panel.all?.power.isEnabled == true)
        bringBack(bench, away, isOn: true)
        #expect(bench.commands(to: away) == [highWhite])
        for light in [here, away] { lose(bench, light) }
        #expect(bench.panel.all?.power.isEnabled == false)
    }

    // MARK: Calls

    /// A light that is on, a second one, and a call that is running. The light is in it, or is added during it.
    private func inCall(isAdded: Bool) throws -> (Bench, SimulatedLight) {
        let light = SimulatedLight("1", isOn: true), other = SimulatedLight("2")
        let bench = try Bench([light, other], added: [ManagedLight(id: other.id, name: "B")]
            + (isAdded ? [] : [ManagedLight(id: light.id, name: "A", setting: low)]))
        bench.app.panelOpened()
        bench.cameras.use()
        bench.wait(1000)
        if isAdded {
            bench.app.perform(.addLight)
            bench.wait(100)
            bench.app.perform(.add(light.id))
            bench.wait(500)
        }
        return (bench, light)
    }

    enum Chosen: CaseIterable { case brightness, on, off }

    // REQ-LIGHT-RECONNECT.C2, DEC-RETURNING-LIGHT: a light the user has set during the call, or added during it, takes what
    // they chose: switched as they switched it, otherwise as it was when it was lost.
    @Test(arguments: Chosen.allCases, [true, false]) func aLightSetDuringACallTakesTheUsersChoice(chosen: Chosen, isAdded: Bool) throws {
        let (bench, light) = try inCall(isAdded: isAdded)
        bench.app.change(light.brightnessControl, to: 75)
        if chosen != .brightness { bench.app.setSwitch(.light(light.id), on: chosen == .on) }
        bench.wait(500)
        lose(bench, light)
        bench.forget()
        bringBack(bench, light, isOn: chosen == .off)
        #expect(light.isOn == (chosen != .off))
        #expect(bench.commands(to: light) == (chosen == .off ? [Wire.off] : [Wire.on, Wire.white(75, 5600)]))
    }

    // DEC-RETURNING-LIGHT: a light lost in the middle of a flash and added meanwhile is as it was before the flash, whichever
    // half of the flash it was lost in.
    @Test(arguments: [true, false], [300, 800]) func aLightLostDuringItsFlashIsAddedDuringACall(wasOn: Bool, after: Int) throws {
        let light = SimulatedLight("1", isOn: wasOn), other = SimulatedLight("2")
        let bench = try Bench([light, other], added: [ManagedLight(id: other.id, name: "B")])
        bench.app.panelOpened()
        bench.cameras.use()
        bench.wait(1000)
        bench.app.perform(.addLight)
        bench.wait(100)
        bench.app.perform(.flash(light.id))
        bench.wait(after)
        lose(bench, light)
        bench.app.perform(.add(light.id))
        bringBack(bench, light, isOn: light.isOn)
        bench.wait(1000)
        #expect(isInReach(bench, light) && light.isOn == wasOn && bench.row(light)?.power.isOn == wasOn)
    }

    // DEC-RETURNING-LIGHT: this holds until the light confirms it, also if it is lost once more before that, and also for a
    // light set after the camera stopped, until the call ends. The panel shows the light as it is to be.
    @Test(arguments: [true, false]) func aLightSetDuringACallIsLostTwice(inHold: Bool) throws {
        let (bench, light, _) = try pair(true, true)
        bench.cameras.use()
        bench.wait(500)
        if inHold { bench.cameras.use(false) }
        bench.app.change(light.brightnessControl, to: 75)
        bench.wait(100)
        light.loses = { $0 != Wire.question }
        for _ in 1...2 {
            lose(bench, light)
            bringBack(bench, light, isOn: false)
            #expect(!light.isOn && bench.row(light)?.power.isOn == true)
        }
        lose(bench, light)
        light.loses = nil
        bringBack(bench, light, isOn: false)
        #expect(light.isOn && light.brightness == 75)
    }

    /// What ends the call for a light: the camera stops after the user set it in the call, or added it in the call, or
    /// before they set it, or automatic lighting is switched off.
    enum End: CaseIterable { case automaticOff, callOfAnAddedLight, hold }

    // DEC-RETURNING-LIGHT: a light that is to be on again only because of the call is left as it is once the lights are no
    // longer on for it, whether it is in reach by then or away. It is not switched by a later return either.
    @Test(arguments: End.allCases, [true, false]) func whatWasToBeRestoredEndsWithTheCall(end: End, isAway: Bool) throws {
        let (bench, light) = try inCall(isAdded: end == .callOfAnAddedLight)
        if end == .hold { bench.cameras.use(false) }
        bench.app.change(light.brightnessControl, to: 75)
        bench.wait(200)
        light.loses = { $0 == Wire.on }
        lose(bench, light)
        bench.forget()
        bringBack(bench, light, isOn: false)
        #expect(bench.commands(to: light).contains(Wire.on))
        if isAway { lose(bench, light) }
        switch end {
        case .automaticOff: bench.app.setAutomatic(false)
        case .callOfAnAddedLight, .hold:
            bench.cameras.use(false)
            bench.wait(11_000)
        }
        bench.wait(100)
        light.loses = nil
        bench.forget()
        if isAway { bringBack(bench, light, isOn: false) }
        bench.wait(3000)
        #expect(isInReach(bench, light) && !light.isOn && bench.row(light)?.power.isOn == false)
        lose(bench, light)
        bringBack(bench, light, isOn: false)
        #expect(!light.isOn && bench.commands(to: light).isEmpty)
    }

    // DEC-RETURNING-LIGHT: a light the call had lit comes back switched off, and the user dims it before it has confirmed
    // that it is on again, at once or after it has missed that for a while, also if it is lost once more before. It comes
    // on, as it was when it was first lost.
    @Test(arguments: [0, 500], [true, false]) func aLitLightIsDimmedBeforeItIsBackOn(missing: Int, isLostAgain: Bool) throws {
        let (bench, light, _) = try pair(true, true)
        bench.cameras.use()
        bench.wait(500)
        lose(bench, light)
        light.loses = { $0 == Wire.on }
        if isLostAgain {
            bringBack(bench, light, isOn: false)
            bench.wait(200)  // it has just said once more that it is off
            lose(bench, light)
        }
        if missing == 0 { light.loses = nil }
        bench.forget()
        light.isOn = false
        bench.radio.move(light, inRange: true)
        while !isInReach(bench, light) { bench.wait(1) }
        bench.wait(missing)
        bench.app.change(light.brightnessControl, to: 75)
        light.loses = nil
        bench.wait(1000)
        #expect(light.isOn && light.brightness == 75 && !bench.commands(to: light).contains(Wire.off))
        if missing == 0 { #expect(bench.commands(to: light) == [Wire.on, Wire.white(75, 5600)]) }
        bench.forget()
        bench.wait(10_000)
        #expect(!bench.hasSentCommands)
    }

    // REQ-CALL-LIGHTS-ON.C5, DEC-RETURNING-LIGHT: a dark light misses that the call switches it on, and the user dims it. It
    // comes on all the same, also if it was lost while it was off, and is off again after the call.
    @Test(arguments: [true, false]) func aDarkLightIsDimmedBeforeItIsOn(wasLost: Bool) throws {
        let (bench, light, _) = try pair(false, true)
        if wasLost { lose(bench, light) }
        light.loses = { $0 == Wire.on }
        bench.cameras.use()
        bench.wait(500)
        if wasLost { bringBack(bench, light, isOn: false) }
        bench.app.change(light.brightnessControl, to: 75)
        light.loses = nil
        bench.wait(1000)
        #expect(light.isOn && light.brightness == 75 && !bench.commands(to: light).contains(Wire.off))
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(!light.isOn)
    }

    /// The first of two lights is kept off for calls, and is on or off when one starts. The second is lit.
    private func keptOff(wasOn: Bool) throws -> (Bench, SimulatedLight) {
        let (bench, light, _) = try pair(false, true)
        bench.app.perform(.keepForCalls)
        if wasOn { bench.app.setSwitch(.light(light.id), on: true) }
        bench.wait(1000)
        #expect(light.isOn == wasOn)
        bench.forget()
        return (bench, light)
    }

    // REQ-CALL-LIGHTS-ON.C8, REQ-CALL-LIGHTS-RETURN.C1, DEC-RETURNING-LIGHT: a light that the user keeps off for calls is
    // lost during one: before the call has reached it, before it has heard that it is to be off, or after. Found again, on
    // or off, it is off for the rest of the call and is never sent "on". Once the call ends it is as it was before, also if
    // it is away at that moment. One that the call had not reached is as it was when it was found.
    @Test(arguments: [(true, 0), (true, 600), (true, 2000), (false, 2000)], [(true, false), (false, false), (true, true), (false, true)])
    func aLightKeptOffIsLostDuringACall(light before: (isOn: Bool, lostAfter: Int),
                                        back: (isOn: Bool, afterCall: Bool)) throws {
        let (bench, light) = try keptOff(wasOn: before.isOn)
        light.loses = before.lostAfter == 600 ? { $0 == Wire.off } : nil
        bench.cameras.use()
        bench.wait(before.lostAfter)
        #expect(light.isOn == (before.isOn && before.lostAfter < 2000))
        lose(bench, light)
        light.loses = nil
        if !back.afterCall {
            bringBack(bench, light, isOn: back.isOn)
            #expect(isInReach(bench, light) && !light.isOn && bench.row(light)?.power.isOn == false)
            bench.wait(20_000)
            #expect(!light.isOn && !bench.commands(to: light).contains(Wire.on))
        }
        bench.cameras.use(false)
        bench.wait(12_000)
        if back.afterCall { bringBack(bench, light, isOn: back.isOn) }
        #expect(light.isOn == (before.lostAfter == 0 ? back.isOn : before.isOn))
    }

    // REQ-CALL-LIGHTS-ON.C8, DEC-RETURNING-LIGHT: a light kept off for calls was on when it was lost and is back in a call.
    // The user sets its warmth before it has confirmed that it is off. That does not switch it on again.
    @Test func aLightKeptOffIsSetBeforeItIsConfirmedOff() throws {
        let (bench, light) = try keptOff(wasOn: true)
        lose(bench, light)
        bench.cameras.use()
        bench.wait(100)
        light.isOn = true
        bench.radio.move(light, inRange: true)
        bench.radio.delays.answering = 0.3
        for _ in 1...3000 where light.isOn { bench.wait(1) }
        #expect(!light.isOn)
        bench.app.change(light.warmthControl, to: 3000)
        bench.wait(5000)
        #expect(!light.isOn && !bench.commands(to: light).contains(Wire.on))
    }

    // REQ-LIGHT-RECONNECT.C2, DEC-RETURNING-LIGHT: a light kept off for calls that the user has switched on during one is
    // theirs: it comes on again after a loss, and is as it was once the call ends.
    @Test(arguments: [true, false]) func aLightKeptOffAndSwitchedOnDuringACall(wasOn: Bool) throws {
        let (bench, light) = try keptOff(wasOn: wasOn)
        bench.cameras.use()
        bench.wait(1000)
        bench.app.setSwitch(.light(light.id), on: true)
        bench.wait(500)
        lose(bench, light)
        bringBack(bench, light, isOn: false)
        #expect(light.isOn)
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(light.isOn == wasOn)
    }

    // DEC-RETURNING-LIGHT: moving a control without a rest holds up neither the light coming on again nor the values.
    @Test func draggingWhileALightIsToComeOnAgain() throws {
        let (bench, light, _) = try pair(true, true)
        bench.cameras.use()
        bench.wait(500)
        bench.app.change(light.brightnessControl, to: 75)
        bench.wait(200)
        lose(bench, light)
        light.loses = { $0 == Wire.on }
        bringBack(bench, light, isOn: false)
        bench.app.beginDrag(light.brightnessControl)
        for value in stride(from: 74, through: 20, by: -1) {
            if value == 50 { light.loses = nil }
            bench.app.change(light.brightnessControl, to: Double(value))
            bench.wait(20)
        }
        #expect(light.isOn && light.brightness ?? 100 < 30)
        bench.app.endDrag(light.brightnessControl)
        bench.wait(500)
        #expect(light.isOn && light.brightness == 20)
    }

    // DEC-RETURNING-LIGHT: the user switches a light off that is to come on again and has not confirmed it. That counts.
    @Test func aSwitchReplacesWhatWasToBeRestored() throws {
        let (bench, light, _) = try pair(true, true)
        bench.cameras.use()
        bench.wait(500)
        bench.app.change(light.brightnessControl, to: 75)
        bench.wait(200)
        light.loses = { $0 == Wire.on }
        lose(bench, light)
        bringBack(bench, light, isOn: false)
        bench.app.setSwitch(.light(light.id), on: false)
        bench.forget()
        light.loses = nil
        bench.wait(1000)
        #expect(!light.isOn)
        lose(bench, light)
        bringBack(bench, light, isOn: true)
        #expect(!light.isOn && !bench.commands(to: light).contains(Wire.on))
    }

    // DEC-RETURNING-LIGHT: a light missed first that it was to be off again in a call, and then its return. In the next call
    // the user takes it while it is still being asked. Nothing from the earlier call switches it.
    @Test func whatWasToBeRestoredDoesNotReachANewCall() throws {
        let (bench, light, _) = try pair(false, true)
        bench.cameras.use()
        bench.wait(500)
        bench.app.setSwitch(.light(light.id), on: false)
        bench.wait(500)
        lose(bench, light)
        light.loses = { $0 == Wire.off }
        bringBack(bench, light, isOn: true)
        #expect(light.isOn)
        bench.cameras.use(false)
        bench.wait(11_000)
        bench.radio.delays.answering = 0.3
        bench.cameras.use()
        bench.forget()
        bench.wait(100)
        bench.app.change(light.brightnessControl, to: 75)
        light.loses = nil
        bench.wait(3000)
        #expect(light.isOn && !bench.commands(to: light).contains(Wire.off))
    }

    // DEC-RETURNING-LIGHT: switching all lights during a call sets by hand also a light that is away, lit before or not. It
    // is switched so on its return and not lit for the call again. What the call had lit returns when it ends.
    @Test(arguments: [true, false]) func allLightsSwitchedDuringACall(wasLit: Bool) throws {
        let (bench, _, away) = try pair(true, true)
        if !wasLit { lose(bench, away) }
        bench.cameras.use()
        bench.wait(500)
        if wasLit { lose(bench, away) }
        bench.app.setSwitch(.all, on: false)
        bench.wait(200)
        bench.forget()
        bringBack(bench, away, isOn: true)
        #expect(!away.isOn && bench.commands(to: away) == [Wire.off])
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(away.isOn == wasLit)
    }

    // DEC-RETURNING-LIGHT: a call lights a light with a switch that is not confirmed, and returns it to what the user had
    // switched, with the values shown before.
    @Test(arguments: [true, false], [true, false]) func aCallStartsOnAnUnconfirmedSwitch(on: Bool, isAway: Bool) throws {
        let (bench, light, _) = try pair(!on, !on)
        if isAway { lose(bench, light) } else { light.loses = { $0 == (on ? Wire.on : Wire.off) } }
        bench.app.setSwitch(.all, on: on)
        bench.wait(200)
        bench.cameras.use()
        light.loses = nil
        if isAway {
            bench.wait(1000)
            bench.forget()
            bringBack(bench, light, isOn: !on)
            #expect(bench.commands(to: light) == [Wire.on, callWhite])
        }
        bench.wait(3000)
        #expect(light.isOn && light.brightness == 30 && bench.row(light)?.power.isOn == true)
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(light.isOn == on && bench.slider(light.brightnessControl)?.valueText == "20%")
        bench.forget()
        bench.wait(10_000)
        #expect(!bench.hasSentCommands)
    }

    // DEC-RETURNING-LIGHT: a light in reach that missed a switch is not sent it again once a call asks how the light is. The
    // call lights it next.
    @Test func anUnconfirmedSwitchWaitsWhileACallAsks() throws {
        let (bench, light, _) = try pair(true, true)
        light.loses = { $0 == Wire.off }
        bench.app.setSwitch(.light(light.id), on: false)
        bench.wait(100)
        light.loses = nil
        light.answersPower = false
        bench.cameras.use()
        bench.forget()
        bench.wait(1000)
        #expect(light.isOn && Set(bench.commands(to: light)) == [Wire.on, callWhite])
    }

    // REQ-LIGHT-RECONNECT.C2, DEC-RETURNING-LIGHT: a light switched off and on again in a call, and lost at any moment after
    // that, was on when it was lost. It comes back off and is switched on.
    @Test func aLightIsLostAfterTwoSwitchesInACall() throws {
        for moment in stride(from: 0, through: 800, by: 40) {
            let (bench, light) = try asked(true, answering: 0.5, isInCall: true)
            bench.app.setSwitch(.light(light.id), on: false)
            bench.wait(300)
            bench.app.setSwitch(.light(light.id), on: true)
            bench.wait(moment)
            lose(bench, light)
            bringBack(bench, light, isOn: false)
            bench.wait(1500)
            #expect(light.isOn && bench.row(light)?.power.isOn == true, "lost after \(moment) ms")
        }
    }

    enum Ended: CaseIterable { case byDimming, byAutomaticOff }

    // DEC-LIGHT-STATE-SHOWN: a very slow light still owes its answers to a call when the user dims it or switches automatic
    // lighting off. Switched off and on again after that, it is shown on throughout.
    @Test(arguments: Ended.allCases) func twoSwitchesAfterWhatACallAsked(ended: Ended) throws {
        for end in stride(from: 500, through: 1100, by: 50) {
            for (pause, gap) in [50, 150, 300, 450, 600].flatMap({ pause in [100, 200, 300].map { (pause, $0) } }) {
                let (bench, light, _) = try pair(true, true)
                bench.radio.delays.answering = 1.5
                bench.cameras.use()
                bench.wait(end)
                switch ended {
                case .byDimming: bench.app.change(light.brightnessControl, to: 45)
                case .byAutomaticOff: bench.app.setAutomatic(false)
                }
                bench.wait(pause)
                bench.app.setSwitch(.light(light.id), on: false)
                bench.wait(gap)
                bench.app.setSwitch(.light(light.id), on: true)
                var wasShownOff = false
                for _ in 1...150 {
                    bench.wait(20)
                    if bench.row(light)?.power.isOn != true { wasShownOff = true }
                }
                #expect(!wasShownOff && light.isOn, "\(end) ms, \(pause) ms, \(gap) ms")
            }
        }
    }

    // DEC-RETURNING-LIGHT: once automatic lighting is switched off, a light that was lit for the call is like any other.
    @Test(arguments: [true, false], [true, false]) func aLightComesBackAfterAutomaticIsSwitchedOff(isOn: Bool, isSet: Bool) throws {
        let (bench, light, _) = try pair(true, true)
        bench.cameras.use()
        bench.wait(500)
        if isSet { bench.app.change(light.brightnessControl, to: 75) }
        bench.wait(200)
        lose(bench, light)
        bench.app.setAutomatic(false)
        bench.forget()
        bringBack(bench, light, isOn: isOn)
        #expect(light.isOn == isOn)
        #expect(bench.commands(to: light) == (!isOn ? [] : isSet ? [Wire.white(75, 5600)] : [callWhite]))
    }

    enum Switched: CaseIterable { case never, duringTheCall, afterwards }

    // REQ-CALL-LIGHTS-RETURN.C1, DEC-RETURNING-LIGHT: a light that is away when the call ends gets its return and nothing
    // else, also if all lights were switched during the call. If they were switched after it, that counts instead.
    @Test(arguments: Switched.allCases) func aLightStillOwedItsReturn(switched: Switched) throws {
        let (bench, light, _) = try pair(true, true)
        bench.cameras.use()
        bench.wait(500)
        lose(bench, light)
        if switched == .duringTheCall { bench.app.setSwitch(.all, on: false) }
        bench.wait(200)
        bench.cameras.use(false)
        bench.wait(11_000)
        if switched == .afterwards { bench.app.setSwitch(.all, on: false) }
        bench.forget()
        bringBack(bench, light, isOn: true)
        #expect(bench.commands(to: light) == (switched == .afterwards ? [Wire.off] : [Wire.on, lowWhite]))
    }

    // DEC-RETURNING-LIGHT: a switch during the call that the light in reach never confirmed gives way to its return as soon
    // as that is due. One made after the camera stopped is the user's last word and goes on. Neither is left over for the
    // next time the light comes back.
    @Test(arguments: [true, false]) func anUnconfirmedSwitchWhenTheCallEnds(inHold: Bool) throws {
        let (bench, light, _) = try pair(true, true)
        bench.cameras.use()
        bench.wait(500)
        light.loses = { $0 == Wire.off || $0 == Wire.on }
        if !inHold { bench.app.setSwitch(.light(light.id), on: false) }
        bench.cameras.use(false)
        bench.wait(5000)
        if inHold { bench.app.setSwitch(.light(light.id), on: false) }
        bench.wait(4990)
        bench.forget()
        bench.wait(1000)
        light.loses = nil
        bench.wait(1000)
        #expect(light.isOn == !inHold)
        #expect(bench.commands(to: light).contains(Wire.off) == inHold)
        #expect(bench.commands(to: light).contains(Wire.on) == !inHold)
        #expect(bench.row(light)?.power.isOn == light.isOn)
        lose(bench, light)
        bench.forget()
        bringBack(bench, light, isOn: true)
        #expect(light.isOn && bench.commands(to: light) == [inHold ? callWhite : lowWhite])
    }

    enum Turn: CaseIterable { case starts, ends }

    // DEC-RETURNING-LIGHT: a call that starts or ends while a light is coming back, until it first answers, switches it
    // once, and not there and back, also if all lights were switched while it was away.
    @Test(arguments: Turn.allCases) func aReturnSwitchesALightOnlyOnce(turn: Turn) throws {
        for moment in stride(from: 0, through: 540, by: 20) {
            let (bench, light, _) = try pair(true, true)
            bench.radio.delays = .lifelike
            bench.app.setSwitch(.light(light.id), on: false)
            bench.wait(1000)
            if turn == .ends {
                bench.cameras.use()
                bench.wait(1000)
                #expect(light.isOn)
            }
            lose(bench, light)
            if turn == .starts { bench.app.setSwitch(.all, on: false) }
            bench.wait(20_000)
            if turn == .ends {
                bench.cameras.use(false)
                bench.wait(10_000 - moment)
            }
            bench.forget()
            light.isOn = true
            bench.radio.move(light, inRange: true)
            bench.wait(moment)
            if turn == .starts { bench.cameras.use() }
            bench.wait(3000)
            let powers = bench.commands(to: light).filter { $0 == Wire.on || $0 == Wire.off }
            #expect(powers == [turn == .starts ? Wire.on : Wire.off], "at \(moment) ms")
            #expect(light.isOn == (turn == .starts))
        }
    }
}
