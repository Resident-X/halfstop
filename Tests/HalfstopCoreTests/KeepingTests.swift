import Foundation
@testable import Halfstop
@testable import HalfstopCore
import Testing

@MainActor struct KeepingTests {
    // REQ-SETTINGS-KEPT.C1: lights, names and values are as before, and the lights themselves are only asked about.
    @Test func aRestartBringsBackTheLights() throws {
        let one = SimulatedLight("1", isOn: true), two = SimulatedLight("2")
        let before = try Bench.adding([one, two])
        before.app.rename(two.id, to: "Window")
        before.app.perform(.add(two.id))
        before.app.perform(.add(one.id))
        before.app.perform(.finishAdding)
        before.wait(200)
        before.app.beginDrag(two.brightnessControl)
        before.app.change(two.brightnessControl, to: 12)
        before.app.endDrag(two.brightnessControl)
        before.app.change(one.warmthControl, to: 4400)
        before.wait(200)

        let lights = [SimulatedLight("1", isOn: true), SimulatedLight("2")]
        let after = try Bench(lights, store: MemoryStore(before.store.bytes))
        after.wait(200)
        after.app.panelOpened()
        after.wait(5000)
        #expect(after.panel == before.panel)
        #expect(after.panel.lights.map(\.name) == ["Window", "Light 1"])
        #expect(after.sent.allSatisfy { $0.bytes == Wire.question })
        #expect(lights.map(\.isOn) == [true, false])
    }

    // REQ-SETTINGS-KEPT.C1: a light that is away is shown as not found at the configured time, and works on its return.
    // Lost again, it is given the whole time again.
    @Test func aLightOutOfReachIsNotFoundAtTheConfiguredTime() throws {
        let light = SimulatedLight("1", isInRange: false)
        let bench = try Bench([light], added: [ManagedLight(id: light.id, name: "Desk")])
        bench.app.panelOpened()
        bench.wait(9_999)
        #expect(bench.row(light)?.status == Texts.lookingForLight)
        #expect(bench.row(light)?.power.isEnabled == false)
        bench.wait(1)
        #expect(bench.row(light)?.status == Texts.notFound)
        bench.wait(600_000)
        bench.radio.move(light, inRange: true)
        bench.wait(100)
        #expect(bench.row(light)?.status == nil)
        #expect(bench.bytes(to: light) == [Wire.question])
        bench.app.setSwitch(.light(light.id), on: true)
        bench.wait(100)
        #expect(light.isOn)
        bench.radio.move(light, inRange: false)
        bench.wait(9_999)
        #expect(bench.row(light)?.status == Texts.lookingForLight)
        bench.wait(1)
        #expect(bench.row(light)?.status == Texts.notFound)
    }

    // REQ-SETTINGS-KEPT.C1: settings that cannot be read are kept aside and the user is told, until the panel was seen.
    @Test(arguments: [("{", true), (#"{"version": 2, "lights": []}"#, true), ("", true),
                      (#"{"version": 1, "lights": [{"id": "1", "name": "A"}, {"id": "1", "name": "B"}]}"#, true),
                      (#"{"version": 1, "lights": []}"#, false)])
    func unreadableSettingsAreSetAside(text: String, canRead: Bool) throws {
        let store = MemoryStore([UInt8](text.utf8))
        store.canRead = canRead
        let light = SimulatedLight("1")
        let bench = try Bench([light], store: store)
        #expect(store.aside == [UInt8](text.utf8))
        bench.app.panelOpened()
        #expect(bench.notices == [Texts.setAside])
        bench.app.perform(.addLight)
        bench.wait(0)
        bench.app.perform(.add(light.id))
        #expect(try Settings(bytes: #require(store.bytes)).lights.count == 1)
        bench.app.panelClosed()
        bench.app.panelOpened()
        #expect(bench.notices.isEmpty)
    }

    // REQ-SETTINGS-KEPT.C1: settings that can be neither read nor set aside are never saved over.
    @Test(arguments: [true, false]) func settingsThatCannotBeSetAsideAreLeftAlone(canRead: Bool) throws {
        let store = MemoryStore([1, 2, 3])
        store.canRead = canRead
        store.canSetAside = false
        let light = SimulatedLight("1")
        let bench = try Bench([light], store: store)
        bench.app.panelOpened()
        bench.app.perform(.addLight)
        bench.wait(0)
        bench.app.perform(.add(light.id))
        bench.app.change(light.brightnessControl, to: 40)
        bench.app.prepareToQuit {}
        bench.wait(2000)
        #expect(store.bytes == [1, 2, 3])
        #expect(bench.notices == [Texts.cannotSetAside])
    }

    // REQ-SETTINGS-KEPT.C1: the user is told that a change could not be saved, until one is.
    @Test func aChangeThatCannotBeSavedIsReported() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let light = SimulatedLight("1"), clock = SimulatedClock(), file = SettingsFile(folder: folder)
        let cameras = SimulatedCameras()
        let app = LightController(radio: SimulatedRadio([light], scheduler: clock), cameras: cameras,
                                  pictures: SimulatedPictures([light], cameras: cameras, scheduler: clock), login: SimulatedLoginItem(), scheduler: clock, store: file)
        app.panelOpened()
        app.perform(.addLight)
        clock.advance(milliseconds: 0)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        app.perform(.add(light.id))
        #expect(app.panel.notices.map(\.text) == [Texts.cannotSave])
        clock.advance(milliseconds: 100)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        app.change(light.brightnessControl, to: 40)
        #expect(app.panel.notices.isEmpty)
        #expect(try Settings(bytes: #require(try file.read())).lights.first?.setting?.brightness == 40)
    }

    // REQ-SETTINGS-KEPT.C1: the file keeps what it is given, sets a bad one aside without losing an earlier one, and a
    // simulated run has a file of its own. One that is there but cannot be read does not pass for no file.
    @Test func theSettingsFile() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = SettingsFile(folder: folder.appending(path: "new"))
        #expect(try file.read() == nil)
        try file.write([1])
        try file.setAside()
        #expect(try file.read() == nil)
        try file.write([2])
        try file.setAside()
        try file.write([3])
        let kept = try FileManager.default.contentsOfDirectory(at: folder.appending(path: "new"), includingPropertiesForKeys: nil)
        #expect(try Set(kept.map { try Data(contentsOf: $0) }) == [Data([1]), Data([2]), Data([3])])

        let simulated = Simulation.ready.store(in: folder.appending(path: "new"))
        #expect(try simulated.read() == nil)
        try simulated.write([4])
        #expect(try file.read() == [3])
        #expect(try Simulation.ready.store(in: folder.appending(path: "new")).read() == [4])

        let path = folder.appending(path: "new/settings.json").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: path)
        #expect(throws: CocoaError.self) { try file.read() }
    }

    // OBL-ACCESSIBLE-CONTROLS.C1: each simulated run shows the button it is for, however often and after whatever run.
    @Test(arguments: [(Simulation.notAsked, Texts.continueToBluetooth), (.reset, Texts.askAgain),
                      (.declined, Texts.openSettings), (.off, Texts.openSettings)])
    func aSimulatedRunStartsAsItsOptionSays(simulation: Simulation, button: String) throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        for run in [simulation, .ready, simulation] {
            let clock = SimulatedClock(), cameras = SimulatedCameras()
            let app = LightController(radio: run.radio(clock), cameras: cameras, pictures: run.pictures(clock, [], cameras),
                                      login: run.login(), scheduler: clock, store: run.store(in: folder))
            app.panelOpened()
            app.perform(.addLight)
            if run != .ready { #expect(app.panel.notices.map(\.button?.title) == [button]) }
            #expect(app.panel.lights.count == ([.ready, .notAsked].contains(run) ? 0 : 1))
            app.perform(.askForBluetooth)
            clock.advance(milliseconds: 5000)
            app.perform(.addLight)
            clock.advance(milliseconds: 5000)
            for offer in app.panel.search?.offers ?? [] { app.perform(.add(offer.id)) }
            #expect(app.panel.lights.count == ([.declined, .off].contains(run) ? 1 : 2))
        }
    }

    // DEC-OPEN-AFTER-LOGIN: no simulated run changes the system's login items.
    @Test(arguments: Simulation.allCases) func aSimulatedRunHasItsOwnLoginItems(simulation: Simulation) {
        #expect(simulation.login() is SimulatedLoginItem)
    }

    // REQ-LIGHT-MANUAL-CONTROL.C1: a mistyped option never starts a run with real lights; what macOS adds is ignored.
    @Test func aMistypedOptionIsRefused() throws {
        for simulation in Simulation.allCases {
            #expect(try Simulation.chosen(in: ["-NSDocumentRevisionsDebugMode", "YES", simulation.rawValue]) == simulation)
        }
        #expect(try Simulation.chosen(in: ["-NSDocumentRevisionsDebugMode", "YES", "-ApplePersistenceIgnoreState"]) == nil)
        for typed in ["--simulate", "-simulated", "--Simulated", "simulated", "--simulated=of", "--simulated=", "--simulated off",
                      "--smulated", "--off", "--"] {
            #expect(throws: Simulation.UnknownOption.self) { try Simulation.chosen(in: [typed]) }
            #expect(throws: Simulation.UnknownOption.self) { try Simulation.chosen(in: ["--simulated", typed]) }
        }
    }
}
