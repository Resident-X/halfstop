// When a call runs, and what it does to each light. No input, output or clock: what happens is passed in.

/// How a light is: on or off, and everything it is set to.
struct LightState: Equatable, Sendable, Codable {
    var isOn: Bool
    /// Nothing if it was never known.
    var setting: LightSetting?

    /// Whether this is the light's part, as the user kept it or as a call gives it. Leaves out what is only remembered, as
    /// the colour of a light that gives white.
    func shows(_ part: LightState?) -> Bool {
        guard let part, isOn == part.isOn else { return false }
        return !isOn || [part.setting, LightSetting.forCall(part, after: nil)].contains { $0?.output == setting?.output }
    }
}

extension LightSetting {
    /// What a light gives on a call: its part of the user's own setting, held to the comfort limit, or the default
    /// (DEC-LIGHTS-BORROWED-FOR-CALL). The colour that the light had last stays known when it gives white, and its white
    /// when it gives colour, so that the user finds it if they choose the other during the call.
    static func forCall(_ part: LightState?, after last: LightSetting?) -> LightSetting {
        let own = part?.setting ?? LightSetting()
        var setting = last ?? own
        let kinds: [ControlID.Kind] = own.mode == .white ? [.warmth, .tint] : [.hue, .strength]
        for kind in kinds { setting.set(kind, to: Double(own[kind])) }
        setting.setBrightness(min(own.brightness, Limits.defaultBrightness), level: nil)
        return setting
    }
}

/// What is kept for one light from the start of a call, or of a measurement, until the light is given back.
struct CallNote: Equatable, Sendable, Codable {
    enum Stand: String, Sendable, Codable {
        /// Not lit yet. Owed nothing, unless an earlier call still owed it its return.
        case waiting
        /// Has been given the call setting.
        case lit
        /// Lit, and then set by the user. It still returns.
        case setDuringCall
        /// Set by the user after the last camera stopped. It is theirs if the call now ends.
        case setAfterStop
        /// Takes no part in this call: the user had it before it was lit, or added it during the call. If an earlier call
        /// still owed it its return, it is owed what the user chose until it has confirmed that.
        case leftToUser
        /// The call is over, or the light was only measured, and it has not said yet that it is as it was.
        case owed
    }

    let light: LightID
    var stand: Stand
    /// How the light was before the call, from when it is lit, or before it was measured.
    var before: LightState?
    /// What the light takes in this call, as it was when the call began. Nothing stands for the default.
    var part: LightState?

    /// An earlier call has changed the light, and it has not confirmed its return. It may not give what is shown for it.
    var isOwedReturn: Bool { before != nil && (stand == .owed || stand == .waiting) }
}

/// What is kept between runs about calls.
struct KeptCalls: Equatable, Sendable, Codable {
    var isAutomatic = true
    var leftOut: [CameraID] = []
    var notes: [CallNote] = []
}

struct CallRules {
    private(set) var kept = KeptCalls()
    /// The last selected camera has stopped, and the call has not ended yet.
    private(set) var isHolding = false
    /// False from going to sleep until waking, and once the application is quitting.
    var mayStart = true

    init() {}

    /// A call that was running when the application ended goes on if a camera is in use, as after an interruption.
    init(_ kept: KeptCalls, lights: [LightID]) {
        self.kept = kept
        self.kept.notes.removeAll { !lights.contains($0.light) }
        isHolding = isRunning
    }

    /// Every light has a note while a call runs, and only what is owed outlives it.
    var isRunning: Bool { kept.notes.contains { $0.stand != .owed } }
    var isLighting: Bool { isRunning && kept.isAutomatic }

    func note(_ light: LightID) -> CallNote? { kept.notes.first { $0.light == light } }

    /// What the user chose for the light counts during the call, and not the setting for the call.
    func isSetByHand(_ light: LightID) -> Bool {
        switch note(light)?.stand {
        case .setDuringCall, .setAfterStop, .leftToUser: true
        case .waiting, .lit, .owed, nil: false
        }
    }

    // MARK: What the user chooses

    mutating func setAutomatic(_ isOn: Bool) { kept.isAutomatic = isOn }

    func isSelected(_ camera: CameraID) -> Bool { !kept.leftOut.contains(camera) }

    mutating func select(_ camera: CameraID, _ isSelected: Bool) {
        kept.leftOut.removeAll { $0 == camera }
        if !isSelected { kept.leftOut.append(camera) }
    }

    // MARK: The call

    /// Takes in which cameras are in use. Seeing the same again changes nothing.
    mutating func see(_ cameras: [Camera], lights: [ManagedLight]) {
        let isInUse = isSelectedInUse(cameras)
        if isRunning {
            if isInUse, isHolding { change(.setAfterStop, to: .setDuringCall) }
            isHolding = !isInUse
        } else if isInUse, kept.isAutomatic, mayStart {
            // A light that is still owed its return, also after a measurement, keeps the older note.
            kept.notes = lights.map {
                CallNote(light: $0.id, stand: .waiting, before: note($0.id)?.before, part: $0.part)
            }
        }
    }

    /// A light added during a call takes part from the next one, also the first light, before which no call is tracked.
    mutating func added(_ light: LightID, _ cameras: [Camera]) {
        guard isRunning || (isSelectedInUse(cameras) && kept.isAutomatic && mayStart) else { return }
        kept.notes.append(CallNote(light: light, stand: .leftToUser))
    }

    mutating func lit(_ light: LightID, before: LightState) {
        let note = note(light)
        set(CallNote(light: light, stand: .lit, before: note?.before ?? before, part: note?.part))
    }

    /// A light that is still owed its return is owed what the user has chosen for it, if that is known: on or off, and
    /// what it gives. Otherwise it stays as it is.
    mutating func setByHand(_ light: LightID, chosen: LightState? = nil) {
        guard let note = note(light) else { return }
        switch note.stand {
        case .waiting, .leftToUser:
            set(CallNote(light: light, stand: .leftToUser, before: note.before == nil ? nil : chosen, part: note.part))
        case .lit, .setDuringCall:
            set(CallNote(light: light, stand: isHolding ? .setAfterStop : .setDuringCall, before: note.before,
                         part: note.part))
        case .owed:
            guard let chosen else { return returned(light) }
            set(CallNote(light: light, stand: .owed, before: chosen, part: note.part))
        case .setAfterStop: break
        }
    }

    /// The light is as the user has switched it, so it is owed nothing of an earlier call any more.
    mutating func switched(_ light: LightID) {
        guard var note = note(light) else { return }
        switch note.stand {
        case .owed: returned(light)
        case .leftToUser:
            note.before = nil
            set(note)
        case .waiting, .lit, .setDuringCall, .setAfterStop: break
        }
    }

    /// A light set by hand after the last camera stopped is the user's. `chosen` says what it has not confirmed of that.
    mutating func end(chosen: (LightID) -> LightState?) {
        for index in kept.notes.indices where kept.notes[index].stand == .setAfterStop {
            kept.notes[index].before = chosen(kept.notes[index].light)
        }
        kept.notes.removeAll { $0.before == nil }
        for index in kept.notes.indices { kept.notes[index].stand = .owed }
        isHolding = false
    }

    /// A measurement is about to change the light. One that is still owed its return keeps the older note.
    mutating func borrow(_ light: LightID, before: LightState) {
        guard var note = note(light) else {
            return kept.notes.append(CallNote(light: light, stand: .owed, before: before))
        }
        if note.before?.setting == nil { note.before?.setting = before.setting }
        set(note)
    }

    mutating func returned(_ light: LightID) { kept.notes.removeAll { $0.light == light } }

    /// The light is no longer managed. With the last one the call is over, as nothing is left of it.
    mutating func removed(_ light: LightID) {
        returned(light)
        if !isRunning { isHolding = false }
    }

    private func isSelectedInUse(_ cameras: [Camera]) -> Bool {
        cameras.contains { $0.isInUse && isSelected($0.id) }
    }

    private mutating func set(_ note: CallNote) {
        if let index = kept.notes.firstIndex(where: { $0.light == note.light }) { kept.notes[index] = note }
    }

    private mutating func change(_ old: CallNote.Stand, to new: CallNote.Stand) {
        for index in kept.notes.indices where kept.notes[index].stand == old { kept.notes[index].stand = new }
    }
}
