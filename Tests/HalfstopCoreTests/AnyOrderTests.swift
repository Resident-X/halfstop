@testable import HalfstopCore
import Testing

/// Whatever happens, in any order: three lights that come and go, miss commands and are switched at the light, with a user
/// who switches, sets, adds and removes them, and calls. The orders are the same in every run.
@MainActor struct AnyOrderTests {
    /// Numbers that look random and depend only on the seed.
    private struct Numbers: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var mixed = state
            mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
            mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
            return mixed ^ (mixed >> 31)
        }
    }

    /// One run, with what is needed to judge it from outside.
    @MainActor private final class Run {
        let bench: Bench
        let lights = ["1", "2", "3"].map { SimulatedLight($0) }
        let kinds: [ControlID.Kind] = [.brightness, .warmth, .tint]
        var numbers: Numbers
        var drags: Set<ControlID> = []
        /// How many commands had been sent when a light was removed, until the user turns to it again.
        var removedAt: [LightID: Int] = [:]
        /// Lights that missed commands or were switched at the light. They may have another brightness than is shown, as no
        /// light confirms one.
        var missed: Set<LightID> = []
        var lastEvent = 0
        /// What the application has noted of a call for each light. From it the test learns when a call switches a light, also
        /// where the panel shows no difference.
        var stands: [LightID: CallNote.Stand] = [:]
        var lastAtTheLight = -10_000
        /// When a light last missed a question. Its next answers may be taken for late ones for a while.
        var lastUnanswered: [LightID: Int] = [:]
        /// Since when each light has been in reach with its switch as it is shown, and not switched to the same anew.
        var shown: [LightID: (isOn: Bool, since: Int)] = [:]
        var problems: [String] = []
        var (words, removals) = (0, 0)

        init(seed: Int) throws {
            numbers = Numbers(state: UInt64(seed))
            let delays = seed % 3 == 0 ? SimulatedRadio.Delays() : .lifelike
            bench = try Bench(lights, added: lights.enumerated().map { index, light in
                ManagedLight(id: light.id, name: "Light \(index + 1)", setting: LightSetting(brightness: 20 * Double(index + 1)))
            }, delays: delays)
            bench.app.onChange = { [weak self] in self?.judge($0) }
            bench.store.onWrite = { [weak self] in self?.follow($0) }
            bench.app.panelOpened()
            bench.wait(3000)
        }

        var now: Int { bench.clock.milliseconds }
        func isOneIn(_ count: Int) -> Bool { Int.random(in: 0..<count, using: &numbers) == 0 }

        /// A light that a call lights, or that is to return now that it has ended, is switched anew. One that the user has
        /// taken back from the call is theirs, so the end of the call does not switch it.
        func follow(_ bytes: [UInt8]) {
            guard let notes = try? Settings(bytes: bytes).calls?.notes else { return problems.append("\(now): unreadable") }
            let old = stands
            stands = Dictionary(uniqueKeysWithValues: notes.map { ($0.light, $0.stand) })
            for (id, stand) in stands where stand != old[id] {
                if stand == .lit || stand == .owed && old[id] != .setAfterStop && old[id] != .leftToUser { shown[id]?.since = now }
            }
        }

        /// At every change of the panel: the words come only when the light was last switched 1.5 seconds ago. A call's switch
        /// is noted when the command goes out, which is up to 60 ms after the time has begun. While a control is held, the
        /// words stay as they are.
        func judge(_ panel: PanelState) {
            for row in panel.lights {
                guard case .light(let id) = row.id else { continue }
                guard row.power.isEnabled else { shown[id] = nil; continue }
                if shown[id]?.isOn != row.power.isOn { shown[id] = (row.power.isOn, now) }
                guard row.status == Texts.unconfirmed, drags.isEmpty else { continue }
                words += 1
                if now - shown[id]!.since < 1440 { problems.append("\(now): the words are early for \(id)") }
            }
        }

        func step() {
            let app = bench.app, light = lights.randomElement(using: &numbers)!
            let target = isOneIn(3) ? ControlTarget.all : .light(light.id)
            let control = ControlID(target, kinds.randomElement(using: &numbers)!)
            let range = control.kind == .brightness ? 0...100 : control.kind == .warmth ? 2500...8500 : -50...50
            let value = Double(Int.random(in: range, using: &numbers))
            lastEvent = now
            switch Int.random(in: 0..<20, using: &numbers) {
            case 0, 1, 2: app.setSwitch(target, on: isOneIn(2))
            case 3: app.change(control, to: value)
            case 4:
                app.beginDrag(control)
                if bench.slider(control)?.isEnabled == true { drags.insert(control) }
            case 5, 6: for control in drags { app.change(control, to: value) }
            case 7, 8: release()
            case 9, 10: bench.cameras.use(isOneIn(2))
            case 11: bench.radio.move(light, inRange: isOneIn(2))
            case 12, 13:
                let hearsPower = isOneIn(3)
                light.loses = { hearsPower ? $0 == Wire.question : $0 != Wire.question }
                missed.insert(light.id)
                if hearsPower { lastUnanswered[light.id] = Int.max }
            case 14:
                if light.loses?(Wire.question) == true { lastUnanswered[light.id] = now }
                light.loses = nil
            case 15:
                light.isOn.toggle()
                missed.insert(light.id)
                lastAtTheLight = now
            case 16:
                if isOneIn(3) { bench.radio.change(to: bench.radio.access == .ready ? .off : .ready) }
                else if isOneIn(2) { light.isStuck = true }
                else {
                    app.prepareToSleep {}
                    bench.wait(Int.random(in: 0...2000, using: &numbers))
                    app.woke()
                    lastEvent = now
                }
            case 17:
                app.perform(.askToRemove(light.id))
                if isOneIn(4) { app.perform(.keepLight(light.id)) }
                guard bench.row(light)?.removal != nil else { break }
                app.perform(.remove(light.id))
                removals += 1
                removedAt[light.id] = bench.sent.count
                drags = drags.filter { $0.target != .light(light.id) && ($0.target != .all || bench.panel.all != nil) }
            default:
                app.perform(.addLight)
                bench.wait(isOneIn(2) ? 0 : 2000)
                for offer in bench.offers where !isOneIn(3) {
                    check()
                    removedAt[offer.id] = nil
                    if isOneIn(3) { app.perform(.flash(offer.id)) }
                    if !isOneIn(4) { app.perform(.add(offer.id)) }
                }
                if isOneIn(2) { app.perform(.finishAdding) }
            }
            bench.wait([0, 30, 200, 1700, 4000, 12_000].randomElement(using: &numbers)!)
            check()
        }

        func release() {
            for control in drags { bench.app.endDrag(control) }
            drags = []
        }

        /// Nothing is sent to a removed light. A light that answers, left in peace for long enough, has the words exactly if
        /// it is not as its switch shows.
        func check() {
            for (id, count) in removedAt where bench.sent.dropFirst(count).contains(where: { $0.light == id }) {
                problems.append("\(now): something was sent to \(id) after it was removed")
                removedAt[id] = nil
            }
            for light in lights {
                guard let row = bench.row(light), row.power.isEnabled, drags.isEmpty, light.isConnected, !light.isStuck,
                      lastUnanswered[light.id, default: 0] < now - 12_000, let since = shown[light.id]?.since,
                      now - max(since, lastEvent) > 1700, now - lastAtTheLight > 8000 else { continue }
                if (row.status == Texts.unconfirmed) != (row.power.isOn != light.isOn) {
                    problems.append("\(now): \(light.id) is \(light.isOn), shown \(row.power.isOn), says \(row.status ?? "-")")
                }
            }
        }

        /// Everything works again and nobody does anything: the lights are as shown, and the panel follows them.
        func settle() {
            release()
            bench.cameras.use(false)
            bench.radio.change(to: .ready)
            for light in lights {
                light.loses = nil
                bench.radio.move(light, inRange: true)
            }
            bench.wait(40_000)
            check()
            for light in lights {
                guard let row = bench.row(light) else { continue }
                if row.status != nil || row.power.isOn != light.isOn
                    || light.isOn && light.brightness != nil && !missed.contains(light.id)
                    && !["\(light.brightness!)%", Texts.notSet].contains(row.brightness.valueText) {
                    problems.append("end: \(light.id) \(light.isOn) \(light.brightness ?? -1), shown \(row.power.isOn) "
                        + "\(row.brightness.valueText) \(row.status ?? "-")")
                }
                bench.radio.move(light, inRange: false)
                bench.wait(0)
                if bench.row(light)?.status == nil { problems.append("end: the panel stands still") }
            }
        }
    }

    // REQ-LIGHT-REMOVE.C1, REQ-LIGHT-STATUS.C2: in any order of events nothing is sent to a removed light, the words are
    // there exactly when a light has not confirmed its switch, and the panel never stays still after a control is let go.
    @Test func whateverHappens() throws {
        var (words, removals) = (0, 0)
        for seed in 1...100 {
            let run = try Run(seed: seed)
            for _ in 1...50 { run.step() }
            run.settle()
            #expect(run.problems == [], "seed \(seed)")
            words += run.words
            removals += run.removals
        }
        #expect(words > 100 && removals > 100)
    }
}
