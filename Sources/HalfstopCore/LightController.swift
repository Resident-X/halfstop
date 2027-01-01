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

    private let radio: any Radio
    private let scheduler: any Scheduler
    private let store: any SettingsStore
    private let isSimulated: Bool
    private let openPage: (PanelAction) -> Void
    private let quit: () -> Void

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

    private var isPanelOpen = false
    private var isAdding = false
    private var isAsking = false
    private var offers: [Offer] = []
    private var isLooking = false
    private var hasFound = false
    private var saysNothingFound = false
    private var findingTimer: (any Cancellable)?
    private var whenQuiet: (() -> Void)?
    public private(set) var isQuitting = false

    /// `openPage` opens the page of System Settings for an action that names one. `quit` asks the application to quit.
    public init(radio: any Radio, scheduler: any Scheduler, store: any SettingsStore, isSimulated: Bool = false,
                openPage: @escaping (PanelAction) -> Void = { _ in }, quit: @escaping () -> Void = {}) {
        self.radio = radio
        self.scheduler = scheduler
        self.store = store
        self.isSimulated = isSimulated
        self.openPage = openPage
        self.quit = quit
        panel = PanelState(addButton: ButtonState(Texts.addFirst, .addLight), quitButton: ButtonState(Texts.quit, .quit))
        load()
        radio.onEvent = { [weak self] in self?.handle($0) }
        for light in lights { link(light.id).isManaged = true }
        radioChanged()
    }

    // MARK: The panel opens and closes, and the application quits

    public func panelOpened() {
        guard !isPanelOpen, !isQuitting else { return }
        isPanelOpen = true
        radioChanged()
        for light in lights { links[light.id]?.askPower() }
        publish()
    }

    public func panelClosed() {
        guard isPanelOpen else { return }
        isPanelOpen = false
        news = []
        endUse()
        publish()
    }

    /// Sends the last values and puts a flashed light back, then calls `done`, at the latest after the configured time.
    public func prepareToQuit(_ done: @escaping () -> Void) {
        guard !isQuitting else { return }
        isQuitting = true
        isPanelOpen = false
        whenQuiet = done
        endUse()
        publish()
        guard whenQuiet != nil else { return }
        _ = scheduler.after(Limits.quitting) { [weak self] in self?.finishQuitting() }
    }

    /// What closing the panel and quitting have in common.
    private func endUse() {
        for control in Array(drags.keys) { endDrag(control) }
        for link in links.values { link.putBack() }
        settleSearch()
    }

    private func finishQuitting() {
        whenQuiet?()
        whenQuiet = nil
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
        for light in reachable(target) { links[light.id]?.switchPower(on, white: light.white) }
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

    /// Keeps a value and hands it to the lights it is for, filling in the half that has never been set.
    private func set(_ control: ControlID, _ value: Double, send: (LightLink, White) -> Void) {
        var targets = reachable(control.target)
        if targets.isEmpty, drags[control] != nil, case .light(let id) = control.target {
            targets = lights.filter { $0.id == id }  // lost in the middle of a drag: the value is kept
        }
        for target in targets {
            guard let index = lights.firstIndex(where: { $0.id == target.id }), let link = links[target.id] else { continue }
            let known = lights[index].white
            let white = switch control.kind {
            case .brightness: White(brightness: value, kelvin: Double(known?.kelvin ?? Limits.defaultKelvin))
            case .warmth: White(brightness: Double(known?.brightness ?? Limits.defaultBrightness), kelvin: value)
            }
            lights[index].white = white
            send(link, white)
        }
    }

    private func rounded(_ value: Double, _ kind: ControlID.Kind) -> Double {
        switch kind {
        case .brightness: Double(White(brightness: value, kelvin: 0).brightness)
        case .warmth: Double(White(brightness: 0, kelvin: value).kelvin)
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
                             trouble: { [weak self] in self?.report($0, for: id) })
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
            if let bytes = try store.read() { lights = try Settings(bytes: bytes).lights }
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
            try store.write(Settings(lights: lights).bytes())
            saving = .works
        } catch {
            saving = .failed
        }
    }

    // MARK: What the panel shows

    private func publish() {
        links = links.filter { !$0.value.isIdle }
        let now = describe()
        if now != panel {
            panel = now
            onChange?(now)
        }
        if whenQuiet != nil, links.values.allSatisfy(\.isSettled) { finishQuitting() }
    }

    private func describe() -> PanelState {
        var panel = PanelState(
            addButton: isAdding && !isAddingUnavailable ? ButtonState(Texts.done, .finishAdding)
                : ButtonState(lights.isEmpty ? Texts.addFirst : Texts.addAnother, .addLight,
                              isEnabled: !isAddingUnavailable),
            quitButton: ButtonState(Texts.quit, .quit))
        panel.simulationNote = isSimulated ? Texts.simulated : nil
        panel.notices = notices()
        panel.welcome = lights.isEmpty && !isAdding && !isAddingUnavailable ? Texts.welcome : nil
        panel.all = lights.count > 1 ? allRow() : nil
        panel.lights = lights.map(row)
        let canSearch = switch radio.access {
        case .allowed, .starting, .ready: true
        case .notAsked, .declined, .off: false
        }
        panel.search = isAdding && (canSearch || !offers.isEmpty) ? searchSection() : nil
        panel.shortcut = hasShortcut ? Texts.shortcut : nil
        return panel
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
