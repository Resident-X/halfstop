@testable import HalfstopCore
import Testing

@MainActor struct OwnSettingTests {
    /// A light as the test sees it: dark, or what it gives.
    private func look(_ light: SimulatedLight) -> Output? { light.isOn ? light.output : nil }

    private func call(_ bench: Bench) {
        bench.cameras.use()
        bench.wait(1500)
    }

    private func endCall(_ bench: Bench) {
        bench.cameras.use(false)
        bench.wait(12_000)
    }

    private func setting(_ bench: Bench) throws -> CallSetting { try #require(bench.panel.calls?.setting) }

    /// The application opened again with what the first one had kept.
    private func reopen(_ bench: Bench, _ lights: [SimulatedLight], isInUse: Bool = false) throws -> Bench {
        let camera = Camera(id: Camera.builtIn.id, name: "Built-in", isInUse: isInUse)
        return try Bench(lights, store: MemoryStore(bench.store.bytes), cameras: SimulatedCameras([camera]))
    }

    private let warm = LightSetting(brightness: 20, kelvin: 3200, tint: 5)
    private let blue = LightSetting(brightness: 25, hue: 240, strength: 80, mode: .colour)
    private let default_ = Output.white(brightness: 30, kelvin: 5600, tint: 0)

    // MARK: What a call gives

    // REQ-CALL-LIGHTS-ON.C8, REQ-CALL-LIGHTS-RETURN.C1: each light takes its part, one is switched off for the call, and
    // all return to what they were when it began. It is the same after a restart, until the default is chosen again.
    @Test(arguments: [false, true]) func eachLightTakesItsPart(restarts: Bool) throws {
        var lights = [SimulatedLight("1", isOn: true), SimulatedLight("2", isOn: true), SimulatedLight("3")]
        var bench = try Bench.controlling(lights, settings: [warm, blue, LightSetting(brightness: 60)])
        bench.app.perform(.keepForCalls)
        #expect(bench.bytes(to: lights[0]).isEmpty && bench.bytes(to: lights[1]).isEmpty && bench.bytes(to: lights[2]).isEmpty)
        // Since then the lights were set to something else, and the one that was off is on.
        bench.app.choose(.all, .white)
        bench.app.change(ControlID(.all, .warmth), to: 7000)
        bench.app.setSwitch(.all, on: true)
        bench.app.setSwitch(.light(lights[0].id), on: false)
        bench.wait(1000)
        let before = lights.map(look)
        #expect(before == [nil, .white(brightness: 25, kelvin: 7000, tint: 0), .white(brightness: 60, kelvin: 7000, tint: 0)])
        if restarts {
            lights = lights.map { SimulatedLight($0.id.value, isOn: $0.isOn) }
            bench = try reopen(bench, lights)
            bench.app.panelOpened()
            bench.wait(1000)
        }
        call(bench)
        #expect(look(lights[0]) == .white(brightness: 20, kelvin: 3200, tint: 5))
        #expect(look(lights[1]) == .colour(brightness: 25, hue: 240, strength: 80))
        #expect(look(lights[2]) == nil)
        endCall(bench)
        #expect(lights.map(look) == before)

        bench.app.perform(.useDefaultForCalls)
        call(bench)
        #expect(lights.map(look) == [default_, default_, default_])
    }

    // REQ-CALL-LIGHTS-ON.C8, REQ-LOOK-COMFORT.C6: a part is held to 30% on the call, in white and in colour, and the panel
    // says so. What the user kept stays as it was, so it is still theirs after the call.
    @Test(arguments: [(29, 29), (30, 30), (31, 30), (100, 30)], LightSetting.Mode.allCases)
    func aPartIsHeldToTheLimit(level: (kept: Int, given: Int), mode: LightSetting.Mode) throws {
        let light = SimulatedLight("1", isOn: true)
        let own = LightSetting(brightness: Double(level.kept), kelvin: 4000, hue: 120, strength: 70, mode: mode)
        let bench = try Bench.controlling([light], settings: [own])
        bench.app.perform(.keepForCalls)
        #expect(try setting(bench).notes == (level.kept > 30 ? ["Lights you set brighter than 30% come on at 30%."] : []))
        call(bench)
        #expect(look(light) == (mode == .white ? .white(brightness: level.given, kelvin: 4000, tint: 0)
                                    : .colour(brightness: level.given, hue: 120, strength: 70)))
        #expect(try Settings(bytes: #require(bench.store.bytes)).lights[0].part?.setting?.brightness == level.kept)
        endCall(bench)
        #expect(light.brightness == level.kept)
    }

    // REQ-CALL-LIGHTS-ON.C8: a light never set and shown off stays off on calls. The colour a light had last is found
    // again when the user chooses colour during a call that gives white.
    @Test func whatIsNotPartOfIt() throws {
        let lit = SimulatedLight("1", isOn: true), dark = SimulatedLight("2")
        let bench = try Bench.controlling([lit, dark], settings: [warm, nil])
        bench.app.perform(.keepForCalls)
        #expect(try setting(bench).notes == ["B stays off."])
        bench.app.choose(.light(lit.id), .colour)
        bench.app.change(lit.hueControl, to: 200)
        call(bench)
        #expect(!dark.isOn && !bench.bytes(to: dark).contains(Wire.on))
        #expect(look(lit) == .white(brightness: 20, kelvin: 3200, tint: 5))
        bench.app.choose(.light(lit.id), .colour)
        #expect(bench.slider(lit.hueControl)?.value == 200)
    }

    // REQ-CALL-LIGHTS-ON.C8: a light that was added later, out of reach, or on with nothing known takes the default and is
    // named. One that had a part keeps it while it cannot be reached.
    @Test func lightsWithoutAPartTakeTheDefault() throws {
        let kept = SimulatedLight("1", isOn: true), away = SimulatedLight("2", isOn: true, isInRange: false)
        let unknown = SimulatedLight("3", isOn: true), new = SimulatedLight("4")
        let bench = try Bench([kept, away, unknown, new], added: [
            ManagedLight(id: kept.id, name: "Desk", setting: warm), ManagedLight(id: away.id, name: "Shelf", setting: blue),
            ManagedLight(id: unknown.id, name: "Door")])
        bench.app.panelOpened()
        bench.wait(1000)
        bench.app.perform(.keepForCalls)
        bench.app.perform(.addLight)
        bench.wait(100)
        bench.app.perform(.add(new.id))
        bench.app.perform(.finishAdding)
        bench.radio.move(away, inRange: true)
        bench.wait(1000)
        #expect(try setting(bench).notes == ["Shelf uses the default setting.", "Door uses the default setting.",
                                             "Light 1 uses the default setting."])
        call(bench)
        #expect([away, unknown, new].map(look) == [default_, default_, default_])
        #expect(look(kept) == .white(brightness: 20, kelvin: 3200, tint: 5))
        endCall(bench)

        // Kept again while the first one is away.
        bench.radio.move(kept, inRange: false)
        bench.wait(100)
        bench.app.perform(.keepForCalls)
        #expect(try setting(bench).notes == ["Light 1 stays off."])
        bench.radio.move(kept, inRange: true)
        bench.wait(2000)
        call(bench)
        #expect(look(kept) == .white(brightness: 20, kelvin: 3200, tint: 5))
        #expect(look(away) == .colour(brightness: 25, hue: 240, strength: 80))
    }

    // DEC-LIGHTS-BORROWED-FOR-CALL: a light that is on with nothing known keeps the part it had when the user keeps again.
    @Test func aLightNeverSetKeepsItsPart() throws {
        let lit = SimulatedLight("1", isOn: true), dark = SimulatedLight("2")
        let bench = try Bench.controlling([lit, dark], settings: [warm, nil])
        bench.app.perform(.keepForCalls)
        bench.app.setSwitch(.light(dark.id), on: true)
        bench.app.change(lit.brightnessControl, to: 10)
        bench.wait(100)
        bench.app.perform(.keepForCalls)
        #expect(try setting(bench).notes == ["B stays off."])
        call(bench)
        #expect(!dark.isOn && lit.brightness == 10)
    }

    // MARK: During a call

    enum Change: CaseIterable { case another, first, toDefault }

    // REQ-CALL-LIGHTS-ON.C8, REQ-CALL-LIGHTS-RETURN.C1: what the user chooses during a call changes no light, and the call
    // goes on as it began, also for a light that is lost and found and after a crash. The next call is the first with it.
    @Test(arguments: Change.allCases, [false, true]) func aChangeCountsFromTheNextCall(change: Change, crashes: Bool) throws {
        var one = SimulatedLight("1", isOn: true), two = SimulatedLight("2")
        var bench = try Bench.controlling([one, two], settings: [warm, blue])
        if change != .first { bench.app.perform(.keepForCalls) }
        bench.app.change(one.brightnessControl, to: 70)
        bench.wait(100)
        call(bench)
        bench.app.setSwitch(.light(two.id), on: true)
        bench.app.change(two.brightnessControl, to: 12)
        bench.wait(1000)
        #expect(try !setting(bench).notes.contains("This counts from your next call."))
        bench.forget()
        bench.app.perform(change == .toDefault ? .useDefaultForCalls : .keepForCalls)
        bench.wait(5000)
        #expect(!bench.hasSentCommands)
        #expect(try setting(bench).notes.last == "This counts from your next call.")
        if crashes {
            (one, two) = (SimulatedLight("1"), SimulatedLight("2", isOn: true))
            bench = try reopen(bench, [one, two], isInUse: true)
            bench.app.panelOpened()
        } else {
            bench.radio.move(one, inRange: false)
            bench.wait(100)
            one.isOn = false
            bench.radio.move(one, inRange: true)
        }
        bench.wait(3000)
        let asBegun = change == .first ? default_ : .white(brightness: 20, kelvin: 3200, tint: 5)
        #expect(look(one) == asBegun)
        // The panel and what is saved say the same.
        #expect(bench.levels[0] == (change == .first ? "30%" : "20%"))
        #expect(bench.slider(one.warmthControl)?.value == (change == .first ? 5600 : 3200))
        #expect(try Settings(bytes: #require(bench.store.bytes)).lights[0].setting?.output == asBegun)
        endCall(bench)
        #expect(look(one) == .white(brightness: 70, kelvin: 3200, tint: 5))
        #expect(!two.isOn)
        #expect(try !setting(bench).notes.contains("This counts from your next call."))

        call(bench)
        #expect(look(one) == (change == .toDefault ? default_ : asBegun))
        let kept: Output = switch change {
        case .another: .colour(brightness: 12, hue: 240, strength: 80)
        case .first: .white(brightness: 12, kelvin: 5600, tint: 0)
        case .toDefault: default_
        }
        #expect(look(two) == kept)
    }

    // REQ-CALL-LIGHTS-RETURN.C1, REQ-CALL-LIGHTS-ON.C8: a light kept off and set by the user during the call stays theirs
    // until the end, and then returns to what it was.
    @Test func aLightKeptOffCanBeUsedDuringACall() throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2")
        let bench = try Bench.controlling([one, two], settings: [warm, blue])
        bench.app.perform(.keepForCalls)
        bench.app.setSwitch(.light(two.id), on: true)
        bench.wait(100)
        call(bench)
        #expect(!two.isOn)
        #expect(bench.panel.calls?.onForCall != nil)
        bench.app.setSwitch(.light(two.id), on: true)
        bench.app.change(two.brightnessControl, to: 10)
        bench.radio.move(two, inRange: false)
        bench.wait(100)
        bench.radio.move(two, inRange: true)
        bench.wait(2000)
        #expect(two.isOn)
        endCall(bench)
        #expect(look(two) == .colour(brightness: 25, hue: 240, strength: 80))
    }

    // DEC-LIGHTS-BORROWED-FOR-CALL: a light that the user sets before the call has lit it is not taken for a new setting.
    @Test func aLightSetAsTheCallBeginsIsNoNewSetting() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light], settings: [warm])
        bench.app.perform(.keepForCalls)
        bench.radio.delays.answering = 0.3
        bench.cameras.use()
        bench.wait(50)
        bench.app.change(light.brightnessControl, to: 10)
        bench.wait(2000)
        #expect(light.brightness == 10)
        #expect(try setting(bench).notes.isEmpty)
    }

    // DEC-LIGHTS-BORROWED-FOR-CALL: a light in reach that has not confirmed its return is kept as what it returns to, also
    // once the next call has begun.
    @Test(arguments: [false, true]) func aReturningLightIsKeptAsWhatItReturnsTo(nextCall: Bool) throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2")
        let bench = try Bench.controlling([one, two], settings: [warm, blue])
        call(bench)
        two.loses = { $0 == Wire.off }
        endCall(bench)
        #expect(two.isOn)
        if nextCall {
            bench.radio.delays.answering = 0.3
            bench.cameras.use()
            bench.wait(50)
        }
        bench.app.perform(.keepForCalls)
        #expect(try setting(bench).notes.first == "B stays off.")
    }

    // DEC-LIGHTS-BORROWED-FOR-CALL: the same for a light that a call switched off and that is to come on again.
    @Test func aLightAboutToComeOnAgainIsKeptOn() throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2")
        let bench = try Bench.controlling([one, two], settings: [warm, blue])
        bench.app.perform(.keepForCalls)
        bench.app.setSwitch(.light(two.id), on: true)
        bench.wait(1000)
        call(bench)
        two.loses = { $0 == Wire.on }
        endCall(bench)
        #expect(!two.isOn)
        bench.app.perform(.keepForCalls)
        #expect(try setting(bench).notes.allSatisfy { $0 != "B stays off." })
        two.loses = { _ in false }
        bench.wait(5000)
        call(bench)
        #expect(look(two) == .colour(brightness: 25, hue: 240, strength: 80))
    }

    // REQ-CALL-LIGHTS-ON.C8: during a call, and until its lights return, what counts is the light as the panel shows it, not
    // as it was before.
    @Test func keepingWhatACallHasLit() throws {
        let one = SimulatedLight("1"), two = SimulatedLight("2", isOn: true)
        let bench = try Bench.controlling([one, two], settings: [warm, blue])
        call(bench)
        bench.app.perform(.keepForCalls)
        #expect(try setting(bench).notes == ["This counts from your next call."])
        bench.cameras.use(false)
        bench.wait(1000)
        bench.app.setSwitch(.light(two.id), on: false)
        bench.app.perform(.keepForCalls)
        #expect(try setting(bench).notes.first == "B stays off.")
        bench.wait(12_000)
        #expect(!one.isOn && !two.isOn)
        call(bench)
        #expect(look(one) == default_ && look(two) == nil)
    }

    // DEC-LIGHTS-BORROWED-FOR-CALL: a light kept at 0% is never switched on for a call, as it could blink at its last level.
    @Test func aLightKeptAtNothingIsNotSwitchedOn() throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2", isOn: true)
        let bench = try Bench.controlling([one, two], settings: [warm, LightSetting(brightness: 0)])
        bench.app.perform(.keepForCalls)
        bench.app.change(two.brightnessControl, to: 90)
        bench.app.setSwitch(.light(two.id), on: false)
        bench.wait(1000)
        let before = bench.bytes(to: two).count
        call(bench)
        #expect(!bench.bytes(to: two).dropFirst(before).contains(Wire.on))
        #expect(!two.isOn && one.brightness == 20)
    }

    // MARK: The panel

    // REQ-CALL-LIGHTS-ON.C8: a setting can be kept only if a light in reach gives light that is known, and if that changes
    // anything.
    @Test func whenASettingCanBeKept() throws {
        let one = SimulatedLight("1"), two = SimulatedLight("2", isOn: true)
        let bench = try Bench.controlling([one, two], settings: [warm])
        func canKeep() throws -> Bool { try setting(bench).keep.isEnabled }
        #expect(try !canKeep())  // one is off, and the other unknown
        bench.app.perform(.keepForCalls)
        #expect(try setting(bench).useDefault == nil)
        bench.app.change(two.brightnessControl, to: 0)
        #expect(try !canKeep())
        bench.app.change(two.brightnessControl, to: 1)
        #expect(try canKeep())
        bench.app.perform(.keepForCalls)
        #expect(try !canKeep())
        bench.app.change(one.brightnessControl, to: 90)  // it is off, so this is not part of it
        #expect(try !canKeep())
        bench.app.setSwitch(.light(one.id), on: true)
        #expect(try canKeep())
        bench.radio.move(one, inRange: false)
        bench.wait(100)
        #expect(try !canKeep())
        bench.radio.move(two, inRange: false)
        bench.radio.move(one, inRange: true)
        bench.wait(2000)
        #expect(try canKeep())
        bench.app.perform(.useDefaultForCalls)
        #expect(try canKeep() && setting(bench).useDefault == nil)
    }

    // REQ-CALL-LIGHTS-ON.C8: each value a light gives counts as a change by itself, and so does white or colour. What it only
    // remembers does not.
    @Test(arguments: LightSetting.Mode.allCases) func whatCountsAsAChange(mode: LightSetting.Mode) throws {
        let light = SimulatedLight("1", isOn: true)
        let own = LightSetting(brightness: 20, kelvin: 3200, tint: 5, hue: 240, strength: 80, mode: mode)
        let bench = try Bench.controlling([light], settings: [own])
        func canKeep() throws -> Bool { try setting(bench).keep.isEnabled }
        bench.app.perform(.keepForCalls)
        #expect(try !canKeep())
        let white = [(light.warmthControl, 3200.0, 3300.0), (light.tintControl, 5, 6)]
        let colour = [(light.hueControl, 240.0, 241.0), (light.strengthControl, 80, 81)]
        let (given, remembered) = mode == .white ? (white, colour) : (colour, white)
        for (control, kept, other) in [(light.brightnessControl, 20, 21), (light.brightnessControl, 20, 30)] + given {
            bench.app.change(control, to: other)
            #expect(try canKeep())
            bench.app.change(control, to: kept)
            #expect(try !canKeep())
        }
        bench.app.choose(.light(light.id), mode == .white ? .colour : .white)
        #expect(try canKeep())
        for (control, _, other) in remembered { bench.app.change(control, to: other) }
        bench.app.choose(.light(light.id), mode)
        #expect(try !canKeep())
    }

    // REQ-CALL-LIGHTS-ON.C8: a light that would take the default and is now off can be kept as off.
    @Test func aLightWithoutAPartCanBeKeptOff() throws {
        let lit = SimulatedLight("1", isOn: true), away = SimulatedLight("2", isInRange: false)
        let bench = try Bench.controlling([lit, away], settings: [warm, blue])
        bench.app.perform(.keepForCalls)
        #expect(try !setting(bench).keep.isEnabled)
        bench.radio.move(away, inRange: true)
        bench.wait(2000)
        #expect(try setting(bench).keep.isEnabled)
        bench.app.perform(.keepForCalls)
        #expect(try setting(bench).notes == ["B stays off."])
    }

    // REQ-CALL-LIGHTS-ON.C8: a light that was kept on and is now off is a change by itself.
    @Test func aLightKeptOnCanBeKeptOff() throws {
        let lit = SimulatedLight("1", isOn: true), other = SimulatedLight("2", isOn: true)
        let bench = try Bench.controlling([lit, other], settings: [warm, blue])
        bench.app.perform(.keepForCalls)
        #expect(try !setting(bench).keep.isEnabled && setting(bench).notes.isEmpty)
        bench.app.setSwitch(.light(other.id), on: false)
        #expect(try setting(bench).keep.isEnabled)
        bench.app.perform(.keepForCalls)
        #expect(try setting(bench).notes == ["B stays off."])
        call(bench)
        #expect(look(lit) == .white(brightness: 20, kelvin: 3200, tint: 5) && look(other) == nil)
    }

    // DEC-LIGHTS-BORROWED-FOR-CALL: a light that shows its part as a call gives it, held to 30%, is unchanged, and keeps its
    // part when another light is kept anew. Every other level is a change, also above 30%.
    @Test(arguments: LightSetting.Mode.allCases) func aPartHeldToTheLimitIsUnchanged(mode: LightSetting.Mode) throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2", isOn: true)
        let own = LightSetting(brightness: 60, kelvin: 4000, hue: 120, strength: 70, mode: mode)
        let bench = try Bench.controlling([one, two], settings: [own, warm])
        func canKeep() throws -> Bool { try setting(bench).keep.isEnabled }
        func expectAChange(except unchanged: Set<Int>) throws {
            for level in [29, 30, 31, 59, 60, 61, 80] {
                bench.app.change(one.brightnessControl, to: Double(level))
                #expect(try canKeep() == !unchanged.contains(level), "\(level)%")
            }
        }
        bench.app.perform(.keepForCalls)
        call(bench)
        #expect(one.brightness == 30)
        #expect(try !canKeep())
        bench.app.change(two.brightnessControl, to: 10)
        #expect(try canKeep())
        bench.app.perform(.keepForCalls)
        #expect(try Settings(bytes: #require(bench.store.bytes)).lights.map(\.part?.setting?.brightness) == [60, 10])
        try expectAChange(except: [30, 60])

        bench.app.perform(.useDefaultForCalls)
        bench.app.change(one.brightnessControl, to: 30)
        bench.app.perform(.keepForCalls)
        try expectAChange(except: [30])
    }

    // REQ-CALL-LIGHTS-ON.C8, OBL-ACCESSIBLE-CONTROLS.C1: the panel says which setting calls use and how to keep one, and
    // its buttons have a name and a value.
    @Test func whatThePanelSaysAboutTheSetting() throws {
        let lit = SimulatedLight("1", isOn: true), nothing = SimulatedLight("2", isOn: true)
        let bench = try Bench.controlling([lit, nothing], settings: [warm, LightSetting(brightness: 0)])
        #expect(try setting(bench).text
            == "Calls use 30% and daylight white. Or set your lights and click Keep for Calls.")
        #expect(try setting(bench).keep.title == "Keep for Calls")
        #expect(try setting(bench).keep.spokenValue == "Calls use the default setting")
        bench.app.perform(.keepForCalls)
        #expect(try setting(bench).text
            == "Calls use your own setting. To change it, set your lights and click Keep for Calls.")
        #expect(try setting(bench).notes == ["B stays off."])
        #expect(try setting(bench).keep.spokenValue == "Calls use your own setting")
        #expect(try setting(bench).useDefault?.title == "Use the Default")
        #expect(try setting(bench).useDefault?.spokenValue == "Calls use your own setting")
    }

    // REQ-LIGHT-MANUAL-CONTROL.C4, REQ-CALL-LIGHTS-ON.C8: nothing moves under a control that is being dragged. Keeping a
    // setting from the keyboard meanwhile keeps the value it stands at.
    @Test func keepingWhileAControlIsMoved() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light], settings: [warm])
        bench.app.perform(.keepForCalls)
        call(bench)
        bench.app.perform(.useDefaultForCalls)
        bench.app.beginDrag(light.brightnessControl)
        let before = try setting(bench)
        endCall(bench)
        #expect(try setting(bench).notes == before.notes && !before.notes.isEmpty)
        bench.app.change(light.brightnessControl, to: 22)
        #expect(try setting(bench).keep.isEnabled)
        bench.app.perform(.keepForCalls)
        #expect(try setting(bench).notes.isEmpty)
        call(bench)
        #expect(light.brightness == 22)
    }

    // MARK: Keeping

    // REQ-SETTINGS-KEPT.C1: a file of the version before, in the middle of a call, is read, and the call goes on and ends as
    // it did then.
    @Test func settingsFromBeforeOwnSettingsAreRead() throws {
        let text = """
            {"version": 1, "calls": {"isAutomatic": true, "leftOut": [], "notes": [{"light": "1", "stand": "lit",
              "before": {"isOn": true, "setting": {"brightness": 45, "kelvin": 4300, "tint": 0, "hue": 30, "strength": 50,
              "mode": "white"}}}]},
             "lights": [{"id": "1", "name": "Desk", "white": {"brightness": 30, "kelvin": 5600, "tint": 0, "hue": 30,
              "strength": 50, "mode": "white"}}]}
            """
        let light = SimulatedLight("1")
        let bench = try Bench([light], store: MemoryStore([UInt8](text.utf8)), cameras: SimulatedCameras([
            Camera(id: Camera.builtIn.id, name: "Built-in", isInUse: true)]))
        bench.app.panelOpened()
        bench.wait(1000)
        #expect(bench.notices.isEmpty && bench.panel.lights.map(\.name) == ["Desk"])
        #expect(look(light) == default_)
        #expect(try setting(bench).useDefault == nil)
        endCall(bench)
        #expect(look(light) == .white(brightness: 45, kelvin: 4300, tint: 0))
    }
}
