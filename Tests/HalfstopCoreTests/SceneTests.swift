@testable import HalfstopCore
import Testing

@MainActor struct SceneTests {
    private let warm = LightSetting(brightness: 40, kelvin: 3200, tint: 5)
    private let blue = LightSetting(brightness: 70, hue: 240, strength: 80, mode: .colour)
    private let plain = LightSetting(brightness: 20, kelvin: 5600)
    private let warmLight = Output.white(brightness: 40, kelvin: 3200, tint: 5)
    private let blueLight = Output.colour(brightness: 70, hue: 240, strength: 80)
    private let plainLight = Output.white(brightness: 20, kelvin: 5600, tint: 0)

    /// A light as the test sees it: dark, or what it gives.
    private func seen(_ light: SimulatedLight) -> Output? { light.isOn ? light.output : nil }

    private func section(_ bench: Bench) throws -> ScenesSection { try #require(bench.panel.scenes) }
    private func naming(_ bench: Bench) throws -> SceneNaming { try #require(section(bench).naming) }
    private func names(_ bench: Bench) -> [String] { bench.panel.scenes?.scenes.map(\.choose.title) ?? [] }
    private func kept(_ bench: Bench) throws -> [LightScene] { try Settings(bytes: #require(bench.store.bytes)).scenes ?? [] }

    /// Saves as a user does, with the name that is suggested if none is given.
    private func save(_ bench: Bench, _ name: String? = nil) {
        bench.app.perform(.askToSaveScene)
        if let name { bench.app.nameScene(name) }
        bench.app.perform(.saveScene)
    }

    private func choose(_ bench: Bench, _ name: String, wait: Int = 1000) {
        bench.app.perform(.chooseScene(name))
        bench.wait(wait)
    }

    private func call(_ bench: Bench) {
        bench.cameras.use()
        bench.wait(1500)
    }

    private func endCall(_ bench: Bench) {
        bench.cameras.use(false)
        bench.wait(12_000)
    }

    private func lose(_ bench: Bench, _ light: SimulatedLight) {
        bench.radio.move(light, inRange: false)
        bench.wait(100)
    }

    private func find(_ bench: Bench, _ light: SimulatedLight) {
        bench.radio.move(light, inRange: true)
        bench.wait(1000)
    }

    /// One light that is on with `warm`, another that is off and has `blue`, and the scene "Evening" of both as they are.
    private func evening(store: MemoryStore? = nil) throws -> (Bench, SimulatedLight, SimulatedLight) {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2")
        let bench = try Bench.controlling([one, two], settings: [warm, blue])
        save(bench, "Evening")
        bench.forget()
        return (bench, one, two)
    }

    /// Sets both lights to something else than they have in "Evening".
    private func changeAll(_ bench: Bench, _ one: SimulatedLight, _ two: SimulatedLight) {
        bench.app.choose(.light(one.id), .colour)
        bench.app.change(one.brightnessControl, to: 90)
        bench.app.setSwitch(.light(one.id), on: false)
        bench.app.setSwitch(.light(two.id), on: true)
        bench.app.change(two.brightnessControl, to: 15)
        bench.wait(1000)
        bench.forget()
    }

    // MARK: Saving

    // REQ-LIGHT-SCENES.C1: a scene keeps whether each light is on and what it gives, a light at 0% as off, and choosing it
    // brings that back. Saving and replacing send nothing.
    @Test func theLightIsSavedAndBroughtBack() throws {
        let lights = [SimulatedLight("1", isOn: true), SimulatedLight("2", isOn: true), SimulatedLight("3"),
                      SimulatedLight("4", isOn: true)]
        let bench = try Bench.controlling(lights, settings: [warm, blue, plain, plain])
        bench.app.change(lights[3].brightnessControl, to: 0)
        bench.wait(1000)
        bench.forget()
        #expect(try section(bench).explanation == Texts.whatScenesAre)
        bench.app.perform(.askToSaveScene)
        #expect(try naming(bench).notes == [] && section(bench).explanation == nil)
        #expect(try naming(bench).save.title == "Save")
        bench.app.nameScene("Evening")
        bench.app.perform(.saveScene)
        #expect(names(bench) == ["Evening"])
        #expect(try section(bench).naming == nil && section(bench).explanation == nil)
        #expect(try kept(bench) == [LightScene(name: "Evening", parts: [
            .init(light: lights[0].id, setting: warm), .init(light: lights[1].id, setting: blue),
            .init(light: lights[2].id, setting: nil), .init(light: lights[3].id, setting: nil)])])
        save(bench, "Evening")
        bench.wait(1000)
        #expect(!bench.hasSentCommands)

        bench.app.choose(.all, .white)
        bench.app.change(ControlID(.all, .warmth), to: 7000)
        bench.app.change(ControlID(.all, .brightness), to: 55)
        bench.app.setSwitch(.all, on: true)
        bench.app.setSwitch(.light(lights[0].id), on: false)
        bench.wait(1000)
        choose(bench, "Evening")
        #expect(lights.map(seen) == [warmLight, blueLight, nil, nil])
        #expect(bench.panel.lights.map(\.power.isOn) == [true, true, false, false])
        #expect(Array(bench.levels.prefix(2)) == ["40%", "70%"])
    }

    // DEC-SCENE-SET-BY-HAND: a light that is away, or on with a setting nobody knows, is left out of a new scene, and the
    // panel says which and why before it is saved. In a scene that is replaced it keeps its part, and the panel says that.
    @Test(arguments: [true, false]) func aLightThatCannotBeSaved(isAway: Bool) throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2", isOn: true)
        let bench = try Bench.controlling([one, two], settings: [warm, isAway ? blue : nil])
        if isAway { lose(bench, two) }
        bench.app.perform(.askToSaveScene)
        #expect(try naming(bench).notes == [isAway ? "B is left out, because Halfstop can't reach it."
                                                : "B is left out, because its brightness isn't set yet."])
        #expect(try naming(bench).save.isEnabled)
        bench.app.nameScene("Evening")
        bench.app.perform(.saveScene)
        #expect(try kept(bench).map(\.parts) == [[.init(light: one.id, setting: warm)]])

        if isAway { find(bench, two) } else { bench.app.change(two.brightnessControl, to: 30) }
        let part = isAway ? blue : LightSetting(brightness: 30)
        save(bench, "Evening")
        #expect(try kept(bench).map(\.parts) == [[.init(light: one.id, setting: warm), .init(light: two.id, setting: part)]])
        bench.app.change(one.brightnessControl, to: 50)
        bench.app.change(two.brightnessControl, to: 99)
        bench.wait(100)
        lose(bench, two)
        bench.app.perform(.askToSaveScene)
        #expect(try naming(bench).notes == ["B is left out, because Halfstop can't reach it."])
        bench.app.nameScene("Evening")
        #expect(try naming(bench).notes == ["B stays as it was in this scene, because Halfstop can't reach it."])
        bench.app.perform(.saveScene)
        #expect(try kept(bench)[0].part(one.id)?.setting?.brightness == 50)
        #expect(try kept(bench)[0].part(two.id)?.setting == part)
    }

    enum Nothing: CaseIterable { case off, atZero, neverSet, away }

    // DEC-SCENE-SET-BY-HAND: without a light in reach that is on, above 0% and known, nothing can be saved, and the panel
    // says why to someone who is naming a scene. Their name stays until it can be.
    @Test(arguments: Nothing.allCases) func aSceneNeedsALightThatIsOn(nothing: Nothing) throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light], settings: [nothing == .neverSet ? nil : warm])
        switch nothing {
        case .off: bench.app.setSwitch(.light(light.id), on: false)
        case .atZero: bench.app.change(light.brightnessControl, to: 0)
        case .neverSet: break
        case .away: lose(bench, light)
        }
        #expect(try section(bench).save.isEnabled)
        bench.app.perform(.askToSaveScene)
        bench.app.nameScene("Night")
        #expect(try naming(bench).notes.last == Texts.cannotSaveScene)
        #expect(try !naming(bench).save.isEnabled)
        bench.app.perform(.saveScene)
        #expect(names(bench) == [])
        #expect(try naming(bench).name == "Night")

        switch nothing {
        case .off: bench.app.setSwitch(.light(light.id), on: true)
        case .atZero, .neverSet: bench.app.change(light.brightnessControl, to: 1)
        case .away: find(bench, light)
        }
        #expect(try naming(bench).name == "Night" && naming(bench).save.isEnabled && naming(bench).notes == [])
        bench.app.perform(.saveScene)
        #expect(names(bench) == ["Night"])
    }

    // DEC-SCENE-SET-BY-HAND: a name is suggested that no scene has, in capitals or not, and is used when none is typed, or
    // only spaces. Spaces at the ends of a name do not count.
    @Test func aNameIsSuggested() throws {
        let (bench, _, _) = try evening()
        bench.app.perform(.askToSaveScene)
        #expect(try naming(bench).name == "Scene 1" && naming(bench).suggestedName == "Scene 1")
        bench.app.perform(.saveScene)
        save(bench, "")
        save(bench, "  \t ")
        #expect(names(bench) == ["Evening", "Scene 1", "Scene 2", "Scene 3"])
        save(bench, " scene 4  ")
        bench.app.perform(.askToSaveScene)
        #expect(try naming(bench).name == "Scene 5")
        #expect(names(bench).last == "scene 4")
    }

    // DEC-SCENE-SET-BY-HAND: a name that a scene has, whatever its capitals and the spaces around it, replaces that scene,
    // and the button says so first. The scene keeps its place and takes the name as it is now typed.
    @Test(arguments: ["Evening", "EVENING", " evening "]) func aSceneIsReplacedByItsName(typed: String) throws {
        let (bench, one, two) = try evening()
        save(bench, "Night")
        changeAll(bench, one, two)
        bench.app.perform(.askToSaveScene)
        #expect(try naming(bench).save.title == "Save")
        bench.app.nameScene(typed)
        let name = typed.trimmingWhitespace()
        #expect(try naming(bench).save.title == "Replace" && naming(bench).save.spokenName == "Replace the scene \(name)")
        #expect(try naming(bench).name == typed)
        bench.app.perform(.saveScene)
        #expect(names(bench) == [name, "Night"])
        #expect(try kept(bench)[0].part(one.id)?.setting == nil)
        #expect(try kept(bench)[0].part(two.id)?.setting?.brightness == 15)
        #expect(!bench.hasSentCommands)
    }

    enum Moment: CaseIterable { case switchedBack, aboutToBeLit, answeredAndAboutToBeLit, missedItsReturn }

    // DEC-SCENE-SET-BY-HAND: a light that is being switched back after a call, or is about to be lit by one, is kept as it was
    // before. One that gets no return, as automatic lighting is off, is kept as the panel shows it. Shown off, it needs no
    // setting, so no note says that it is left out, also when its setting was never known.
    @Test(arguments: Moment.allCases, [true, false]) func aLightBetweenTwoStates(moment: Moment, wasOn: Bool) throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2", isOn: wasOn)
        let isNeverSet = moment == .missedItsReturn && wasOn  // it is then shown off
        let bench = try Bench.controlling([one, two], settings: [warm, isNeverSet ? nil : blue])
        if wasOn {
            // A call then switches it off.
            bench.app.setSwitch(.light(two.id), on: false)
            bench.app.perform(.keepForCalls)
            bench.app.setSwitch(.light(two.id), on: true)
            bench.wait(1000)
        }
        if moment == .aboutToBeLit {
            bench.radio.delays.answering = 0.3
            bench.cameras.use()
            bench.wait(50)
        } else {
            call(bench)
            two.loses = { $0 == (wasOn ? Wire.on : Wire.off) }
            endCall(bench)
            #expect(two.isOn == !wasOn)
        }
        if moment == .answeredAndAboutToBeLit {
            // It has said that it missed its return, and is sent the light of the next call a moment later.
            bench.radio.delays.answering = 0.01
            bench.cameras.use()
            for _ in 0..<20 where bench.row(two)?.power.isOn == wasOn { bench.wait(5) }
            #expect(bench.row(two)?.power.isOn == !wasOn && two.isOn == !wasOn)
        }
        if moment == .missedItsReturn {
            bench.radio.delays.answering = 0.3
            bench.cameras.use()
            bench.wait(50)
            bench.app.setAutomatic(false)
            bench.wait(5000)
            #expect(bench.row(two)?.power.isOn == !wasOn)
        }
        bench.app.perform(.askToSaveScene)
        #expect(try naming(bench).notes == [])
        bench.app.nameScene("Evening")
        bench.app.perform(.saveScene)
        let isOn = moment == .missedItsReturn ? !wasOn : wasOn
        let parts = try kept(bench)[0].parts
        #expect(parts.map(\.light) == [one.id, two.id])
        #expect(parts[0].setting == warm)
        #expect(parts[1].setting == (isOn ? blue : nil))
    }

    // DEC-SCENE-SET-BY-HAND: a light that is being switched back is kept as it was before the call, also while its "off"
    // still waits its turn and the panel shows it on.
    @Test func aLightWhoseSwitchBackWaitsItsTurn() throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2")
        let bench = try Bench.controlling([one, two], settings: [warm, blue])
        call(bench)
        // The camera stops when it must for the hold to pass just after a routine question, so that the "off" has to wait
        // for the spacing of commands.
        let asked = try #require(bench.sent.last { $0.light == two.id && $0.bytes == Wire.question }).at
        let hold = Int(Limits.hold * 1000), interval = Int(Limits.askingRegularly * 1000)
        var stop = asked + Int(Limits.spacing * 1000) / 2 - hold
        while stop < bench.clock.milliseconds { stop += interval }
        bench.wait(stop - bench.clock.milliseconds)
        bench.cameras.use(false)
        bench.wait(hold)
        #expect(bench.row(two)?.power.isOn == true && two.isOn)
        save(bench, "Evening")
        #expect(try kept(bench).map(\.parts) == [[.init(light: one.id, setting: warm), .init(light: two.id, setting: nil)]])
        bench.wait(100)
        #expect(!two.isOn)
    }

    // DEC-SCENE-SET-BY-HAND: the only light, on as it got no return with automatic lighting off, can be saved as it is
    // shown, and no note says otherwise.
    @Test func theOnlyLightMissedItsReturn() throws {
        let light = SimulatedLight("1")
        let bench = try Bench.controlling([light], settings: [blue])
        call(bench)
        light.loses = { $0 == Wire.off }
        endCall(bench)
        bench.radio.delays.answering = 0.3
        bench.cameras.use()
        bench.wait(50)
        bench.app.setAutomatic(false)
        bench.wait(5000)
        #expect(bench.row(light)?.power.isOn == true)
        bench.app.perform(.askToSaveScene)
        #expect(try naming(bench).save.isEnabled && naming(bench).notes == [])
        bench.app.perform(.saveScene)
        #expect(try kept(bench).map(\.parts) == [[.init(light: light.id, setting: blue)]])
    }

    // DEC-LIGHTS-BORROWED-FOR-CALL: what the user keeps for calls counts such a light as what it is still owed.
    @Test func keepingForCallsCountsTheMissedReturn() throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2")
        let bench = try Bench.controlling([one, two], settings: [warm, blue])
        call(bench)
        two.loses = { $0 == Wire.off }
        endCall(bench)
        bench.radio.delays.answering = 0.3
        bench.cameras.use()
        bench.wait(50)
        bench.app.setAutomatic(false)
        bench.wait(1000)
        bench.app.perform(.keepForCalls)
        #expect(try Settings(bytes: #require(bench.store.bytes)).lights[1].part?.isOn == false)
    }

    // MARK: One question at a time

    // REQ-LIGHT-SCENES.C2: a scene is deleted only by the answer, for good and for no other scene, and no light changes.
    @Test func aSceneIsDeletedByTheAnswer() throws {
        let (bench, _, _) = try evening()
        save(bench, "Night")
        bench.app.perform(.deleteScene("Evening"))
        #expect(names(bench) == ["Evening", "Night"])
        bench.app.perform(.askToDeleteScene("Evening"))
        let rows = try section(bench).scenes
        #expect(rows[0].deletion?.text == "Delete Evening? Your lights stay as they are. You can't undo this.")
        #expect(!rows[0].delete.isEnabled && rows[1].delete.isEnabled && rows[1].deletion == nil)
        bench.app.perform(.deleteScene("Night"))
        bench.app.perform(.keepScene("Night"))
        #expect(try section(bench).scenes[0].deletion != nil)
        bench.app.perform(.keepScene("Evening"))
        #expect(try section(bench).scenes.map(\.deletion) == [nil, nil])
        bench.app.perform(.deleteScene("Evening"))
        #expect(names(bench) == ["Evening", "Night"])

        bench.app.perform(.askToDeleteScene("Evening"))
        bench.app.perform(.deleteScene("Evening"))
        #expect(names(bench) == ["Night"])
        #expect(try kept(bench).map(\.name) == ["Night"])
        #expect(try section(bench).scenes[0].deletion == nil)
        bench.app.perform(.chooseScene("Evening"))
        bench.wait(1000)
        #expect(!bench.hasSentCommands)
        bench.app.perform(.askToDeleteScene("Night"))
        bench.app.perform(.deleteScene("Night"))
        #expect(try section(bench).explanation == Texts.whatScenesAre)
    }

    enum No: CaseIterable { case cancel, closing, sleep, quitting }

    // DEC-SCENE-SET-BY-HAND: closing the panel, sleep and quitting answer with no, and drop a name that was being typed.
    @Test(arguments: No.allCases, [true, false]) func leavingIsNo(no: No, isNaming: Bool) throws {
        let (bench, _, _) = try evening()
        bench.app.perform(isNaming ? .askToSaveScene : .askToDeleteScene("Evening"))
        if isNaming { bench.app.nameScene("Night") }
        switch no {
        case .cancel: bench.app.perform(isNaming ? .cancelSavingScene : .keepScene("Evening"))
        case .closing: bench.app.panelClosed()
        case .sleep: bench.app.prepareToSleep {}
        case .quitting: bench.app.prepareToQuit {}
        }
        #expect(try section(bench).naming == nil && section(bench).scenes.map(\.deletion) == [nil])
        bench.app.perform(isNaming ? .saveScene : .deleteScene("Evening"))
        bench.app.nameScene("Night")
        bench.app.perform(.saveScene)
        #expect(names(bench) == ["Evening"])
        #expect(try kept(bench).map(\.name) == ["Evening"])
        guard no != .quitting else { return }
        bench.app.woke()
        bench.app.panelOpened()
        bench.app.perform(.askToSaveScene)
        #expect(try naming(bench).name == "Scene 1")
    }

    // DEC-SCENE-SET-BY-HAND: asking to save a scene, to delete one or to remove a light closes the other two.
    @Test func onlyOneThingIsAsked() throws {
        let (bench, one, _) = try evening()
        let asks: [PanelAction] = [.askToSaveScene, .askToDeleteScene("Evening"), .askToRemove(one.id)]
        func open() throws -> [Bool] {
            try [section(bench).naming != nil, section(bench).scenes[0].deletion != nil, bench.row(one)?.removal != nil]
        }
        for first in asks.indices {
            for second in asks.indices where second != first {
                bench.app.perform(asks[first])
                #expect(try open() == asks.indices.map { $0 == first })
                bench.app.perform(asks[second])
                #expect(try open() == asks.indices.map { $0 == second })
            }
        }
        // The answers to a question that is closed do nothing, and a name that is being typed is not dropped by asking again.
        bench.app.perform(.askToSaveScene)
        bench.app.nameScene("Night")
        for answer in [PanelAction.remove(one.id), .keepLight(one.id), .deleteScene("Evening"), .keepScene("Evening"),
                       .askToSaveScene, .askToDeleteScene("Morning")] { bench.app.perform(answer) }
        #expect(try naming(bench).name == "Night")
        #expect(names(bench) == ["Evening"] && bench.panel.lights.count == 2)
        bench.app.perform(.askToRemove(one.id))
        bench.app.perform(.cancelSavingScene)
        #expect(bench.row(one)?.removal != nil)
    }

    // DEC-SCENE-SET-BY-HAND: a name being typed stays as it is, whatever the lights and the cameras do.
    @Test func aNameBeingTypedStays() throws {
        let (bench, one, two) = try evening()
        bench.app.perform(.askToSaveScene)
        bench.app.nameScene(" Nig")
        func stays() throws { #expect(try naming(bench).name == " Nig") }
        lose(bench, one)
        try stays()
        lose(bench, two)
        try stays()
        find(bench, one)
        find(bench, two)
        try stays()
        call(bench)
        try stays()
        endCall(bench)
        try stays()
        bench.app.perform(.saveScene)
        #expect(names(bench) == ["Evening", "Nig"])
    }

    // MARK: Choosing

    // REQ-LIGHT-SCENES.C1: every light in reach is told, also where the panel shows the same already, as the light may have
    // been changed at its own controls. The white or colour that it does not give in the scene stays as it was set last.
    @Test func everyLightIsTold() throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2", isOn: true), three = SimulatedLight("3")
        let bench = try Bench.controlling([one, two, three], settings: [warm, blue, plain])
        save(bench, "Evening")
        choose(bench, "Evening")
        #expect(bench.commands(to: one) == [Wire.on, Wire.white(40, 3200, tint: 5)])
        #expect(bench.commands(to: two) == [Wire.on, Wire.colour(70, 240, 80)])
        #expect(bench.commands(to: three) == [Wire.off])

        bench.app.choose(.light(one.id), .colour)
        bench.app.change(one.hueControl, to: 120)
        bench.app.change(one.strengthControl, to: 33)
        bench.app.change(two.hueControl, to: 10)
        bench.app.change(two.strengthControl, to: 20)
        bench.app.choose(.light(two.id), .white)
        bench.app.change(two.warmthControl, to: 2900)
        bench.app.change(two.tintControl, to: -12)
        bench.wait(1000)
        choose(bench, "Evening")
        #expect(seen(one) == warmLight && seen(two) == blueLight)
        bench.app.choose(.light(one.id), .colour)
        bench.app.choose(.light(two.id), .white)
        bench.wait(1000)
        #expect(seen(one) == .colour(brightness: 40, hue: 120, strength: 33))
        #expect(seen(two) == .white(brightness: 70, kelvin: 2900, tint: -12))
    }

    // DEC-SCENE-SET-BY-HAND: a light that the scene has off is switched off, and keeps the values it is shown with.
    @Test func aLightThatIsOffKeepsItsValues() throws {
        let (bench, one, two) = try evening()
        bench.app.setSwitch(.light(two.id), on: true)
        bench.app.choose(.light(two.id), .white)
        bench.app.change(two.warmthControl, to: 4500)
        bench.app.change(two.brightnessControl, to: 12)
        bench.wait(1000)
        choose(bench, "Evening")
        #expect(!two.isOn && seen(one) == warmLight)
        #expect(bench.row(two)?.brightness.valueText == "12%")
        bench.app.setSwitch(.light(two.id), on: true)
        bench.wait(1000)
        #expect(seen(two) == .white(brightness: 12, kelvin: 4500, tint: 0))
    }

    // REQ-LIGHT-SCENES.C1: a light that is not in the scene is left alone, also one that was added afterwards.
    @Test func otherLightsAreLeftAlone() throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2", isOn: true, isInRange: false)
        let three = SimulatedLight("3", isOn: true)
        let bench = try Bench([one, two, three], added: [ManagedLight(id: one.id, name: "A", setting: warm),
                                                         ManagedLight(id: two.id, name: "B", setting: blue)])
        bench.app.panelOpened()
        bench.wait(1000)
        save(bench, "Evening")
        find(bench, two)
        bench.app.perform(.addLight)
        bench.wait(0)
        bench.app.perform(.add(three.id))
        bench.app.perform(.finishAdding)
        bench.app.change(three.brightnessControl, to: 77)
        bench.app.setSwitch(.light(one.id), on: false)
        bench.wait(1000)
        bench.forget()
        let rows = [bench.row(two), bench.row(three)]
        choose(bench, "Evening")
        #expect(seen(one) == warmLight)
        #expect(bench.commands(to: two).isEmpty && bench.commands(to: three).isEmpty)
        #expect([bench.row(two), bench.row(three)] == rows)
    }

    // REQ-LIGHT-SCENES.C1, DEC-SCENE-SET-BY-HAND: the comfort limit is for calls. The scene gives what was saved, also above
    // 30% and during a call.
    @Test(arguments: [30, 31, 100], [true, false]) func noComfortLimit(brightness: Int, inCall: Bool) throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light], settings: [LightSetting(brightness: Double(brightness), kelvin: 3200)])
        save(bench, "Bright")
        bench.app.change(light.brightnessControl, to: 5)
        if inCall { call(bench) }
        choose(bench, "Bright")
        #expect(seen(light) == .white(brightness: brightness, kelvin: 3200, tint: 0))
    }

    // DEC-SCENE-SET-BY-HAND: a value that the user is moving counts first, so a scene is saved with it, and a chosen scene is
    // not overwritten by it.
    @Test func whatIsBeingMovedIsTakenFirst() throws {
        let (bench, one, _) = try evening()
        bench.app.beginDrag(one.brightnessControl)
        bench.app.change(one.brightnessControl, to: 61)
        save(bench, "Night")
        #expect(try kept(bench)[1].part(one.id)?.setting?.brightness == 61)
        bench.app.change(one.brightnessControl, to: 62)  // the control was let go by saving
        bench.wait(1000)
        bench.app.beginDrag(one.brightnessControl)
        bench.app.change(one.brightnessControl, to: 80)
        choose(bench, "Evening")
        bench.app.endDrag(one.brightnessControl)
        bench.wait(1000)
        #expect(seen(one) == warmLight)
        #expect(bench.row(one)?.brightness.valueText == "40%")
    }

    // DEC-SCENE-SET-BY-HAND: a scene can be chosen while one of its lights is in reach, also one that it has off.
    @Test func aSceneNeedsALightInReach() throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2"), three = SimulatedLight("3", isOn: true, isInRange: false)
        let bench = try Bench.controlling([one, two, three], settings: [warm, blue, plain])
        save(bench, "Evening")  // without the third
        find(bench, three)
        func isOffered() throws -> Bool { try section(bench).scenes[0].choose.isEnabled }
        #expect(try isOffered())
        #expect(try section(bench).scenes[0].choose.spokenValue == "At least one of its lights can be reached")
        lose(bench, one)
        #expect(try isOffered())
        #expect(try section(bench).scenes[0].choose.spokenValue == "At least one of its lights can be reached")
        lose(bench, two)
        #expect(try !isOffered())
        #expect(try section(bench).scenes[0].choose.spokenValue == "None of its lights can be reached")
        bench.app.perform(.chooseScene("Evening"))
        find(bench, one)
        find(bench, two)
        #expect(bench.commands(to: two).isEmpty && !bench.commands(to: one).contains(Wire.on))
        #expect(try isOffered())
    }

    // DEC-SCENE-SET-BY-HAND: once a scene is chosen, brightness for all lights goes by the values then shown, and by nothing
    // that was kept from before, although this scene changes no brightness.
    @Test func brightnessForAllAfterwards() throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2", isOn: true)
        let bench = try Bench.controlling([one, two], settings: [LightSetting(brightness: 100), LightSetting(brightness: 50)])
        let all = ControlID(.all, .brightness)
        bench.app.change(all, to: 1)  // the second is at half a percent, and shown at 1
        #expect(bench.levels == ["1%", "1%"])
        save(bench, "Dim")
        choose(bench, "Dim")
        bench.app.change(all, to: 80)
        #expect(bench.levels == ["80%", "80%"])
    }

    // DEC-SCENE-SET-BY-HAND: that holds for the lights that are not in the scene too, whether or not it changes a brightness,
    // also when the light that is in it is then away.
    @Test(arguments: [50, 1]) func brightnessForLightsOutsideTheScene(inScene: Int) throws {
        let lights = ["1", "2", "3"].map { SimulatedLight($0, isOn: true) }
        let bench = try Bench.controlling(lights, settings: [LightSetting(brightness: Double(inScene)), nil, nil])
        save(bench, "One")
        for (light, brightness) in zip(lights, [100.0, 50, 25]) { bench.app.change(light.brightnessControl, to: brightness) }
        bench.app.change(ControlID(.all, .brightness), to: 1)
        choose(bench, "One")
        #expect(bench.levels == ["\(inScene)%", "1%", "1%"])
        lose(bench, lights[0])
        bench.app.change(ControlID(.all, .brightness), to: 80)
        #expect(bench.levels == ["\(inScene)%", "80%", "80%"])
    }

    // REQ-SETTINGS-KEPT.C1: what a chosen scene sets is saved in one step, and before a light is told.
    @Test func aChosenSceneIsSavedFirst() throws {
        let (bench, one, two) = try evening()
        changeAll(bench, one, two)
        var sent: [Int] = []
        bench.store.onWrite = { _ in sent.append(bench.sent.count) }
        bench.app.perform(.chooseScene("Evening"))
        #expect(sent == [0] && bench.hasSentCommands)
        #expect(try Settings(bytes: #require(bench.store.bytes)).lights[0].setting?.output == warmLight)
    }

    // MARK: Calls and lights that are away

    // DEC-LIGHTS-BORROWED-FOR-CALL: a scene chosen during a call lasts until the call ends. Then every light is as it was
    // before, and what the user keeps for calls is as it was too.
    @Test func aSceneDuringACall() throws {
        let (bench, one, two) = try evening()
        bench.app.perform(.keepForCalls)
        changeAll(bench, one, two)
        let before = bench.panel.lights
        call(bench)
        choose(bench, "Evening", wait: 30_000)
        #expect(seen(one) == warmLight && !two.isOn)
        endCall(bench)
        #expect(!one.isOn && seen(two) == .colour(brightness: 15, hue: 240, strength: 80))
        #expect(bench.panel.lights == before)
        #expect(try Settings(bytes: #require(bench.store.bytes)).lights.map(\.part)
            == [LightState(isOn: true, setting: warm), LightState(isOn: false)])
        call(bench)
        #expect(seen(one) == .white(brightness: 30, kelvin: 3200, tint: 5) && !two.isOn)
    }

    // DEC-SCENE-SET-BY-HAND, DEC-LIGHTS-BORROWED-FOR-CALL: the call keeps the lights that are not in the chosen scene. They
    // are told nothing at the choice, one that the call has yet to reach is still lit, and all return when it ends.
    @Test(arguments: [false, true]) func aSceneLeavesOtherLightsToTheCall(hasCameraStopped: Bool) throws {
        let lights = ["1", "2", "3"].map { SimulatedLight($0, isOn: $0 == "1") }
        let bench = try Bench.controlling(lights, settings: [warm, blue, plain])
        for light in lights[1...] { lose(bench, light) }
        save(bench, "First")
        find(bench, lights[1])
        call(bench)
        #expect(lights[1].isOn)
        if hasCameraStopped {
            bench.cameras.use(false)
            bench.wait(3000)
        }
        bench.forget()
        choose(bench, "First")
        #expect(seen(lights[0]) == warmLight)
        #expect(bench.commands(to: lights[1]).isEmpty && lights[1].isOn)
        find(bench, lights[2])
        #expect(lights[2].isOn)
        endCall(bench)
        #expect(lights.map(\.isOn) == [true, false, false])
    }

    // DEC-LIGHTS-BORROWED-FOR-CALL: chosen once the last camera has stopped, a scene stays. If a camera is used again in time,
    // it lasts until that is over.
    @Test(arguments: [false, true]) func aSceneAfterTheCameraHasStopped(isUsedAgain: Bool) throws {
        let (bench, one, two) = try evening()
        changeAll(bench, one, two)
        call(bench)
        bench.cameras.use(false)
        bench.wait(3000)
        choose(bench, "Evening")
        if isUsedAgain { call(bench) }
        #expect(seen(one) == warmLight && !two.isOn)
        endCall(bench)
        #expect(one.isOn == !isUsedAgain && two.isOn == isUsedAgain)
        if !isUsedAgain { #expect(seen(one) == warmLight) }
    }

    // DEC-SCENE-SET-BY-HAND: a light that is still owed its return takes the scene instead.
    @Test func aSceneInsteadOfAReturn() throws {
        let (bench, one, two) = try evening()
        changeAll(bench, one, two)
        call(bench)
        one.loses = { $0 == Wire.off }
        two.loses = { $0 == Wire.colour(15, 240, 80) || $0 == Wire.question }
        endCall(bench)
        #expect(one.isOn)
        bench.app.perform(.chooseScene("Evening"))
        bench.wait(100)
        one.loses = nil
        two.loses = nil
        bench.wait(20_000)
        #expect(seen(one) == warmLight && !two.isOn)
        #expect(bench.panel.lights.map(\.power.isOn) == [true, false])
    }

    // DEC-RETURNING-LIGHT: a light of the scene that is away takes its part when it comes back, and is switched on or off.
    // During a call it does so too, and returns when the call ends.
    @Test(arguments: [true, false], [true, false]) func aLightThatIsAwayTakesItsPart(isOnInScene: Bool, inCall: Bool) throws {
        let (bench, one, two) = try evening()
        changeAll(bench, one, two)
        if inCall { call(bench) }
        let away = isOnInScene ? one : two, near = isOnInScene ? two : one
        lose(bench, away)
        choose(bench, "Evening")
        #expect(near.isOn == !isOnInScene)
        #expect(bench.row(away)?.power.isOn == isOnInScene)
        bench.wait(60_000)
        away.isOn = !isOnInScene
        find(bench, away)
        #expect(seen(away) == (isOnInScene ? warmLight : nil))
        guard inCall else { return }
        endCall(bench)
        #expect(!one.isOn && seen(two) == .colour(brightness: 15, hue: 240, strength: 80))
    }

    enum End: CaseIterable { case confirmed, newerSwitch, litByACall, givenBack, removed, quitting }

    // DEC-RETURNING-LIGHT: that wait is over once the light has confirmed the switch, with a newer one, when a call lights
    // the light or gives it back, when the light is removed, and when the application quits.
    @Test(arguments: End.allCases) func theWaitEnds(end: End) throws {
        var (bench, one, two) = try evening()
        changeAll(bench, one, two)
        if end == .givenBack { call(bench) }
        lose(bench, one)
        choose(bench, "Evening")
        switch end {
        case .confirmed:
            find(bench, one)
            #expect(one.isOn)
            lose(bench, one)
            one.isOn = false  // by its own switch
        case .newerSwitch:
            bench.app.setSwitch(.all, on: false)
        case .litByACall:
            call(bench)
            find(bench, one)
            // It is lit, and returns to what the scene gave it.
            #expect(seen(one) == .white(brightness: 30, kelvin: 5600, tint: 0))
            endCall(bench)
            #expect(seen(one) == warmLight)
            lose(bench, one)
            one.isOn = false
        case .givenBack:
            endCall(bench)
        case .removed:
            bench.app.perform(.askToRemove(one.id))
            bench.app.perform(.remove(one.id))
        case .quitting:
            bench.app.prepareToQuit {}
            bench.wait(3000)
            one = SimulatedLight("1", isInRange: false)
            bench = try Bench([one, SimulatedLight("2")], store: MemoryStore(bench.store.bytes))
            bench.app.panelOpened()
            bench.wait(1000)
        }
        bench.forget()
        find(bench, one)
        bench.wait(20_000)
        #expect(!one.isOn)
        #expect(!bench.commands(to: one).contains(Wire.on))
    }

    // MARK: Keeping

    // REQ-SETTINGS-KEPT.C4: every scene is as before after a restart, and gives the same.
    @Test func scenesAreKept() throws {
        let (before, _, two) = try evening()
        before.app.setSwitch(.light(two.id), on: true)
        before.wait(1000)
        save(before, "Ärger & \"Spaß\"")
        let one = SimulatedLight("1"), other = SimulatedLight("2")
        let bench = try Bench([one, other], store: MemoryStore(before.store.bytes))
        bench.app.panelOpened()
        bench.wait(1000)
        #expect(names(bench) == ["Evening", "Ärger & \"Spaß\""])
        #expect(bench.panel.scenes == before.panel.scenes)
        #expect(!bench.hasSentCommands)
        choose(bench, "Ärger & \"Spaß\"")
        #expect(seen(one) == warmLight && seen(other) == blueLight)
        choose(bench, "Evening")
        #expect(seen(one) == warmLight && !other.isOn)
        #expect(try kept(bench) == kept(before))
    }

    // REQ-SETTINGS-KEPT.C4: a file from before scenes is read with all it holds, and has none.
    @Test func settingsFromBeforeScenesAreRead() throws {
        let text = """
            {"version": 1, "hasAnsweredLoginOffer": true, "calls": {"isAutomatic": false, "leftOut": ["camera-2"], "notes": []},
             "lights": [{"id": "1", "name": "Desk", "part": {"isOn": false}, "white": {"brightness": 30, "kelvin": 4300,
              "tint": 2, "hue": 40, "strength": 60, "mode": "white"}}]}
            """
        let bench = try Bench([SimulatedLight("1", isOn: true)], store: MemoryStore([UInt8](text.utf8)))
        bench.app.panelOpened()
        bench.wait(100)
        #expect(bench.notices.isEmpty && names(bench) == [])
        save(bench, "Evening")
        let kept = try Settings(bytes: #require(bench.store.bytes))
        #expect(kept.lights[0].name == "Desk" && kept.lights[0].part == LightState(isOn: false))
        #expect(kept.lights[0].setting == LightSetting(brightness: 30, kelvin: 4300, tint: 2, hue: 40, strength: 60))
        #expect(kept.calls == KeptCalls(isAutomatic: false, leftOut: [CameraID("camera-2")]))
        #expect(kept.hasAnsweredLoginOffer == true && kept.scenes?.count == 1)
    }

    // REQ-SETTINGS-KEPT.C4, DEC-REMOVED-LIGHT: what does not hold together is put right when it is read: a light that is not
    // managed is taken out, a scene in which no light is on is dropped, and the first of two with one name stays.
    @Test func keptScenesArePutRight() throws {
        let on = #"{"brightness": 40, "kelvin": 3200, "tint": 5}"#
        let text = """
            {"version": 1, "lights": [{"id": "1", "name": "Desk"}, {"id": "2", "name": "Window"}], "scenes": [
              {"name": "Gone", "parts": [{"light": "9", "setting": \(on)}, {"light": "1"}]},
              {"name": "Evening", "parts": [{"light": "9", "setting": \(on)}, {"light": "1", "setting": \(on)}]},
              {"name": "Dark", "parts": [{"light": "1"}]},
              {"name": "EVENING ", "parts": [{"light": "2", "setting": \(on)}]},
              {"name": "gone", "parts": [{"light": "2", "setting": \(on)}]}]}
            """
        let bench = try Bench([SimulatedLight("1"), SimulatedLight("2")], store: MemoryStore([UInt8](text.utf8)))
        bench.app.panelOpened()
        bench.wait(100)
        #expect(bench.notices.isEmpty)
        bench.app.perform(.declineLoginOffer)
        #expect(try kept(bench) == [
            LightScene(name: "Evening", parts: [.init(light: LightID("1"), setting: warm)]),
            LightScene(name: "gone", parts: [.init(light: LightID("2"), setting: warm)])])
    }

    // REQ-SETTINGS-KEPT.C4: the panel says so while a scene, or that one is gone, could not be saved for good.
    @Test(arguments: [true, false]) func aSceneThatCannotBeKept(isDeleting: Bool) throws {
        let (bench, _, _) = try evening()
        bench.store.canWrite = false
        if isDeleting {
            bench.app.perform(.askToDeleteScene("Evening"))
            bench.app.perform(.deleteScene("Evening"))
        } else {
            save(bench, "Night")
        }
        #expect(names(bench) == (isDeleting ? [] : ["Evening", "Night"]))
        #expect(bench.notices == ["Halfstop couldn't save its settings. Your last change may be gone after a restart."])
        bench.store.canWrite = true
        save(bench, "Morning")
        #expect(bench.notices.isEmpty)
    }

    // REQ-SETTINGS-KEPT.C1: both notices about settings that could not be read say that it is about scenes too.
    @Test(arguments: [true, false]) func theNoticeCoversScenes(canSetAside: Bool) throws {
        let store = MemoryStore([1])
        store.canSetAside = canSetAside
        let bench = try Bench(store: store)
        bench.app.panelOpened()
        #expect(try #require(bench.notices.first).hasPrefix("Your saved lights and scenes couldn't be read"))
    }

    // DEC-REMOVED-LIGHT: a removed light leaves every scene, and a scene in which no light is on any more goes with it. The
    // question says so first. Added again, the light is in no scene.
    @Test func aRemovedLightLeavesItsScenes() throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2", isOn: true), three = SimulatedLight("3")
        let bench = try Bench.controlling([one, two, three], settings: [warm, blue, plain])
        func question(_ light: SimulatedLight) throws -> String {
            bench.app.perform(.askToRemove(light.id))
            return try #require(bench.row(light)?.removal).text
        }
        let plainQuestion = "Remove A? The light stays as it is now, and Halfstop leaves it alone."
        #expect(try question(one) == plainQuestion)
        save(bench, "Both")
        #expect(try question(one) == plainQuestion + " It is also taken out of your scenes.")
        bench.app.setSwitch(.light(two.id), on: false)
        save(bench, "First")
        #expect(try question(one) == plainQuestion + " It is also taken out of your scenes."
            + " This deletes the scene First, as no other light is on in it.")
        save(bench, "Second")
        save(bench, "Third")
        #expect(try question(one) == plainQuestion + " It is also taken out of your scenes."
            + " This deletes the scenes First, Second and Third, as no other light is on in them.")
        #expect(try question(three).hasSuffix("It is also taken out of your scenes."))

        bench.app.perform(.askToRemove(one.id))
        bench.app.perform(.remove(one.id))
        #expect(names(bench) == ["Both"])
        #expect(try kept(bench).map(\.parts) == [[.init(light: two.id, setting: blue), .init(light: three.id, setting: nil)]])
        bench.app.perform(.addLight)
        bench.wait(1000)
        bench.app.perform(.add(one.id))
        bench.app.perform(.finishAdding)
        bench.wait(1000)
        #expect(try question(one).hasSuffix("Halfstop leaves it alone."))
        bench.app.setSwitch(.light(one.id), on: false)
        bench.wait(1000)
        bench.forget()
        choose(bench, "Both")
        #expect(bench.commands(to: one).isEmpty && seen(two) == blueLight)
    }

    // DEC-REMOVED-LIGHT: with the last light the scenes are gone, and nothing is left to save.
    @Test func theLastLightTakesTheScenes() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light], settings: [warm])
        save(bench)
        bench.app.perform(.askToRemove(light.id))
        bench.app.perform(.remove(light.id))
        #expect(bench.panel.scenes == nil)
        #expect(try kept(bench) == [])
        bench.app.perform(.askToSaveScene)
        bench.app.perform(.addLight)
        bench.wait(1000)
        bench.app.perform(.add(light.id))
        #expect(try section(bench).naming == nil && section(bench).scenes.isEmpty)
    }

    // MARK: The panel

    // REQ-LIGHT-STATUS.C2: while a control is moved, nothing that stands here comes, goes or changes its words, only what can
    // be used does. Once it is let go, the panel follows.
    @Test(arguments: [true, false]) func nothingShiftsWhileAControlIsMoved(isNaming: Bool) throws {
        let (bench, one, two) = try evening()
        bench.app.perform(isNaming ? .askToSaveScene : .askToDeleteScene("Evening"))
        func shape() throws -> [String?] {
            let section = try section(bench)
            return [section.title, section.save.title, section.explanation, section.naming?.name, section.naming?.save.title]
                + (section.naming?.notes ?? []) + section.scenes.flatMap { [$0.choose.title, $0.delete.title, $0.deletion?.text] }
        }
        var before = try shape()
        bench.app.beginDrag(one.brightnessControl)
        bench.app.change(one.brightnessControl, to: 30)
        lose(bench, two)
        #expect(try shape() == before)
        if isNaming {
            bench.app.nameScene("Night")  // what the user types shows at once, and the notes with it
            #expect(try naming(bench).notes.count == 1)
            before = try shape()
        }
        bench.app.change(one.brightnessControl, to: 0)
        #expect(try shape() == before)
        if isNaming { #expect(try !naming(bench).save.isEnabled) }
        lose(bench, one)
        #expect(try shape() == before)
        #expect(try !section(bench).scenes[0].choose.isEnabled)
        bench.app.endDrag(one.brightnessControl)
        #expect(try (shape() == before) == !isNaming)
        if isNaming { #expect(try naming(bench).notes.count == 3) }
    }

    // OBL-ACCESSIBLE-CONTROLS.C2: each button says which scene it is for, and no two that can be used say the same.
    @Test func everyControlNamesItsScene() throws {
        let (bench, one, _) = try evening()
        save(bench, "Night")
        func spoken() throws -> [String] {
            let section = try section(bench)
            let buttons = [section.save, section.naming?.save, section.naming?.cancel].compactMap(\.self)
                + section.scenes.flatMap { [$0.choose, $0.delete, $0.deletion?.cancel, $0.deletion?.remove].compactMap(\.self) }
            return buttons.filter(\.isEnabled).map(\.spokenName)
        }
        #expect(try spoken() == ["Save your lights as a scene", "Choose the scene Evening", "Delete the scene Evening",
                                 "Choose the scene Night", "Delete the scene Night"])
        bench.app.perform(.askToDeleteScene("Night"))
        #expect(try Array(spoken().suffix(3)) == ["Choose the scene Night", "Cancel, do not delete the scene Night",
                                                  "Delete the scene Night"])
        bench.app.perform(.askToSaveScene)
        bench.app.nameScene("Noon")
        #expect(try Array(spoken().prefix(2)) == ["Save the scene Noon", "Cancel, do not save the scene Noon"])
        #expect(try naming(bench).spokenFieldName == "Name for the scene")
        #expect(bench.row(one)?.removal == nil)
    }
}
