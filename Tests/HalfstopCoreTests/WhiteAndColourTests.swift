@testable import HalfstopCore
import Testing

@MainActor struct WhiteAndColourTests {
    private let white = LightSetting(brightness: 20, kelvin: 4000, tint: -10, hue: 240, strength: 90)
    private let colour = LightSetting(brightness: 60, kelvin: 3000, tint: 5, hue: 120, strength: 80, mode: .colour)
    private func all(_ kind: ControlID.Kind) -> ControlID { ControlID(.all, kind) }

    // DEC-FIRST-SUPPORTED-LIGHTS: the end of the tint that says Green makes the light greener, and the other more magenta.
    // A real light takes 100 as its greenest and 0 as its most magenta.
    @Test func theGreenEndOfTheTintIsGreenOnTheLight() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light], settings: [LightSetting(brightness: 20, kelvin: 5600)])
        let tint = try #require(bench.slider(light.tintControl))
        #expect(tint.lowEnd == "Green" && tint.highEnd == "Magenta")
        bench.app.change(light.tintControl, to: tint.range.lowerBound)
        bench.wait(60)
        #expect(bench.slider(light.tintControl)?.valueText == "50 green")
        #expect(bench.bytes(to: light).last == [0x78, 0x87, 4, 20, 56, 100, 0, 0xB3])
        bench.app.change(light.tintControl, to: tint.range.upperBound)
        bench.wait(60)
        #expect(bench.slider(light.tintControl)?.valueText == "50 magenta")
        #expect(bench.bytes(to: light).last == [0x78, 0x87, 4, 20, 56, 0, 0, 0x4F])
    }

    // REQ-LIGHT-MANUAL-CONTROL.C2: tint, colour and strength, across the whole range, reach the light as the bytes it
    // understands. 255 and 256 degrees show which of the two bytes of the colour comes first.
    // There is time for a question between two values.
    @Test func everyTintAndColourIsSentExactly() throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light], settings: [LightSetting(brightness: 7, kelvin: 2500)])
        var expected: [[UInt8]] = []
        func change(_ control: ControlID, to value: Double, sends bytes: [UInt8]) {
            bench.app.change(control, to: value)
            bench.wait(120)
            expected.append(bytes)
        }
        #expect(bench.slider(light.tintControl)?.range == -50...50)
        for tint in -50...50 { change(light.tintControl, to: Double(tint), sends: Wire.white(7, 2500, tint: tint)) }
        change(light.tintControl, to: -99, sends: Wire.white(7, 2500, tint: -50))
        change(light.tintControl, to: 99, sends: Wire.white(7, 2500, tint: 50))

        bench.app.choose(.light(light.id), .colour)
        bench.wait(120)
        expected.append(Wire.colour(7, 30, 50))
        #expect(bench.slider(light.hueControl)?.range == 0...359 && bench.slider(light.strengthControl)?.range == 0...100)
        for hue in 0...359 { change(light.hueControl, to: Double(hue), sends: Wire.colour(7, hue, 50)) }
        for strength in 0...100 { change(light.strengthControl, to: Double(strength), sends: Wire.colour(7, 359, strength)) }
        change(light.hueControl, to: -1, sends: Wire.colour(7, 0, 100))
        change(light.hueControl, to: 360, sends: Wire.colour(7, 359, 100))
        change(light.strengthControl, to: -1, sends: Wire.colour(7, 359, 0))
        change(light.strengthControl, to: 101, sends: Wire.colour(7, 359, 100))
        change(light.brightnessControl, to: 100, sends: Wire.colour(100, 359, 100))
        #expect(bench.commands(to: light) == expected)
        #expect(expected.contains([0x78, 0x86, 4, 0xFF, 0, 50, 7, 0x3A]) && expected.contains([0x78, 0x86, 4, 0, 1, 50, 7, 0x3C]))
        #expect(light.notUnderstood == 0)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C2, DEC-WHITE-OR-COLOUR: the choice takes effect at once, at the same brightness, with the
    // light's own last white or colour. Choosing what the light gives already sends nothing.
    @Test func choosingBringsBackTheLastWhiteOrColour() throws {
        let light = SimulatedLight("1", isOn: true), new = SimulatedLight("2", isOn: true)
        let bench = try Bench.controlling([light, new], settings: [white, LightSetting(brightness: 45, kelvin: 3000)])
        func choose(_ light: SimulatedLight, _ mode: LightSetting.Mode) {
            bench.app.choose(.light(light.id), mode)
            #expect(bench.row(light)?.choice.chosen == mode)
            bench.wait(100)
        }
        for mode in [.white, .colour, .colour, .white] as [LightSetting.Mode] { choose(light, mode) }
        #expect(bench.bytes(to: light) == [Wire.colour(20, 240, 90), Wire.white(20, 4000, tint: -10)])
        choose(new, .colour)
        #expect(bench.bytes(to: new) == [Wire.colour(45, 30, 50)])
        #expect(bench.row(new)?.sliders.map(\.control.kind) == [.brightness, .hue, .strength])
        #expect(bench.row(light)?.sliders.map(\.control.kind) == [.brightness, .warmth, .tint])
    }

    // REQ-LIGHT-MANUAL-CONTROL.C2, DEC-WHITE-OR-COLOUR: whatever the first change is, the defaults fill in the rest, and
    // the panel shows them at once.
    @Test func theFirstChangeFillsInTheRest() throws {
        func first(_ change: (Bench, SimulatedLight) -> Void, sends bytes: [UInt8], shows values: [String]) throws {
            let light = SimulatedLight("1", isOn: true)
            let bench = try Bench.controlling([light])
            #expect(bench.row(light)?.choice.chosen == .white)
            #expect(bench.row(light)?.sliders.map(\.valueText) == [Texts.notSet, Texts.notSet, Texts.notSet])
            change(bench, light)
            #expect(bench.row(light)?.sliders.map(\.valueText) == values)
            #expect(bench.bytes(to: light) == [bytes])
        }
        try first({ $0.app.change($1.tintControl, to: 12) }, sends: Wire.white(30, 5600, tint: 12),
                  shows: ["30%", "5600 K", "12 magenta"])
        try first({ $0.app.choose(.light($1.id), .white) }, sends: Wire.white(30, 5600), shows: ["30%", "5600 K", "Neutral"])
        try first({ $0.app.choose(.light($1.id), .colour) }, sends: Wire.colour(30, 30, 50), shows: ["30%", "Orange", "50%"])
    }

    // REQ-LIGHT-MANUAL-CONTROL.C2: a light that is off is sent none of it, and takes what is shown when it is switched on.
    @Test func aLightThatIsOffKeepsItsColourUntilItIsSwitchedOn() throws {
        let light = SimulatedLight("1")
        let bench = try Bench.controlling([light])
        bench.app.change(light.tintControl, to: -20)
        bench.app.choose(.light(light.id), .colour)
        bench.app.change(light.hueControl, to: 300)
        bench.app.change(light.strengthControl, to: 70)
        bench.wait(500)
        #expect(bench.sent.isEmpty)
        bench.app.setSwitch(.light(light.id), on: true)
        bench.wait(500)
        #expect(bench.commands(to: light) == [Wire.on, Wire.colour(30, 300, 70)])
        bench.app.setSwitch(.light(light.id), on: false)
        bench.app.choose(.light(light.id), .white)
        bench.wait(500)
        bench.app.setSwitch(.light(light.id), on: true)
        bench.wait(500)
        #expect(bench.commands(to: light).suffix(3) == [Wire.off, Wire.on, Wire.white(30, 5600, tint: -20)])
        #expect(light.outputsWhileOff == 0)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C2: the last value of a drag is sent and kept, however the drag ends.
    @Test(arguments: [0, 1, 2, 3]) func theLastColourOfADragArrives(ending: Int) throws {
        let light = SimulatedLight("1", isOn: true)
        let bench = try Bench.controlling([light], settings: [colour])
        bench.app.beginDrag(light.hueControl)
        for hue in [130, 140, 150] { bench.app.change(light.hueControl, to: Double(hue)) }
        switch ending {
        case 0: bench.app.endDrag(light.hueControl)
        case 1: bench.app.panelClosed()
        case 2:
            bench.app.prepareToQuit {}
            bench.app.choose(.light(light.id), .white)  // too late to count
        default:
            bench.app.choose(.light(light.id), .white)
            // The control is gone, and whatever it still reports is ignored.
            bench.app.change(light.hueControl, to: 10)
            bench.app.endDrag(light.hueControl)
            bench.wait(200)
            #expect(light.output == .white(brightness: 60, kelvin: 3000, tint: 5))
            bench.app.choose(.light(light.id), .colour)
        }
        bench.wait(200)
        #expect(light.output == .colour(brightness: 60, hue: 150, strength: 80))
        #expect(try Settings(bytes: #require(bench.store.bytes)).lights.first?.setting?.hue == 150)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C2: when closing the panel ends two drags at once, the one begun last has the last word.
    @Test(arguments: [true, false]) func theDragBegunLastWins(oneLightLast: Bool) throws {
        let light = SimulatedLight("1", isOn: true), other = SimulatedLight("2", isOn: true)
        let bench = try Bench.controlling([light, other], settings: [white, white])
        let drags = [(all(.warmth), 3000.0), (light.warmthControl, 4500.0)]
        for (control, value) in oneLightLast ? drags : drags.reversed() {
            bench.app.beginDrag(control)
            bench.app.change(control, to: value)
        }
        bench.app.panelClosed()
        bench.wait(200)
        #expect(light.output == .white(brightness: 20, kelvin: oneLightLast ? 4500 : 3000, tint: -10))
        #expect(other.output == .white(brightness: 20, kelvin: 3000, tint: -10))
    }

    // REQ-LIGHT-MANUAL-CONTROL.C3: what is set for one light changes no other.
    @Test func oneLightIsSetByItself() throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2", isOn: true)
        let bench = try Bench.controlling([one, two], settings: [white, colour])
        let before = try #require(bench.row(two))
        for control in [one.brightnessControl, one.warmthControl, one.tintControl] { bench.app.change(control, to: 50) }
        bench.app.choose(.light(one.id), .colour)
        for control in [one.hueControl, one.strengthControl] { bench.app.change(control, to: 50) }
        bench.wait(500)
        #expect(bench.row(two) == before)
        #expect(bench.bytes(to: two).isEmpty)
        #expect(one.output == .colour(brightness: 50, hue: 50, strength: 50))
    }

    // REQ-LIGHT-MANUAL-CONTROL.C3: a value for all lights is the same for each that can be reached, at its own brightness.
    @Test func oneValueForAllLights() throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2", isOn: true)
        let away = SimulatedLight("3", isInRange: false)
        let bench = try Bench.controlling([one, two, away], settings: [white, LightSetting(brightness: 60), colour])
        let untouched = bench.row(away)
        bench.app.change(all(.warmth), to: 3500)
        bench.app.change(all(.tint), to: 8)
        bench.wait(200)
        #expect(one.output == .white(brightness: 20, kelvin: 3500, tint: 8))
        #expect(two.output == .white(brightness: 60, kelvin: 3500, tint: 8))
        #expect(bench.panel.all?.sliders.map(\.valueText) == ["60%", "3500 K", "8 magenta"])
        bench.app.choose(.all, .colour)
        bench.app.change(all(.hue), to: 200)
        bench.app.change(all(.strength), to: 15)
        bench.wait(200)
        #expect(one.output == .colour(brightness: 20, hue: 200, strength: 15))
        #expect(two.output == .colour(brightness: 60, hue: 200, strength: 15))
        #expect(bench.row(away) == untouched)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C3, DEC-WHITE-OR-COLOUR: the choice for all lights brings back each light's own white or
    // colour. While they differ in it, neither is chosen, and only the brightness is offered with it.
    @Test func theChoiceForAllLights() throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2", isOn: true)
        let bench = try Bench.controlling([one, two], settings: [white, colour])
        #expect(bench.panel.all?.choice.chosen == nil)
        #expect(bench.panel.all?.sliders.map(\.control.kind) == [.brightness])
        bench.app.choose(.all, .colour)
        bench.wait(200)
        #expect(bench.bytes(to: one) == [Wire.colour(20, 240, 90)])
        #expect(bench.bytes(to: two).isEmpty)
        #expect(bench.panel.all?.choice.chosen == .colour)
        bench.app.choose(.all, .white)
        bench.wait(200)
        #expect(bench.bytes(to: one).last == Wire.white(20, 4000, tint: -10))
        #expect(bench.bytes(to: two) == [Wire.white(60, 3000, tint: 5)])
        #expect(bench.panel.all?.sliders.map(\.control.kind) == [.brightness, .warmth, .tint])
    }

    // REQ-LIGHT-MANUAL-CONTROL.C3, DEC-WHITE-OR-COLOUR: "Mixed" stands at the first value known and sends nothing until the
    // user moves it. It ends as soon as the lights agree.
    @Test func valuesThatDifferAreMixed() throws {
        let new = SimulatedLight("1", isOn: true), one = SimulatedLight("2", isOn: true), two = SimulatedLight("3", isOn: true)
        let bench = try Bench.controlling([new, one, two], settings: [nil, white, LightSetting(brightness: 20, kelvin: 3000, tint: -10)])
        #expect(bench.slider(all(.warmth))?.valueText == "Mixed" && bench.slider(all(.warmth))?.value == 4000)
        #expect(bench.slider(all(.tint))?.valueText == "Mixed" && bench.slider(all(.tint))?.value == -10)
        bench.app.change(all(.warmth), to: 4000)
        bench.app.beginDrag(all(.warmth))
        bench.app.change(all(.warmth), to: 4000)
        #expect(bench.slider(all(.warmth))?.valueText == "Mixed")
        bench.app.endDrag(all(.warmth))
        bench.wait(200)
        #expect(bench.sent.isEmpty)
        #expect(bench.slider(all(.warmth))?.valueText == "Mixed")

        bench.app.change(new.tintControl, to: -10)
        #expect(bench.slider(all(.tint))?.valueText == "10 green")
        bench.app.change(all(.warmth), to: 4100)
        bench.wait(200)
        #expect(bench.slider(all(.warmth))?.valueText == "4100 K")
        #expect([new, one, two].map(\.output) == [30, 20, 20].map { .white(brightness: $0, kelvin: 4100, tint: -10) })
    }

    // REQ-LIGHT-MANUAL-CONTROL.C3, DEC-WHITE-OR-COLOUR: "Not set", with White chosen, until the first light is set.
    // The first change counts also where the control stands already.
    @Test func notSetUntilALightIsSet() throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2", isOn: true)
        let bench = try Bench.controlling([one, two])
        #expect(bench.panel.all?.choice.chosen == .white)
        #expect(bench.panel.all?.sliders.map(\.valueText) == [Texts.notSet, Texts.notSet, Texts.notSet])
        bench.app.change(one.warmthControl, to: 4000)
        #expect(bench.panel.all?.sliders.map(\.valueText) == ["30%", "Mixed", "Mixed"])
        #expect(bench.row(two)?.sliders.map(\.valueText) == [Texts.notSet, Texts.notSet, Texts.notSet])
        bench.app.choose(.all, .white)
        #expect(bench.panel.all?.sliders.map(\.valueText) == ["30%", "Mixed", "Neutral"])
        bench.wait(100)
        #expect(two.output == .white(brightness: 30, kelvin: 5600, tint: 0))

        for (kind, value) in [(.warmth, 5600), (.tint, 0)] as [(ControlID.Kind, Double)] {
            let new = try Bench.controlling([SimulatedLight("1"), SimulatedLight("2")])
            new.app.change(all(kind), to: value)
            #expect(new.panel.all?.sliders.map(\.valueText) == ["30%", "5600 K", "Neutral"])
        }
    }

    // REQ-LIGHT-MANUAL-CONTROL.C3: a light out of reach has no say in what is shown for all. With none in reach, what is
    // known is shown, and nothing can be moved.
    @Test func onlyLightsInReachAreJudged() throws {
        let one = SimulatedLight("1"), away = SimulatedLight("2")
        let bench = try Bench.controlling([one, away], settings: [white, colour])
        bench.radio.move(away, inRange: false)
        bench.wait(0)
        #expect(bench.panel.all?.choice.chosen == .white)
        #expect(bench.panel.all?.sliders.map(\.valueText) == ["20%", "4000 K", "10 green"])
        bench.radio.move(one, inRange: false)
        bench.wait(0)
        let all = try #require(bench.panel.all)
        #expect(all.choice.chosen == nil && !all.choice.isEnabled && all.match?.isEnabled == false)
        #expect(all.sliders.map(\.valueText) == ["60%"] && all.sliders.map(\.isEnabled) == [false])
    }

    // DEC-WHITE-OR-COLOUR: while the user moves a control, the panel keeps its layout whatever happens to the lights, and
    // the control keeps its value and works. What was held back is shown when they let go.
    @Test(arguments: [true, false]) func nothingShiftsWhileAControlIsMoved(forAll: Bool) throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2", isOn: true), three = SimulatedLight("3", isInRange: false)
        let bench = try Bench.controlling([one, two, three], settings: [white, white, colour])
        let control = forAll ? all(.warmth) : one.warmthControl
        func layout() -> [String] {
            bench.notices + [bench.panel.addButton.title, bench.panel.search?.title ?? ""] + bench.panel.rows.map { row in
                "\(row.status ?? "") \(row.match?.isEnabled == true) \(String(describing: row.choice.chosen)) \(row.sliders.map(\.control))"
            }
        }
        bench.app.perform(.addLight)
        bench.app.beginDrag(control)
        bench.app.change(control, to: 4500)
        let before = layout()
        func check(_ what: String) {
            #expect(layout() == before, "\(what)")
            #expect(bench.slider(control)?.value == 4500 && bench.slider(control)?.isEnabled == true, "\(what)")
            #expect(bench.slider(control)?.valueText == "4500 K", "\(what)")
        }
        bench.radio.move(three, inRange: true)
        bench.wait(2000)
        check("a coloured light returned")
        bench.app.setSwitch(.light(two.id), on: false)
        bench.app.change(two.brightnessControl, to: 77)
        #expect(bench.row(two)?.brightness.valueText == "77%" && bench.row(two)?.power.isOn == false)
        check("another light switched and changed")
        bench.radio.move(two, inRange: false)
        bench.wait(20_000)
        check("a light lost")
        #expect(bench.row(two)?.power.isEnabled == false)
        bench.radio.change(to: .off)
        check("Bluetooth off")
        bench.app.endDrag(control)
        #expect(bench.notices == [Texts.off])
        #expect(bench.row(two)?.status == Texts.waitingForBluetooth)
        #expect(layout() != before)
    }

    // DEC-WHITE-OR-COLOUR: a light that returns while a value for all lights is being moved gets that value too, as white or
    // as colour according to the control.
    @Test(arguments: [(ControlID.Kind.warmth, 3500, Wire.white(60, 3500, tint: 5)), (.tint, 3, Wire.white(60, 3000, tint: 3)),
                      (.hue, 200, Wire.colour(20, 200, 90)), (.strength, 70, Wire.colour(20, 240, 70))])
    func aReturningLightGetsTheValueBeingMoved(kind: ControlID.Kind, value: Double, bytes: [UInt8]) throws {
        let isWhite = [.warmth, .tint].contains(kind)
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2", isOn: true, isInRange: false)
        let bench = try Bench.controlling([one, two], settings: isWhite ? [white, colour] : [colour, white])
        bench.app.beginDrag(all(kind))
        bench.app.change(all(kind), to: value)
        bench.radio.move(two, inRange: true)
        bench.wait(2000)
        bench.app.endDrag(all(kind))
        bench.wait(200)
        #expect(bench.bytes(to: two) == [Wire.question, bytes])
        #expect(bench.row(two)?.choice.chosen == (isWhite ? .white : .colour))
    }

    // REQ-SETTINGS-KEPT.C1: white, colour, the choice and the values behind it are as before after a restart, and the lights
    // are only asked about.
    @Test func aRestartKeepsWhiteAndColour() throws {
        let lights = [SimulatedLight("1", isOn: true), SimulatedLight("2", isOn: true)]
        let before = try Bench.controlling(lights)
        for (light, mode) in zip(lights, [.colour, .white] as [LightSetting.Mode]) {
            before.app.change(light.warmthControl, to: 3300)
            before.app.change(light.tintControl, to: -7)
            before.app.choose(.light(light.id), .colour)
            before.app.change(light.hueControl, to: 275)
            before.app.change(light.strengthControl, to: 64)
            before.app.choose(.light(light.id), mode)
        }
        before.wait(200)
        let after = try Bench([SimulatedLight("1", isOn: true), SimulatedLight("2", isOn: true)], store: MemoryStore(before.store.bytes))
        after.app.panelOpened()
        after.wait(5000)
        #expect(after.panel == before.panel)
        #expect(after.sent.allSatisfy { $0.bytes == Wire.question })
        after.app.choose(.all, .white)
        #expect(after.panel.all?.sliders.map(\.valueText) == ["30%", "3300 K", "7 green"])
        after.app.choose(.all, .colour)
        #expect(after.panel.all?.sliders.map(\.valueText) == ["30%", "Violet", "64%"])
    }

    // REQ-SETTINGS-KEPT.C1: what the first version saved reads unchanged, as white without a tint.
    @Test func settingsOfTheFirstVersionAreRead() throws {
        let saved = """
            {"lights": [{"id": "1", "name": "Desk", "white": {"brightness": 45, "kelvin": 4300}}, {"id": "2", "name": "Shelf"}],
             "version": 1}
            """
        let bench = try Bench([SimulatedLight("1"), SimulatedLight("2")], store: MemoryStore([UInt8](saved.utf8)))
        bench.app.panelOpened()
        bench.wait(1000)
        #expect(bench.notices.isEmpty)
        #expect(bench.panel.lights.map(\.name) == ["Desk", "Shelf"])
        #expect(bench.panel.lights.map(\.choice.chosen) == [.white, .white])
        #expect(bench.panel.lights[0].sliders.map(\.valueText) == ["45%", "4300 K", "Neutral"])
        #expect(bench.panel.lights[1].sliders.map(\.valueText) == [Texts.notSet, Texts.notSet, Texts.notSet])
    }

    // REQ-SETTINGS-KEPT.C1: no damaged saved value is ever shown or sent outside the range the light offers.
    @Test(arguments: ["-1e300", "-51", "1e300", "400.7"], ["white", "colour"])
    func damagedValuesStayInsideTheRange(value: String, mode: String) throws {
        let saved = """
            {"version": 1, "lights": [{"id": "1", "name": "A", "white": {"brightness": \(value), "kelvin": \(value),
             "tint": \(value), "hue": \(value), "strength": \(value), "level": \(value), "mode": "\(mode)"}},
             {"id": "2", "name": "B", "white": {"brightness": 50, "kelvin": 5600, "level": \(value)}}]}
            """
        let lights = [SimulatedLight("1"), SimulatedLight("2")]
        let bench = try Bench(lights, store: MemoryStore([UInt8](saved.utf8)))
        bench.app.panelOpened()
        bench.wait(1000)
        #expect(bench.notices.isEmpty)
        #expect(bench.panel.rows.flatMap(\.sliders).allSatisfy { $0.range.contains($0.value) })
        bench.app.setSwitch(.all, on: true)
        bench.wait(200)
        bench.app.change(all(.brightness), to: 90)
        bench.wait(200)
        #expect(lights.allSatisfy { $0.notUnderstood == 0 && $0.output != nil })
        #expect(bench.panel.rows.flatMap(\.sliders).allSatisfy { $0.range.contains($0.value) })
    }

    // OBL-ACCESSIBLE-CONTROLS.C2: the new controls say which light they are for, what they are and how they stand.
    @Test func whatTheNewControlsSay() throws {
        let one = SimulatedLight("1"), two = SimulatedLight("2")
        let bench = try Bench.controlling([one, two], settings: [white, colour])
        let rows = bench.panel.rows
        #expect(rows.map(\.choice.spokenName) == ["All Lights, white or colour", "A, white or colour", "B, white or colour"])
        #expect(rows.map(\.choice.spokenValue) == ["Mixed", "White", "Colour"])
        #expect(rows[0].match?.spokenName == "Match the brightness of all lights")
        #expect(rows[1].details.map(\.spokenName) == ["A, warmth", "A, tint"])
        #expect(rows[1].details.map(\.spokenValue) == ["4000 kelvin", "10 green"])
        #expect(rows[1].details[1].lowEnd == "Green" && rows[1].details[1].highEnd == "Magenta")
        #expect(rows[2].details.map(\.spokenName) == ["B, colour", "B, strength"])
        #expect(rows[2].details.map(\.spokenValue) == ["Green", "80 percent"])
        #expect(rows[2].details.map(\.strip) == [.rainbow, .whiteTo(hue: 120)])
        bench.app.choose(.all, .colour)
        #expect(bench.panel.all?.details.map(\.spokenName) == ["All Lights, colour", "All Lights, strength"])
        #expect(bench.panel.all?.details.map(\.spokenValue) == ["Mixed", "Mixed"])
    }

    // OBL-ACCESSIBLE-CONTROLS.C1: a step with an arrow key, a twentieth of the range, stops at a neutral tint instead of
    // passing over it. The mouse goes anywhere.
    @Test func theArrowKeysReachANeutralTint() throws {
        let light = SimulatedLight("1")
        let bench = try Bench.controlling([light], settings: [LightSetting(tint: 3)])
        func stop(_ kind: ControlID.Kind, _ value: Double) -> Double? {
            bench.slider(ControlID(.light(light.id), kind))?.stop(movingTo: value)
        }
        #expect(stop(.tint, -1.999999999999993) == 0)
        #expect(stop(.tint, 8) == 8 && stop(.tint, -12) == -12 && stop(.tint, -1.9) == -1.9)
        #expect(stop(.warmth, 5300) == 5300)
        bench.app.change(light.tintControl, to: -3)
        #expect(stop(.tint, 2) == 0 && stop(.tint, -8) == -8)
    }

    // OBL-ACCESSIBLE-CONTROLS.C2: a place in the rainbow is said as a colour, and red is found at both ends.
    @Test(arguments: [(0, "Red"), (14, "Red"), (15, "Orange"), (30, "Orange"), (60, "Yellow"), (120, "Green"), (240, "Blue"),
                      (300, "Magenta"), (344, "Pink"), (345, "Red"), (359, "Red")])
    func aColourHasAName(hue: Int, name: String) {
        #expect(Texts.spokenValue(.hue, hue) == name)
    }
}
