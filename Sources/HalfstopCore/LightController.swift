/// The application without its surroundings: finds, adds and controls lights, and says what the panel shows.
@MainActor public final class LightController {
    private struct Offer {
        let id: LightID
        var suggested: String
        /// What the user has typed, or nothing while they have not touched the name.
        var typed: String?
        var couldNotRead = false

        var name: String {
            let name = (typed ?? "").trimmingWhitespace()
            return name.isEmpty ? suggested : name
        }
    }

    private struct Drag {
        var value: Double
        var moved = false
        /// The lights in reach ever since it began. Only these are given a brightness for all.
        var lights: Set<LightID>
        /// What the others would be set to now. They still count in a brightness for all, so that no light jumps when the
        /// brightest is lost.
        var lost: [LightSetting?] = []
        let order: Int
    }

    /// Something that happened, told until the panel has been open with it and closes.
    private enum News {
        case settingsSetAside
        case notPutBack(LightID, name: String, wasOn: Bool)
    }

    /// What the user is asked or asked for below their lights or in a row. Only one at a time, as each needs their answer.
    private enum Question: Equatable {
        case removing(LightID)
        /// What the user has typed, or nothing while they have not touched the name.
        case namingScene(typed: String?)
        case deletingScene(String)
    }

    private enum Saving { case works, failed, blocked }

    /// Someone who waits for the lights to have what they are owed.
    private final class Wait {
        let done: () -> Void
        var timer: (any Cancellable)?
        init(_ done: @escaping () -> Void) { self.done = done }
    }

    private let radio: any Radio
    private let cameras: any Cameras
    private let pictures: any Pictures
    private let loginItem: any LoginItem
    private let scheduler: any Scheduler
    private let store: any SettingsStore
    private let isSimulated: Bool
    private let openPage: (PanelAction) -> Void
    private let quit: () -> Void
    private let pretendCall: (() -> Void)?

    /// Called with each new state of the panel.
    public var onChange: ((PanelState) -> Void)?
    public private(set) var panel: PanelState
    /// The window for measuring, or nothing while it is closed.
    public var onMeasuringChange: ((MeasuringState?) -> Void)?
    public private(set) var measuringWindow: MeasuringState?
    /// Whether macOS has accepted the keyboard shortcut. The panel names it only then.
    public var hasShortcut = false { didSet { publish() } }

    private var lights: [ManagedLight] = []
    private var scenes: [LightScene] = []
    private var links: [LightID: LightLink] = [:]
    private var drags: [ControlID: Drag] = [:]
    private var dragCount = 0
    /// The panel as it was when the user began to move a control. Until they let go, what is where stays as it is here,
    /// and only values, switches and what can be used change.
    private var held: PanelState?
    private var saving = Saving.works
    private var news: [News] = []

    private var calls = CallRules()
    private var connected: [Camera] = []
    /// What the panel lists: while it is open, a camera that is gone keeps its place and a new one goes to the end.
    private var listed: [Camera] = []
    private var holding: (any Cancellable)?
    private var nextReading: (any Cancellable)?

    private lazy var measuring = makeMeasuring()
    /// Lights that a measurement has noted and that are not as they were yet. The panel shows them as noted.
    private var measured: Set<LightID> = []
    /// Lights that were reached during a measurement and have to wait for its end.
    private var reached: Set<LightID> = []
    private var mustGiveBack = false

    /// As the system said last.
    private var login = LoginStatus.off
    /// What the system refused last: switching opening after login on, or off.
    private var refusedLogin: Bool?
    private var hasAnsweredLoginOffer = false

    private var isPanelOpen = false
    private var isAdding = false
    private var isAsking = false
    private var question: Question?
    private var offers: [Offer] = []
    private var isLooking = false
    private var hasFound = false
    private var saysNothingFound = false
    private var findingTimer: (any Cancellable)?
    private var waits: [Wait] = []
    public private(set) var isQuitting = false

    /// `openPage` opens the page of System Settings, or the window, that an action names. `quit` asks the application to quit.
    /// `pretendCall` starts or ends the call of a simulated run.
    public init(radio: any Radio, cameras: any Cameras, pictures: any Pictures, login: any LoginItem, scheduler: any Scheduler,
                store: any SettingsStore, isSimulated: Bool = false, openPage: @escaping (PanelAction) -> Void = { _ in },
                quit: @escaping () -> Void = {}, pretendCall: (() -> Void)? = nil) {
        self.radio = radio
        self.cameras = cameras
        self.pictures = pictures
        loginItem = login
        self.scheduler = scheduler
        self.store = store
        self.isSimulated = isSimulated
        self.openPage = openPage
        self.quit = quit
        self.pretendCall = pretendCall
        panel = PanelState(addButton: ButtonState(Texts.addFirst, .addLight), quitButton: ButtonState(Texts.quit, .quit))
        load()
        readLogin()
        cameras.onChange = { [weak self] in
            self?.readCameras()
            self?.publish()
        }
        readCameras()
        if calls.isHolding { endCall() }  // the application ended during a call that is now over
        radio.onEvent = { [weak self] in self?.handle($0) }
        for light in lights { link(light.id).isManaged = true }
        radioChanged()
    }

    // MARK: The panel opens and closes, the computer sleeps, and the application quits

    public func panelOpened() {
        guard !isQuitting else { return }
        readLogin()
        guard !isPanelOpen else { return publish() }
        readCameras()  // first, as a camera that is gone keeps its place only while the panel is open
        isPanelOpen = true
        radioChanged()
        for light in lights { links[light.id]?.askPower() }
        publish()
    }

    public func panelClosed() {
        guard isPanelOpen else { return }
        isPanelOpen = false
        news.removeAll { panel.notices.contains(notice($0)) }  // not what came while a control was being moved
        listed = connected
        endUse()
        publish()
    }

    /// Ends a call and a flash, and sends the last values, then calls `done`, at the latest after the configured time.
    public func prepareToQuit(_ done: @escaping () -> Void) {
        guard !isQuitting else { return }
        isQuitting = true
        isPanelOpen = false
        leaveLights(within: Limits.quitting, done)
    }

    /// The same before the computer sleeps. Nothing starts from then on until `woke`.
    public func prepareToSleep(_ done: @escaping () -> Void) {
        leaveLights(within: Limits.sleeping, done)
    }

    /// The computer is awake, or does not go to sleep after all.
    public func woke() {
        guard !isQuitting else { return }
        calls.mayStart = true
        readCameras()
        for light in lights { links[light.id]?.askAfterWaking() }
        publish()
    }

    private func leaveLights(within seconds: Double, _ done: @escaping () -> Void) {
        calls.mayStart = false
        if isQuitting { measuring.close() } else { measuring.sleep() }
        takeHeldAsSet()
        endUse()
        endCall()
        let wait = Wait(done)
        wait.timer = scheduler.after(seconds) { [weak self] in
            self?.waits.removeAll { $0 === wait }
            done()
        }
        waits.append(wait)
        publish()
    }

    /// What closing the panel, sleep and quitting have in common.
    private func endUse() {
        endDrags()
        for link in links.values { link.putBack() }
        settleSearch()
        question = nil
    }

    private func finishWaiting() {
        let finished = waits
        waits = []
        for wait in finished {
            wait.timer?.cancel()
            wait.done()
        }
    }

    /// Nothing is left to do for a light that can be reached.
    private var isQuiet: Bool {
        links.values.allSatisfy { $0.isSettled && !($0.isAnswering && calls.note($0.id)?.stand == .owed) }
    }

    // MARK: What the user does

    public func perform(_ action: PanelAction) {
        guard !isQuitting else { return }
        switch action {
        case .addLight:
            guard !isAddingUnavailable else { break }
            isAdding = true
            radioChanged()
        case .finishAdding:
            isAdding = false
            for offer in offers {
                links[offer.id]?.formerName = offer.name
                links[offer.id]?.putBack()
            }
            offers = []
            settleSearch()
        case .askForBluetooth:
            openRadio(userAgreed: true)
        case .openBluetoothPrivacy, .openBluetoothSettings, .openLoginItems, .openCameraPrivacy:
            openPage(action)
        case .flash(let id):
            flash(id)
        case .add(let id):
            add(id)
        case .pretendCall:
            pretendCall?()
        case .match:
            endDrags()
            match()
        case .keepForCalls:
            endDrags()
            keepForCalls()
        case .useDefaultForCalls:
            for index in lights.indices { lights[index].part = nil }
            save()
        case .openAfterLogin:
            askToOpenAfterLogin(true)
        case .declineLoginOffer:
            hasAnsweredLoginOffer = true
            save()
        case .openMeasuring:
            measuring.open()
            publish()  // the window takes its name from what is shown, so that comes first
            openPage(action)
        case .startMeasuring:
            measuring.start()
        case .cancelMeasuring:
            measuring.stop(nil)
        case .askToRemove(let id):
            if lights.contains(where: { $0.id == id }) { question = .removing(id) }
        case .keepLight(let id):
            if question == .removing(id) { question = nil }
        case .remove(let id):
            if question == .removing(id) { remove(id) }
        case .askToSaveScene:
            if !lights.isEmpty, typedSceneName == nil { question = .namingScene(typed: nil) }
        case .cancelSavingScene:
            if typedSceneName != nil { question = nil }
        case .saveScene:
            endDrags()
            saveScene()
        case .chooseScene(let name):
            chooseScene(name)
        case .askToDeleteScene(let name):
            if scenes.named(name) != nil { question = .deletingScene(name) }
        case .keepScene(let name):
            if question == .deletingScene(name) { question = nil }
        case .deleteScene(let name):
            if question == .deletingScene(name) { deleteScene(name) }
        case .quit:
            quit()
        }
        held = nil  // what the user does themselves shows at once
        publish()
    }

    /// The camera to measure with.
    public func measure(with camera: CameraID) {
        measuring.choose(camera)
        publish()
    }

    public func measuringWindowClosed() {
        measuring.close()
        publish()
    }

    public func rename(_ id: LightID, to name: String) {
        guard let index = offers.firstIndex(where: { $0.id == id }) else { return }
        offers[index].typed = name
        held = nil
        publish()
    }

    public func nameScene(_ name: String) {
        guard typedSceneName != nil else { return }
        question = .namingScene(typed: name)
        held = nil
        publish()
    }

    /// Switching all lights counts for those that are away too. Everything else the user sets leaves them out.
    public func setSwitch(_ target: ControlTarget, on: Bool) {
        let inReach = reachable(target)
        guard !isQuitting, !inReach.isEmpty else { return }
        for light in target == .all ? lights : inReach { setByHand(light.id, switching: on) }
        publish()
    }

    public func setAutomatic(_ isOn: Bool) {
        guard !isQuitting else { return }
        let wasRunning = calls.isRunning
        updateCalls { $0.setAutomatic(isOn) }
        readCameras()
        if wasRunning { serveAll() }
        publish()
    }

    public func select(_ camera: CameraID, _ isSelected: Bool) {
        guard !isQuitting else { return }
        updateCalls { $0.select(camera, isSelected) }
        readCameras()
        publish()
    }

    public func setOpensAfterLogin(_ isOn: Bool) {
        guard !isQuitting else { return }
        askToOpenAfterLogin(isOn)
        held = nil
        publish()
    }

    /// White or colour: each light returns to the one it had last. Controls may go with it, so moving them ends first.
    public func choose(_ target: ControlTarget, _ mode: LightSetting.Mode) {
        guard !isQuitting else { return }
        endDrags()
        let targets = reachable(target)
        let start = start(for: target)
        keep(targets.map { light in
            var setting = light.setting ?? start
            setting.mode = mode
            return setting
        }, for: targets, isNewProportion: target != .all)
        save()
        publish()
    }

    public func beginDrag(_ control: ControlID) {
        guard !isQuitting, drags[control] == nil, let slider = slider(control), slider.isEnabled else { return }
        dragCount += 1
        drags[control] = Drag(value: slider.value, lights: Set(reachable(control.target).map(\.id)), order: dragCount)
        publish()
    }

    /// A new value, from a drag or at once, as from the keyboard.
    public func change(_ control: ControlID, to value: Double) {
        guard !isQuitting else { return }
        let value = Double(control.kind.whole(value))
        let drag = drags[control]
        if let drag, drag.moved {
            guard drag.value != value else { return }
        } else {
            guard let slider = slider(control), slider.isEnabled, !isWhereItStands(slider, value) else { return }
        }
        drags[control]?.value = value
        drags[control]?.moved = true
        set(control, value) { $0.take($1) }
        if drag == nil { save() }
        publish()
    }

    public func endDrag(_ control: ControlID) {
        guard let drag = drags[control] else { return }
        // Brightness for all has reached its lights already, and one of them may have been changed by itself since.
        if drag.moved, control != ControlID(.all, .brightness) { set(control, drag.value) { $0.takeLast($1) } }
        drags[control] = nil
        if drag.moved { save() }
        publish()
    }

    /// In the order they began, so that the one moved last has the last word.
    private func endDrags() {
        for control in drags.sorted(by: { $0.value.order < $1.value.order }).map(\.key) { endDrag(control) }
    }

    /// Whether a control for all lights has not been moved at all: pressing it must not make the lights alike. It still
    /// sets lights that have no brightness yet.
    private func isWhereItStands(_ slider: SliderState, _ value: Double) -> Bool {
        guard slider.control.target == .all, slider.value == value else { return false }
        let settings = reachable(.all).map(\.setting)
        return slider.control.kind == .brightness ? !settings.contains(nil) : settings.contains { $0 != nil }
    }

    // MARK: Control

    private func reachable(_ target: ControlTarget) -> [ManagedLight] {
        lights.filter { light in
            (target == .all || target == .light(light.id)) && links[light.id]?.isReachable == true
        }
    }

    /// The lights that a value is for.
    private func targets(of control: ControlID) -> [ManagedLight] {
        guard let drag = drags[control] else { return reachable(control.target) }
        return switch control.target {
        case .light(let id): lights.filter { $0.id == id }  // also if lost meanwhile: the value is kept
        case .all where control.kind == .brightness: lights.filter { drag.lights.contains($0.id) }
        case .all: reachable(.all)
        }
    }

    /// What a light that has never been set starts from: the defaults, and for all lights the level of the brightest.
    private func start(for target: ControlTarget) -> LightSetting {
        var start = LightSetting()
        if target == .all, let brightest = reachable(.all).compactMap(\.setting)
            .max(by: { ($0.brightness, $0.level ?? 0) < ($1.brightness, $1.level ?? 0) }) {
            start.setBrightness(brightest.brightness, level: brightest.level)
        }
        return start
    }

    private func set(_ control: ControlID, _ value: Double, for lights: [ManagedLight]? = nil,
                     send: @escaping (LightLink, Output) -> Void) {
        let targets = lights ?? targets(of: control)
        if control == ControlID(.all, .brightness) {
            let settings = Proportion.setting(targets.map(\.setting) + (drags[control]?.lost ?? []), brightestTo: Int(value))
            drags[control]?.lost = Array(settings.dropFirst(targets.count))
            keep(Array(settings.prefix(targets.count)), for: targets, isNewProportion: true)
        } else {
            let start = start(for: control.target)
            keep(targets.map { light in
                var setting = light.setting ?? start
                setting.set(control.kind, to: value)
                return setting
            }, for: targets, isNewProportion: control.target != .all, send: send)
        }
    }

    /// Gives all lights in reach the level of the brightest.
    private func match() {
        guard isMatchOffered else { return }
        let targets = reachable(.all)
        let brightest = start(for: .all).brightness
        keep(targets.map { light in
            var setting = light.setting ?? LightSetting()
            setting.setBrightness(brightest, level: nil)
            return setting
        }, for: targets, isNewProportion: true)
        save()
    }

    private var isMatchOffered: Bool {
        let known = reachable(.all).map { $0.setting?.brightness }
        return Set(known).count > 1
    }

    /// Keeps new settings and hands them to their lights: with `send` in any case, and without it where the light is to
    /// give something else than before, or has something noted from a call and so may not give what is shown.
    /// `isNewProportion` says that a brightness that changes counts for the proportion.
    private func keep(_ settings: [LightSetting], for targets: [ManagedLight], isNewProportion: Bool,
                      send: ((LightLink, Output) -> Void)? = nil) {
        let hasChanged = zip(targets, settings).contains { $0.setting?.brightness != $1.brightness }
        store(isNewProportion: isNewProportion && hasChanged) { light in
            targets.firstIndex { $0.id == light.id }.map { settings[$0] }
        }
        for (target, setting) in zip(targets, settings) {
            let isBorrowed = calls.note(target.id)?.before != nil
            setByHand(target.id)
            guard let link = links[target.id] else { continue }
            if let send {
                send(link, setting.output)
            } else if isBorrowed || setting.output != target.setting?.output {
                link.take(setting.output)
            }
        }
    }

    /// The only place that stores what the user sets, with a control or as a scene. With `isNewProportion`, only what
    /// they show counts from now on for the lights that get nothing new.
    private func store(isNewProportion: Bool, _ new: (ManagedLight) -> LightSetting?) {
        for index in lights.indices {
            if let setting = new(lights[index]) {
                lights[index].setting = setting
            } else if isNewProportion {
                lights[index].setting?.forgetLevel()
            }
        }
    }

    // MARK: Calls

    /// The cameras are of no interest, and are left alone, until there is a light.
    private func readCameras() {
        if !lights.isEmpty { see(cameras.read()) }
    }

    private func see(_ all: [Camera]) {
        let now = measuring.withoutOwnUse(all, isSelected: calls.isSelected)
        connected = now
        listed = isPanelOpen
            ? listed.map { old in now.first { $0.id == old.id } ?? old }
                + now.filter { new in !listed.contains { $0.id == new.id } }
            : now
        let (wasRunning, wasHolding) = (calls.isRunning, calls.isHolding)
        updateCalls { $0.see(now, lights: lights) }
        if calls.isHolding != wasHolding {
            holding?.cancel()
            holding = calls.isHolding ? scheduler.after(Limits.hold) { [weak self] in self?.holdPassed() } : nil
        }
        if calls.isRunning, !wasRunning { serveAll() }
    }

    /// The cameras are read once more, so that one that is back at this very moment keeps the call going.
    private func holdPassed() {
        readCameras()
        if calls.isHolding { endCall() }
        publish()
    }

    private func endCall() {
        holding?.cancel(); holding = nil
        takeHeldAsSet()
        updateCalls { calls in
            // Only what this call has changed. A light still owed its return from before shows its own setting already.
            for index in lights.indices {
                guard let note = calls.note(lights[index].id), [.lit, .setDuringCall].contains(note.stand) else { continue }
                if let setting = note.before?.setting { lights[index].setting = setting }
                links[note.light]?.forgetSwitch()  // the light returns to what it was, whatever was asked during the call
            }
            calls.end { switchedTo($0) }
        }
        serveAll()
    }

    private func serveAll() {
        let reached = reached
        (self.reached, mustGiveBack) = ([], false)
        for light in lights { serve(light.id, hasAnswered: reached.contains(light.id)) }
    }

    /// The only place that says what a light is due without the user touching it now: a call's setting or its return,
    /// otherwise its switch, and after it was lost also what is shown for it. It does so now, if the light can be
    /// reached; `LightLink.ready` leads here again when it is. What a call was due before and is not done yet ends here.
    private func serve(_ id: LightID, hasAnswered: Bool = false) {
        guard let link = links[id] else { return }
        guard !measuring.hasLights else {
            reached.insert(id)
            return
        }
        link.dropOrder()
        guard link.isReachable, !link.isFlashing else { return }
        let isBack = hasAnswered && link.powerToRestore != nil
        var takesShown = isBack
        if let note = calls.note(id), isDue(note, link) {
            if isHeld(id) {
                takesShown = takesShown || note.isOwedReturn
                updateCalls { $0.setByHand(id) }
            } else if note.stand == .owed, var before = note.before {
                // What it had was never known, so there is nothing to return to but what the user has set since.
                if before.setting == nil, shown(id) != LightSetting.forCall(note.part, after: nil).output {
                    before.setting = setting(id)
                }
                link.forgetPowerToRestore()
                return link.take(before, for: .endOfCall, done: { [weak self] in
                    if before.isOn, self?.measured.contains(id) == true { self?.takeShown(id) }  // as in `set(_:toMeasure:)`
                    self?.updateCalls { $0.returned(id) }
                })
            } else if note.stand == .waiting, !hasAnswered {
                return link.askFirst { [weak self] in self?.serve(id, hasAnswered: true) }
            } else {
                return link.take(LightState(isOn: note.part?.isOn ?? true, setting: .forCall(note.part, after: nil)),
                                 for: .call, sending: { [weak self] in self?.lighting(id, $0) })
            }
        }
        if isBack, link.powerToRestore == link.isOn { link.forgetPowerToRestore() }
        carryOutSwitch(id)
        if takesShown { takeShown(id) }
    }

    /// The user's switch is always carried out. Without one, only a light that the user has set by hand is switched as it
    /// was, and only while the lights are on for a call (DEC-RETURNING-LIGHT).
    private func carryOutSwitch(_ id: LightID) {
        links[id]?.carryOutSwitch(restoring: calls.isLighting && calls.isSetByHand(id))
    }

    /// What the user has chosen for a light with a switch that it has not confirmed.
    private func switchedTo(_ id: LightID) -> LightState? {
        links[id]?.unconfirmedSwitch.map { LightState(isOn: $0, setting: setting(id)) }
    }

    private func isDue(_ note: CallNote, _ link: LightLink) -> Bool {
        switch note.stand {
        case .waiting, .lit: calls.isLighting
        case .owed: link.unconfirmedSwitch == nil  // otherwise the switch brings it there
        case .setDuringCall, .setAfterStop, .leftToUser: false
        }
    }

    /// A light that is back, or has missed its return, takes what is shown for it, and the value of a control for all lights
    /// that is being moved.
    private func takeShown(_ id: LightID) {
        for (control, drag) in drags where drag.moved && control.target == .all && control.kind != .brightness {
            set(control, drag.value, for: lights.filter { $0.id == id }) { $0.take($1) }
        }
        if let output = shown(id) { links[id]?.take(output) }
    }

    private func setting(_ id: LightID) -> LightSetting? { lights.first { $0.id == id }?.setting }
    private func shown(_ id: LightID) -> Output? { setting(id)?.output }

    /// A light counts as lit, and is shown with the white of the call, from when it is sent so and not before.
    private func lighting(_ id: LightID, _ output: Output?) {
        guard let index = lights.firstIndex(where: { $0.id == id }), let link = links[id] else { return }
        if calls.note(id)?.stand == .waiting {
            if isHeld(id) { return handOver(id) }
            updateCalls { $0.lit(id, before: LightState(isOn: link.isOn, setting: lights[index].setting)) }
            link.forgetSwitch()  // it is noted now
        }
        let setting = LightSetting.forCall(calls.note(id)?.part, after: lights[index].setting)
        if output != nil, lights[index].setting != setting {
            lights[index].setting = setting
            save()
        }
    }

    /// The only place that hands a light over to the user, whichever control they use. A light that is found while a
    /// control for it is held is handed over by `serve`, which first sees whether it needs switching.
    private func setByHand(_ id: LightID, switching on: Bool? = nil) {
        measuring.stop(.setByHand)
        let asked = links[id]?.unconfirmedSwitch
        // What the panel shows, and not what the measurement made of it. A switch under way is not begun anew.
        let on = on ?? (asked == nil ? asMeasured(id)?.isOn : nil)
        links[id]?.dropOrder()
        let chosen = (on ?? asked).map { LightState(isOn: $0, setting: setting(id)) }
        updateCalls { $0.setByHand(id, chosen: chosen) }
        if let on { links[id]?.switchPower(on) } else { carryOutSwitch(id) }
    }

    /// A control still held when the lights return counts as being set.
    private func takeHeldAsSet() {
        for light in lights where isHeld(light.id) { handOver(light.id) }
    }

    /// The light is the user's although they have set nothing. One that has missed its return still gives what the earlier
    /// call gave it, and not what is shown.
    private func handOver(_ id: LightID) {
        let isOwedReturn = calls.note(id)?.isOwedReturn == true
        setByHand(id)
        if isOwedReturn { takeShown(id) }
    }

    /// A control that is held holds the lights that a change to it would act on.
    private func isHeld(_ id: LightID) -> Bool {
        // A measured light is not as it is shown, so it returns even then. Moving the control makes it the user's.
        asMeasured(id) == nil && drags.keys.contains { targets(of: $0).contains { $0.id == id } }
    }

    /// The light as the panel shows it, or as it is about to return. At 0% it is off, so that a call does not switch
    /// it on first. Nothing if it cannot be reached, or is on and was never set.
    ///
    /// A light that missed its return gets none while automatic lighting is off. A scene keeps it as the user sees it. For
    /// calls it still counts as what it is owed, which it gets when this call ends.
    private func stateToKeep(_ light: ManagedLight, forScene: Bool = false) -> LightState? {
        guard let link = links[light.id], link.isReachable else { return nil }
        let isOn = switch calls.note(light.id)?.stand {
        case .waiting where forScene && !calls.isLighting: isShownOn(light.id)
        case .owed, .waiting: calls.note(light.id)?.before?.isOn ?? link.isOn
        case .lit, .setDuringCall, .setAfterStop, .leftToUser, nil: link.isOn
        }
        guard isOn else { return LightState(isOn: false) }
        guard var setting = light.setting else { return nil }
        guard setting.brightness > 0 else { return LightState(isOn: false) }
        setting.forgetLevel()
        return LightState(isOn: true, setting: setting)
    }

    /// What keeping would give the light as its part. Nothing if it leaves the part as it is.
    private func newPart(_ light: ManagedLight) -> LightState? {
        stateToKeep(light).flatMap { $0.shows(light.part) ? nil : $0 }
    }

    private var canKeepForCalls: Bool {
        lights.contains { stateToKeep($0)?.isOn == true } && lights.contains { newPart($0) != nil }
    }

    /// It counts from the next call and changes no light, so no light counts as set by hand either.
    private func keepForCalls() {
        guard canKeepForCalls else { return }
        for index in lights.indices { lights[index].part = newPart(lights[index]) ?? lights[index].part }
        save()
    }

    // MARK: Scenes

    /// What the user has typed, or what stands there until they do. Nothing while no scene is being named.
    private var typedSceneName: String? {
        if case .namingScene(let typed) = question { typed ?? scenes.unusedName } else { nil }
    }

    /// The name that the scene would be saved under.
    private var sceneName: String? {
        typedSceneName.map { $0.trimmingWhitespace() }.map { $0.isEmpty ? scenes.unusedName : $0 }
    }

    private var canSaveScene: Bool { lights.contains { stateToKeep($0, forScene: true)?.isOn == true } }

    /// A light that cannot be saved keeps the part it had in the scene that is replaced.
    private func saveScene() {
        guard let name = sceneName, canSaveScene else { return }
        let old = scenes.named(name)
        scenes.keep(LightScene(name: name, parts: lights.compactMap { light in
            stateToKeep(light, forScene: true).map { LightScene.Part(light: light.id, setting: $0.setting) } ?? old?.part(light.id)
        }))
        question = nil
        save()
    }

    /// The user sets each light of the scene by hand, all in one step. Lights that are away are switched on their return.
    private func chooseScene(_ name: String) {
        guard let scene = scenes.named(name), isInReach(scene) else { return }
        endDrags()
        store(isNewProportion: true) { light in
            scene.part(light.id)?.setting.map { .inScene($0, after: light.setting) }
        }
        save()
        for part in scene.parts { setByHand(part.light, switching: part.setting != nil) }
    }

    private func deleteScene(_ name: String) {
        question = nil
        scenes.removeAll { $0.isCalled(name) }
        save()
    }

    private func isInReach(_ scene: LightScene) -> Bool { scene.parts.contains { links[$0.light]?.isReachable == true } }

    /// Whatever changes is saved at once, which is before any light is commanded.
    private func updateCalls(_ change: (inout CallRules) -> Void) {
        var next = calls
        change(&next)
        let isNews = next.kept != calls.kept
        calls = next
        if isNews { save() }
    }

    /// Reads the cameras again at the interval, for as long as a call could start or end.
    private func settleReading() {
        let isWanted = !lights.isEmpty && calls.mayStart
            && (calls.kept.isAutomatic || calls.isRunning || measuring.isOpen)
        if cameras.isWatched != isWanted { cameras.isWatched = isWanted }
        if !isWanted {
            nextReading?.cancel(); nextReading = nil
        } else if nextReading == nil {
            nextReading = scheduler.after(Limits.readingCameras) { [weak self] in
                self?.nextReading = nil
                self?.readCameras()
                self?.publish()
            }
        }
    }

    // MARK: Measuring what each light does

    private func makeMeasuring() -> Measuring {
        Measuring(
            pictures: pictures, scheduler: scheduler,
            situation: { [unowned self] in
                Measuring.Situation(
                    lights: lights.map {
                        .init(id: $0.id, name: $0.name, isReachable: links[$0.id]?.isReachable == true,
                              hasSetting: $0.setting != nil)
                    },
                    cameras: connected, isSelected: calls.isSelected, isInCall: calls.isRunning,
                    isHolding: calls.isHolding, isAwake: calls.mayStart)
            },
            readCameras: { [weak self] in self?.readCameras() },
            stopFlashes: { [weak self] in self?.links.values.forEach { $0.putBack() } },
            borrow: { [weak self] in self?.borrow($0) },
            set: { [weak self] in self?.set($0, toMeasure: $1, done: $2) },
            giveBack: { [weak self] in self?.mustGiveBack = true },
            changed: { [weak self] in self?.publish() })
    }

    /// Notes how the lights are, as before a call, so that they return in the same way, whatever happens. A light with no
    /// setting has nothing to return to, and takes the default for its own.
    private func borrow(_ ids: [LightID]) {
        for index in lights.indices where ids.contains(lights[index].id) {
            lights[index].setting = lights[index].setting ?? LightSetting()
        }
        updateCalls { calls in
            for light in lights where ids.contains(light.id) {
                calls.borrow(light.id, before: LightState(isOn: links[light.id]?.isOn == true, setting: light.setting))
            }
        }
        for id in ids { links[id]?.forgetSwitch() }  // it is noted now
        measured.formUnion(ids)
    }

    /// The light confirms only whether it is on, so its level is sent once more, in case it was lost.
    private func set(_ id: LightID, toMeasure level: Double, done: @escaping () -> Void) {
        let setting = LightSetting(brightness: Double(Limits.measuringBrightness) * level)
        links[id]?.take(LightState(isOn: level > 0, setting: setting), for: .measurement, done: { [weak self] in
            if level > 0 { self?.links[id]?.take(setting.output) }
            done()
        })
    }

    /// How a light was that a measurement has changed, until it is so again, is lit for a call or is the user's.
    private func asMeasured(_ id: LightID) -> LightState? {
        guard measured.contains(id), let note = calls.note(id) else { return nil }
        return switch note.stand {
        case .owed, .waiting: note.before
        case .lit, .setDuringCall, .setAfterStop, .leftToUser: nil
        }
    }

    /// How it was before a measurement counts only while it is to return to that or to be lit. In a call with automatic
    /// lighting off, a light that the call has not lit gets neither, so it is shown like any other.
    private func isShownOn(_ id: LightID) -> Bool {
        let getsNoReturn = calls.note(id)?.stand == .waiting && !calls.isLighting
        return (getsNoReturn ? nil : asMeasured(id)?.isOn) ?? (links[id]?.isOn == true)
    }

    /// Ends a measurement that has lost a light, and lets the lights return once it is over. Only here, as what ended it
    /// may still be going through the lights.
    private func settleMeasuring() {
        measuring.check()
        if mustGiveBack { serveAll() }
        measured = measured.filter { asMeasured($0) != nil }
    }

    // MARK: After login

    /// The user can change it in System Settings at any time, so it is asked for whenever they may look at it.
    private func readLogin() {
        login = loginItem.status
        if refusedLogin == (login == .on) { refusedLogin = nil }  // it has come about after all
    }

    private func askToOpenAfterLogin(_ isOn: Bool) {
        hasAnsweredLoginOffer = true
        save()
        loginItem.setOn(isOn)
        readLogin()
        refusedLogin = login == (isOn ? .off : .on) ? isOn : nil
    }

    // MARK: Adding

    private func flash(_ id: LightID) {
        guard let index = offers.firstIndex(where: { $0.id == id }), radio.access == .ready else { return }
        measuring.stop(.anotherLight)
        offers[index].couldNotRead = false
        forgetNotPutBack(id)
        link(id).startFlash()
    }

    private func add(_ id: LightID) {
        guard let index = offers.firstIndex(where: { $0.id == id }) else { return }
        let offer = offers.remove(at: index)
        measuring.stop(.anotherLight)
        see(cameras.read())  // a call that has just started is for the other lights
        updateCalls { $0.added(id, connected) }
        lights.append(ManagedLight(id: id, name: offer.name))
        let link = link(id)
        link.isManaged = true
        link.putBack()
        link.askPower()
        // A suggestion that the new light has just used up gives way, unless the user has typed over it.
        for index in offers.indices where lights.contains(where: { $0.name == offers[index].suggested }) {
            offers[index].suggested = unusedName()
        }
        save()
    }

    /// Forgets a light, which stays as it is (DEC-REMOVED-LIGHT). What the user is moving is dropped without being sent, and
    /// its link is told last, when nothing that could ask something of the light knows it any more.
    private func remove(_ id: LightID) {
        question = nil
        guard let index = lights.firstIndex(where: { $0.id == id }) else { return }
        measuring.forget(id)
        drags = drags.filter { $0.key.target != .light(id) }
        for (control, drag) in drags where drag.lights.contains(id) {
            drags[control]?.lights.remove(id)
            drags[control]?.lost.append(lights[index].setting)  // so that the others do not jump
        }
        lights.remove(at: index)
        scenes = scenes.with(lights.map(\.id))
        if lights.count < 2 { drags = drags.filter { $0.key.target != .all } }
        forgetNotPutBack(id)
        updateCalls { $0.removed(id) }
        if !calls.isHolding { holding?.cancel(); holding = nil }
        if lights.isEmpty { (connected, listed) = ([], []) }
        save()
        links[id]?.forget()
    }

    private func found(_ id: LightID, _ name: String) {
        guard isLooking, LightProtocol.isSupported(name: name) else { return }
        guard !lights.contains(where: { $0.id == id }), !offers.contains(where: { $0.id == id }) else { return }
        offers.append(Offer(id: id, suggested: unusedName()))
        hasFound = true
        saysNothingFound = false
    }

    private func unusedName() -> String {
        let used = Set(lights.map(\.name) + offers.map(\.suggested) + offers.map(\.name))
        return (1...).lazy.map(Texts.suggestedName).first { !used.contains($0) }!
    }

    /// The only place that starts and stops the search: it runs while the user is adding, the panel is open and
    /// Bluetooth is ready. Its time starts with it.
    private func settleSearch() {
        let isWanted = isAdding && isPanelOpen && radio.access == .ready
        guard isWanted != isLooking else { return }
        isLooking = isWanted
        saysNothingFound = false
        findingTimer?.cancel(); findingTimer = nil
        guard isWanted else { return radio.stopLooking() }
        hasFound = !offers.isEmpty
        findingTimer = scheduler.after(Limits.finding) { [weak self] in
            guard let self else { return }
            saysNothingFound = !hasFound
            publish()
        }
        radio.look()
    }

    /// Nothing can be found without Bluetooth, and nothing that was found is waiting. A user with no light yet may still
    /// start, as that is what leads to the question for the permission.
    private var isAddingUnavailable: Bool {
        guard offers.isEmpty else { return false }
        return switch radio.access {
        case .off, .declined: true
        case .notAsked: !lights.isEmpty
        case .allowed, .starting, .ready: false
        }
    }

    // MARK: The radio

    /// The only place that opens the radio. It needs a reason, and the user's word before macOS asks them anything.
    private func openRadio(userAgreed: Bool) {
        guard needsRadio else { return }
        switch radio.access {
        case .allowed:
            radio.start()
        case .notAsked where userAgreed && !isAsking:
            isAsking = true
            radio.start()
        default: break
        }
    }

    private var needsRadio: Bool { isAdding || !lights.isEmpty }

    private func radioChanged() {
        if radio.access != .notAsked { isAsking = false }
        openRadio(userAgreed: false)
        for link in links.values { link.radioChanged(ready: radio.access == .ready) }
        settleSearch()
        publish()
    }

    private func handle(_ event: RadioEvent) {
        switch event {
        case .accessChanged: radioChanged()
        case .found(let id, let name): found(id, name)
        case .connected(let id): link(id).connected()  // also a light nobody wants, which is then let go
        case .disconnected(let id): links[id]?.disconnected()
        case .received(let id, let bytes): links[id]?.received(bytes)
        }
        publish()
    }

    private func link(_ id: LightID) -> LightLink {
        if let link = links[id] { return link }
        let link = LightLink(id: id, radio: radio, scheduler: scheduler,
                             changed: { [weak self] in self?.publish() },
                             trouble: { [weak self] in self?.report($0, for: id) },
                             ready: { [weak self] in self?.serve(id, hasAnswered: true) },
                             switched: { [weak self] in self?.updateCalls { $0.switched(id) } },
                             shown: { [weak self] in self?.shown(id) },
                             isWatched: { [weak self] in self?.isPanelOpen == true })
        links[id] = link
        link.radioChanged(ready: radio.access == .ready)
        return link
    }

    private func report(_ trouble: LightLink.Trouble, for id: LightID) {
        let offer = offers.firstIndex { $0.id == id }
        switch trouble {
        case .couldNotRead:
            if let offer { offers[offer].couldNotRead = true }
        case .couldNotPutBack(let wasOn):
            let name = offer.map { offers[$0].name } ?? lights.first { $0.id == id }?.name
                ?? links[id]?.formerName ?? "a light"
            news.append(.notPutBack(id, name: name, wasOn: wasOn))
        }
    }

    private func forgetNotPutBack(_ id: LightID) {
        news.removeAll { if case .notPutBack(id, _, _) = $0 { true } else { false } }
    }

    // MARK: Keeping

    private func load() {
        do {
            guard let bytes = try store.read() else { return }
            let settings = try Settings(bytes: bytes)
            lights = settings.lights
            calls = CallRules(settings.calls ?? KeptCalls(), lights: lights.map(\.id))
            hasAnsweredLoginOffer = settings.hasAnsweredLoginOffer ?? false
            scenes = (settings.scenes ?? []).putRight(for: lights.map(\.id))
        } catch {
            do {
                try store.setAside()
                news.append(.settingsSetAside)
            } catch {
                saving = .blocked
            }
        }
    }

    private func save() {
        guard saving != .blocked else { return }
        do {
            try store.write(Settings(lights: lights, calls: calls.kept,
                                     hasAnsweredLoginOffer: hasAnsweredLoginOffer, scenes: scenes).bytes())
            saving = .works
        } catch {
            saving = .failed
        }
    }

    // MARK: What the panel shows

    private func publish() {
        links = links.filter { !$0.value.isIdle }
        settleMeasuring()
        for link in links.values { link.settleConfirming() }
        settleReading()
        for (control, drag) in drags {
            let lost = drag.lights.subtracting(reachable(control.target).map(\.id))
            drags[control]?.lights.subtract(lost)
            drags[control]?.lost += lights.filter { lost.contains($0.id) }.map(\.setting)
        }
        if drags.isEmpty { held = nil }
        let now = describe()
        if !drags.isEmpty, held == nil { held = now }
        if now != panel {
            panel = now
            onChange?(now)
        }
        let window = measuring.describe()
        if window != measuringWindow {
            measuringWindow = window
            onMeasuringChange?(window)
        }
        if !waits.isEmpty, isQuiet { finishWaiting() }
    }

    private func describe() -> PanelState {
        var panel = PanelState(
            addButton: held?.addButton ?? (isAdding && !isAddingUnavailable ? ButtonState(Texts.done, .finishAdding)
                : ButtonState(lights.isEmpty ? Texts.addFirst : Texts.addAnother, .addLight,
                              isEnabled: !isAddingUnavailable)),
            quitButton: ButtonState(Texts.quit, .quit))
        panel.simulationNote = isSimulated ? Texts.simulated : nil
        panel.notices = held?.notices ?? notices()
        panel.welcome = lights.isEmpty && !isAdding && !isAddingUnavailable ? Texts.welcome : nil
        panel.all = lights.count > 1 ? allRow() : nil
        panel.lights = lights.map(row)
        panel.confirming = held.map(\.confirming) ?? (reachable(.all).isEmpty ? nil : Texts.confirmOnlyOnAndOff)
        panel.measure = lights.isEmpty && !measuring.isCameraOn ? nil
            : ButtonState(measuring.isCameraOn ? Texts.measuringNow : Texts.measure, .openMeasuring)
        panel.scenes = lights.isEmpty ? nil : scenesSection()
        let canSearch = switch radio.access {
        case .allowed, .starting, .ready: true
        case .notAsked, .declined, .off: false
        }
        panel.search = held.map(\.search) ?? (isAdding && (canSearch || !offers.isEmpty) ? searchSection() : nil)
        panel.calls = lights.isEmpty ? nil : callsSection()
        panel.login = held.map(\.login) ?? loginSection()
        panel.shortcut = hasShortcut ? Texts.shortcut : nil
        return panel
    }

    /// While a control is moved, the notes stay as they were. The rest changes only with what the user does here.
    private func scenesSection() -> ScenesSection {
        ScenesSection(
            title: Texts.scenes,
            save: ButtonState(Texts.askToSaveScene, .askToSaveScene, spokenName: Texts.spokenAskToSaveScene,
                              isEnabled: typedSceneName == nil),
            naming: sceneNaming(), explanation: scenes.isEmpty && typedSceneName == nil ? Texts.whatScenesAre : nil,
            scenes: scenes.map { scene in
                let name = scene.name, isInReach = isInReach(scene), isAsked = question == .deletingScene(name)
                return SceneRow(
                    id: name,
                    choose: ButtonState(name, .chooseScene(name), spokenName: Texts.choose(name),
                                        spokenValue: isInReach ? Texts.inReach : Texts.outOfReach, isEnabled: isInReach),
                    delete: ButtonState(Texts.askToDelete, .askToDeleteScene(name), spokenName: Texts.delete(name),
                                        isEnabled: !isAsked),
                    deletion: !isAsked ? nil : RemovalQuestion(
                        text: Texts.deleteQuestion(name),
                        cancel: ButtonState(Texts.cancel, .keepScene(name), spokenName: Texts.spokenCancelDeleting(name)),
                        remove: ButtonState(Texts.delete, .deleteScene(name), spokenName: Texts.delete(name))))
            })
    }

    private func sceneNaming() -> SceneNaming? {
        guard let typed = typedSceneName, let name = sceneName else { return nil }
        let old = scenes.named(name)
        let notes = lights.filter { stateToKeep($0, forScene: true) == nil }.map { light in
            Texts.notSaved(light.name, isInReach: links[light.id]?.isReachable == true, keepsPart: old?.part(light.id) != nil)
        } + (canSaveScene ? [] : [Texts.cannotSaveScene])
        return SceneNaming(
            name: typed, suggestedName: scenes.unusedName, spokenFieldName: Texts.sceneNameField,
            save: ButtonState(old == nil ? Texts.save : Texts.replace, .saveScene,
                              spokenName: old == nil ? Texts.save(name) : Texts.replace(name), isEnabled: canSaveScene),
            cancel: ButtonState(Texts.cancel, .cancelSavingScene, spokenName: Texts.spokenCancelSaving(name)),
            notes: held?.scenes?.naming?.notes ?? notes)
    }

    private func callsSection() -> CallsSection {
        let isOnForCall = lights.contains { light in
            let isLit = switch calls.note(light.id)?.stand {
            case .lit, .setDuringCall, .setAfterStop: true
            case .waiting, .leftToUser, .owed, nil: false
            }
            return isLit && links[light.id]?.isReachable == true && links[light.id]?.isOn == true
        }
        return CallsSection(
            title: Texts.automatic, isAutomatic: calls.kept.isAutomatic,
            spokenValue: calls.kept.isAutomatic ? Texts.switchedOn : Texts.switchedOff,
            explanation: Texts.onlySeesUse, camerasTitle: Texts.cameras,
            cameras: listed.map { camera in
                let isConnected = connected.contains { $0.id == camera.id }
                let isSelected = calls.isSelected(camera.id)
                return CameraRow(
                    id: camera.id, name: camera.name, note: isConnected ? nil : Texts.notConnected,
                    spokenName: isConnected ? camera.name : Texts.notConnected(camera.name),
                    spokenValue: isSelected ? Texts.cameraUsed : Texts.cameraLeftOut, isSelected: isSelected)
            },
            noCameras: listed.isEmpty ? Texts.noCameras : nil,
            setting: callSetting(),
            onForCall: held.map { $0.calls?.onForCall } ?? (isOnForCall ? Texts.onForCall : nil),
            pretendCall: pretendCall.map { _ in
                ButtonState(connected.contains(where: \.isInUse) ? Texts.endPretendCall : Texts.startPretendCall, .pretendCall)
            })
    }

    private func callSetting() -> CallSetting {
        let hasOwn = lights.contains { $0.part != nil }
        let value = hasOwn ? Texts.spokenUsesOwn : Texts.spokenUsesDefault
        let keep = ButtonState(Texts.keepForCalls, .keepForCalls, spokenName: Texts.spokenKeepForCalls, spokenValue: value,
                               isEnabled: canKeepForCalls)
        if var held = held?.calls?.setting {
            held.keep = keep
            return held
        }
        var notes: [String] = []
        if hasOwn {
            if lights.contains(where: { ($0.part?.setting?.brightness ?? 0) > Limits.defaultBrightness }) {
                notes.append(Texts.heldToLimit)
            }
            notes += lights.compactMap { light in
                guard let part = light.part else { return Texts.takesDefault(light.name) }
                return part.isOn ? nil : Texts.staysOff(light.name)
            }
        }
        if calls.isRunning, lights.contains(where: { $0.part != calls.note($0.id)?.part }) { notes.append(Texts.fromNextCall) }
        return CallSetting(
            text: hasOwn ? Texts.usesOwn : Texts.usesDefault, notes: notes, keep: keep,
            useDefault: hasOwn ? ButtonState(Texts.useDefault, .useDefaultForCalls, spokenName: Texts.spokenUseDefault,
                                             spokenValue: value) : nil)
    }

    private func loginSection() -> LoginSection? {
        guard !lights.isEmpty || login == .on else { return nil }
        let notice: Notice? = switch login {
        case .awaitingApproval:
            Notice(text: Texts.loginAwaitsApproval, button: ButtonState(Texts.openSettings, .openLoginItems))
        case .off where refusedLogin == true:
            Notice(text: Texts.loginRefused)
        case .on where refusedLogin == false:
            Notice(text: Texts.loginStaysOn, button: ButtonState(Texts.openSettings, .openLoginItems))
        case .on, .off:
            nil
        }
        let isOffered = !hasAnsweredLoginOffer && !isAdding && login == .off
        return LoginSection(
            title: Texts.opensAfterLogin, isOn: login == .on,
            spokenValue: login == .on ? Texts.switchedOn : Texts.switchedOff, notice: notice,
            offer: !isOffered ? nil : LoginSection.Offer(
                text: Texts.offerLogin,
                accept: ButtonState(Texts.acceptLogin, .openAfterLogin, spokenValue: Texts.notAnswered),
                decline: ButtonState(Texts.declineLogin, .declineLoginOffer, spokenName: Texts.spokenDeclineLogin,
                                     spokenValue: Texts.notAnswered)))
    }

    private func notices() -> [Notice] {
        var notices = news.map(notice)
        switch saving {
        case .works: break
        case .failed: notices.append(Notice(text: Texts.cannotSave))
        case .blocked: notices.append(Notice(text: Texts.cannotSetAside))
        }
        if needsRadio || isAddingUnavailable, let notice = bluetoothNotice() { notices.append(notice) }
        return notices
    }

    private func notice(_ item: News) -> Notice {
        switch item {
        case .settingsSetAside: Notice(text: Texts.setAside)
        case .notPutBack(_, let name, let wasOn): Notice(text: Texts.couldNotPutBack(name, wasOn: wasOn))
        }
    }

    private func bluetoothNotice() -> Notice? {
        switch radio.access {
        case .notAsked where isAsking:
            Notice(text: Texts.asking)
        case .notAsked where lights.isEmpty:
            Notice(text: Texts.explainBluetooth, button: ButtonState(Texts.continueToBluetooth, .askForBluetooth))
        case .notAsked:
            Notice(text: Texts.permissionForgotten, button: ButtonState(Texts.askAgain, .askForBluetooth))
        case .declined:
            Notice(text: Texts.declined, button: ButtonState(Texts.openSettings, .openBluetoothPrivacy))
        case .off:
            Notice(text: Texts.off, button: ButtonState(Texts.openSettings, .openBluetoothSettings))
        case .allowed, .starting, .ready:
            nil
        }
    }

    private func searchSection() -> SearchSection {
        let text = if saysNothingFound { Texts.nothingFound }
            else if offers.isEmpty { nil as String? }
            else if radio.access == .ready { Texts.offerHelp }
            else { Texts.searchPaused }
        return SearchSection(title: offers.isEmpty ? Texts.looking : Texts.found, isLooking: isLooking, text: text,
                             offers: offers.map(row))
    }

    private func row(_ offer: Offer) -> OfferRow {
        let isFlashing = links[offer.id]?.isFlashing == true
        return OfferRow(
            id: offer.id, name: offer.typed ?? offer.suggested, suggestedName: offer.suggested,
            spokenFieldName: Texts.nameField(offer.suggested),
            flash: ButtonState(isFlashing ? Texts.flashing : Texts.flash, .flash(offer.id),
                               spokenName: Texts.flash(offer.name), isEnabled: !isFlashing && radio.access == .ready),
            add: ButtonState(Texts.add, .add(offer.id), spokenName: Texts.add(offer.name)),
            note: offer.couldNotRead ? Texts.couldNotRead : nil)
    }

    private func row(_ light: ManagedLight) -> LightRow {
        let link = links[light.id]
        let isReachable = link?.isReachable == true
        let status = if isReachable { link?.isUnconfirmed == true ? Texts.unconfirmed : nil }
            else if radio.access != .ready { Texts.waitingForBluetooth }
            else if link?.isNotFound == true { Texts.notFound }
            else { Texts.lookingForLight }
        return row(.light(light.id), name: light.name, of: [light], status: status, isOn: isShownOn(light.id),
                   isEnabled: isReachable)
    }

    /// Judged by the lights in reach. With none of them in reach, it shows what is known, and nothing can be moved.
    private func allRow() -> LightRow {
        let reachable = reachable(.all)
        return row(.all, name: Texts.allLights, of: reachable.isEmpty ? lights : reachable, status: nil,
                   isOn: reachable.contains { isShownOn($0.id) }, isEnabled: !reachable.isEmpty)
    }

    private func row(_ target: ControlTarget, name: String, of lights: [ManagedLight], status: String?, isOn: Bool,
                     isEnabled: Bool) -> LightRow {
        let held = held?.rows.first { $0.id == target }
        let status = held.map(\.status) ?? status
        let isUnconfirmed = status == Texts.unconfirmed
        let modes = Set(lights.map { $0.setting?.mode ?? .white })
        let chosen = held.map(\.choice.chosen) ?? (modes.count == 1 ? modes.first : nil)
        func slider(_ kind: ControlID.Kind, strip: SliderState.Strip? = nil) -> SliderState {
            self.slider(ControlID(target, kind), name, of: lights, strip: strip, isEnabled: isEnabled)
        }
        let details: [SliderState]
        switch chosen {
        case .white: details = [slider(.warmth), slider(.tint)]
        case .colour:
            let hue = slider(.hue, strip: .rainbow)
            details = [hue, slider(.strength, strip: .whiteTo(hue: hue.value))]
        case nil: details = []
        }
        return LightRow(
            id: target, name: name, status: status, spokenStatus: isUnconfirmed ? Texts.unconfirmed(name) : status,
            remove: removeButton(target, name), removal: removalQuestion(target, name),
            power: SwitchState(target: target, spokenName: name,
                               spokenValue: isUnconfirmed ? Texts.notConfirmed(isOn) : isOn ? Texts.switchedOn : Texts.switchedOff,
                               isOn: isOn, isEnabled: isEnabled),
            brightness: slider(.brightness),
            match: target == .all ? ButtonState(Texts.match, .match, spokenName: Texts.spokenMatch,
                                                isEnabled: held?.match?.isEnabled ?? isMatchOffered) : nil,
            choice: ChoiceState(target: target, chosen: chosen, spokenName: Texts.control(name, Texts.whiteOrColour),
                                spokenValue: chosen?.title ?? Texts.mixed, isEnabled: isEnabled),
            details: details)
    }

    /// Not usable while it has just been used, so that only one button at a time is called "Remove" and the light's name.
    private func removeButton(_ target: ControlTarget, _ name: String) -> ButtonState? {
        guard case .light(let id) = target else { return nil }
        return ButtonState(Texts.askToRemove, .askToRemove(id), spokenName: Texts.remove(name), isEnabled: question != .removing(id))
    }

    private func removalQuestion(_ target: ControlTarget, _ name: String) -> RemovalQuestion? {
        guard case .light(let id) = target, question == .removing(id) else { return nil }
        let left = scenes.with(lights.map(\.id).filter { $0 != id })
        return RemovalQuestion(
            text: Texts.removeQuestion(name, isInScene: scenes.contains { $0.part(id) != nil },
                                       lostScenes: scenes.map(\.name).filter { left.named($0) == nil }),
            cancel: ButtonState(Texts.cancel, .keepLight(id), spokenName: Texts.spokenCancelRemoving(name)),
            remove: ButtonState(Texts.remove, .remove(id), spokenName: Texts.remove(name)))
    }

    /// The value of one light or of several: for brightness the highest, otherwise the first one known, and "Mixed" if
    /// it is not the same for all. A control being dragged shows the user's own value and stays usable, whatever happens
    /// to the lights meanwhile.
    private func slider(_ control: ControlID, _ name: String, of lights: [ManagedLight], strip: SliderState.Strip?,
                        isEnabled: Bool) -> SliderState {
        let kind = control.kind
        let values = lights.map { $0.setting?[kind] }
        let value = kind == .brightness ? values.compactMap(\.self).max() : values.compactMap(\.self).first
        let isMixed = kind != .brightness && Set(values).count > 1
        let drag = drags[control]
        func text(_ inWords: (ControlID.Kind, Int) -> String) -> String {
            if let drag, drag.moved { return inWords(kind, Int(drag.value)) }
            return isMixed ? Texts.mixed : value.map { inWords(kind, $0) } ?? Texts.notSet
        }
        let ends = Texts.ends(kind)
        return SliderState(
            control: control, title: Texts.title(kind), lowEnd: ends?.low, highEnd: ends?.high, strip: strip,
            range: Double(kind.range.lowerBound)...Double(kind.range.upperBound),
            value: drag?.value ?? Double(value ?? LightSetting()[kind]),
            valueText: text(Texts.value), spokenName: Texts.control(name, Texts.title(kind)),
            spokenValue: text(Texts.spokenValue), isEnabled: isEnabled || drag != nil)
    }

    private func slider(_ control: ControlID) -> SliderState? {
        panel.rows.flatMap(\.sliders).first { $0.control == control }
    }
}
