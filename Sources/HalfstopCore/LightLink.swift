/// One light as the radio sees it: its connection, its power, the commands waiting for it, and its flashing.
///
/// Seven things have one place each, whatever asks for them:
/// - `sendNext` is the only way to a light. It keeps the spacing, sends the newest value and always the last one, and
///   holds brightness, white and colour back from a light that is off.
/// - `putBack` is the only end of a flash, whether it finishes, is cut short or the light is lost. The flash is over
///   when the light itself says that it is as it was, as a command sent may never have arrived.
/// - `sendOrder` is the only way a call changes a light or gives it back, and the only way a switch reaches it. An
///   order lasts until the light itself confirms it, is dropped or the light is lost. Its commands wait in the order
///   itself, so that dropping it takes them along and nothing else.
/// - `unconfirmedSwitch` is the user's switch until the light has confirmed it, also while the light is away. As long as
///   there is one, the light is shown as switched so, whatever it answers.
/// - `powerToRestore` is what a light set by hand during a call is switched to if the user has not switched it. It is
///   kept apart from the user's switch, as it ends with the call. While it is carried out, the light is shown so.
/// - `settleConfirming` is the only place that times how long a switch goes unconfirmed. A switch sent again keeps its
///   time, a newer one starts its own, also if it asks for the same, and a flash is no such switch. What is newer goes by
///   who asks: a call and its end are two requests, whatever they ask for.
/// - `settleConnection` is the only place that connects and lets go. A light is let go as soon as nobody wants it, and
///   one that stays connected but does not answer is let go to be connected anew.
@MainActor final class LightLink {
    enum Trouble { case couldNotRead, couldNotPutBack(wasOn: Bool) }

    /// `apart` only while the radio has nothing to do for this light: one that was refused or lost is `joining`, as it is
    /// tried again.
    private enum Phase { case apart, joining, joined, leaving }

    /// Who asks for the light to be on or off.
    enum Asker {
        /// The user's switch, or the power to restore. It goes on while the user sets something else.
        case user
        case call
        case endOfCall
        /// What it asks for is not how the panel shows the light, so the light is not said to be unconfirmed.
        case measurement
    }

    private struct Flash {
        enum Stage { case reading, flashing, puttingBack }
        var stage = Stage.reading
        var wasOn = false
        /// The next switch while flashing, otherwise the time to give up.
        var timer: (any Cancellable)?
    }

    /// How the light is to be, and what to do once it says that it is on or off accordingly.
    private struct Order {
        let state: LightState
        let asker: Asker
        /// Called before each command goes out, with the white or colour if it is one.
        var sending: (Output?) -> Void = { _ in }
        var done: () -> Void = {}
        /// Not sent yet.
        var power: Bool?
        var output: Output?
        /// The light has answered the opposite since it was sent this.
        var isContradicted = false

        var isSwitch: Bool { asker == .user }
        var isSent: Bool { power == nil && output == nil }
    }

    /// A switch that the light has not confirmed yet.
    private struct Confirming {
        let isOn: Bool
        let asker: Asker
        let timer: any Cancellable
        var isLate = false

        /// Whether an order only goes on with what is being timed. The user's own switch has ended that already, so what is
        /// asked for them here is a repeat of it, or restores what a call has switched on.
        func isSame(as order: Order) -> Bool {
            isOn == order.state.isOn && (order.isSwitch || asker == order.asker)
        }
    }

    private struct FirstQuestion {
        let answered: () -> Void
        let timer: any Cancellable
    }

    let id: LightID
    /// What the user called a light that is no longer offered, for what is still to be said about its flash.
    var formerName: String?
    private let radio: any Radio
    private let scheduler: any Scheduler
    private let changed: () -> Void
    private let trouble: (Trouble) -> Void
    /// The light can take an order: it has just been reached, or its flash is over.
    private let ready: () -> Void
    /// The light has confirmed that it is switched as the user wants it.
    private let switched: () -> Void
    /// The white or colour that the user is shown for the light, if there is one.
    private let shown: () -> Output?
    /// Whether anyone sees what the light answers, so that it is worth asking regularly.
    private let isWatched: () -> Bool

    /// Whether the user has added this light, which keeps it connected.
    var isManaged = false { didSet { settleConnection() } }
    private var radioReady = false
    private var phase = Phase.apart
    private var retry: (any Cancellable)?
    private var looking: (any Cancellable)?
    /// Runs from the first question that is not answered.
    private var silence: (any Cancellable)?

    private(set) var isOn = false
    private(set) var unconfirmedSwitch: Bool?
    /// Whether the light was on when it was lost, or true once it was sent "on". Kept until the light confirms an order,
    /// also if it is lost again, until it is sent "off", or until `forgetPowerToRestore`.
    private(set) var powerToRestore: Bool?
    private(set) var isReachable = false
    private(set) var isNotFound = false
    /// The questions under way, from before the present order began and from since then. An answer says only on or off,
    /// but answers come in the order of the questions, so the count tells which one an answer belongs to.
    private var olderQuestions = 0
    private var newerQuestions = 0
    private var askAgain: (any Cancellable)?

    private var nextPower: Bool?
    private var nextOutput: Output?
    private var nextQuestion = false
    private var pause: (any Cancellable)?
    private var lastOutput: Output?
    /// An order was given up before the light confirmed it, so its next answer tells whether it is on.
    private var isInDoubt = false
    /// The newest value set since then. The light gets it if it answers that it is on.
    private var outputIfOn: Output?

    private var flash: Flash?
    private var order: Order?
    private var firstQuestion: FirstQuestion?
    private var confirming: Confirming?

    init(id: LightID, radio: any Radio, scheduler: any Scheduler,
         changed: @escaping () -> Void, trouble: @escaping (Trouble) -> Void, ready: @escaping () -> Void,
         switched: @escaping () -> Void, shown: @escaping () -> Output?, isWatched: @escaping () -> Bool) {
        self.id = id
        self.radio = radio
        self.scheduler = scheduler
        self.changed = changed
        self.trouble = trouble
        self.ready = ready
        self.switched = switched
        self.shown = shown
        self.isWatched = isWatched
    }

    var isFlashing: Bool { flash != nil }
    /// Connected, and about to say whether it is on.
    var isAnswering: Bool { phase == .joined && !isReachable }
    /// Nothing waits to be sent or confirmed, and the last command has had its time.
    var isSettled: Bool { flash == nil && order == nil && nextPower == nil && nextOutput == nil && pause == nil }
    /// The light has had its time to confirm that it is on or off, and has not.
    var isUnconfirmed: Bool { isConfirming && confirming?.isLate == true }
    private var isConfirming: Bool {
        isReachable && (order != nil || unconfirmedSwitch != nil) && order?.asker != .measurement
    }
    /// Nothing holds on to this light any more.
    var isIdle: Bool { !isManaged && flash == nil && phase == .apart }

    // MARK: What the user asks for

    /// Switches the light now, or when it is reached. Once switched on, it takes the values shown.
    func switchPower(_ on: Bool) {
        forgetSwitch()
        unconfirmedSwitch = on
        isOn = on
        flash?.wasOn = on
        stopConfirming()
        if flash == nil { sendSwitch() } else { sendPutBack() }
    }

    /// Sends the user's switch, otherwise the power to restore if that is still wanted, and repeats it until the light
    /// confirms it. While the light is away both are kept: what is wanted is judged on its return.
    func carryOutSwitch(restoring: Bool) {
        guard isReachable, flash == nil else { return }
        if !restoring { forgetPowerToRestore() }
        sendSwitch()
    }

    private func sendSwitch() {
        guard isReachable, flash == nil, order?.isSwitch != true,
              let on = unconfirmedSwitch ?? powerToRestore else { return }
        isOn = on
        begin(Order(state: LightState(isOn: on), asker: .user))
    }

    /// Something else decides from now on whether the light is on.
    func forgetSwitch() {
        unconfirmedSwitch = nil
        if order?.isSwitch == true { giveUpOrder() }
    }

    /// The light stays as it is, unless the user has switched it.
    func forgetPowerToRestore() {
        powerToRestore = nil
        if order?.isSwitch == true, unconfirmedSwitch == nil { giveUpOrder() }
    }

    func take(_ output: Output) {
        guard isReachable else { return }
        if isInDoubt {
            if outputIfOn == nil { nextQuestion = true }
            outputIfOn = output
        } else {
            nextOutput = output
        }
        sendNext()
    }

    /// The end of a drag: sends its last value, unless that is what the light has or is about to get.
    func takeLast(_ output: Output) {
        if (outputIfOn ?? nextOutput ?? lastOutput) != output { take(output) }
    }

    func askPower() {
        nextQuestion = true
        sendNext()
    }

    /// Asks with the whole time to answer, as the time before a sleep says nothing about the light.
    func askAfterWaking() {
        stopListening()
        askPower()
    }

    // MARK: What a call asks for

    /// Asks a reachable light whether it is on, and goes on with the answer or, at the configured time, without one. A
    /// switch of the user waits until then, as the call may be about to take its place.
    func askFirst(_ answered: @escaping () -> Void) {
        order = nil
        stopConfirming()
        firstQuestion = FirstQuestion(answered: answered, timer: scheduler.after(Limits.askingFirst) { [weak self] in
            self?.endFirstQuestion()
            self?.changed()
        })
        askPower()
    }

    /// Brings a reachable light into a state, and tries again until the light confirms it.
    func take(_ state: LightState, for asker: Asker, sending: @escaping (Output?) -> Void = { _ in },
              done: @escaping () -> Void = {}) {
        begin(Order(state: state, asker: asker, sending: sending, done: done))
    }

    /// Stops asking and trying for a call. What was sent stays sent.
    func dropOrder() {
        if order?.isSwitch != true { giveUpOrder() }
        firstQuestion?.timer.cancel()
        firstQuestion = nil
    }

    private func begin(_ new: Order) {
        if confirming?.isSame(as: new) == false { stopConfirming() }
        order = new
        endDoubt()
        olderQuestions += newerQuestions
        newerQuestions = 0
        sendOrder()
    }

    /// Trying again sends the same, so that the answer to any try counts, however slow it is.
    private func sendOrder() {
        guard let order else { return }
        let state = order.state
        self.order?.power = state.isOn
        if order.isSwitch {
            nextOutput = shown()  // each time anew, as the user may have changed it since
        } else {
            self.order?.output = state.isOn ? state.setting?.output : nil
        }
        askAgain?.cancel()
        nextQuestion = true
        sendNext()
    }

    /// The light is shown as it next answers. Unless it was last known to be on, no value is sent to it before that.
    private func giveUpOrder() {
        guard let order else { return }
        isInDoubt = !order.state.isOn || order.isContradicted
        self.order = nil
    }

    private func endDoubt() {
        isInDoubt = false
        outputIfOn = nil
    }

    /// Called once everything that happens at one moment is done, as a switch may be given up and taken up again in it.
    func settleConfirming() {
        guard isConfirming else { return stopConfirming() }
        guard confirming == nil, let isOn = order?.state.isOn ?? unconfirmedSwitch else { return }
        confirming = Confirming(
            isOn: isOn, asker: order?.asker ?? .user,
            timer: scheduler.after(Limits.confirming) { [weak self] in
                self?.confirming?.isLate = true
                self?.changed()
            })
    }

    private func stopConfirming() {
        confirming?.timer.cancel()
        confirming = nil
    }

    private func endFirstQuestion() {
        guard let question = firstQuestion else { return }
        question.timer.cancel()
        firstQuestion = nil
        question.answered()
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
        guard phase == .joined, let on = LightProtocol.powerAnswer(bytes) else { return }
        stopListening()
        // It is taken for the answer to the oldest question. If one was lost, a newer answer counts as older, and the light
        // is only told once more.
        guard olderQuestions == 0 else { return olderQuestions -= 1 }
        guard newerQuestions > 0 else { return }
        newerQuestions -= 1
        // An order that the light contradicts is sent again in its time.
        if order == nil || order?.state.isOn == on { askRegularly() } else { order?.isContradicted = true }
        let wasReachable = isReachable
        isOn = unconfirmedSwitch ?? order?.state.isOn ?? on  // as asked until confirmed, so that nothing flickers
        isReachable = true
        isNotFound = false
        looking?.cancel(); looking = nil
        switch flash?.stage {
        case .reading: startSwitching()
        case .puttingBack where on == flash?.wasOn: endFlash()
        case .puttingBack: sendPutBack()
        case .flashing: break
        case nil:
            if let order, order.state.isOn == on {
                self.order = nil
                nextQuestion = false
                powerToRestore = nil
                stopConfirming()
                if order.isSwitch {
                    unconfirmedSwitch = nil
                    switched()
                }
                order.done()
            }
            if let output = outputIfOn, on { nextOutput = output }
            endDoubt()
            sendNext()
            endFirstQuestion()
            if !wasReachable { ready() }
        }
    }

    private func lostContact() {
        if isReachable, powerToRestore == nil { powerToRestore = flash?.wasOn ?? isOn }
        isReachable = false
        askAgain?.cancel()
        forgetQuestions()
        stopListening()
        nextPower = nil
        nextOutput = nil
        nextQuestion = false
        lastOutput = nil
        order = nil
        dropOrder()
        endDoubt()
        stopConfirming()
        if flash?.stage == .flashing { putBack() }
    }

    // MARK: Connecting and letting go

    /// The user has removed the light. From here on it is sent nothing and stays as it is, also in the middle of a flash or
    /// of a switch, and nothing is remembered of it (DEC-REMOVED-LIGHT).
    func forget() {
        stopFlashTimer()
        flash = nil
        isManaged = false
        unconfirmedSwitch = nil
        powerToRestore = nil
        isOn = false
        isNotFound = false
        looking?.cancel(); looking = nil
        pause?.cancel(); pause = nil
    }

    private var isWanted: Bool { isManaged || flash != nil }

    private func settleConnection(isSilent: Bool = false) {
        guard radioReady else { return }
        if isWanted, phase == .apart {
            phase = .joining
            radio.connect(id)
        } else if !isWanted || isSilent, phase == .joining || phase == .joined {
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

    // MARK: Asking

    /// The light has answered. Someone who looks at the panel sees within the configured time that it no longer does.
    private func askRegularly() {
        askAgain?.cancel()
        askAgain = scheduler.after(Limits.askingRegularly) { [weak self] in
            guard let self else { return }
            forgetQuestions()
            if isManaged, isWatched() { askPower() }
        }
    }

    /// A light that leaves every question unanswered for the configured time is lost, although it is connected. A flash
    /// has its own time to give up.
    private func listen() {
        guard silence == nil, flash == nil else { return }
        silence = scheduler.after(Limits.silence) { [weak self] in
            self?.settleConnection(isSilent: true)
            self?.changed()
        }
    }

    private func stopListening() {
        silence?.cancel()
        silence = nil
    }

    /// No answer is under way any more: the connection is new, or nothing was asked for longer than an answer takes.
    private func forgetQuestions() {
        olderQuestions = 0
        newerQuestions = 0
    }

    // MARK: Sending

    private func requestPower(_ on: Bool) {
        isOn = on
        askAgain?.cancel()
        nextPower = on
        if flash?.stage == .puttingBack { nextQuestion = true }
    }

    private func sendNext() {
        guard phase == .joined, pause == nil else { return }
        if !isOn { nextOutput = nil }
        // Switching goes before any white or colour, so that moving a control cannot hold it up.
        if nextPower == nil, let order, !order.isSent, order.power != nil || nextOutput == nil {
            order.sending(order.power == nil ? order.output : nil)
            // The user may be holding the light by now. The order is then gone, and the next command may be too.
            guard pause == nil else { return }
        }
        let bytes: [UInt8]
        if let on = nextPower {
            nextPower = nil
            bytes = LightProtocol.power(on)
        } else if nextQuestion, order?.isSent != false {  // a light must not confirm what it was not sent
            nextQuestion = false
            newerQuestions += 1
            bytes = LightProtocol.askPower
            askAgain?.cancel()
            let isTrying = order != nil
            askAgain = scheduler.after(isTrying ? Limits.tryingAgain : Limits.askingAgain) { [weak self] in
                guard let self else { return }
                guard order == nil else { return sendOrder() }
                if !isTrying { forgetQuestions() }  // after an order that was dropped, answers may still be under way
                askPower()
            }
            listen()
        } else if let on = order?.power {
            order?.power = nil
            isOn = on
            powerToRestore = on ? true : nil
            bytes = LightProtocol.power(on)
        } else if let output = nextOutput {
            nextOutput = nil
            lastOutput = output
            bytes = LightProtocol.output(output)
        } else if let output = order?.output {
            order?.output = nil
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
        if isReachable { ready() }
    }
}
