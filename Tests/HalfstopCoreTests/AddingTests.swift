@testable import HalfstopCore
import Testing

@MainActor struct AddingTests {
    // OBL-LEAST-ACCESS.C1: macOS asks only after the user starts to add a light and has read what Bluetooth is for.
    @Test func bluetoothIsLeftAloneUntilTheUserStarts() throws {
        let bench = try Bench([SimulatedLight("1")], access: .notAsked)
        bench.app.panelOpened()
        bench.wait(20_000)
        #expect(bench.panel.addButton == ButtonState(Texts.addFirst, .addLight))
        bench.app.perform(.addLight)
        bench.wait(20_000)
        #expect(bench.radio.starts == 0)
        #expect(bench.notices == [Texts.explainBluetooth])
        bench.app.perform(.askForBluetooth)
        #expect(bench.radio.starts == 1)
        bench.wait(0)
        #expect(bench.offers.count == 1)

        let allowed = try Bench([SimulatedLight("1")], access: .allowed)
        allowed.app.panelOpened()
        allowed.wait(20_000)
        #expect(allowed.radio.starts == 0)
    }

    // OBL-LEAST-ACCESS.C1: a permission that was reset is asked for again only when the user chooses to.
    @Test func aForgottenPermissionIsNotAskedForByItself() throws {
        let light = SimulatedLight("1")
        let bench = try Bench([light], added: [ManagedLight(id: light.id, name: "Desk")], access: .notAsked)
        bench.app.panelOpened()
        bench.wait(20_000)
        #expect(bench.radio.starts == 0)
        #expect(bench.notices == [Texts.permissionForgotten])
        let unavailable = ButtonState(Texts.addAnother, .addLight, isEnabled: false)
        #expect(bench.panel.addButton == unavailable)
        bench.app.perform(.askForBluetooth)
        bench.app.perform(.askForBluetooth)
        #expect(bench.notices == [Texts.asking])
        #expect(bench.panel.addButton == unavailable)
        bench.wait(100)
        #expect(bench.panel.addButton == ButtonState(Texts.addAnother, .addLight))
        #expect(bench.radio.starts == 1)
        #expect(bench.notices.isEmpty)
        #expect(bench.row(light)?.power.isEnabled == true)
    }

    // REQ-PERMISSION-DECLINED.C2: while Bluetooth cannot be used and no found light waits, adding is not available, and the
    // panel says what is missing and opens the page that puts it right. That holds before, during and after adding.
    @Test(arguments: [(RadioAccess.declined, Texts.declined, PanelAction.openBluetoothPrivacy),
                      (.off, Texts.off, .openBluetoothSettings)], [false, true])
    func addingIsNotAvailableWithoutBluetooth(_ state: (access: RadioAccess, text: String, page: PanelAction),
                                              hasLight: Bool) throws {
        enum Adding: CaseIterable { case neverAsked, asked, finished }
        for adding in Adding.allCases {
            let light = SimulatedLight("1")
            let bench = try Bench([light], added: hasLight ? [ManagedLight(id: light.id, name: "Desk")] : [],
                                  access: adding == .neverAsked ? state.access : .allowed)
            bench.radio.whenStarted = state.access
            bench.app.panelOpened()
            if adding != .neverAsked { bench.app.perform(.addLight) }
            if adding == .finished { bench.app.perform(.finishAdding) }
            bench.wait(20_000)

            func expectUnavailable() {
                #expect(bench.panel.addButton == ButtonState(hasLight ? Texts.addAnother : Texts.addFirst, .addLight, isEnabled: false))
                #expect(bench.panel.notices == [Notice(text: state.text, button: ButtonState(Texts.openSettings, state.page))])
                #expect(bench.panel.welcome == nil)
                #expect(bench.panel.search == nil)
            }
            expectUnavailable()
            let before = bench.panel
            bench.app.perform(.addLight)
            #expect(bench.panel == before)
            bench.app.perform(state.page)
            #expect(bench.pages == [state.page])

            // The attempt above asked for nothing, so a search goes on only where the user had asked for one.
            bench.radio.change(to: .ready)
            bench.wait(20_000)
            #expect(bench.notices.isEmpty)
            #expect(bench.radio.isLooking == (adding == .asked))
            #expect(bench.panel.addButton.isEnabled)
            #expect(bench.panel.addButton.action == (adding == .asked ? .finishAdding : .addLight))
        }
    }

    // OBL-LEAST-ACCESS.C1, REQ-LIGHT-ADD.C1: that Bluetooth is off is found out only when the user adds a light. The search
    // they asked for goes on when it is back, also when the panel was closed in between.
    @Test(arguments: [false, true]) func theSearchGoesOnWhenBluetoothIsBack(closesPanel: Bool) throws {
        let bench = try Bench([SimulatedLight("1")])
        bench.radio.whenStarted = .off
        bench.app.panelOpened()
        bench.wait(20_000)
        #expect(bench.radio.starts == 0)
        #expect(bench.panel.addButton == ButtonState(Texts.addFirst, .addLight))
        #expect(bench.panel.welcome == Texts.welcome)
        bench.app.perform(.addLight)
        bench.wait(0)
        #expect(bench.notices == [Texts.off])
        #expect(!bench.panel.addButton.isEnabled)

        if closesPanel { bench.app.panelClosed() }
        bench.radio.change(to: .ready)
        bench.wait(0)
        if closesPanel {
            #expect(!bench.radio.isLooking)
            bench.app.panelOpened()
            bench.wait(0)
        }
        #expect(bench.offers.count == 1)
        #expect(bench.panel.addButton == ButtonState(Texts.done, .finishAdding))
    }

    // REQ-LIGHT-ADD.C2: lights that were found stay with their typed names while Bluetooth is off, and the user can finish.
    @Test(arguments: [(RadioAccess.off, Texts.off), (.declined, Texts.declined)])
    func foundLightsStayWithoutBluetooth(access: RadioAccess, text: String) throws {
        let light = SimulatedLight("1")
        let bench = try Bench.adding([light])
        bench.app.rename(light.id, to: "Lef")
        bench.radio.change(to: access)
        bench.app.panelClosed()
        bench.app.panelOpened()
        #expect(bench.offers.map(\.name) == ["Lef"])
        #expect(bench.notices == [text])
        #expect(bench.panel.addButton == ButtonState(Texts.done, .finishAdding))
        bench.app.perform(.finishAdding)
        #expect(bench.offers.isEmpty)
        #expect(bench.panel.addButton == ButtonState(Texts.addFirst, .addLight, isEnabled: false))
        #expect(bench.notices == [text])
    }

    // DEC-PANEL-SHORTCUT: the panel names the shortcut in every state, and only if macOS has accepted it.
    @Test func thePanelNamesTheShortcut() throws {
        let line = "Control-Shift-Command-L opens and closes this panel."
        for access in [RadioAccess.notAsked, .declined, .allowed, .starting, .off, .ready] {
            for added in [[], [ManagedLight(id: LightID("1"), name: "Desk")]] {
                for isAdding in [false, true] {
                    let bench = try Bench([SimulatedLight("1"), SimulatedLight("2")], added: added)
                    bench.app.panelOpened()
                    if isAdding { bench.app.perform(.addLight) }
                    bench.wait(0)
                    bench.radio.change(to: access)
                    #expect(bench.panel.shortcut == nil)
                    bench.app.hasShortcut = true
                    #expect(bench.panel.shortcut == line)
                    #expect(bench.changes.last?.shortcut == line)
                }
            }
        }
    }

    // REQ-LIGHT-ADD.C1: every supported light that is not added yet, and nothing else, is offered in time.
    @Test func supportedLightsAreOfferedInTime() throws {
        let added = SimulatedLight("added")
        let new = ["NEEWER-TL97C", "neewer-tl97c-2", "NEEWER-TL97C-ABCD"].map { SimulatedLight($0, name: $0) }
        let others = ["NEEWER-TL97", "NEEWER-TL97CX", "NEEWER-GL1", "MY NEEWER-TL97C", ""].map { SimulatedLight("x" + $0, name: $0) }
        let bench = try Bench(others + new + [added], added: [ManagedLight(id: added.id, name: "Light 2")],
                              delays: .init(finding: 9.999))
        bench.app.panelOpened()
        bench.app.perform(.addLight)
        bench.wait(10_000)
        #expect(bench.offers.map(\.id) == new.map(\.id))
        #expect(bench.offers.map(\.name) == ["Light 1", "Light 3", "Light 4"])
        #expect(bench.panel.search?.text == Texts.offerHelp)
    }

    // REQ-LIGHT-ADD.C1: the time starts when Bluetooth is ready, not while macOS is asking.
    @Test func nothingFoundIsSaidAtTheConfiguredTimeAndNotBefore() throws {
        let late = SimulatedLight("1", isInRange: false)
        let bench = try Bench([late], access: .notAsked, delays: .init(permission: 30))
        bench.app.panelOpened()
        bench.app.perform(.addLight)
        bench.app.perform(.askForBluetooth)
        bench.wait(30_000 + 9_999)
        #expect(bench.panel.search?.text == nil)
        bench.wait(1)
        #expect(bench.panel.search?.text == Texts.nothingFound)
        #expect(bench.radio.isLooking)
        bench.radio.move(late, inRange: true)
        bench.wait(0)
        #expect(bench.offers.count == 1)
        #expect(bench.panel.search?.text == Texts.offerHelp)
    }

    // REQ-LIGHT-ADD.C2: a name being typed survives another light and the panel closing, as when macOS asks a question. The
    // name suggested beneath it gives way when another light takes it.
    @Test func aHalfTypedNameIsKept() throws {
        let first = SimulatedLight("1"), second = SimulatedLight("2", isInRange: false)
        let bench = try Bench.adding([first, second])
        bench.app.rename(first.id, to: "Lef")
        bench.radio.move(second, inRange: true)
        bench.wait(0)
        #expect(bench.offers.map(\.name) == ["Lef", "Light 2"])
        bench.app.panelClosed()
        #expect(!bench.radio.isLooking)
        bench.wait(5000)
        bench.app.panelOpened()
        bench.wait(0)
        #expect(bench.radio.isLooking)
        #expect(bench.offers.map(\.name) == ["Lef", "Light 2"])
        bench.wait(10_000)
        #expect(bench.panel.search?.text == Texts.offerHelp)
        bench.app.rename(second.id, to: "Light 1")
        bench.app.perform(.add(second.id))
        #expect(bench.offers.map(\.name) == ["Lef"])
        #expect(bench.offers.map(\.suggestedName) == ["Light 2"])
    }

    // REQ-LIGHT-ADD.C3: a light is added with nothing but Bluetooth, and can be controlled at once.
    @Test func anAddedLightCanBeControlled() throws {
        let first = SimulatedLight("1"), second = SimulatedLight("2")
        let bench = try Bench.adding([first, second])
        bench.app.rename(first.id, to: "  ")
        bench.app.perform(.add(first.id))
        bench.app.rename(second.id, to: " Window ")
        bench.app.perform(.add(second.id))
        bench.app.perform(.finishAdding)
        bench.wait(200)
        #expect(bench.panel.lights.map(\.name) == ["Light 1", "Window"])
        #expect(!bench.radio.isLooking)
        bench.app.setSwitch(.light(second.id), on: true)
        bench.wait(200)
        #expect(second.isOn && !first.isOn)
    }
}
