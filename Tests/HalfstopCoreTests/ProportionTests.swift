@testable import HalfstopCore
import Testing

@MainActor struct ProportionTests {
    private let all = ControlID(.all, .brightness)

    /// Lights that are on, at the given brightness each, or never set.
    private func lit(_ brightnesses: Int?...) throws -> (Bench, [SimulatedLight]) {
        let lights = brightnesses.indices.map { SimulatedLight("\($0)", isOn: true) }
        let bench = try Bench.controlling(lights, settings: brightnesses.map { $0.map { LightSetting(brightness: Double($0)) } })
        return (bench, lights)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C4: the brightest light is shown and the others follow in proportion, up to its full output.
    @Test func theLightsKeepTheirProportion() throws {
        let (bench, lights) = try lit(80, 40)
        let slider = try #require(bench.slider(all))
        #expect(slider.valueText == "80%" && slider.range == 0...100)
        for (value, levels) in [(50, [50, 25]), (99, [99, 50]), (100, [100, 50]), (250, [100, 50]), (25, [25, 13]), (80, [80, 40])] {
            bench.app.change(all, to: Double(value))
            bench.wait(100)
            #expect(lights.map(\.brightness) == levels, "\(value)")
            #expect(bench.levels == levels.map { "\($0)%" }, "\(value)")
        }
        #expect(bench.slider(all)?.valueText == "80%")
    }

    // REQ-LIGHT-MANUAL-CONTROL.C4: a dimmer light stays at 1 percent or more until all are at 0, unless it was at 0 itself.
    // Lights that are equal when shown are equal to the user, so there is nothing to match.
    @Test func aDimmerLightStaysLit() throws {
        let (bench, lights) = try lit(100, 1, 0)
        for (value, levels) in [(50, [50, 1, 0]), (1, [1, 1, 0]), (0, [0, 0, 0]), (1, [1, 1, 0]), (100, [100, 1, 0])] {
            bench.app.change(all, to: Double(value))
            bench.wait(100)
            // One that stays as it is is sent nothing.
            #expect(zip(lights, levels).allSatisfy { ($0.brightness ?? $1) == $1 }, "\(value)")
            #expect(bench.levels == levels.map { "\($0)%" }, "\(value)")
        }
        let (nearlyDark, _) = try lit(1, 0)
        nearlyDark.app.change(all, to: 50)
        #expect(nearlyDark.levels == ["50%", "0%"])
        let (two, _) = try lit(100, 1)
        two.app.change(all, to: 1)
        #expect(two.panel.all?.match?.isEnabled == false)
        two.app.change(all, to: 2)
        #expect(two.panel.all?.match?.isEnabled == true)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C4: dimming to nothing and raising again restores the proportion exactly, in one drag or in
    // steps, also with a restart in between, or Bluetooth off and on.
    @Test(arguments: [0, 1, 2, 3]) func theProportionReturnsFromNothing(between: Int) throws {
        var (bench, lights) = try lit(83, 37, 1)
        if between == 0 { bench.app.beginDrag(all) }
        for value in [50, 7, 1, 0] { bench.app.change(all, to: Double(value)) }
        switch between {
        case 1:
            lights = lights.map { SimulatedLight($0.id.value, isOn: true) }
            bench = try Bench(lights, store: MemoryStore(bench.store.bytes))
            bench.app.panelOpened()
        case 2:
            bench.radio.change(to: .off)
            bench.radio.change(to: .ready)
        case 3:
            bench.radio.move(lights[1], inRange: false)
            bench.wait(1000)
            bench.radio.move(lights[1], inRange: true)
        default: break
        }
        bench.wait(2000)
        #expect(bench.levels == ["0%", "0%", "0%"])
        for value in [3, 83] { bench.app.change(all, to: Double(value)) }
        bench.app.endDrag(all)
        bench.wait(200)
        #expect(lights.map(\.brightness) == [83, 37, 1])
    }

    // REQ-LIGHT-MANUAL-CONTROL.C4: one light changed by itself sets a new proportion, from the values shown.
    @Test func oneLightSetsANewProportion() throws {
        let (bench, lights) = try lit(80, 41)
        bench.app.change(all, to: 10)
        #expect(bench.levels == ["10%", "5%"])
        bench.app.change(lights[0].brightnessControl, to: 20)
        bench.app.change(all, to: 100)
        #expect(bench.levels == ["100%", "25%"])
        // Also when that one light is out of reach by then: 80 and 45 were shown as 8 and 5.
        let (three, those) = try lit(100, 80, 45)
        three.app.change(all, to: 10)
        three.app.change(those[0].brightnessControl, to: 20)
        three.radio.move(those[0], inRange: false)
        three.wait(0)
        three.app.change(all, to: 80)
        #expect(three.levels == ["20%", "80%", "50%"])
        // Setting a light to what it is set to already is no change.
        bench.app.change(all, to: 0)
        bench.app.change(lights[0].brightnessControl, to: 0)
        bench.app.change(all, to: 100)
        #expect(bench.levels == ["100%", "25%"])
    }

    // DEC-ALL-LIGHTS-PROPORTION: after all were dimmed to nothing, the others stay there until the user raises or matches
    // them. With all at 0 through one light by itself, there is no proportion, and all rise alike, also
    // one that was away meanwhile.
    @Test func oneLightAfterAllWereDimmedToNothing() throws {
        let (bench, lights) = try lit(80, 40, 20)
        bench.app.change(all, to: 0)
        bench.app.change(lights[1].brightnessControl, to: 30)
        #expect(bench.levels == ["0%", "30%", "0%"])
        bench.app.change(all, to: 60)
        #expect(bench.levels == ["0%", "60%", "0%"])
        bench.app.change(lights[1].brightnessControl, to: 0)
        bench.app.change(all, to: 45)
        #expect(bench.levels == ["45%", "45%", "45%"])

        let (alone, those) = try lit(80, 40, 20)
        alone.app.change(all, to: 0)
        alone.radio.move(those[2], inRange: false)
        alone.wait(0)
        for value in [30, 0] { alone.app.change(those[1].brightnessControl, to: Double(value)) }
        alone.radio.move(those[2], inRange: true)
        alone.wait(2000)
        alone.app.change(all, to: 45)
        #expect(alone.levels == ["45%", "45%", "45%"])

        let (matched, others) = try lit(80, 40)
        matched.app.change(all, to: 0)
        matched.app.change(others[1].brightnessControl, to: 30)
        matched.app.perform(.match)
        #expect(matched.levels == ["30%", "30%"])
    }

    // DEC-ALL-LIGHTS-PROPORTION: Match gives all lights the level of the brightest, and is offered only while there is
    // something to match. A light out of reach has no part in it.
    @Test func matchMakesTheLightsEqual() throws {
        let (bench, lights) = try lit(80, 40, nil, 90)
        bench.radio.move(lights[3], inRange: false)
        bench.app.choose(.light(lights[1].id), .colour)
        bench.wait(100)
        bench.forget()
        #expect(bench.panel.all?.match?.isEnabled == true)
        bench.app.perform(.match)
        bench.wait(200)
        #expect(bench.sent.map(\.bytes) == [Wire.colour(80, 30, 50), Wire.white(80, 5600)])
        #expect(bench.panel.all?.match?.isEnabled == false)
        #expect(try Settings(bytes: #require(bench.store.bytes)).lights.map(\.setting?.brightness) == [80, 80, 80, 90])
        bench.app.change(all, to: 33)
        #expect(bench.levels == ["33%", "33%", "33%", "90%"])

        let (some, _) = try lit(50, nil)
        #expect(some.panel.all?.match?.isEnabled == true)
        let (none, _) = try lit(nil, nil)
        #expect(none.panel.all?.match?.isEnabled == false)
        #expect(none.panel.lights.allSatisfy { $0.match == nil })
        none.app.perform(.match)
        #expect(none.levels == [Texts.notSet, Texts.notSet])

        // With all at 0, no light away meanwhile keeps an old proportion either.
        let (dark, those) = try lit(80, 40, 20, nil)
        func move(_ lights: ArraySlice<SimulatedLight>, inRange: Bool) {
            for light in lights { dark.radio.move(light, inRange: inRange) }
            dark.wait(2000)
        }
        move(those[3...], inRange: false)
        dark.app.change(all, to: 0)
        move(those[3...], inRange: true)
        move(those[1...2], inRange: false)
        dark.app.perform(.match)
        move(those[1...2], inRange: true)
        dark.app.change(all, to: 60)
        #expect(dark.levels == ["60%", "60%", "60%", "60%"])
    }

    // DEC-ALL-LIGHTS-PROPORTION: two lights shown alike, at levels that differ in fractions, are equal after Match, also
    // when the light they were matched with is gone.
    @Test func matchLeavesNoFractions() throws {
        let (bench, lights) = try lit(82, 78, 20)
        bench.app.change(all, to: 10)
        #expect(bench.levels == ["10%", "10%", "2%"])
        bench.app.perform(.match)
        bench.radio.move(lights[2], inRange: false)
        bench.wait(0)
        bench.app.change(all, to: 100)
        #expect(bench.levels == ["100%", "100%", "10%"])
    }

    // DEC-ALL-LIGHTS-PROPORTION: Match in the middle of a drag first ends it, so the control shows what the lights got.
    @Test func matchEndsADrag() throws {
        let (bench, lights) = try lit(80, 40)
        bench.app.beginDrag(all)
        bench.app.change(all, to: 50)
        bench.app.change(lights[1].brightnessControl, to: 70)
        bench.app.perform(.match)
        bench.wait(200)
        #expect(lights.map(\.brightness) == [70, 70])
        #expect(bench.slider(all)?.valueText == "70%")
        #expect(bench.panel.all?.match?.isEnabled == false)
    }

    // DEC-ALL-LIGHTS-PROPORTION: a light that is off counts, and takes what is shown when it is switched on. Switching
    // never changes the proportion.
    @Test func aLightThatIsOffCounts() throws {
        let (bench, lights) = try lit(80, 40)
        bench.app.setSwitch(.light(lights[0].id), on: false)
        bench.wait(100)
        #expect(bench.slider(all)?.valueText == "80%")
        bench.app.change(all, to: 50)
        bench.wait(100)
        #expect(lights[0].brightness == nil && lights[1].brightness == 25)
        bench.app.setSwitch(.light(lights[0].id), on: true)
        bench.wait(200)
        #expect(lights.map(\.brightness) == [50, 25])
        bench.app.change(all, to: 80)
        #expect(bench.levels == ["80%", "40%"])
    }

    // DEC-ALL-LIGHTS-PROPORTION: a light out of reach keeps its value. If a brightness was changed meanwhile, the values
    // then shown are the proportion, also for a light that came to 0.
    @Test func aLightThatWasAway() throws {
        let (bench, lights) = try lit(80, 40, 60)
        bench.radio.move(lights[2], inRange: false)
        bench.wait(0)
        bench.app.change(all, to: 0)
        #expect(bench.levels == ["0%", "0%", "60%"])
        bench.radio.move(lights[2], inRange: true)
        bench.wait(2000)
        #expect(bench.slider(all)?.valueText == "60%")
        bench.app.change(all, to: 0)
        bench.app.change(all, to: 60)
        #expect(bench.levels == ["0%", "0%", "60%"])

        let (other, its) = try lit(80, 40)
        other.radio.move(its[0], inRange: false)
        other.wait(0)
        other.app.change(all, to: 20)
        other.radio.move(its[0], inRange: true)
        other.wait(2000)
        #expect(other.slider(all)?.valueText == "80%")
        other.app.change(all, to: 40)
        #expect(other.levels == ["40%", "10%"])

        // 45 was shown as 5 beside 10, and that counts from now on.
        let (shown, ones) = try lit(100, 45, 80)
        shown.radio.move(ones[2], inRange: false)
        shown.wait(0)
        shown.app.change(all, to: 10)
        shown.radio.move(ones[2], inRange: true)
        shown.wait(2000)
        shown.app.change(all, to: 40)
        #expect(shown.levels == ["5%", "3%", "40%"])

        // Away at 0 while the others are changed, it stays at 0 beside lights that are not. If all are at 0 by then, it
        // rises with the brightest, also when it was away twice.
        for (absences, level) in [([[50]], "0%"), ([[50, 0]], "80%"), ([[50, 0], [50, 0]], "80%")] {
            let (third, those) = try lit(80, 40, 20)
            third.app.change(all, to: 0)
            for values in absences {
                third.radio.move(those[2], inRange: false)
                third.wait(0)
                for value in values { third.app.change(all, to: Double(value)) }
                third.radio.move(those[2], inRange: true)
                third.wait(2000)
            }
            third.app.change(all, to: 80)
            #expect(third.levels == ["80%", "40%", level], "\(absences)")
        }
    }

    // DEC-ALL-LIGHTS-PROPORTION: a light lost or returned while the brightness for all is moved keeps its value, also when
    // the user lets go and also if it was away only for a moment. It takes part again from the next change.
    @Test func lightsThatComeAndGoDuringADrag() throws {
        let lights = (0..<4).map { SimulatedLight("\($0)", isOn: true, isInRange: $0 != 3) }
        let bench = try Bench.controlling(lights, settings: [40, 20, 80, 90].map { LightSetting(brightness: $0) })
        bench.app.beginDrag(all)
        bench.app.change(all, to: 60)
        #expect(bench.levels == ["30%", "15%", "60%", "90%"])
        bench.radio.move(lights[2], inRange: false)
        bench.radio.move(lights[3], inRange: true)
        bench.wait(0)
        bench.app.change(all, to: 40)
        #expect(bench.levels == ["20%", "10%", "60%", "90%"])
        bench.radio.move(lights[2], inRange: true)
        bench.wait(2000)
        #expect(bench.slider(all)?.value == 40)
        bench.app.change(all, to: 20)
        bench.forget()
        bench.app.endDrag(all)
        bench.wait(200)
        #expect(bench.levels == ["10%", "5%", "60%", "90%"])
        #expect(bench.bytes(to: lights[2]).isEmpty && bench.bytes(to: lights[3]).isEmpty)
        #expect(bench.slider(all)?.valueText == "90%")
        bench.app.change(all, to: 45)
        #expect(bench.levels == ["5%", "3%", "30%", "45%"])
    }

    // DEC-ALL-LIGHTS-PROPORTION: when the brightest light is lost during a drag, here before the first move, the others go
    // on as if it were still there, also if it is back at once. One changed by itself still sets a new proportion.
    @Test(arguments: [true, false]) func theOthersGoOnWithoutTheBrightest(returns: Bool) throws {
        let (bench, lights) = try lit(60, 30, 15)
        bench.app.beginDrag(all)
        bench.radio.move(lights[0], inRange: false)
        bench.wait(0)
        if returns { bench.radio.move(lights[0], inRange: true) }
        bench.wait(2000)
        bench.forget()
        for (value, levels) in [(59, ["60%", "30%", "15%"]), (0, ["60%", "0%", "0%"]), (40, ["60%", "20%", "10%"])] {
            bench.app.change(all, to: Double(value))
            #expect(bench.levels == levels, "\(value)")
        }
        bench.app.change(lights[2].brightnessControl, to: 30)
        bench.app.change(all, to: 20)
        bench.app.endDrag(all)
        bench.wait(200)
        #expect(bench.levels == ["60%", "10%", "15%"])
        #expect(bench.bytes(to: lights[0]).isEmpty)
    }

    // DEC-ALL-LIGHTS-PROPORTION: letting go of the brightness for all does not undo what was done to one light meanwhile.
    @Test func lettingGoChangesNothing() throws {
        let (bench, lights) = try lit(80, 40)
        bench.app.beginDrag(all)
        bench.app.change(all, to: 50)
        bench.app.change(lights[0].brightnessControl, to: 30)
        bench.app.endDrag(all)
        bench.wait(200)
        #expect(lights.map(\.brightness) == [30, 25])
    }

    // DEC-ALL-LIGHTS-PROPORTION: a light never set gets the level of the brightest from the first change of brightness for
    // all. With none known, the first change sets all alike. Both also where the control stands already.
    @Test func lightsNeverSet() throws {
        for (value, levels) in [(80, ["80%", "80%", "40%"]), (50, ["50%", "50%", "25%"])] {
            for isDragged in [false, true] {
                let (bench, _) = try lit(80, nil, 40)
                #expect(bench.slider(all)?.valueText == "80%")
                if isDragged { bench.app.beginDrag(all) }
                bench.app.change(all, to: Double(value))
                #expect(bench.levels == levels, "\(value) \(isDragged)")
            }
        }

        for value in [30, 70] {
            let (none, lights) = try lit(nil, nil)
            #expect(none.slider(all)?.valueText == Texts.notSet && none.slider(all)?.value == 30)
            none.app.change(all, to: Double(value))
            none.wait(100)
            #expect(lights.map(\.brightness) == [value, value])
        }
    }

    // DEC-ALL-LIGHTS-PROPORTION, DEC-WHITE-OR-COLOUR: any other change for all gives a light never set the level of the
    // brightest in reach, and leaves the proportion of the others as it is.
    @Test(arguments: [ControlID.Kind.warmth, .tint, .hue, .strength, nil]) func anotherChangeFillsInTheBrightest(kind: ControlID.Kind?) throws {
        func change(_ bench: Bench) {
            if let kind, [.warmth, .tint].contains(kind) { bench.app.change(ControlID(.all, kind), to: 20) } else {
                bench.app.choose(.all, .colour)
                if let kind { bench.app.change(ControlID(.all, kind), to: 20) }
            }
        }
        let (bench, those) = try lit(80, 40, nil, 90)
        bench.radio.move(those[3], inRange: false)
        bench.wait(0)
        change(bench)
        #expect(bench.levels == ["80%", "40%", "80%", "90%"])
        // Filled in at 0 or 1, it rises with the brightest, and a light that was away meanwhile still has its part.
        for dimmed in [0, 1] {
            let (dark, lights) = try lit(80, 40, nil)
            dark.radio.move(lights[2], inRange: false)
            dark.wait(0)
            dark.app.change(all, to: Double(dimmed))
            dark.radio.move(lights[2], inRange: true)
            dark.radio.move(lights[1], inRange: false)
            dark.wait(2000)
            change(dark)
            #expect(dark.levels == Array(repeating: "\(dimmed)%", count: 3))
            dark.radio.move(lights[1], inRange: true)
            dark.wait(2000)
            dark.app.change(all, to: 80)
            #expect(dark.levels == ["80%", "40%", "80%"])
        }
    }

    // REQ-LIGHT-MANUAL-CONTROL.C4: a saved level is believed only if it is what the saved brightness shows. Otherwise the
    // brightness counts.
    @Test(arguments: [("12.499999999999998", 13, 12.499999999999998), ("12.4", 13, nil), ("0.2", 1, 0.2), ("40", 0, 40),
                      ("100", 0, 100), ("101", 0, nil), ("0", 0, 0), ("-1", 0, nil)])
    func aSavedLevelIsChecked(level: String, brightness: Int, kept: Double?) throws {
        let saved = #"{"version": 1, "lights": [{"id": "1", "name": "A", "white": {"brightness": \#(brightness), "kelvin": 5600, "level": \#(level)}}]}"#
        #expect(try Settings(bytes: [UInt8](saved.utf8)).lights.first?.setting?.level == kept)
    }
}
