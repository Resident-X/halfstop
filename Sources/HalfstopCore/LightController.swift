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
    }

    /// Something that happened, told until the panel has been open with it and closes.
    private enum News {
        case settingsSetAside
        case notPutBack(LightID, name: String, wasOn: Bool)
    }

    private enum Saving { case works, failed, blocked }

    /// Someone who waits for the lights to have what they are owed.
    private final class Wait {
        let done: () -> Void
        var timer: (any Cancellable)?
        init(_ done: @escaping () -> Void) { self.done = done }
    }

    /// What every light takes for a call (DEC-LIGHTS-BORROWED-FOR-CALL).
    private static let callSetting = LightSetting(
        isOn: true, white: White(brightness: Double(Limits.defaultBrightness), kelvin: Double(Limits.defaultKelvin)))

    private let radio: any Radio
    private let cameras: any Cameras
    private let scheduler: any Scheduler
    private let store: any SettingsStore
    private let isSimulated: Bool
    private let openPage: (PanelAction) -> Void
    private let quit: () -> Void
    private let pretendCall: (() -> Void)?

    /// Called with each new state of the panel.
    public var onChange: ((PanelState) -> Void)?
    public private(set) var panel: PanelState
    /// Whether macOS has accepted the keyboard shortcut. The panel names it only then.
    public var hasShortcut = false { didSet { publish() } }

    private var lights: [ManagedLight] = []
    private var links: [LightID: LightLink] = [:]
    private var drags: [ControlID: Drag] = [:]
    private var saving = Saving.works
    private var news: [News] = []

    private var calls = CallRules()
    private var connected: [Camera] = []
    /// What the panel lists: while it is open, a camera that is gone keeps its place and a new one goes to the end.
    private var listed: [Camera] = []
    private var holding: (any Cancellable)?
    private var nextReading: (any Cancellable)?

    private var isPanelOpen = false
    private var isAdding = false
    private var isAsking = false
    private var offers: [Offer] = []
    private var isLooking = false
    private var hasFound = false
    private var saysNothingFound = false
    private var findingTimer: (any Cancellable)?
    private var waits: [Wait] = []
    public private(set) var isQuitting = false

    /// `openPage` opens the page of System Settings for an action that names one. `quit` asks the application to quit.
    /// `pretendCall` starts or ends the call of a simulated run.
    public init(radio: any Radio, cameras: any Cameras, scheduler: any Scheduler, store: any SettingsStore,
                isSimulated: Bool = false, openPage: @escaping (PanelAction) -> Void = { _ in },
                quit: @escaping () -> Void = {}, pretendCall: (() -> Void)? = nil) {
        self.radio = radio
        self.cameras = cameras
        self.scheduler = scheduler
        self.store = store
        self.isSimulated = isSimulated
        self.openPage = openPage
        self.quit = quit
        self.pretendCall = pretendCall
        panel = PanelState(addButton: ButtonState(Texts.addFirst, .addLight), quitButton: ButtonState(Texts.quit, .quit))
        load()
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
        guard !isPanelOpen, !isQuitting else { return }
        readCameras()  // first, as a camera that is gone keeps its place only while the panel is open
        isPanelOpen = true
        radioChanged()
        for light in lights { links[light.id]?.askPower() }
        publish()
    }

    public func panelClosed() {
        guard isPanelOpen else { return }
        isPanelOpen = false
        news = []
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
        publish()
    }

    private func leaveLights(within seconds: Double, _ done: @escaping () -> Void) {
        calls.mayStart = false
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
        for control in Array(drags.keys) { endDrag(control) }
        for link in links.values { link.putBack() }
        settleSearch()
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
        case .openBluetoothPrivacy, .openBluetoothSettings:
            openPage(action)
        case .flash(let id):
            flash(id)
        case .add(let id):
            add(id)
        case .pretendCall:
            pretendCall?()
        case .quit:
            quit()
        }
        publish()
    }

    public func rename(_ id: LightID, to name: String) {
        guard let index = offers.firstIndex(where: { $0.id == id }) else { return }
        offers[index].typed = name
        publish()
    }

    public func setSwitch(_ target: ControlTarget, on: Bool) {
        guard !isQuitting else { return }
        for light in reachable(target) {
            setByHand(light.id)
            links[light.id]?.switchPower(on, white: light.white)
        }
        publish()
    }

    public func setAutomatic(_ isOn: Bool) {
        guard !isQuitting else { return }
        let wasRunning = calls.isRunning
        updateCalls { $0.setAutomatic(isOn) }
        readCameras()
        if wasRunning { for light in lights { serveCall(light.id) } }
        publish()
    }

    public func select(_ camera: CameraID, _ isSelected: Bool) {
        guard !isQuitting else { return }
        updateCalls { $0.select(camera, isSelected) }
        readCameras()
        publish()
    }

    public func beginDrag(_ control: ControlID) {
        guard !isQuitting, drags[control] == nil, let slider = slider(control), slider.isEnabled else { return }
        drags[control] = Drag(value: slider.value)
        publish()
    }

    /// A new value, from a drag or at once, as from the keyboard.
    public func change(_ control: ControlID, to value: Double) {
        guard !isQuitting else { return }
        let value = rounded(value, control.kind)
        if let drag = drags[control] {
            guard !drag.moved || drag.value != value else { return }
            drags[control] = Drag(value: value, moved: true)
            set(control, value) { $0.take($1) }
        } else {
            guard slider(control)?.isEnabled == true else { return }
            set(control, value) { $0.take($1) }
            save()
        }
        publish()
    }

    public func endDrag(_ control: ControlID) {
        guard let drag = drags.removeValue(forKey: control) else { return }
        if drag.moved {
            set(control, drag.value) { $0.takeLast($1) }
            save()
        }
        publish()
    }

    // MARK: Control

    private func reachable(_ target: ControlTarget) -> [ManagedLight] {
        lights.filter { light in
            (target == .all || target == .light(light.id)) && links[light.id]?.isReachable == true
        }
    }

    /// The lights that a change to a control acts on: those that can be reached, and one that was lost while its own
    /// control is dragged, as its value is kept.
    private func lights(under control: ControlID) -> [ManagedLight] {
        if drags[control] != nil, case .light(let id) = control.target { return lights.filter { $0.id == id } }
        return reachable(control.target)
    }

    /// Keeps a value and hands it to the lights it is for, filling in the half that has never been set.
    private func set(_ control: ControlID, _ value: Double, send: (LightLink, White) -> Void) {
        for target in lights(under: control) {
            guard let index = lights.firstIndex(where: { $0.id == target.id }), let link = links[target.id] else { continue }
            let known = lights[index].white
            let white = switch control.kind {
            case .brightness: White(brightness: value, kelvin: Double(known?.kelvin ?? Limits.defaultKelvin))
            case .warmth: White(brightness: Double(known?.brightness ?? Limits.defaultBrightness), kelvin: value)
            }
            lights[index].white = white
            setByHand(target.id)
            send(link, white)
        }
    }

    private func rounded(_ value: Double, _ kind: ControlID.Kind) -> Double {
        switch kind {
        case .brightness: Double(White(brightness: value, kelvin: 0).brightness)
        case .warmth: Double(White(brightness: 0, kelvin: value).kelvin)
        }
    }

    // MARK: Calls

    /// The cameras are of no interest, and are left alone, until there is a light.
    private func readCameras() {
        if !lights.isEmpty { see(cameras.read()) }
    }

    private func see(_ now: [Camera]) {
        connected = now
        listed = isPanelOpen
            ? listed.map { old in now.first { $0.id == old.id } ?? old }
                + now.filter { new in !listed.contains { $0.id == new.id } }
            : now
        let (wasRunning, wasHolding) = (calls.isRunning, calls.isHolding)
        updateCalls { $0.see(now, lights: lights.map(\.id)) }
        if calls.isHolding != wasHolding {
            holding?.cancel()
            holding = calls.isHolding ? scheduler.after(Limits.hold) { [weak self] in self?.holdPassed() } : nil
        }
        if calls.isRunning, !wasRunning { for light in lights { serveCall(light.id) } }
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
            calls.end()
            for index in lights.indices {
                if let white = calls.note(lights[index].id)?.before?.white { lights[index].white = white }
            }
        }
        for light in lights { serveCall(light.id) }
    }

    /// The only place that lights a light for a call or gives it back. It does what is due for the light now, if it can be
    /// reached; `LightLink.ready` leads here again when it is. What was due before and is not done yet ends here.
    private func serveCall(_ id: LightID, hasAnswered: Bool = false) {
        links[id]?.dropOrder()
        guard let note = calls.note(id), let link = links[id], link.isReachable, !link.isFlashing else { return }
        let isDue = switch note.stand {
        case .waiting, .lit: calls.isLighting
        case .owed: true
        case .setDuringCall, .setAfterStop, .leftToUser: false
        }
        guard isDue else { return }
        if isHeld(id) { return setByHand(id) }
        if note.stand == .owed, let before = note.before {
            link.take(before, done: { [weak self] in self?.updateCalls { $0.returned(id) } })
        } else if note.stand == .waiting, !hasAnswered {
            link.askFirst { [weak self] in self?.serveCall(id, hasAnswered: true) }
        } else {
            link.take(Self.callSetting, sending: { [weak self] in self?.lighting(id, $0) })
        }
    }

    /// A light counts as lit, and is shown with the white of the call, from when it is sent so and not before.
    private func lighting(_ id: LightID, _ white: White?) {
        guard let index = lights.firstIndex(where: { $0.id == id }), let link = links[id] else { return }
        if calls.note(id)?.stand == .waiting {
            if isHeld(id) { return setByHand(id) }
            updateCalls { $0.lit(id, before: LightSetting(isOn: link.isOn, white: lights[index].white)) }
        }
        if let white, lights[index].white != white {
            lights[index].white = white
            save()
        }
    }

    /// The only place that hands a light over to the user, whichever control they use.
    private func setByHand(_ id: LightID) {
        links[id]?.dropOrder()
        updateCalls { $0.setByHand(id) }
    }

    /// A control still held when the lights return counts as being set.
    private func takeHeldAsSet() {
        for light in lights where isHeld(light.id) { setByHand(light.id) }
    }

    /// A control that is held holds the lights that a change to it would act on.
    private func isHeld(_ id: LightID) -> Bool {
        drags.keys.contains { lights(under: $0).contains { $0.id == id } }
    }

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
        let isWanted = !lights.isEmpty && calls.mayStart && (calls.kept.isAutomatic || calls.isRunning)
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

    // MARK: Adding

    private func flash(_ id: LightID) {
        guard let index = offers.firstIndex(where: { $0.id == id }), radio.access == .ready else { return }
        offers[index].couldNotRead = false
        forgetNotPutBack(id)
        link(id).startFlash()
    }

    private func add(_ id: LightID) {
        guard let index = offers.firstIndex(where: { $0.id == id }) else { return }
        let offer = offers.remove(at: index)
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
                             ready: { [weak self] in self?.serveCall(id, hasAnswered: true) })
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
            try store.write(Settings(lights: lights, calls: calls.kept).bytes())
            saving = .works
        } catch {
            saving = .failed
        }
    }

    // MARK: What the panel shows

    private func publish() {
        links = links.filter { !$0.value.isIdle }
        settleReading()
        let now = describe()
        if now != panel {
            panel = now
            onChange?(now)
        }
        if !waits.isEmpty, isQuiet { finishWaiting() }
    }

    private func describe() -> PanelState {
        var panel = PanelState(
            addButton: isAdding && !isAddingUnavailable ? ButtonState(Texts.done, .finishAdding)
                : ButtonState(lights.isEmpty ? Texts.addFirst : Texts.addAnother, .addLight,
                              isEnabled: !isAddingUnavailable),
            quitButton: ButtonState(Texts.quit, .quit))
        panel.simulationNote = isSimulated ? Texts.simulated : nil
        panel.notices = drags.isEmpty ? notices() : self.panel.notices  // they stand above the control being dragged
        panel.welcome = lights.isEmpty && !isAdding && !isAddingUnavailable ? Texts.welcome : nil
        panel.all = lights.count > 1 ? allRow() : nil
        panel.lights = lights.map(row)
        let canSearch = switch radio.access {
        case .allowed, .starting, .ready: true
        case .notAsked, .declined, .off: false
        }
        panel.search = isAdding && (canSearch || !offers.isEmpty) ? searchSection() : nil
        panel.calls = lights.isEmpty ? nil : callsSection()
        panel.shortcut = hasShortcut ? Texts.shortcut : nil
        return panel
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
            onForCall: isOnForCall ? Texts.onForCall : nil,
            pretendCall: pretendCall.map { _ in
                ButtonState(connected.contains(where: \.isInUse) ? Texts.endPretendCall : Texts.startPretendCall, .pretendCall)
            })
    }

    private func notices() -> [Notice] {
        var notices = news.map { item in
            switch item {
            case .settingsSetAside: Notice(text: Texts.setAside)
            case .notPutBack(_, let name, let wasOn): Notice(text: Texts.couldNotPutBack(name, wasOn: wasOn))
            }
        }
        switch saving {
        case .works: break
        case .failed: notices.append(Notice(text: Texts.cannotSave))
        case .blocked: notices.append(Notice(text: Texts.cannotSetAside))
        }
        if needsRadio || isAddingUnavailable, let notice = bluetoothNotice() { notices.append(notice) }
        return notices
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
        let status = if isReachable { nil as String? }
            else if radio.access != .ready { Texts.waitingForBluetooth }
            else if link?.isNotFound == true { Texts.notFound }
            else { Texts.lookingForLight }
        let target = ControlTarget.light(light.id)
        return LightRow(
            id: target, name: light.name, status: status,
            power: power(target, name: light.name, isOn: link?.isOn == true, isEnabled: isReachable),
            sliders: [
                brightness(target, name: light.name, light.white?.brightness, isEnabled: isReachable),
                warmth(target, name: light.name, light.white?.kelvin, isEnabled: isReachable),
            ])
    }

    private func allRow() -> LightRow {
        let reachable = reachable(.all)
        let known = reachable.compactMap { $0.white?.brightness }
        let isMixed = !known.isEmpty && (known.count < reachable.count || Set(known).count > 1)
        let average = known.isEmpty ? nil
            : White(brightness: Double(known.reduce(0, +)) / Double(known.count), kelvin: 0).brightness
        return LightRow(
            id: .all, name: Texts.allLights, status: nil,
            power: power(.all, name: Texts.allLights, isOn: reachable.contains { links[$0.id]?.isOn == true },
                         isEnabled: !reachable.isEmpty),
            sliders: [brightness(.all, name: Texts.allLights, average, isMixed: isMixed, isEnabled: !reachable.isEmpty)])
    }

    private func power(_ target: ControlTarget, name: String, isOn: Bool, isEnabled: Bool) -> SwitchState {
        SwitchState(target: target, spokenName: name, spokenValue: isOn ? Texts.switchedOn : Texts.switchedOff,
                    isOn: isOn, isEnabled: isEnabled)
    }

    private func brightness(_ target: ControlTarget, name: String, _ value: Int?, isMixed: Bool = false,
                            isEnabled: Bool) -> SliderState {
        slider(ControlID(target, .brightness), name, Texts.brightness, ends: nil, Limits.brightness,
               value: value, or: Limits.defaultBrightness, isEnabled: isEnabled,
               text: isMixed ? Texts.mixed : Texts.percent,
               spoken: isMixed ? Texts.spokenMixed : Texts.spokenPercent,
               draggedText: Texts.percent, draggedSpoken: Texts.spokenPercent)
    }

    private func warmth(_ target: ControlTarget, name: String, _ value: Int?, isEnabled: Bool) -> SliderState {
        slider(ControlID(target, .warmth), name, Texts.warmth, ends: (Texts.warm, Texts.cool), Limits.kelvin,
               value: value, or: Limits.defaultKelvin, isEnabled: isEnabled,
               text: Texts.kelvin, spoken: Texts.spokenKelvin,
               draggedText: Texts.kelvin, draggedSpoken: Texts.spokenKelvin)
    }

    /// A control being dragged shows the user's own value and stays usable, whatever happens to the lights meanwhile.
    private func slider(_ control: ControlID, _ light: String, _ title: String, ends: (String, String)?,
                        _ range: ClosedRange<Int>, value: Int?, or start: Int, isEnabled: Bool,
                        text: (Int) -> String, spoken: (Int) -> String,
                        draggedText: (Int) -> String, draggedSpoken: (Int) -> String) -> SliderState {
        let drag = drags[control]
        let moved = drag.flatMap { $0.moved ? Int($0.value) : nil }
        return SliderState(
            control: control, title: title, lowEnd: ends?.0, highEnd: ends?.1,
            range: Double(range.lowerBound)...Double(range.upperBound),
            value: drag?.value ?? Double(value ?? start),
            valueText: moved.map(draggedText) ?? value.map(text) ?? Texts.notSet,
            spokenName: Texts.control(light, title),
            spokenValue: moved.map(draggedSpoken) ?? value.map(spoken) ?? Texts.notSet,
            isEnabled: isEnabled || drag != nil)
    }

    private func slider(_ control: ControlID) -> SliderState? {
        ([panel.all].compactMap { $0 } + panel.lights).flatMap(\.sliders).first { $0.control == control }
    }
}

private extension String {
    func trimmingWhitespace() -> String {
        String(drop { $0.isWhitespace }.reversed().drop { $0.isWhitespace }.reversed())
    }
}
