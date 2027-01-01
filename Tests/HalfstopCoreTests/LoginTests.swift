@testable import HalfstopCore
import Testing

@MainActor struct LoginTests {
    private let light = SimulatedLight("1")
    private var added: [ManagedLight] { [ManagedLight(id: light.id, name: "A")] }

    /// The panel open, with a light added earlier.
    private func opened(_ login: SimulatedLoginItem = .init()) throws -> Bench {
        let bench = try Bench([light], added: added, login: login)
        bench.app.panelOpened()
        bench.wait(1000)
        return bench
    }

    /// The application opened again with what the first one had kept, and the panel open.
    private func reopen(_ bench: Bench) throws -> Bench {
        let next = try Bench([light], store: MemoryStore(bench.store.bytes), login: bench.login)
        next.app.panelOpened()
        next.wait(1000)
        return next
    }

    private func login(_ bench: Bench) throws -> LoginSection { try #require(bench.panel.login) }

    // MARK: The offer

    // REQ-AVAILABLE-AFTER-LOGIN.C2: a new user is offered it when the first light is added and the search is closed.
    @Test func aNewUserIsOfferedIt() throws {
        let bench = try Bench.adding([light])
        #expect(bench.panel.login == nil)
        bench.app.perform(.add(light.id))
        bench.wait(1000)
        #expect(try login(bench).offer == nil)
        // The search goes on when the panel is opened again, and is not disturbed then either.
        bench.app.panelClosed()
        bench.app.panelOpened()
        #expect(try login(bench).offer == nil)
        // Nor while Bluetooth is off, when nothing is searched.
        bench.radio.change(to: .off)
        #expect(bench.panel.search == nil)
        #expect(try login(bench).offer == nil)
        bench.radio.change(to: .ready)
        #expect(try login(bench).offer == nil)
        bench.app.perform(.finishAdding)
        let offer = try #require(login(bench).offer)
        #expect(bench.login.status == .off)
        // OBL-ACCESSIBLE-CONTROLS.C1: the screen reader says what each answer is to, and that none is given yet.
        #expect([offer.accept, offer.decline].allSatisfy { $0.spokenName.lowercased().contains("after login") })
        #expect([offer.accept, offer.decline].map(\.spokenValue) == ["Not chosen yet", "Not chosen yet"])
    }

    // REQ-AVAILABLE-AFTER-LOGIN.C2, DEC-OPEN-AFTER-LOGIN: a user who has lights already is offered it too. Closing the
    // panel and a restart are no answer. Each way to answer is the last of it, also after a restart.
    @Test(arguments: [PanelAction.openAfterLogin, .declineLoginOffer, nil])
    func theOfferStaysUntilItIsAnswered(answer: PanelAction?) throws {
        var bench = try opened()
        bench.app.panelClosed()
        bench.app.panelOpened()
        #expect(try login(bench).offer != nil)
        bench = try reopen(bench)
        #expect(try login(bench).offer != nil)

        if let answer { bench.app.perform(answer) } else { bench.app.setOpensAfterLogin(true) }
        let isWanted = answer != .declineLoginOffer
        #expect(bench.login.status == (isWanted ? .on : .off))
        #expect(try login(bench).offer == nil)
        // Also when it is off again later.
        bench.app.setOpensAfterLogin(false)
        #expect(try login(bench).offer == nil)
        bench = try reopen(bench)
        #expect(try login(bench).offer == nil)
        #expect(try !login(bench).isOn)
    }

    // DEC-OPEN-AFTER-LOGIN: so is switching it off where it was on without the offer, as from System Settings.
    @Test func switchingItOffIsAnAnswerToo() throws {
        let item = SimulatedLoginItem()
        item.status = .on
        let bench = try opened(item)
        bench.app.setOpensAfterLogin(false)
        #expect(try login(bench).offer == nil)
        #expect(try login(reopen(bench)).offer == nil)
    }

    // DEC-OPEN-AFTER-LOGIN: accepting is an answer also if the system refuses.
    @Test func anAcceptedOfferThatIsRefusedDoesNotComeBack() throws {
        let item = SimulatedLoginItem()
        item.whenAskedOn = .off
        let bench = try opened(item)
        bench.app.perform(.openAfterLogin)
        #expect(try login(bench).offer == nil)
        #expect(try login(bench).notice?.text == Texts.loginRefused)
        #expect(try login(reopen(bench)).offer == nil)
    }

    // DEC-OPEN-AFTER-LOGIN: there is nothing to offer while it is on or the system waits for the user.
    @Test(arguments: [LoginStatus.on, .awaitingApproval])
    func nothingIsOfferedThatIsChosenAlready(status: LoginStatus) throws {
        let item = SimulatedLoginItem()
        item.status = status
        #expect(try login(opened(item)).offer == nil)
    }

    // MARK: The switch

    // REQ-AVAILABLE-AFTER-LOGIN.C1: the system is asked only when the user chooses, and again when they change their mind.
    @Test func itIsOnlyOnWhenChosen() throws {
        let bench = try opened()
        bench.cameras.use()
        bench.wait(5000)
        bench.app.panelClosed()
        bench.app.panelOpened()
        #expect(bench.login.status == .off)
        bench.app.setOpensAfterLogin(true)
        #expect(bench.login.status == .on)
        #expect(try login(bench).isOn)
        #expect(try login(bench).spokenValue == "On")
        bench.app.setOpensAfterLogin(false)
        #expect(bench.login.status == .off)
        #expect(try !login(bench).isOn)
        #expect(try login(bench).spokenValue == "Off")
        #expect(try login(bench).notice == nil)
    }

    // DEC-OPEN-AFTER-LOGIN: without a light there is a switch only to switch it off.
    @Test func withoutALightOnlyWhatIsOnIsShown() throws {
        let item = SimulatedLoginItem()
        let bench = try Bench(login: item)
        bench.app.panelOpened()
        #expect(bench.panel.login == nil)
        bench.app.panelClosed()
        item.status = .on
        bench.app.panelOpened()
        #expect(try login(bench).isOn)
        bench.app.setOpensAfterLogin(false)
        #expect(item.status == .off)
        #expect(bench.panel.login == nil)
    }

    // DEC-OPEN-AFTER-LOGIN: the switch shows what the system has after asking, and the panel says what to do about it.
    // That is still there when the panel is opened again, and gone when what was asked for has come about.
    @Test(arguments: [
        (true, LoginStatus.off, Texts.loginRefused, nil as String?, LoginStatus.on),
        (true, .awaitingApproval, Texts.loginAwaitsApproval, Texts.openSettings, .on),
        (false, .on, Texts.loginStaysOn, Texts.openSettings, .off)
    ])
    func whatTheSystemDoesNotDoIsSaid(isWanted: Bool, result: LoginStatus, text: String, button: String?,
                                      later: LoginStatus) throws {
        let item = SimulatedLoginItem()
        if isWanted { item.whenAskedOn = result } else { (item.status, item.whenAskedOff) = (.on, result) }
        let bench = try opened(item)
        #expect(try login(bench).notice == nil)
        bench.app.setOpensAfterLogin(isWanted)
        for _ in 0..<2 {
            #expect(try login(bench).isOn == !isWanted)
            #expect(try login(bench).notice?.text == text)
            #expect(try login(bench).notice?.button?.title == button)
            bench.app.panelClosed()
            bench.app.panelOpened()
        }
        if let action = try login(bench).notice?.button?.action { bench.app.perform(action) }
        #expect(bench.pages == (button == nil ? [] : [.openLoginItems]))

        bench.app.panelClosed()
        item.status = later
        bench.app.panelOpened()
        #expect(try login(bench).isOn == isWanted)
        #expect(try login(bench).notice == nil)
        // And an old refusal is not brought up when the user changes it back themselves.
        bench.app.panelClosed()
        item.status = isWanted ? .off : .on
        bench.app.panelOpened()
        #expect(try login(bench).notice == nil)
    }

    // DEC-OPEN-AFTER-LOGIN: a change made in System Settings shows when the panel is opened or comes to the front again.
    @Test(arguments: [false, true]) func aChangeInSystemSettingsIsSeen(staysOpen: Bool) throws {
        let bench = try opened()
        bench.app.setOpensAfterLogin(true)
        if !staysOpen { bench.app.panelClosed() }
        bench.login.status = .awaitingApproval
        bench.app.panelOpened()
        #expect(try !login(bench).isOn)
        #expect(try login(bench).notice?.text == Texts.loginAwaitsApproval)
        // Taken off the list altogether: plainly off, as nothing was refused.
        bench.login.status = .off
        bench.app.panelOpened()
        #expect(try login(bench).notice == nil)
    }

    // OBL-ACCESSIBLE-CONTROLS.C1: nothing comes or goes under the pointer while a control is being moved.
    @Test func nothingMovesWhileAControlIsMoved() throws {
        let bench = try opened()
        let before = try login(bench)
        bench.app.beginDrag(light.brightnessControl)
        bench.login.status = .awaitingApproval
        bench.app.panelOpened()
        bench.app.change(light.brightnessControl, to: 40)
        #expect(try login(bench) == before)
        bench.app.endDrag(light.brightnessControl)
        #expect(try login(bench).notice?.text == Texts.loginAwaitsApproval)
    }

    // MARK: Keeping

    // REQ-SETTINGS-KEPT.C1: a file from before the offer is read, and its user is offered it. A change to a light is no
    // answer, and the answer is kept beside the lights.
    @Test func settingsFromBeforeTheOfferAreRead() throws {
        let file = #"{"lights":[{"id":"1","name":"Desk","white":{"brightness":40,"kelvin":5000,"tint":0}}],"version":1}"#
        let bench = try Bench([light], store: MemoryStore([UInt8](file.utf8)))
        bench.app.panelOpened()
        bench.wait(1000)
        #expect(bench.panel.lights.map(\.name) == ["Desk"])
        bench.app.change(light.brightnessControl, to: 20)
        #expect(try login(reopen(bench)).offer != nil)
        bench.app.perform(.declineLoginOffer)
        let next = try reopen(bench)
        #expect(try login(next).offer == nil)
        #expect(next.levels == ["20%"])
    }

    // MARK: After a login

    // REQ-AVAILABLE-AFTER-LOGIN.C1, REQ-CALL-LIGHTS-ON.C8, REQ-PERMISSION-DECLINED.C3: opened by the system, with the
    // panel never opened, and Bluetooth and the cameras ready only later, the lights still follow a call. The application
    // has no way to ask for the camera permission, so all it knows of a camera here is whether it is in use.
    @Test(arguments: [false, true]) func theLightsFollowCallsWithThePanelNeverOpened(hasOwn: Bool) throws {
        let earlier = try Bench.controlling([light], settings: [LightSetting(brightness: 20, kelvin: 3200)])
        earlier.app.setSwitch(.light(light.id), on: true)
        earlier.wait(1000)
        if hasOwn { earlier.app.perform(.keepForCalls) }

        let light = SimulatedLight(light.id.value)
        let bench = try Bench([light], access: .starting, store: MemoryStore(earlier.store.bytes), cameras: .init())
        bench.wait(10_000)
        bench.cameras.list = [.builtIn]
        bench.wait(5000)
        bench.cameras.use()
        bench.wait(2000)
        bench.radio.change(to: .ready)
        bench.wait(2000)
        #expect(light.isOn)
        #expect(light.output == (hasOwn ? .white(brightness: 20, kelvin: 3200, tint: 0)
            : .white(brightness: 30, kelvin: 5600, tint: 0)))
        bench.cameras.use(false)
        bench.wait(12_000)
        #expect(!light.isOn)
    }
}
