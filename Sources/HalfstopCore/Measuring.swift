/// The application's own use of a camera, from starting it until the configured time after letting go of it. It is never
/// taken for a call, and no measurement starts before it is over (DEC-MEASURING-GIVES-WAY).
private struct OwnUse {
    let camera: CameraID
    /// As macOS said last. It can go on saying yes from before, so only a change to yes counts.
    var said: Bool
    var isShared = false
    /// The camera is off again, and only what macOS says about it may still be late.
    var isLetGo = false

    mutating func hear(_ isUsedByAnother: Bool) {
        if isUsedByAnother != said { isShared = isUsedByAnother }
        said = isUsedByAnother
    }
}

/// The window for measuring: what stands in the way, the permission, the camera, one measurement at a time and its result.
@MainActor final class Measuring {
    struct Light: Equatable {
        let id: LightID
        let name: String
        let isReachable: Bool
        let hasSetting: Bool
    }

    /// How things stand now, as far as it matters here.
    struct Situation {
        var lights: [Light]
        var cameras: [Camera]
        var isSelected: (CameraID) -> Bool
        var isInCall: Bool
        var isHolding: Bool
        var isAwake: Bool
    }

    private struct Run {
        let measurement: Measurement
        let camera: CameraID
        let lights: [Light]
        let leftOut: [Light]
    }

    private let pictures: any Pictures
    private let scheduler: any Scheduler
    private let situation: () -> Situation
    private let readCameras: () -> Void
    private let stopFlashes: () -> Void
    private let borrow: ([LightID]) -> Void
    private let set: (LightID, Double, @escaping () -> Void) -> Void
    private let giveBack: () -> Void
    private let changed: () -> Void

    private(set) var isOpen = false
    private var isAsking = false
    /// The camera that the window opened with, or the user's choice since then.
    private var chosen: CameraID?
    private var run: Run?
    /// Whether the lights follow the measurement now, and nothing else may command them.
    private(set) var hasLights = false
    private var ownUse: OwnUse?
    private var results: [EffectRow] = []
    /// A light that was measured has been removed since, so the shares of the others are no longer of the light there is.
    private var isOutdated = false
    private var problem: MeasuringProblem?
    /// What the last start ended on, as the screen reader says it.
    private var refusal: String?

    /// `borrow` notes how the lights are, and `giveBack` lets them return to that. `set` gives a light a part of the
    /// measuring level.
    init(pictures: any Pictures, scheduler: any Scheduler, situation: @escaping () -> Situation,
         readCameras: @escaping () -> Void, stopFlashes: @escaping () -> Void, borrow: @escaping ([LightID]) -> Void,
         set: @escaping (LightID, Double, @escaping () -> Void) -> Void, giveBack: @escaping () -> Void,
         changed: @escaping () -> Void) {
        self.pictures = pictures
        self.scheduler = scheduler
        self.situation = situation
        self.readCameras = readCameras
        self.stopFlashes = stopFlashes
        self.borrow = borrow
        self.set = set
        self.giveBack = giveBack
        self.changed = changed
    }

    /// From the start of a measurement until the camera is let go, which can take a moment after its end.
    var isCameraOn: Bool { ownUse?.isLetGo == false }

    // MARK: What the user does

    func open() {
        guard !isOpen else { return }
        isOpen = true
        (problem, refusal, chosen) = (nil, nil, nil)
        readCameras()
        chosen = camera(situation())?.id  // it stays, also when another camera is connected
    }

    func close() {
        isOpen = false
        isAsking = false
        stop(nil)
    }

    func choose(_ camera: CameraID) { chosen = camera }

    /// macOS asks for the permission here and nowhere else.
    func start() {
        guard isOpen, run == nil, !isAsking, isFree() else { return }
        guard pictures.access == .notAsked else { return begin() }
        isAsking = true
        pictures.ask { [weak self] in
            guard let self, isAsking else { return }  // the window was closed meanwhile, or the computer slept
            isAsking = false
            if isFree(), pictures.access == .allowed { begin() }
            changed()
        }
    }

    /// Whether a start finds nothing in its way. Otherwise the screen reader says what, but not that the camera was just
    /// used in place of a result or a reason.
    private func isFree() -> Bool {
        readCameras()
        guard let obstacle = obstacle(situation()) else { return true }
        if obstacle.text != Texts.cameraJustUsed || (results.isEmpty && problem == nil) { refusal = obstacle.text }
        return false
    }

    private func begin() {
        let now = situation()
        guard let camera = camera(now)?.id else { return }
        stopFlashes()  // they would change the light in the room
        let lights = now.lights.filter(\.isReachable)
        (results, isOutdated, problem, refusal) = ([], false, nil, nil)
        ownUse = OwnUse(camera: camera, said: pictures.isUsedByAnother(camera))
        let measurement = Measurement(
            lights: lights.map(\.name), scheduler: scheduler,
            borrow: { [weak self] in
                self?.hasLights = true
                self?.borrow(lights.map(\.id))
            },
            set: { [weak self] in self?.set(lights[$0].id, $1, $2) },
            changed: { [weak self] in self?.changed() },
            ended: { [weak self] in self?.end($0) })
        run = Run(measurement: measurement, camera: camera, lights: lights, leftOut: now.lights.filter { !$0.isReachable })
        pictures.start(camera) { [weak measurement] in measurement?.take($0) }
    }

    // MARK: How it ends

    private func end(_ result: Result<[LightEffect], Measurement.Failure>) {
        guard let run else { return }
        switch result {
        case .success(let effects):
            results = zip(run.lights, effects).map { Texts.effect($0.id, $0.name, $1) }
                + run.leftOut.map { Texts.leftOut($0.id, $0.name) }
        case .failure(let failure): problem = failure.problem
        }
        letGo(run)
        changed()
    }

    /// Ends a measurement without a result. Without a problem the user has ended it themselves.
    func stop(_ problem: MeasuringProblem?) {
        guard let run else { return }
        run.measurement.cancel()
        self.problem = problem
        letGo(run)
    }

    /// The user has removed the light, which ends a measurement whether the light takes part in it or not.
    func forget(_ light: LightID) {
        stop(.removedLight)
        if results.contains(where: { $0.id == light && !$0.sides.isEmpty }) { isOutdated = true }
        results.removeAll { $0.id == light }
    }

    func sleep() {
        isAsking = false
        stop(.slept)
    }

    private func letGo(_ run: Run) {
        self.run = nil
        pictures.stop { [weak self] in self?.hasLetGo() }
        guard hasLights else { return }
        hasLights = false
        giveBack()
    }

    private func hasLetGo() {
        ownUse?.isLetGo = true
        _ = scheduler.after(Limits.ownUse) { [weak self] in
            self?.ownUse = nil
            self?.readCameras()
            self?.changed()
        }
        changed()
    }

    // MARK: What goes on around it

    /// The cameras without the application's own use. Any other use that matters ends the measurement, before a call that
    /// may begin with it takes the lights.
    func withoutOwnUse(_ cameras: [Camera], isSelected: (CameraID) -> Bool) -> [Camera] {
        if let camera = ownUse?.camera { ownUse?.hear(pictures.isUsedByAnother(camera)) }
        let others = cameras.map { camera in
            var camera = camera
            if let ownUse, ownUse.camera == camera.id, !ownUse.isShared { camera.isInUse = false }
            return camera
        }
        if let run {
            if !others.contains(where: { $0.id == run.camera }) {
                stop(.cameraGone)
            } else if others.contains(where: { $0.isInUse && ($0.id == run.camera || isSelected($0.id)) }) {
                stop(.cameraUsed)
            }
        }
        return others
    }

    /// Ends the measurement if one of its lights is lost.
    func check() {
        guard let run else { return }
        let reachable = situation().lights.filter(\.isReachable).map(\.id)
        if let lost = run.lights.first(where: { !reachable.contains($0.id) }) { stop(.light(lost.name)) }
    }

    // MARK: What the window shows

    private func camera(_ now: Situation) -> Camera? {
        now.cameras.first { $0.id == chosen } ?? now.cameras.first { now.isSelected($0.id) } ?? now.cameras.first
    }

    private func obstacle(_ now: Situation) -> Notice? {
        if now.lights.isEmpty { return Notice(text: Texts.noLightAdded) }
        guard now.isAwake else { return Notice(text: Texts.noLightToMeasure) }
        if now.isHolding { return Notice(text: Texts.callJustOver) }
        if now.isInCall { return Notice(text: Texts.inCall) }
        guard let camera = camera(now) else { return Notice(text: Texts.noCameraToMeasure) }
        if let used = now.cameras.first(where: { $0.isInUse && ($0.id == camera.id || now.isSelected($0.id)) }) {
            return Notice(text: Texts.cameraInUse(used.name))
        }
        if pictures.access == .declined {
            return Notice(text: Texts.cameraDeclined, button: ButtonState(Texts.openSettings, .openCameraPrivacy))
        }
        guard now.lights.contains(where: \.isReachable) else { return Notice(text: Texts.noLightToMeasure) }
        return ownUse == nil ? nil : Notice(text: Texts.cameraJustUsed)  // last, as everything else lasts longer
    }

    /// Nothing while the window is closed.
    func describe() -> MeasuringState? {
        guard isOpen else { return nil }
        let now = situation()
        var state = MeasuringState(title: Texts.measure)
        state.cameraNote = isCameraOn ? Texts.cameraRuns : nil
        if let measurement = run?.measurement {
            let seconds = Texts.seconds(pictures: measurement.picturesNeeded)
            state.cancel = ButtonState(Texts.cancel, .cancelMeasuring)
            if let done = measurement.picturesDone {
                state.progress = MeasuringProgress(text: Texts.progress(done + 1, of: measurement.picturesNeeded),
                                                   done: Double(done) / Double(measurement.picturesNeeded))
                state.spoken = done * 2 < measurement.picturesNeeded ? Texts.spokenKeepStill(seconds) : Texts.spokenHalfDone
            } else {
                state.progress = MeasuringProgress(text: Texts.lookingForFace, done: nil)
                state.spoken = Texts.lookingForFace
            }
            return state
        }
        let lights = now.lights.filter(\.isReachable), pictures = MeasuredPictures.plan(lights: lights.count).count
        state.problem = problem.map(Texts.problem)
        state.results = results
        state.resultsNote = results.isEmpty ? nil : isOutdated ? Texts.lightRemovedSince : Texts.restIsRoom
        state.obstacle = obstacle(now)
        if results.isEmpty, problem == nil { state.explanation.append(Texts.whatMeasuringShows) }
        if !lights.isEmpty { state.explanation.append(Texts.howToSit(seconds: Texts.seconds(pictures: pictures))) }
        state.explanation.append(Texts.whatCameraIsFor)
        if self.pictures.access == .notAsked { state.explanation.append(isAsking ? Texts.askingForCamera : Texts.willAskForCamera) }
        state.notes = now.lights.filter { !$0.isReachable }.map { Texts.willBeLeftOut($0.name) }
            + lights.filter { !$0.hasSetting }.map { Texts.willGetDefault($0.name) }
        if now.cameras.count > 1, let camera = camera(now) {
            state.cameras = CameraChoice(title: Texts.cameraToUse,
                                         options: now.cameras.map { .init(id: $0.id, name: $0.name) }, chosen: camera.id)
        }
        let title = problem != nil ? Texts.tryAgain : results.isEmpty ? Texts.startMeasuring : Texts.measureAgain
        state.start = ButtonState(title, .startMeasuring, isEnabled: state.obstacle == nil && !isAsking)
        state.spoken = refusal ?? state.problem
            ?? (results.isEmpty ? nil : isOutdated ? Texts.lightRemovedSince
                : ([Texts.measured] + results.map(\.spoken)).joined(separator: " "))
        return state
    }
}
