/// Why a measurement ended without a result.
enum MeasuringProblem: Equatable {
    case noPicture, noFace, moved, roomLight, tooBright
    /// It was lost, or did not do as told.
    case light(String)
    case cameraUsed, cameraGone
    case setByHand, anotherLight, removedLight, slept
}

/// One measurement: switches the lights step by step, takes a picture of each step from what the camera's pictures say,
/// and works out what each light does (DEC-RESPONSE-FROM-ONE-ROOM).
@MainActor final class Measurement {
    private enum Stage { case looking, switching(Set<Int>), settling, taking }

    private let lights: [String]
    private let plan: [[Double]]
    private let scheduler: any Scheduler
    /// Called once, before the first light is told anything.
    private let borrow: () -> Void
    /// Sets one light to a part of the measuring level and says when the light has confirmed that it is on or off.
    private let set: (_ light: Int, _ level: Double, _ done: @escaping () -> Void) -> Void
    private let changed: () -> Void
    private let ended: (Result<[LightEffect], Failure>) -> Void
    struct Failure: Error { let problem: MeasuringProblem }

    private var stage = Stage.looking
    private var isOver = false
    /// The time that the present stage has, or nothing while the first picture is waited for.
    private var timer: (any Cancellable)?
    private var nextPicture: (any Cancellable)?
    private var place: Eyes?
    /// What the camera said last for the present picture, how often it said anything, and the latest of it that is usable.
    private var last: PictureReading?
    private var taken = 0
    private var readings: [PictureReading] = []
    private var pictures: [[Double]] = []
    private var tooBright: Set<Int> = []

    init(lights: [String], scheduler: any Scheduler, borrow: @escaping () -> Void,
         set: @escaping (Int, Double, @escaping () -> Void) -> Void, changed: @escaping () -> Void,
         ended: @escaping (Result<[LightEffect], Failure>) -> Void) {
        self.lights = lights
        plan = MeasuredPictures.plan(lights: lights.count)
        self.scheduler = scheduler
        self.borrow = borrow
        self.set = set
        self.changed = changed
        self.ended = ended
        waitForPicture()
    }

    /// How many pictures are done, and nothing before the lights change.
    var picturesDone: Int? {
        if case .looking = stage { nil } else { pictures.count }
    }
    var picturesNeeded: Int { plan.count }

    /// Nothing more is done or said from now on.
    func cancel() {
        isOver = true
        timer?.cancel()
        nextPicture?.cancel()
    }

    private func end(_ result: Result<[LightEffect], Failure>) {
        cancel()
        ended(result)
    }

    private func end(_ problem: MeasuringProblem) { end(.failure(Failure(problem: problem))) }

    private func waitForPicture() {
        nextPicture?.cancel()
        nextPicture = scheduler.after(Limits.givingUpMeasuring) { [weak self] in self?.end(.noPicture) }
    }

    private func wait(_ seconds: Double, _ next: @escaping (Measurement) -> Void) {
        timer?.cancel()
        timer = scheduler.after(seconds) { [weak self] in
            if let self { next(self) }
        }
    }

    func take(_ reading: PictureReading) {
        guard !isOver else { return }
        waitForPicture()
        // From the second picture on, a face that is judged from another place has moved.
        if !pictures.isEmpty, reading.place != place { return end(.moved) }
        switch stage {
        case .looking:
            if timer == nil { wait(Limits.givingUpMeasuring) { $0.end(.noFace) } }
            // In the dark a face may show only once the lights are on.
            guard reading.face == .seen || reading.overall < Limits.darkestFace else { return }
            borrow()
            switchLights()
        case .taking: add(reading)
        case .switching, .settling: break
        }
    }

    private func switchLights() {
        let step = pictures.count
        stage = .switching(Set(lights.indices))
        wait(Limits.givingUpMeasuring) { measurement in
            if case .switching(let missing) = measurement.stage, let light = missing.min() {
                measurement.end(.light(measurement.lights[light]))
            }
        }
        for light in lights.indices {
            set(light, plan[step][light]) { [weak self] in self?.hasDone(light, step) }
        }
        changed()
    }

    private func hasDone(_ light: Int, _ step: Int) {
        guard !isOver, step == pictures.count, case .switching(var missing) = stage else { return }
        missing.remove(light)
        stage = .switching(missing)
        guard missing.isEmpty else { return }
        stage = .settling
        wait(Limits.settling) { measurement in
            measurement.stage = .taking
            (measurement.readings, measurement.last, measurement.taken) = ([], nil, 0)
            measurement.wait(Limits.unsettled - Limits.settling) { $0.finishPicture() }
        }
    }

    private func add(_ reading: PictureReading) {
        (last, taken) = (reading, taken + 1)
        // All lights are on in the first and the last picture, so the user has to be seen there. In between it may be too
        // dark for that.
        let mustBeSeen = pictures.isEmpty || pictures.count == plan.count - 1
        guard reading.face == .seen || (reading.face == .tooDarkToSee && !mustBeSeen) else { return }
        if reading.place != place {
            place = reading.place
            readings = []
        }
        readings = (readings + [reading]).suffix(Limits.readingsInPicture)
        if readings.count == Limits.readingsInPicture, isSteady { finishPicture() }
    }

    private var isSteady: Bool {
        func brightness(_ readings: some Collection<PictureReading>) -> Double {
            readings.map { $0.parts.reduce(0, +) }.reduce(0, +)
        }
        let half = Limits.readingsInPicture / 2
        let (first, last) = (brightness(readings.prefix(half)), brightness(readings.suffix(half)))
        return abs(first - last) < Limits.unsteady * max(first, last)
    }

    private func finishPicture() {
        guard readings.count == Limits.readingsInPicture else {
            guard let last, taken >= Limits.readingsInPicture else { return end(.noPicture) }
            return end(last.face == .tooDarkToSee || last.place == nil ? .noFace : .moved)
        }
        let count = readings[0].parts.count
        guard readings.allSatisfy({ $0.parts.count == count }), pictures.allSatisfy({ $0.count == count }) else {
            return end(.moved)
        }
        let bright = (0..<count).filter { part in readings.filter { $0.isTooBright[part] }.count * 2 > readings.count }
        guard !bright.contains(where: { $0 < FacePart.allCases.count }) else { return end(.tooBright) }
        tooBright.formUnion(bright)
        pictures.append((0..<count).map { part in readings.map { $0.parts[part] }.reduce(0, +) / Double(readings.count) })
        guard pictures.count == plan.count else { return switchLights() }
        // A part of the background that was too bright in one picture is left out of all.
        let kept = (0..<count).filter { !tooBright.contains($0) }
        let measured = MeasuredPictures(levels: plan, parts: pictures.map { picture in kept.map { picture[$0] } })
        if let effects = measured.effects() { end(.success(effects)) } else { end(.roomLight) }
    }
}
