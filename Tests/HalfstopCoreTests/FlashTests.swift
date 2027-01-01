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
            let commands = light.received.count
            bench.wait(5000)
            #expect(light.received.count == commands, "after \(moment) ms")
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

    // DEC-LIGHTS-LEFT-AS-FOUND: a light lost in the middle is put back if it returns in time, and the user told if not.
    @Test(arguments: [true, false]) func aLightLostInTheMiddleIsPutBackOrReported(isOn: Bool) throws {
        for returnsAfter in [9_900, 10_000] {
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
            let isInTime = returnsAfter < 10_000
            #expect((light.isOn == isOn) == isInTime)
            #expect(bench.notices == (isInTime ? [] : [Texts.couldNotPutBack("Light 1", wasOn: isOn)]))
            #expect(!light.isConnected)
        }
    }

    // DEC-LIGHTS-LEFT-AS-FOUND: lost again just as it is put back, it may not have heard, so the user is told.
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
        bench.wait(9_999)
        #expect(bench.notices.isEmpty)
        bench.wait(1)
        #expect(bench.notices == [Texts.couldNotPutBack("Light 1", wasOn: true)])
        #expect(bench.offers.first?.flash.isEnabled == true)
    }

    // DEC-LIGHTS-LEFT-AS-FOUND: Bluetooth going off in the middle is a loss like any other.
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
    }
}
