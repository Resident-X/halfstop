/// One light as the radio sees it: its connection, its power, the commands waiting for it, and its flashing.
///
/// Three things have one place each, whatever asks for them:
/// - `sendNext` is the only way to a light. It keeps the spacing, sends the newest value and always the last one, and
///   holds brightness, white and colour back from a light that is off.
/// - `putBack` is the only end of a flash, whether it finishes, is cut short or the light is lost. The flash is over
///   when the light itself says that it is as it was, as a command sent may never have arrived.
/// - `settleConnection` is the only place that connects and lets go. A light is let go as soon as nobody wants it.
@MainActor final class LightLink {
    enum Trouble { case couldNotRead, couldNotPutBack(wasOn: Bool) }

    /// `apart` only while the radio has nothing to do for this light: one that was refused or lost is `joining`, as it is
    /// tried again.
    private enum Phase { case apart, joining, joined, leaving }

    private struct Flash {
        enum Stage { case reading, flashing, puttingBack }
        var stage = Stage.reading
        var wasOn = false
        /// The next switch while flashing, otherwise the time to give up.
        var timer: (any Cancellable)?
    }

    let id: LightID
    /// What the user called a light that is no longer offered, for what is still to be said about its flash.
    var formerName: String?
    private let radio: any Radio
    private let scheduler: any Scheduler
    private let changed: () -> Void
    private let trouble: (Trouble) -> Void

    /// Whether the user has added this light, which keeps it connected.
    var isManaged = false { didSet { settleConnection() } }
    private var radioReady = false
    private var phase = Phase.apart
    private var retry: (any Cancellable)?
    private var looking: (any Cancellable)?

    private(set) var isOn = false
    private(set) var isReachable = false
    private(set) var isNotFound = false
    /// False from the moment the user switches the light, so that an older answer on its way changes nothing.
    private var answerCounts = false
    private var askAgain: (any Cancellable)?

    private var nextPower: Bool?
    private var nextOutput: Output?
    private var nextQuestion = false
    private var pause: (any Cancellable)?
    private var lastOutput: Output?

    private var flash: Flash?

    init(id: LightID, radio: any Radio, scheduler: any Scheduler,
         changed: @escaping () -> Void, trouble: @escaping (Trouble) -> Void) {
        self.id = id
        self.radio = radio
        self.scheduler = scheduler
        self.changed = changed
        self.trouble = trouble
    }

    var isFlashing: Bool { flash != nil }
    /// Nothing waits to be sent, and the last command has had its time.
    var isSettled: Bool { flash == nil && nextPower == nil && nextOutput == nil && pause == nil }
    /// Nothing holds on to this light any more.
    var isIdle: Bool { !isManaged && flash == nil && phase == .apart }

    // MARK: What the user asks for

    /// Switches a reachable light. One that is switched on takes the values shown, if there are any.
    func switchPower(_ on: Bool, output: Output?) {
        guard isReachable else { return }
        requestPower(on)
        nextOutput = on ? output : nil
        flash?.wasOn = on
        sendNext()
    }

    func take(_ output: Output) {
        guard isReachable else { return }
        nextOutput = output
        sendNext()
    }

    /// The end of a drag: sends its last value, unless that is what the light has or is about to get.
    func takeLast(_ output: Output) {
        if (nextOutput ?? lastOutput) != output { take(output) }
    }

    func askPower() {
        nextQuestion = true
        sendNext()
    }

    // MARK: What the radio reports

    func radioChanged(ready: Bool) {
        guard ready != radioReady else { return }
        radioReady = ready
        if !ready {
            phase = .apart
            lostContact()
            isNotFound = false
            stopRetrying()
            looking?.cancel(); looking = nil
        }
        settleConnection()
    }

    func connected() {
        guard radioReady, phase != .joined else { return }
        phase = .joined
        guard isWanted else { return settleConnection() }
        if let flash, flash.stage == .puttingBack { requestPower(flash.wasOn) }
        askPower()
    }

    func disconnected() {
        switch phase {
        case .apart: return
        case .leaving: phase = .apart
        case .joining, .joined:
            // A refusal reported twice is one refusal, but a light that had joined meanwhile is really lost.
            guard phase == .joined || retry == nil else { return }
            stopRetrying()
            phase = .joining
            lostContact()
            retry = scheduler.after(Limits.retryPause) { [weak self] in
                guard let self else { return }
                retry = nil
                radio.connect(id)
            }
        }
        settleConnection()
    }

    func received(_ bytes: [UInt8]) {
        guard phase == .joined, answerCounts, let on = LightProtocol.powerAnswer(bytes) else { return }
        askAgain?.cancel()
        isOn = on
        isReachable = true
        isNotFound = false
        looking?.cancel(); looking = nil
        switch flash?.stage {
        case .reading: startSwitching()
        case .puttingBack where on == flash?.wasOn: endFlash()
        case .puttingBack: sendPutBack()
        default: break
        }
    }

    private func lostContact() {
        isReachable = false
        nextPower = nil
        nextOutput = nil
        nextQuestion = false
        lastOutput = nil
        if flash?.stage == .flashing { putBack() }
    }

    // MARK: Connecting and letting go

    private var isWanted: Bool { isManaged || flash != nil }

    private func settleConnection() {
        guard radioReady else { return }
        if isWanted, phase == .apart {
            phase = .joining
            radio.connect(id)
        } else if !isWanted, phase == .joining || phase == .joined {
            phase = .leaving
            stopRetrying()
            lostContact()
            radio.disconnect(id)
        }
        if isManaged, !isReachable, !isNotFound, looking == nil {
            looking = scheduler.after(Limits.reaching) { [weak self] in
                guard let self else { return }
                looking = nil
                isNotFound = true
                changed()
            }
        }
    }

    private func stopRetrying() {
        retry?.cancel()
        retry = nil
    }

    // MARK: Sending

    private func requestPower(_ on: Bool) {
        isOn = on
        stopAsking()
        nextPower = on
        if flash?.stage == .puttingBack { nextQuestion = true }
    }

    private func stopAsking() {
        askAgain?.cancel()
        answerCounts = false
    }

    private func sendNext() {
        guard phase == .joined, pause == nil else { return }
        if !isOn { nextOutput = nil }
        let bytes: [UInt8]
        if let on = nextPower {
            nextPower = nil
            bytes = LightProtocol.power(on)
        } else if nextQuestion {
            nextQuestion = false
            answerCounts = true
            bytes = LightProtocol.askPower
            askAgain?.cancel()
            askAgain = scheduler.after(Limits.askingAgain) { [weak self] in self?.askPower() }
        } else if let output = nextOutput {
            nextOutput = nil
            lastOutput = output
            bytes = LightProtocol.output(output)
        } else {
            return
        }
        pause = scheduler.after(Limits.spacing) { [weak self] in
            guard let self else { return }
            pause = nil
            sendNext()
            changed()
        }
        radio.send(bytes, to: id)
    }

    // MARK: Flashing

    /// Reads whether the light is on, then switches it there and back, and leaves it as it was.
    func startFlash() {
        guard flash == nil else { return }
        flash = Flash()
        giveUpFlashLater()
        settleConnection()
    }

    /// Ends a flash with the light as it was. It is tried for the configured time.
    func putBack() {
        switch flash?.stage {
        case nil, .puttingBack: return
        case .reading: endFlash()
        case .flashing:
            flash?.stage = .puttingBack
            giveUpFlashLater()
            sendPutBack()
        }
    }

    private func sendPutBack() {
        guard let flash, phase == .joined else { return }
        requestPower(flash.wasOn)
        sendNext()
    }

    private func startSwitching() {
        flash?.stage = .flashing
        flash?.wasOn = isOn
        // Once the question has had its time, so that the first flash is as long as the others.
        setFlashTimer(Limits.spacing) { $0.switchForFlash(halvesLeft: Limits.flashes * 2) }
    }

    private func switchForFlash(halvesLeft: Int) {
        guard let flash else { return }
        guard halvesLeft > 1 else { return putBack() }
        requestPower(halvesLeft.isMultiple(of: 2) != flash.wasOn)
        setFlashTimer(Limits.flashHalf) { $0.switchForFlash(halvesLeft: halvesLeft - 1) }
        sendNext()
    }

    private func giveUpFlashLater() {
        setFlashTimer(Limits.reaching) { link in
            guard let flash = link.flash else { return }
            link.trouble(flash.stage == .reading ? .couldNotRead : .couldNotPutBack(wasOn: flash.wasOn))
            link.endFlash()
        }
    }

    private func setFlashTimer(_ seconds: Double, _ action: @escaping @MainActor (LightLink) -> Void) {
        stopFlashTimer()
        flash?.timer = scheduler.after(seconds) { [weak self] in
            guard let self else { return }
            action(self)
            changed()
        }
    }

    private func stopFlashTimer() {
        flash?.timer?.cancel()
        flash?.timer = nil
    }

    private func endFlash() {
        stopFlashTimer()
        flash = nil
        settleConnection()
    }
}
