import Foundation
@testable import HalfstopCore
import Testing

@MainActor struct CallTests {
    private static let callWhite = Wire.white(30, 5600)

    /// Two lights, one on and one off, each with a white of its own, and the panel open.
    private func pair(delays: SimulatedRadio.Delays = .init()) throws -> (Bench, on: SimulatedLight, off: SimulatedLight) {
        let on = SimulatedLight("1", isOn: true), off = SimulatedLight("2")
        let bench = try Bench.controlling([on, off], settings: [LightSetting(brightness: 80, kelvin: 3200),
                                                                    LightSetting(brightness: 10, kelvin: 4400)])
        bench.radio.delays = delays
        return (bench, on, off)
    }

    /// The application opened again with what the first one had kept when it ended without warning.
    private func reopen(_ bench: Bench, _ lights: [SimulatedLight], _ cameras: [Camera]) throws -> Bench {
        let lights = lights.map { SimulatedLight($0.id.value, isOn: $0.isOn) }
        return try Bench(lights, store: MemoryStore(bench.store.bytes), cameras: SimulatedCameras(cameras))
    }

    private func inUse(_ camera: Camera) -> Camera { Camera(id: camera.id, name: camera.name, isInUse: true) }

    // MARK: A call starts

    // REQ-CALL-LIGHTS-ON.C5, REQ-LOOK-COMFORT.C6: lights on and off are asked, then lit at 30% and 5600 K, within two
    // seconds also when the change was not announced. A light never gets a white while it is off.
    @Test(arguments: [true, false]) func everyLightIsLitInTime(announces: Bool) throws {
        let (bench, on, off) = try pair(delays: .lifelike)
        bench.cameras.announces = announces
        bench.wait(1)
        bench.cameras.use()
        bench.wait(2000)
        for light in [on, off] {
            #expect(light.isOn)
            #expect(light.output == .white(brightness: 30, kelvin: 5600, tint: 0))
            #expect(bench.bytes(to: light) == [Wire.question, Wire.on, Self.callWhite, Wire.question])
            #expect(light.outputsWhileOff == 0)
            #expect(bench.slider(light.brightnessControl)?.valueText == "30%")
        }
        bench.forget()
        bench.wait(60_000)
        #expect(!bench.hasSentCommands)
    }

    // REQ-CALL-LIGHTS-RETURN.C1: the light was switched at the light itself. Its answer counts for half a second, then
    // the last one does.
    @Test(arguments: [(0.499, false), (0.5, true)]) func aLightIsAskedBeforeItIsLit(answering: Double, endsOn: Bool) throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light])
        light.isOn = false
        bench.radio.delays.answering = answering
        bench.cameras.use()
        bench.wait(498)
        #expect(!light.isOn)
        bench.wait(2)
        #expect(light.isOn)
        bench.radio.delays.answering = 0
        bench.wait(1000)
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(light.isOn == endsOn)
    }

    // REQ-CALL-LIGHTS-ON.C7: an unreachable light holds back no other, is lit when it is reached, and returns. One that
    // is reached only after the call was never lit and is left alone.
    @Test(arguments: [true, false]) func aLightThatIsAwayJoinsLater(comesInTime: Bool) throws {
        let (bench, here, away) = try pair()
        bench.radio.move(away, inRange: false)
        bench.wait(10)
        bench.cameras.use()
        bench.wait(200)
        #expect(here.brightness == 30)
        #expect(bench.bytes(to: away).isEmpty)
        if comesInTime {
            bench.radio.move(away, inRange: true)
            bench.wait(1200)
            #expect(away.isOn && away.brightness == 30)
        }
        bench.cameras.use(false)
        bench.wait(12_000)
        bench.radio.move(away, inRange: true)
        bench.wait(5000)
        #expect(!away.isOn)
        #expect(bench.bytes(to: away).contains(Wire.off) == comesInTime)
    }

    enum Touch: CaseIterable { case switching, sliding, holding }

    // REQ-CALL-LIGHTS-RETURN.C1: a light that the user sets or holds before the call has lit it is theirs throughout.
    @Test(arguments: Touch.allCases) func aLightTheUserTakesFirstIsLeftToThem(touch: Touch) throws {
        let (bench, light, other) = try pair()
        bench.radio.delays.answering = 0.3
        if touch == .holding { bench.app.beginDrag(light.brightnessControl) }
        bench.cameras.use()
        bench.wait(100)
        switch touch {
        case .switching: bench.app.setSwitch(.light(light.id), on: false)
        case .sliding: bench.app.change(light.brightnessControl, to: 55)
        case .holding: break
        }
        bench.wait(1500)
        bench.app.endDrag(light.brightnessControl)
        #expect(other.brightness == 30)
        #expect(!bench.bytes(to: light).contains(Self.callWhite))
        bench.radio.move(light, inRange: false)
        bench.wait(100)
        bench.radio.move(light, inRange: true)
        bench.wait(2000)
        bench.forget()
        bench.cameras.use(false)
        bench.wait(15_000)
        #expect(bench.commands(to: light).isEmpty)
        #expect(light.isOn == (touch != .switching))
        #expect(!other.isOn)
    }

    // REQ-CALL-LIGHTS-RETURN.C1: the control for all lights, held when a call starts, holds each of them.
    @Test func holdingAllLightsKeepsThemAll() throws {
        let (bench, on, off) = try pair()
        bench.app.beginDrag(ControlID(.all, .brightness))
        bench.cameras.use()
        bench.wait(1000)
        bench.app.endDrag(ControlID(.all, .brightness))
        bench.wait(1000)
        for light in [on, off] { #expect(bench.bytes(to: light).allSatisfy { $0 == Wire.question }) }
    }

    // REQ-CALL-LIGHTS-ON.C5: a light added during a call is for the next one, also the first light. The others are lit,
    // also when the camera had come into use unnoticed just before.
    @Test(arguments: [true, false]) func aLightAddedDuringACallWaitsForTheNext(isFirst: Bool) throws {
        let old = SimulatedLight("1"), new = SimulatedLight("2")
        let bench = try Bench([old, new], added: isFirst ? [] : [ManagedLight(id: old.id, name: "A")])
        bench.app.panelOpened()
        bench.app.perform(.addLight)
        bench.wait(100)
        bench.cameras.announces = false
        bench.cameras.use()
        bench.app.perform(.add(new.id))
        bench.wait(3000)
        #expect(!new.isOn)
        #expect(old.isOn == !isFirst)
        #expect((bench.panel.calls?.onForCall != nil) == !isFirst)
        bench.cameras.use(false)
        bench.wait(15_000)
        #expect(!old.isOn && !new.isOn)
        bench.cameras.use()
        bench.wait(2000)
        #expect(new.isOn)
    }

    enum Start: CaseIterable { case opening, waking, switchingOn, selecting }

    // REQ-CALL-LIGHTS-ON.C5: each of these starts a call if a selected camera is then in use.
    @Test(arguments: Start.allCases) func whatElseStartsACall(start: Start) throws {
        let light = SimulatedLight("1")
        let bench = try Bench([light], added: [ManagedLight(id: light.id, name: "A")],
                              cameras: SimulatedCameras([start == .opening ? inUse(.builtIn) : .builtIn]))
        bench.wait(100)
        switch start {
        case .opening: break
        case .waking: bench.app.prepareToSleep {}
        case .switchingOn: bench.app.setAutomatic(false)
        case .selecting: bench.app.select(Camera.builtIn.id, false)
        }
        if start != .opening {
            bench.cameras.use()
            bench.wait(5000)
            #expect(!light.isOn)
        }
        switch start {
        case .opening: break
        case .waking: bench.app.woke()
        case .switchingOn: bench.app.setAutomatic(true)
        case .selecting: bench.app.select(Camera.builtIn.id, true)
        }
        bench.wait(200)
        #expect(light.isOn && light.brightness == 30)
    }

    // REQ-CALL-LIGHTS-ON.C4, .C5: while automatic lighting is off no call is followed, so a light set by hand or added then
    // takes part in the one that starts on switching it on.
    @Test func whatHappenedWhileSwitchedOffDoesNotCount() throws {
        let old = SimulatedLight("1"), new = SimulatedLight("2")
        let bench = try Bench([old, new], added: [ManagedLight(id: old.id, name: "A")])
        bench.app.panelOpened()
        bench.app.perform(.addLight)
        bench.wait(100)
        bench.app.setAutomatic(false)
        bench.cameras.use()
        bench.wait(100)
        bench.app.perform(.add(new.id))
        bench.wait(100)
        bench.app.change(old.brightnessControl, to: 55)
        bench.wait(100)
        bench.app.setAutomatic(true)
        bench.wait(1000)
        #expect(old.isOn && old.brightness == 30)
        #expect(new.isOn && new.brightness == 30)
    }

    // REQ-CALL-LIGHTS-ON.C2, .C3, .C4: nothing changes while automatic lighting is off or for a camera that was left out.
    // Any other camera counts, also one connected later. Both choices survive a restart.
    @Test func whatTheUserLeavesOutStartsNoCall() throws {
        let (first, on, off) = try pair()
        first.app.select(Camera.builtIn.id, false)
        let bench = try reopen(first, [on, off], [.builtIn])
        bench.app.panelOpened()
        bench.wait(100)
        bench.cameras.use()
        bench.wait(15_000)
        #expect(bench.sent.allSatisfy { $0.bytes == Wire.question })
        #expect(bench.panel.calls?.cameras.map(\.isSelected) == [false])
        bench.cameras.list.append(inUse(.external))
        bench.wait(200)
        #expect(bench.sent.contains { $0.bytes == Self.callWhite })

        first.app.setAutomatic(false)
        let other = try reopen(first, [on, off], [.external])
        other.wait(100)
        #expect(other.panel.calls?.isAutomatic == false)
        other.cameras.use()
        other.wait(15_000)
        #expect(other.sent.allSatisfy { $0.bytes == Wire.question })
    }

    // REQ-CALL-LIGHTS-ON.C5: an "on" that is lost on the way is sent again, spaced, until the user takes the light.
    @Test(arguments: [true, false]) func lightingIsTriedAgain(userTakesIt: Bool) throws {
        let light = SimulatedLight("1")
        let bench = try Bench.controlling([light])
        light.loses = { $0 == Wire.on }
        bench.cameras.use()
        bench.wait(1000)
        #expect((2...3).contains(bench.bytes(to: light).count { $0 == Wire.on }))
        if userTakesIt { bench.app.setSwitch(.light(light.id), on: false) }
        light.loses = nil
        bench.wait(1000)
        #expect(light.isOn == !userTakesIt)
        let times = bench.sent.map(\.at)
        #expect(zip(times, times.dropFirst()).allSatisfy { $1 - $0 >= 60 })
    }

    // REQ-CALL-LIGHTS-RETURN.C1: a light still being put back after a flash is lit when that is over, and what is noted
    // is how it was before the flash.
    @Test(arguments: [true, false]) func aFlashedLightIsLitAfterwards(wasOn: Bool) throws {
        let light = SimulatedLight("1", isOn: wasOn)
        let bench = try Bench.adding([light])
        bench.app.perform(.flash(light.id))
        bench.wait(300)
        light.answersPower = false
        bench.app.perform(.add(light.id))
        bench.wait(100)
        bench.cameras.use()
        bench.wait(3000)
        #expect(!bench.bytes(to: light).contains(Self.callWhite))
        light.answersPower = true
        bench.wait(3000)
        #expect(light.isOn && light.brightness == 30)
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(light.isOn == wasOn)
    }

    // MARK: During a call

    // REQ-CALL-LIGHTS-RETURN.C1, .C6, REQ-LIGHT-RECONNECT.C2: what the user sets stays until the end, whatever happens
    // meanwhile, and a light they did not touch is lit again. Both come on again after a power cut, and both return.
    @Test func theUsersLightStaysTheirsDuringTheCall() throws {
        let (bench, touched, untouched) = try pair()
        bench.cameras.use()
        bench.wait(500)
        bench.app.change(touched.brightnessControl, to: 60)
        bench.wait(100)
        for light in [touched, untouched] {
            bench.radio.move(light, inRange: false)
            bench.wait(100)
            light.isOn = false
            bench.radio.move(light, inRange: true)
            bench.wait(2000)
        }
        #expect(touched.isOn && touched.output == .white(brightness: 60, kelvin: 5600, tint: 0))
        #expect(untouched.isOn && untouched.brightness == 30)
        bench.forget()
        bench.app.setAutomatic(false)
        bench.app.setAutomatic(true)
        bench.wait(2000)
        #expect(bench.commands(to: touched).isEmpty)
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(touched.isOn && touched.output == .white(brightness: 80, kelvin: 3200, tint: 0))
        #expect(!untouched.isOn)
    }

    // REQ-CALL-LIGHTS-RETURN.C6: switching off changes no light at once and lights none until it is switched on again.
    // The lights return all the same.
    @Test(arguments: [true, false]) func automaticLightingSwitchedOffDuringACall(andOnAgain: Bool) throws {
        let (bench, here, away) = try pair()
        bench.radio.move(away, inRange: false)
        bench.wait(10)
        bench.cameras.use()
        bench.wait(1000)
        bench.forget()
        bench.app.setAutomatic(false)
        bench.radio.move(away, inRange: true)
        bench.wait(5000)
        #expect(bench.sent.allSatisfy { $0.bytes == Wire.question })
        #expect(here.brightness == 30)
        #expect(bench.panel.calls?.onForCall != nil)
        if andOnAgain {
            bench.app.setAutomatic(true)
            bench.wait(1000)
        }
        #expect(away.isOn == andOnAgain)
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(here.brightness == 80 && here.isOn)
        #expect(!away.isOn)
        #expect(bench.panel.calls?.onForCall == nil)
    }

    // REQ-CALL-LIGHTS-RETURN.C6: switched off while a light has not confirmed yet, or is still being asked.
    @Test(arguments: [200, 20]) func automaticLightingSwitchedOffWhileLighting(after: Int) throws {
        let light = SimulatedLight("1")
        let bench = try Bench.controlling([light])
        light.loses = { $0 == Wire.on }
        bench.radio.delays.answering = 0.05
        bench.cameras.use()
        bench.wait(after)
        bench.app.setAutomatic(false)
        light.loses = nil
        bench.wait(5000)
        #expect(!light.isOn)
    }

    enum Cut: CaseIterable { case switchingOff, leaving, holding }

    // REQ-CALL-LIGHTS-RETURN.C6, .C5, .C1: the light has answered, and the first command still waits for its turn. It is
    // not sent any more, the panel shows the light as it is, and nothing is owed: what the user then sets stays. Switched
    // on again, the light is lit.
    @Test(arguments: Cut.allCases, [(answering: 0.05, at: 55), (answering: 0, at: 10)])
    func cutShortBeforeTheFirstCommand(cut: Cut, time: (answering: Double, at: Int)) throws {
        let (bench, on, off) = try pair()
        bench.radio.delays.answering = time.answering
        bench.cameras.use()
        bench.wait(time.at)
        var isDone = false
        switch cut {
        case .switchingOff: bench.app.setAutomatic(false)
        case .leaving: bench.app.prepareToSleep { isDone = true }
        case .holding: bench.app.beginDrag(ControlID(.all, .brightness))
        }
        bench.wait(1000)
        bench.app.endDrag(ControlID(.all, .brightness))
        #expect(bench.sent.allSatisfy { $0.bytes == Wire.question })
        #expect(isDone == (cut == .leaving))
        #expect(bench.row(on)?.power.isOn == true && bench.row(off)?.power.isOn == false)
        #expect(bench.slider(on.brightnessControl)?.valueText == "80%")
        #expect(bench.panel.calls?.onForCall == nil)
        if cut == .switchingOff {
            bench.app.change(on.brightnessControl, to: 55)
            bench.app.setAutomatic(true)
            bench.wait(1000)
            #expect(off.isOn && off.brightness == 30)
        }
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(on.isOn && on.brightness == (cut == .switchingOff ? 55 : nil))
        #expect(!off.isOn)
    }

    // REQ-CALL-LIGHTS-RETURN.C6: switched off between the power and the white command. What was sent stays and is given
    // back, and the white does not follow.
    @Test func automaticLightingSwitchedOffBeforeTheWhite() throws {
        let (bench, on, off) = try pair()
        bench.cameras.use()
        bench.wait(90)
        #expect(off.isOn)
        bench.app.setAutomatic(false)
        bench.wait(5000)
        for light in [on, off] { #expect(bench.commands(to: light) == [Wire.on]) }
        #expect(bench.row(off)?.power.isOn == true)
        #expect(bench.slider(on.brightnessControl)?.valueText == "80%")
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(on.isOn && on.brightness == 80)
        #expect(!off.isOn)
    }

    // REQ-CALL-LIGHTS-RETURN.C6, .C1: what the user set just before the call still waits when the light is to be lit. It is
    // sent, whether the call then goes on or automatic lighting is switched off, and the light returns to it.
    @Test(arguments: [true, false]) func whatTheUserSetJustBeforeACallIsSent(goesOn: Bool) throws {
        let (bench, light, _) = try pair()
        bench.app.change(light.brightnessControl, to: 50)
        bench.app.change(light.brightnessControl, to: 55)
        bench.cameras.use()
        bench.wait(70)
        if !goesOn { bench.app.setAutomatic(false) }
        bench.wait(1000)
        #expect(bench.bytes(to: light).contains(Wire.white(55, 3200)))
        #expect(light.brightness == (goesOn ? 30 : 55))
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(light.output == .white(brightness: 55, kelvin: 3200, tint: 0))
    }

    // REQ-CALL-LIGHTS-RETURN.C1: what the user sets just after a dark light was lit, which has not said yet that it is
    // on, is sent, before the white of the call as after it.
    @Test(arguments: [90, 130]) func whatTheUserSetsJustAfterALightIsLitIsSent(at: Int) throws {
        let (bench, _, light) = try pair()
        bench.cameras.use()
        bench.wait(at)
        #expect(bench.bytes(to: light).last == (at == 90 ? Wire.on : Self.callWhite))
        bench.app.change(light.brightnessControl, to: 45)
        bench.wait(1000)
        #expect(light.isOn && light.brightness == 45)
    }

    // REQ-CALL-LIGHTS-RETURN.C1: a light that the user sets while the command to switch it off still waits stays on.
    @Test func aLightSetJustBeforeItIsSwitchedOff() throws {
        let light = SimulatedLight("1")
        let bench = try Bench.controlling([light])
        bench.cameras.use()
        bench.wait(1000)
        bench.cameras.use(false)
        bench.app.panelClosed()
        bench.wait(9_980)
        bench.app.panelOpened()
        bench.wait(40)
        bench.app.change(light.brightnessControl, to: 45)
        bench.wait(2000)
        #expect(light.isOn && light.brightness == 45)
        #expect(!bench.bytes(to: light).contains(Wire.off))
    }

    enum Stop: CaseIterable { case closing, deselecting, unplugging }

    // REQ-CALL-LIGHTS-RETURN.C4, .C2: the hold starts when the last selected camera stops. A camera that is back by its
    // last moment, even unannounced, leaves the lights alone. Otherwise they have returned within two seconds after it.
    @Test(arguments: Stop.allCases, [9.999, 10, nil]) func theHold(stop: Stop, backAfter: Double?) throws {
        let (bench, on, off) = try pair()
        bench.radio.delays = .lifelike
        bench.cameras.use()
        bench.wait(2500)
        bench.forget()
        if let backAfter {
            _ = bench.clock.after(backAfter) { bench.cameras.use(true, bench.cameras.list.count - 1) }
        }
        switch stop {
        case .closing: bench.cameras.use(false)
        case .deselecting: bench.app.select(Camera.builtIn.id, false)
        case .unplugging: bench.cameras.list.removeFirst()
        }
        bench.cameras.announces = false
        bench.wait(9_999)
        #expect(!bench.hasSentCommands)
        bench.wait(1)
        #expect(bench.hasSentCommands == (backAfter == nil))
        bench.wait(2000)
        if backAfter != nil {
            #expect(!bench.hasSentCommands)
        } else {
            #expect(on.isOn && on.output == .white(brightness: 80, kelvin: 3200, tint: 0))
            #expect(!off.isOn)
        }
    }

    // MARK: A call ends

    // REQ-CALL-LIGHTS-RETURN.C1, .C2: what was on gets its values back before it is asked, what was off is switched off
    // and shows its old values, which it takes when next switched on. Values that were never known stay.
    @Test(arguments: [true, false], [LightSetting(brightness: 80, kelvin: 3200), nil])
    func aLightReturnsToWhatItWas(wasOn: Bool, setting: LightSetting?) throws {
        let light = SimulatedLight("1", isOn: wasOn)
        let bench = try Bench.controlling([light], settings: [setting])
        bench.cameras.use()
        bench.wait(1000)
        bench.cameras.use(false)
        bench.wait(9_990)
        bench.forget()
        bench.wait(1000)
        let values = setting.map { [Wire.white($0.brightness, $0.kelvin)] } ?? []
        #expect(bench.bytes(to: light) == (wasOn ? [Wire.on] + values : [Wire.off]) + [Wire.question])
        #expect(light.isOn == wasOn)
        #expect(bench.row(light)?.sliders.map(\.valueText) == (setting == nil ? ["30%", "5600 K", "Neutral"] : ["80%", "3200 K", "Neutral"]))
        if !wasOn {
            bench.app.setSwitch(.light(light.id), on: true)
            bench.wait(200)
            #expect(light.brightness == setting?.brightness ?? 30)
        }
    }

    // REQ-CALL-LIGHTS-RETURN.C1, DEC-LIGHTS-BORROWED-FOR-CALL: white with its tint, and colour, come back whole, with the
    // other of the two that the light remembers, whatever the user chose during the call, also if the application was
    // opened again meanwhile. The colour that they find during the call is the light's own.
    @Test(arguments: [true, false], [true, false]) func whiteAndColourComeBackWhole(wasOn: Bool, restarts: Bool) throws {
        let white = LightSetting(brightness: 20, kelvin: 4000, tint: -10, hue: 240, strength: 90)
        let colour = LightSetting(brightness: 60, kelvin: 3000, tint: 5, hue: 120, strength: 80, mode: .colour)
        var lights = [SimulatedLight("1", isOn: wasOn), SimulatedLight("2", isOn: wasOn)]
        var bench = try Bench.controlling(lights, settings: [white, colour])
        let before = bench.panel.lights
        bench.cameras.use()
        bench.wait(1000)
        for light in lights {
            #expect(light.output == .white(brightness: 30, kelvin: 5600, tint: 0))
            #expect(bench.row(light)?.choice.chosen == .white)
            #expect(bench.row(light)?.sliders.map(\.valueText) == ["30%", "5600 K", "Neutral"])
        }
        bench.app.choose(.light(lights[1].id), .colour)
        bench.wait(100)
        #expect(lights[1].output == .colour(brightness: 30, hue: 120, strength: 80))
        bench.app.change(lights[1].hueControl, to: 300)
        bench.wait(100)
        if restarts {
            lights = lights.map { SimulatedLight($0.id.value, isOn: $0.isOn) }
            bench = try Bench(lights, store: MemoryStore(bench.store.bytes), cameras: SimulatedCameras([inUse(.builtIn)]))
            bench.app.panelOpened()
            bench.wait(1000)
        }
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(bench.panel.lights == before)
        #expect(lights.map(\.isOn) == [wasOn, wasOn])
        bench.app.setSwitch(.all, on: true)
        bench.wait(200)
        #expect(lights[0].output == .white(brightness: 20, kelvin: 4000, tint: -10))
        #expect(lights[1].output == .colour(brightness: 60, hue: 120, strength: 80))
        bench.app.choose(.light(lights[0].id), .colour)
        bench.app.choose(.light(lights[1].id), .white)
        bench.wait(200)
        #expect(lights[0].output == .colour(brightness: 20, hue: 240, strength: 90))
        #expect(lights[1].output == .white(brightness: 60, kelvin: 3000, tint: 5))
    }

    // REQ-CALL-LIGHTS-RETURN.C1, REQ-LIGHT-MANUAL-CONTROL.C4: lights dimmed together, also to nothing, keep their exact
    // proportion across a call, whatever the user did to all of them during it, and across a restart.
    @Test(arguments: [50, 7, 0], [true, false]) func theProportionSurvivesACall(dimmedTo: Int, restarts: Bool) throws {
        let all = ControlID(.all, .brightness)
        var lights = ["1", "2", "3"].map { SimulatedLight($0, isOn: true) }
        var bench = try Bench.controlling(lights, settings: [83, 37, 1].map { LightSetting(brightness: $0) })
        bench.app.change(all, to: Double(dimmedTo))
        bench.wait(200)
        let before = bench.levels
        bench.cameras.use()
        bench.wait(1000)
        #expect(bench.levels == ["30%", "30%", "30%"])
        bench.app.change(lights[1].brightnessControl, to: 90)
        bench.app.change(all, to: 45)
        bench.wait(200)
        if restarts {
            lights = lights.map { SimulatedLight($0.id.value, isOn: true) }
            bench = try Bench(lights, store: MemoryStore(bench.store.bytes), cameras: SimulatedCameras([inUse(.builtIn)]))
            bench.app.panelOpened()
            bench.wait(1000)
        }
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(bench.levels == before)
        #expect(lights.map(\.brightness).first == dimmedTo)
        bench.app.change(all, to: 83)
        bench.wait(200)
        #expect(lights.map(\.brightness) == [83, 37, 1])
    }

    // REQ-LIGHT-MANUAL-CONTROL.C4: one light returns to 0 while the other stays as the user set it after the camera
    // stopped. As the panel shows one at 0 and one not, the one at 0 stays there.
    @Test func aLightThatReturnsToNothingStaysThere() throws {
        let all = ControlID(.all, .brightness)
        let kept = SimulatedLight("1", isOn: true), dark = SimulatedLight("2", isOn: true)
        let bench = try Bench.controlling([kept, dark], settings: [LightSetting(brightness: 80), LightSetting(brightness: 40)])
        bench.app.change(all, to: 0)
        bench.cameras.use()
        bench.wait(1000)
        bench.app.change(all, to: 50)  // so that an exact level is known for the one that stays
        bench.wait(100)
        bench.cameras.use(false)
        bench.app.change(kept.hueControl, to: 200)
        bench.app.change(kept.warmthControl, to: 5000)
        bench.wait(12_000)
        #expect(bench.levels == ["50%", "0%"])
        bench.app.change(all, to: 100)
        bench.wait(200)
        #expect(bench.levels == ["100%", "0%"])
        #expect(kept.brightness == 100 && dark.brightness == 0)
    }

    enum Together: CaseIterable { case choosing, matching, dimming }

    // REQ-CALL-LIGHTS-RETURN.C1: white or colour, Match and the brightness for all count as set by hand like any other
    // control, also for a light that they leave as it was.
    @Test(arguments: Together.allCases) func settingLightsTogetherIsSettingThemByHand(together: Together) throws {
        let (bench, on, off) = try pair()
        bench.cameras.use()
        bench.wait(1000)
        bench.app.change(on.brightnessControl, to: 60)
        bench.cameras.use(false)
        bench.wait(1000)
        switch together {
        case .choosing: bench.app.choose(.all, .colour)
        case .matching: bench.app.perform(.match)
        case .dimming: bench.app.change(ControlID(.all, .brightness), to: 20)
        }
        bench.wait(200)
        bench.forget()
        bench.wait(15_000)
        #expect(!bench.hasSentCommands)
        #expect(on.isOn && off.isOn)
        #expect(bench.levels == (together == .choosing ? ["60%", "30%"] : together == .matching ? ["60%", "60%"] : ["20%", "10%"]))
    }

    // REQ-CALL-LIGHTS-RETURN.C1: a choice that cuts a return short hands the light what the panel shows, also where that
    // is what the light was to get back.
    @Test func aChoiceThatCutsAReturnShort() throws {
        let (bench, light, _) = try pair()
        bench.cameras.use()
        bench.wait(1000)
        bench.cameras.use(false)
        bench.wait(10_030)
        #expect(light.brightness == 30)
        bench.app.choose(.light(light.id), .white)
        bench.wait(2000)
        #expect(light.output == .white(brightness: 80, kelvin: 3200, tint: 0))
        #expect(bench.slider(light.brightnessControl)?.valueText == "80%")
    }

    // REQ-LIGHT-MANUAL-CONTROL.C4: a choice that changes nothing shown, made after the light was switched on for the call
    // and before it has its white, still gives the light what the panel shows, also where automatic lighting is switched
    // off in between.
    @Test(arguments: [true, false]) func aChoiceBeforeTheWhiteOfTheCall(switchesOff: Bool) throws {
        let (bench, _, light) = try pair()
        bench.app.choose(.all, .white)
        bench.app.change(ControlID(.light(LightID("1")), .brightness), to: 5)
        bench.wait(1000)
        bench.forget()
        bench.cameras.use()
        while !light.isOn { bench.wait(1) }
        bench.wait(20)
        #expect(!bench.bytes(to: light).contains(Self.callWhite))
        if switchesOff {
            bench.app.setAutomatic(false)
            bench.wait(60_000)
        }
        bench.app.perform(.match)
        bench.wait(5000)
        #expect(bench.slider(light.brightnessControl)?.valueText == "10%")
        #expect(light.output == .white(brightness: 10, kelvin: 4400, tint: 0))
    }

    // REQ-LIGHT-MANUAL-CONTROL.C4: a light has missed its return from an earlier call when a new one starts, which does not
    // light it. A choice that changes nothing shown gives it what the panel shows, and not the white of the earlier call.
    @Test func aChoiceForALightOwedItsReturnInANewCall() throws {
        let (bench, light, _) = try pair()
        bench.cameras.use()
        bench.wait(1000)
        bench.cameras.use(false)
        bench.wait(9_900)
        light.loses = { _ in true }
        bench.wait(300)
        bench.cameras.use()
        bench.wait(100)
        bench.app.setAutomatic(false)
        light.loses = nil
        bench.wait(5000)
        #expect(light.brightness == 30 && bench.slider(light.brightnessControl)?.valueText == "80%")
        bench.app.choose(.light(light.id), .white)
        bench.wait(1000)
        #expect(light.output == .white(brightness: 80, kelvin: 3200, tint: 0))
        bench.forget()
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(bench.commands(to: light).isEmpty)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C4: sleep while a light is away and owed its return does not bring back a proportion that
    // the user has replaced since.
    @Test(arguments: [true, false]) func sleepKeepsAProportionSetSince(sleeps: Bool) throws {
        let all = ControlID(.all, .brightness)
        let here = SimulatedLight("1", isOn: true), away = SimulatedLight("2", isOn: true)
        let bench = try Bench.controlling([here, away], settings: [80, 40].map { LightSetting(brightness: $0) })
        bench.app.change(all, to: 0)
        bench.wait(200)
        bench.cameras.use()
        bench.wait(1000)
        bench.radio.move(away, inRange: false)
        bench.cameras.use(false)
        bench.wait(12_000)
        bench.app.change(all, to: 50)
        bench.app.change(all, to: 0)
        bench.wait(200)
        if sleeps {
            bench.app.prepareToSleep {}
            bench.wait(5000)
            bench.app.woke()
        }
        bench.radio.move(away, inRange: true)
        bench.wait(5000)
        bench.app.change(all, to: 100)
        bench.wait(200)
        #expect([here, away].map(\.brightness) == [100, 100])
    }

    // REQ-CALL-LIGHTS-RETURN.C1: a light set after the camera stopped stays so. If the camera comes back it returns.
    @Test(arguments: [true, false], Touch.allCases)
    func aLightSetAfterTheCameraStopped(cameraComesBack: Bool, touch: Touch) throws {
        let (bench, light, other) = try pair()
        bench.cameras.use()
        bench.wait(1000)
        bench.app.change(light.warmthControl, to: 5000)
        bench.wait(100)
        bench.cameras.use(false)
        bench.wait(1000)
        switch touch {
        case .switching: bench.app.setSwitch(.light(light.id), on: false)
        case .sliding: bench.app.change(light.brightnessControl, to: 55)
        case .holding: bench.app.beginDrag(light.brightnessControl)
        }
        if cameraComesBack {
            bench.cameras.use()
            bench.wait(1000)
            bench.app.endDrag(light.brightnessControl)
            bench.cameras.use(false)
        }
        bench.wait(1000)
        bench.forget()
        bench.wait(12_000)
        bench.app.endDrag(light.brightnessControl)
        bench.wait(1000)
        #expect(!other.isOn)
        if cameraComesBack {
            #expect(light.isOn && light.output == .white(brightness: 80, kelvin: 3200, tint: 0))
        } else {
            #expect(bench.commands(to: light).isEmpty)
            #expect(bench.slider(light.warmthControl)?.valueText == "5000 K")
        }
    }

    // REQ-CALL-LIGHTS-RETURN.C1: a return is tried again until the light says it is done, and is made only once.
    @Test(arguments: [true, false]) func aReturnIsMadeOnceAndConfirmed(wasOn: Bool) throws {
        let light = SimulatedLight("1", isOn: wasOn)
        let bench = try Bench.controlling([light], settings: [LightSetting(brightness: 80, kelvin: 3200)])
        bench.cameras.use()
        bench.wait(1000)
        bench.app.setSwitch(.light(light.id), on: !wasOn)
        bench.wait(100)
        light.loses = { $0 == (wasOn ? Wire.on : Wire.off) }
        bench.cameras.use(false)
        bench.wait(10_500)
        light.loses = nil
        #expect(light.isOn == !wasOn)
        bench.wait(1000)
        #expect(light.isOn == wasOn)
        bench.forget()
        bench.radio.move(light, inRange: false)
        bench.wait(100)
        light.isOn = !wasOn
        bench.radio.move(light, inRange: true)
        bench.wait(5000)
        #expect(light.isOn == !wasOn)
    }

    enum Meanwhile: CaseIterable { case nothing, restart, newCall, setByHand }

    // REQ-CALL-LIGHTS-RETURN.C1: a light that is away when the call ends returns when it is reached. A new call keeps the
    // older note, and the user's own hand cancels what is owed.
    @Test(arguments: Meanwhile.allCases) func aLightThatIsAwayIsOwedItsReturn(meanwhile: Meanwhile) throws {
        let light = SimulatedLight("1")
        var bench = try Bench.controlling([light], settings: [LightSetting(brightness: 10, kelvin: 4400)])
        bench.cameras.use()
        bench.wait(1000)
        bench.radio.move(light, inRange: false)
        bench.wait(100)
        bench.app.prepareToSleep {}
        bench.cameras.use(false)
        bench.app.woke()
        bench.wait(20_000)
        switch meanwhile {
        case .nothing: bench.radio.move(light, inRange: true)
        case .restart:
            let after = try reopen(bench, [light], [.builtIn])
            after.wait(1000)
            #expect(after.bytes(to: light).contains(Wire.off))
            return
        case .newCall:
            bench.cameras.use()
            bench.wait(1000)
            bench.radio.move(light, inRange: true)
            bench.wait(2000)
            #expect(light.isOn)
            bench.cameras.use(false)
            bench.wait(10_500)
        case .setByHand:
            light.loses = { $0 == Wire.off }
            bench.radio.move(light, inRange: true)
            bench.wait(1200)
            bench.app.change(light.brightnessControl, to: 45)
            light.loses = nil
        }
        bench.wait(3000)
        #expect(light.isOn == (meanwhile == .setByHand))
        #expect(bench.slider(light.brightnessControl)?.valueText == (meanwhile == .setByHand ? "45%" : "10%"))
        bench = try reopen(bench, [light], [.builtIn])
        bench.wait(1000)
        #expect(bench.bytes(to: light) == [Wire.question])
    }

    // REQ-CALL-LIGHTS-RETURN.C5, DEC-RETURNING-LIGHT: switching all lights off counts for a light that is away when a call ends,
    // also if the application ends before the light is back.
    @Test func allOffCoversALightOwedItsReturnAlsoAfterACrash() throws {
        let (first, away, other) = try pair()
        first.cameras.use()
        first.wait(1000)
        first.radio.move(away, inRange: false)
        first.cameras.use(false)
        first.wait(12_000)
        first.app.setSwitch(.all, on: false)
        first.wait(1000)
        #expect(away.isOn)
        let bench = try reopen(first, [away, other], [.builtIn])
        bench.wait(2000)
        #expect(bench.commands(to: away) == [Wire.off])
    }

    // REQ-CALL-LIGHTS-RETURN.C5, DEC-LIGHTS-BORROWED-FOR-CALL: so does switching them off after the camera has stopped and
    // before the call has ended, for a light that is lost meanwhile. One that has confirmed it is owed nothing.
    @Test(arguments: [true, false]) func allOffJustAfterTheCameraCountsAlsoAfterQuitting(isAway: Bool) throws {
        let (first, light, other) = try pair()
        first.cameras.use()
        first.wait(1000)
        if isAway { first.radio.move(light, inRange: false) }
        first.cameras.use(false)
        first.wait(1000)
        first.app.setSwitch(.all, on: false)
        first.wait(1000)
        #expect(light.isOn == isAway)
        first.app.prepareToQuit {}
        first.wait(3000)
        let notes = try Settings(bytes: #require(first.store.bytes)).calls?.notes
        #expect(notes?.map(\.light) == (isAway ? [light.id] : []))
        let bench = try reopen(first, [light, other], [.builtIn])
        bench.wait(2000)
        #expect(bench.commands(to: light) == (isAway ? [Wire.off] : []))
    }

    // DEC-LIGHTS-BORROWED-FOR-CALL: a light that the user has switched before the call could light it is owed nothing by it.
    @Test func aSwitchBeforeItIsLitLeavesNothingOwed() throws {
        let (bench, light, _) = try pair()
        bench.radio.move(light, inRange: false)
        bench.wait(1000)
        bench.cameras.use()
        bench.wait(1000)
        bench.app.setSwitch(.all, on: false)
        bench.cameras.use(false)
        bench.wait(11_000)
        #expect(try Settings(bytes: #require(bench.store.bytes)).calls?.notes == [])
    }

    enum Ending: CaseIterable { case holdPasses, sleep, quit }

    // REQ-CALL-LIGHTS-RETURN.C1, .C5: the control for all lights, held when a call ends, or when the computer sleeps or the
    // application quits after it, does not hold a light that is away. That one still returns when it is found.
    @Test(arguments: Ending.allCases) func holdingAllLightsHoldsNoneThatIsAway(ending: Ending) throws {
        let (bench, here, away) = try pair()
        bench.cameras.use()
        bench.wait(1000)
        bench.radio.move(away, inRange: false)
        bench.cameras.use(false)
        bench.wait(ending == .holdPasses ? 1000 : 11_000)
        bench.app.beginDrag(ControlID(.all, .brightness))
        switch ending {
        case .holdPasses: bench.wait(10_000)
        case .sleep: bench.app.prepareToSleep {}
        case .quit: bench.app.prepareToQuit {}
        }
        bench.app.endDrag(ControlID(.all, .brightness))
        #expect(here.brightness == (ending == .holdPasses ? 30 : 80))
        let after = ending == .quit ? try reopen(bench, [here, away], [.builtIn]) : bench
        if ending == .sleep { bench.app.woke() }
        bench.radio.move(away, inRange: true)
        after.wait(3000)
        #expect(after.bytes(to: away).contains(Wire.off))
    }

    enum Found: CaseIterable { case atOnce, later, afterARestart }

    // REQ-LIGHT-MANUAL-CONTROL.C1, REQ-CALL-LIGHTS-RETURN.C1: a light that was on and never set is lit for a call, and the
    // user switches it off and sets it. Nothing is known of how it was but that it was on, so it comes on again with what is
    // shown for it, and not with the white of the call, also if it is reached only after the call.
    @Test(arguments: Found.allCases) func aLightNeverSetReturnsWithWhatIsShown(found: Found) throws {
        let light = SimulatedLight("1", isOn: true)
        var bench = try Bench.controlling([light])
        bench.cameras.use()
        bench.wait(1000)
        bench.app.setSwitch(.light(light.id), on: false)
        bench.app.change(light.brightnessControl, to: 60)
        bench.wait(1000)
        #expect(!light.isOn && light.brightness == 30)
        if found != .atOnce { bench.radio.move(light, inRange: false) }
        bench.cameras.use(false)
        bench.wait(11_000)
        if found == .afterARestart { bench = try Bench([light], store: MemoryStore(bench.store.bytes)) }
        if found != .atOnce { bench.radio.move(light, inRange: true) }
        bench.app.panelOpened()
        bench.wait(3000)
        #expect(light.isOn && light.brightness == 60 && bench.slider(light.brightnessControl)?.valueText == "60%")
        #expect(light.outputsWhileOff == 0)
    }

    enum Handover: CaseIterable { case newCall, newCallWhileAsked, newCallBeforeItIsLit, sleep, afterARestart }

    // REQ-CALL-LIGHTS-RETURN.C1: the user holds a control of a light that has not returned yet, without moving it, when a
    // new call starts, the computer sleeps or the light is found. That makes the light theirs, with what the panel shows
    // for it and not with the white of the earlier call.
    @Test(arguments: Handover.allCases) func aLightHeldBeforeItHasReturnedTakesWhatIsShown(handover: Handover) throws {
        var (bench, other, light) = try pair()
        bench.cameras.use()
        bench.wait(1000)
        if handover == .afterARestart {
            other = SimulatedLight("1", isOn: true)
            light = SimulatedLight("2", isOn: true, isInRange: false)
            bench = try Bench([other, light], store: MemoryStore(bench.store.bytes))
            bench.app.panelOpened()
            bench.wait(1000)
        }
        let control = handover == .afterARestart ? ControlID(.all, .warmth) : light.brightnessControl
        light.loses = { $0 == Wire.off }  // it stays as the call had it
        bench.cameras.use(false)
        bench.wait(11_000)
        if handover != .newCallWhileAsked, handover != .newCallBeforeItIsLit { bench.app.beginDrag(control) }
        switch handover {
        case .newCall: bench.cameras.use()
        case .newCallWhileAsked, .newCallBeforeItIsLit:  // it has not answered yet, or the command is about to go
            bench.radio.delays.answering = handover == .newCallWhileAsked ? 0.1 : 0.01
            bench.forget()
            bench.cameras.use()
            while !bench.bytes(to: light).contains(Wire.question) { bench.wait(1) }
            bench.wait(20)
            bench.app.beginDrag(control)
        case .sleep: bench.app.prepareToSleep {}
        case .afterARestart: bench.radio.move(light, inRange: true)
        }
        bench.wait(1000)
        bench.app.endDrag(control)
        light.loses = nil
        bench.wait(3000)
        #expect(light.isOn && bench.row(light)?.power.isOn == true)
        #expect(bench.slider(light.brightnessControl)?.valueText == "10%")
        #expect(light.output == .white(brightness: 10, kelvin: 4400, tint: 0))
    }

    // REQ-CALL-LIGHTS-RETURN.C1: a light that is found again while the user holds its control, or one for all lights that
    // then sets it too, is neither lit again nor returned under their hand, and takes what is shown for it
    // (DEC-RETURNING-LIGHT). The brightness for all does not set a light found meanwhile (DEC-ALL-LIGHTS-PROPORTION), so
    // that one is lit or returned.
    @Test(arguments: [(isOwn: true, kind: ControlID.Kind.brightness, isOwed: false), (false, .warmth, false),
                      (false, .warmth, true), (false, .brightness, false), (false, .brightness, true)])
    func aLightFoundUnderTheUsersHandIsTheirs(held: (isOwn: Bool, kind: ControlID.Kind, isOwed: Bool)) throws {
        let (bench, _, light) = try pair(delays: .init(answering: 0.1))  // a command it need not get would go at once
        let control = ControlID(held.isOwn ? .light(light.id) : .all, held.kind)
        bench.cameras.use()
        bench.wait(1000)
        if !held.isOwed { bench.app.beginDrag(control) }
        bench.radio.move(light, inRange: false)
        bench.wait(100)
        if held.isOwed {
            bench.cameras.use(false)
            bench.wait(11_000)
            bench.app.beginDrag(control)
        }
        bench.forget()
        bench.radio.move(light, inRange: true)
        bench.wait(2000)
        bench.app.endDrag(control)
        bench.wait(2000)
        #expect(bench.row(light)?.power.isEnabled == true)
        let isTheirs = held.isOwn || held.kind == .warmth
        #expect(bench.commands(to: light) == (isTheirs ? [held.isOwed ? Wire.white(10, 4400) : Self.callWhite]
            : held.isOwed ? [Wire.off] : [Wire.on, Self.callWhite]))
    }

    // REQ-CALL-LIGHTS-RETURN.C1: a call that starts while a light is still returning lights it, and keeps the older note.
    @Test func aCallThatStartsDuringAReturn() throws {
        let light = SimulatedLight("1")
        let bench = try Bench.controlling([light])
        bench.cameras.use()
        bench.wait(1000)
        light.loses = { $0 == Wire.off }
        bench.cameras.use(false)
        bench.wait(10_100)
        bench.cameras.use()
        light.loses = nil
        bench.wait(2000)
        #expect(light.isOn)
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(!light.isOn)
    }

    // REQ-CALL-LIGHTS-RETURN.C1: a light lost between the two commands of its return still gets its values back.
    @Test func aLightLostDuringItsReturn() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light], settings: [LightSetting(brightness: 80, kelvin: 3200)])
        bench.cameras.use()
        bench.wait(1000)
        bench.cameras.use(false)
        bench.wait(10_030)
        #expect(light.brightness == 30)
        bench.radio.move(light, inRange: false)
        bench.wait(100)
        bench.radio.move(light, inRange: true)
        bench.wait(3000)
        #expect(light.output == .white(brightness: 80, kelvin: 3200, tint: 0))
    }

    // REQ-CALL-LIGHTS-RETURN.C1, .C5: lights that always answer later than they are tried again confirm all the same,
    // whichever try the answer belongs to. Nothing more is sent to them then, and quitting does not wait its full time.
    @Test(arguments: [0.45, 0.9], [true, false])
    func lightsThatAnswerSlowlyAreDone(answering: Double, quits: Bool) throws {
        let (bench, on, off) = try pair()
        bench.radio.delays.answering = answering
        bench.cameras.use()
        bench.wait(3000)
        #expect(on.brightness == 30 && off.isOn)
        bench.forget()
        bench.wait(5000)
        #expect(!bench.hasSentCommands)
        var isDone = false
        if quits {
            bench.app.prepareToQuit { isDone = true }
            bench.wait(1200)
        } else {
            bench.cameras.use(false)
            bench.wait(11_200)
        }
        #expect(isDone == quits)
        #expect(on.isOn && on.brightness == 80 && !off.isOn)
        #expect(bench.bytes(to: off).last == Wire.off)  // its answer came while it was being tried again
        bench.forget()
        bench.wait(5000)
        #expect(!bench.hasSentCommands)
    }

    // REQ-CALL-LIGHTS-RETURN.C1: an answer to a question from before the return, arriving while its commands still wait,
    // does not confirm it.
    @Test func anOlderAnswerConfirmsNoReturn() throws {
        let (bench, light, _) = try pair()
        bench.cameras.use()
        bench.wait(1000)
        bench.cameras.use(false)
        bench.app.panelClosed()
        bench.radio.delays.answering = 0.03
        bench.wait(9_980)
        bench.app.panelOpened()
        bench.wait(2000)
        #expect(light.output == .white(brightness: 80, kelvin: 3200, tint: 0))
    }

    // REQ-CALL-LIGHTS-RETURN.C2: a call so short that the cameras are not read during it still ends after its own hold.
    @Test func aShortCallAfterAnotherEndsToo() throws {
        let light = SimulatedLight("1")
        let bench = try Bench.controlling([light])
        bench.cameras.use()
        bench.wait(1000)
        bench.cameras.use(false)
        bench.wait(15_010)
        #expect(!light.isOn)
        bench.cameras.use()
        bench.wait(100)
        #expect(light.isOn)
        bench.cameras.use(false)
        bench.wait(9_999)
        #expect(light.isOn)
        bench.wait(1000)
        #expect(!light.isOn)
    }

    // MARK: Sleep and quitting

    enum Leaving: CaseIterable { case sleep, quit, both }

    private func leave(_ bench: Bench, _ leaving: Leaving, _ done: @escaping () -> Void) {
        if leaving != .quit { bench.app.prepareToSleep(done) }
        if leaving != .sleep { bench.app.prepareToQuit(done) }
    }

    // REQ-CALL-LIGHTS-RETURN.C5: the lights return first, during the call as in its hold, and what was noted is settled in
    // the file by then. Nothing starts afterwards, although the camera is still in use.
    @Test(arguments: Leaving.allCases, [true, false]) func leavingEndsTheCall(leaving: Leaving, inHold: Bool) throws {
        let (bench, on, off) = try pair()
        bench.cameras.use()
        bench.wait(1000)
        if inHold { bench.cameras.use(false) }
        bench.wait(1000)
        var done: [Bool] = []
        leave(bench, leaving) {
            done.append(on.brightness == 80 && !off.isOn)
            #expect((try? Settings(bytes: bench.store.bytes ?? []))?.calls?.notes.isEmpty == true)
        }
        bench.wait(400)
        #expect(done == Array(repeating: true, count: leaving == .both ? 2 : 1))
        bench.cameras.use()
        bench.forget()
        bench.wait(20_000)
        #expect(bench.sent.allSatisfy { $0.bytes == Wire.question })
        #expect(done.count == (leaving == .both ? 2 : 1))
        bench.app.woke()
        bench.wait(1000)
        #expect(off.isOn == (leaving == .sleep))
    }

    // REQ-CALL-LIGHTS-RETURN.C5: a light that does not answer is waited for until the limit, one that is away or nothing
    // at all is not, and one that is just being reached is.
    @Test(arguments: [Leaving.sleep, .quit]) func leavingWaitsNoLongerThanItMay(leaving: Leaving) throws {
        let light = SimulatedLight("1")
        let silent = try Bench.controlling([light])
        silent.cameras.use()
        silent.wait(1000)
        light.answersPower = false
        var count = 0
        leave(silent, leaving) { count += 1 }
        silent.wait(1499)
        #expect(count == 0)
        silent.wait(1)
        #expect(count == 1)
        silent.wait(5000)
        #expect(count == 1)

        let lost = SimulatedLight("1")
        let away = try Bench.controlling([lost])
        away.cameras.use()
        away.wait(1000)
        away.radio.move(lost, inRange: false)
        away.wait(100)
        leave(away, leaving) { count += 1 }
        #expect(count == 2)

        let idle = try Bench.controlling([SimulatedLight("1")])
        leave(idle, leaving) { count += 1 }
        #expect(count == 3)

        let found = SimulatedLight("1")
        let back = try Bench.controlling([found])
        back.cameras.use()
        back.wait(1000)
        back.radio.move(found, inRange: false)
        back.wait(100)
        back.radio.delays.answering = 0.2
        back.radio.move(found, inRange: true)
        back.wait(920)
        #expect(back.row(found)?.status != nil)
        leave(back, leaving) { count += found.isOn ? 0 : 1 }
        #expect(count == 3)
        back.wait(1400)
        #expect(count == 4)
    }

    // REQ-CALL-LIGHTS-RETURN.C5: a light that is lost while it is waited for is not waited for any longer.
    @Test(arguments: [Leaving.sleep, .quit]) func leavingDoesNotWaitForALightJustLost(leaving: Leaving) throws {
        let light = SimulatedLight("1")
        let bench = try Bench.controlling([light])
        bench.cameras.use()
        bench.wait(1000)
        light.answersPower = false
        var isDone = false
        leave(bench, leaving) { isDone = true }
        bench.wait(200)
        #expect(!isDone)
        bench.radio.move(light, inRange: false)
        bench.wait(100)
        #expect(isDone)
    }

    // REQ-CALL-LIGHTS-RETURN.C5: a control being held is let go first. During the call the light returns, in the hold it
    // is as the user set it, also when they have not moved the control yet.
    @Test(arguments: [(Leaving.sleep, true), (.sleep, false), (.quit, true), (.quit, false)], [true, false])
    func aHeldControlIsLetGoFirst(when: (leaving: Leaving, inHold: Bool), isMoved: Bool) throws {
        let (leaving, inHold) = when
        let (bench, light, _) = try pair()
        bench.cameras.use()
        bench.wait(1000)
        if inHold { bench.cameras.use(false) }
        bench.app.beginDrag(light.brightnessControl)
        if isMoved {
            bench.app.change(light.brightnessControl, to: 50)
            bench.app.change(light.brightnessControl, to: 60)
        }
        leave(bench, leaving) {}
        bench.wait(1500)
        #expect(light.brightness == (inHold ? isMoved ? 60 : 30 : 80))
        #expect(bench.slider(light.brightnessControl)?.valueText == (inHold ? isMoved ? "60%" : "30%" : "80%"))
    }

    // MARK: Ending without warning

    // REQ-CALL-LIGHTS-RETURN.C1: opened again during the call, the same call goes on with the older note, also with
    // automatic lighting off, and a light set by hand is left as it is. All return at the end.
    @Test(arguments: [true, false]) func aCallGoesOnAfterACrash(isAutomatic: Bool) throws {
        let (first, touched, lit) = try pair()
        first.cameras.use()
        first.wait(1000)
        first.app.setSwitch(.light(touched.id), on: false)
        first.app.setAutomatic(isAutomatic)
        first.wait(1000)
        let lights = [SimulatedLight("1"), SimulatedLight("2", isOn: true)]
        let bench = try Bench(lights, store: MemoryStore(first.store.bytes), cameras: SimulatedCameras([inUse(.builtIn)]))
        bench.wait(2000)
        #expect(lights.map(\.isOn) == [false, true])
        #expect(bench.bytes(to: touched) == [Wire.question])
        #expect(bench.bytes(to: lit).contains(Self.callWhite) == isAutomatic)
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(lights.map(\.isOn) == [true, false])
        #expect(lights[0].brightness == 80)
    }

    // REQ-CALL-LIGHTS-RETURN.C1: opened again after the call, every lit light returns at once, except one that the user set
    // after the camera had stopped or that was never lit.
    @Test(arguments: [nil, 500, 1500] as [Int?]) func theLightsReturnAfterACrash(setAfter: Int?) throws {
        let (first, light, away) = try pair()
        first.radio.move(away, inRange: false)
        first.wait(10)
        first.cameras.use()
        first.wait(1000)
        first.cameras.use(false)
        if let setAfter {
            first.wait(setAfter)
            first.app.setSwitch(.light(light.id), on: false)
        }
        let lights = [SimulatedLight("1", isOn: setAfter == nil), SimulatedLight("2", isOn: true)]
        let bench = try Bench(lights, store: MemoryStore(first.store.bytes))
        bench.wait(1000)
        #expect(bench.bytes(to: light).contains(Wire.white(80, 3200)) == (setAfter == nil))
        #expect(bench.bytes(to: away) == [Wire.question])
    }

    // REQ-CALL-LIGHTS-RETURN.C1: a light set after the camera stopped returns if a camera is in use when the application
    // opens again, as it does without a crash.
    @Test func aCallGoesOnAfterACrashInItsHold() throws {
        let (first, light, other) = try pair()
        first.cameras.use()
        first.wait(1000)
        first.cameras.use(false)
        first.app.setSwitch(.light(light.id), on: false)
        first.wait(1000)
        let bench = try reopen(first, [light, other], [inUse(.builtIn)])
        bench.wait(1000)
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(bench.bytes(to: light).contains(Wire.white(80, 3200)))
    }

    // REQ-CALL-LIGHTS-RETURN.C1: what was noted is in the file before the light is told anything.
    @Test func theNoteIsKeptBeforeTheLightIsLit() throws {
        let light = SimulatedLight("1")
        let bench = try Bench.controlling([light])
        bench.radio.delays.answering = 0.1  // longer than the spacing, so that the light is lit at the answer itself
        var noted: [Bool] = []
        light.loses = { bytes in
            if bytes == Wire.on {
                let kept = try? Settings(bytes: bench.store.bytes ?? [])
                noted.append(kept?.calls?.notes.first?.before == LightState(isOn: false, setting: nil))
            }
            return false
        }
        bench.cameras.use()
        bench.wait(1000)
        #expect(noted == [true])
    }

    // REQ-CALL-LIGHTS-RETURN.C1, REQ-CALL-LIGHTS-ON.C5: when nothing can be saved the lights are lit and return all the
    // same, and the panel says so, but not above a control that is being dragged.
    @Test func aCallWorksWithoutSaving() throws {
        let (bench, held, off) = try pair()
        bench.app.beginDrag(held.brightnessControl)
        bench.store.canWrite = false
        bench.cameras.use()
        bench.wait(1000)
        #expect(off.isOn)
        #expect(bench.notices.isEmpty)
        bench.app.endDrag(held.brightnessControl)
        #expect(bench.notices == [Texts.cannotSave])
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(!off.isOn)
    }

    // REQ-SETTINGS-KEPT.C1: a file from before calls were followed is read with its lights, and follows calls.
    @Test func settingsFromTheEarlierVersionAreRead() throws {
        let light = SimulatedLight("1")
        let text = #"{"lights": [{"id": "1", "name": "Desk", "white": {"brightness": 45, "kelvin": 4300}}], "version": 1}"#
        let bench = try Bench([light], store: MemoryStore([UInt8](text.utf8)))
        bench.app.panelOpened()
        bench.wait(100)
        #expect(bench.notices.isEmpty)
        #expect(bench.row(light)?.name == "Desk")
        #expect(bench.slider(light.brightnessControl)?.valueText == "45%")
        #expect(bench.panel.calls?.isAutomatic == true)
        bench.cameras.use()
        bench.wait(1000)
        #expect(light.isOn)
    }

    // MARK: The cameras and the panel

    // OBL-LEAST-ACCESS.C3: the cameras are left alone until there is a light, and are read each second only while a call
    // could start or end.
    @Test func whenTheCamerasAreRead() throws {
        let light = SimulatedLight("1")
        let bench = try Bench.adding([light])
        bench.wait(5000)
        #expect(bench.cameras.readings == 0 && !bench.cameras.isWatched)
        #expect(bench.panel.calls == nil)
        bench.app.perform(.add(light.id))
        func readings(in milliseconds: Int) -> Int {
            let before = bench.cameras.readings
            bench.wait(milliseconds)
            return bench.cameras.readings - before
        }
        #expect(readings(in: 5000) == 5)
        #expect(bench.cameras.isWatched)
        bench.app.setAutomatic(false)
        #expect(readings(in: 5000) == 0)
        #expect(!bench.cameras.isWatched)
        bench.app.setAutomatic(true)
        bench.cameras.use()
        bench.app.setAutomatic(false)
        #expect(readings(in: 5000) == 5)
    }

    // REQ-CALL-LIGHTS-ON.C2, OBL-ACCESSIBLE-CONTROLS.C1: what the part for calls shows and says. While the panel is open no
    // camera leaves or changes its place.
    @Test func thePartForCalls() throws {
        let light = SimulatedLight("1")
        let bench = try Bench.controlling([light])
        func calls() throws -> CallsSection { try #require(bench.panel.calls) }
        #expect(try calls().title == "Turn on lights for calls")
        #expect(try calls().isAutomatic && calls().spokenValue == "On")
        #expect(try calls().cameras.map(\.name) == ["Built-in", "External"])
        #expect(try calls().cameras.allSatisfy { $0.isSelected && $0.note == nil && $0.spokenValue == "Turns on lights" })
        #expect(try calls().noCameras == nil && calls().onForCall == nil && calls().pretendCall == nil)
        bench.app.select(Camera.external.id, false)
        bench.cameras.list = [Camera(id: CameraID("camera-0"), name: "New"), .external]
        #expect(try calls().cameras.map(\.name) == ["Built-in", "External", "New"])
        #expect(try calls().cameras.map(\.note) == ["Not connected", nil, nil])
        #expect(try calls().cameras.map(\.spokenValue) == ["Turns on lights", "Left out", "Turns on lights"])
        #expect(try calls().cameras[0].spokenName == "Built-in, not connected")
        bench.app.panelClosed()
        bench.app.panelOpened()
        #expect(try calls().cameras.map(\.name) == ["New", "External"])
        bench.cameras.list = []
        bench.app.panelClosed()
        #expect(try calls().noCameras == Texts.noCameras)
        bench.cameras.list = [inUse(.builtIn)]
        bench.wait(1000)
        #expect(try calls().onForCall == "Lights are on for a call.")
        bench.radio.move(light, inRange: false)
        bench.wait(10)
        #expect(try calls().onForCall == nil)
        bench.radio.move(light, inRange: true)
        bench.wait(2000)
        #expect(try calls().onForCall != nil)
        bench.app.change(light.brightnessControl, to: 60)
        #expect(try calls().onForCall != nil)
        bench.app.setSwitch(.light(light.id), on: false)
        #expect(try calls().onForCall == nil)
    }

    // REQ-CALL-LIGHTS-ON.C2: a camera that went unnoticed while the panel was closed is not listed when it opens.
    @Test func aCameraGoneUnnoticedIsNotListed() throws {
        let bench = try Bench.controlling([SimulatedLight("1")])
        bench.app.setAutomatic(false)
        bench.app.panelClosed()
        bench.cameras.announces = false
        bench.cameras.list.removeFirst()
        bench.app.panelOpened()
        #expect(bench.panel.calls?.cameras.map(\.name) == ["External"])
    }

    // AGENTS.md, Public-clean: neither a camera's identity nor its name is in what a log or a message would print.
    @Test func aCameraIsNotNamedInText() {
        #expect("\(Camera.builtIn) \(Camera.builtIn.id)" == "a camera a camera")
        #expect(String(reflecting: [Camera.builtIn]) == "[a camera]")
    }

    // REQ-CALL-LIGHTS-ON.C5: a simulated run starts and ends a call with its own button.
    @Test func aPretendedCall() throws {
        let light = SimulatedLight("1"), clock = SimulatedClock(), cameras = SimulatedCameras([.builtIn])
        let app = LightController(
            radio: SimulatedRadio([light], scheduler: clock), cameras: cameras,
            pictures: SimulatedPictures([light], cameras: cameras, scheduler: clock), login: SimulatedLoginItem(), scheduler: clock,
            store: MemoryStore(try Settings(lights: [ManagedLight(id: light.id, name: "A")]).bytes()), isSimulated: true,
            pretendCall: { cameras.use(!cameras.list[0].isInUse) })
        #expect(app.panel.calls?.pretendCall?.title == Texts.startPretendCall)
        app.perform(.pretendCall)
        clock.advance(milliseconds: 1000)
        #expect(light.isOn)
        #expect(app.panel.calls?.pretendCall?.title == Texts.endPretendCall)
        app.perform(.pretendCall)
        clock.advance(milliseconds: 12_000)
        #expect(!light.isOn)
    }
}
