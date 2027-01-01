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
    private var dragCount = 0
    /// The panel as it was when the user began to move a control. Until they let go, what is where stays as it is here,
    /// and only values, switches and what can be used change.
    private var held: PanelState?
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
        news.removeAll { panel.notices.contains(notice($0)) }  // not what came while a control was being moved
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
        endDrags()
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
        case .match:
            endDrags()
            match()
        case .quit:
            quit()
        }
        held = nil  // what the user does themselves shows at once
        publish()
    }

    public func rename(_ id: LightID, to name: String) {
        guard let index = offers.firstIndex(where: { $0.id == id }) else { return }
        offers[index].typed = name
        held = nil
        publish()
    }

    public func setSwitch(_ target: ControlTarget, on: Bool) {
        guard !isQuitting else { return }
        for light in reachable(target) { links[light.id]?.switchPower(on, output: light.setting?.output) }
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

    private func set(_ control: ControlID, _ value: Double, send: @escaping (LightLink, Output) -> Void) {
        let targets = targets(of: control)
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
    /// give something else than before. `isNewProportion` says that a brightness that changes counts for the proportion,
    /// so that for the other lights only what they show counts from now on.
    private func keep(_ settings: [LightSetting], for targets: [ManagedLight], isNewProportion: Bool,
                      send: ((LightLink, Output) -> Void)? = nil) {
        let hasChanged = zip(targets, settings).contains { $0.setting?.brightness != $1.brightness }
        for index in lights.indices {
            if let target = targets.firstIndex(where: { $0.id == lights[index].id }) {
                let setting = settings[target], before = lights[index].setting
                lights[index].setting = setting
                guard let link = links[lights[index].id] else { continue }
                if let send { send(link, setting.output) } else if setting.output != before?.output { link.take(setting.output) }
            } else if isNewProportion, hasChanged {
                lights[index].setting?.forgetLevel()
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
        if whenQuiet != nil, links.values.allSatisfy(\.isSettled) { finishQuitting() }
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
        let canSearch = switch radio.access {
        case .allowed, .starting, .ready: true
        case .notAsked, .declined, .off: false
        }
        panel.search = held.map(\.search) ?? (isAdding && (canSearch || !offers.isEmpty) ? searchSection() : nil)
        panel.shortcut = hasShortcut ? Texts.shortcut : nil
        return panel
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
        let status = if isReachable { nil as String? }
            else if radio.access != .ready { Texts.waitingForBluetooth }
            else if link?.isNotFound == true { Texts.notFound }
            else { Texts.lookingForLight }
        return row(.light(light.id), name: light.name, of: [light], status: status, isOn: link?.isOn == true,
                   isEnabled: isReachable)
    }

    /// Judged by the lights in reach. With none of them in reach, it shows what is known, and nothing can be moved.
    private func allRow() -> LightRow {
        let reachable = reachable(.all)
        return row(.all, name: Texts.allLights, of: reachable.isEmpty ? lights : reachable, status: nil,
                   isOn: reachable.contains { links[$0.id]?.isOn == true }, isEnabled: !reachable.isEmpty)
    }

    private func row(_ target: ControlTarget, name: String, of lights: [ManagedLight], status: String?, isOn: Bool,
                     isEnabled: Bool) -> LightRow {
        let held = held?.rows.first { $0.id == target }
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
            id: target, name: name, status: held.map(\.status) ?? status,
            power: SwitchState(target: target, spokenName: name, spokenValue: isOn ? Texts.switchedOn : Texts.switchedOff,
                               isOn: isOn, isEnabled: isEnabled),
            brightness: slider(.brightness),
            match: target == .all ? ButtonState(Texts.match, .match, spokenName: Texts.spokenMatch,
                                                isEnabled: held?.match?.isEnabled ?? isMatchOffered) : nil,
            choice: ChoiceState(target: target, chosen: chosen, spokenName: Texts.control(name, Texts.whiteOrColour),
                                spokenValue: chosen?.title ?? Texts.mixed, isEnabled: isEnabled),
            details: details)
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

private extension String {
    func trimmingWhitespace() -> String {
        String(drop { $0.isWhitespace }.reversed().drop { $0.isWhitespace }.reversed())
    }
}
