// What the window for measuring shows, ready to draw.

/// What one light does, or that it was left out.
public struct EffectRow: Equatable, Sendable, Identifiable {
    /// One side of the user's own face, with this light's share of the light on it.
    public struct Side: Equatable, Sendable {
        public let title: String
        /// From 0 to 1, as it is drawn and written. Nothing if it is not known.
        public let share: Double?
        public let valueText: String
    }
    public let id: LightID
    public let name: String
    public let text: String
    /// Empty for a light that was left out.
    public let sides: [Side]
    public let spoken: String
}

public struct MeasuringProgress: Equatable, Sendable {
    public let text: String
    /// From 0 to 1. Nothing until the lights change.
    public let done: Double?
}

/// The camera to measure with, where there is a choice.
public struct CameraChoice: Equatable, Sendable {
    public struct Option: Equatable, Sendable, Identifiable {
        public let id: CameraID
        public let name: String
    }
    public let title: String
    public let options: [Option]
    public let chosen: CameraID
}

public struct MeasuringState: Equatable, Sendable {
    public let title: String
    /// Says that the camera runs, for as long as it does.
    public var cameraNote: String?
    public var progress: MeasuringProgress?
    /// Why the last measurement has no result.
    public var problem: String?
    public var results: [EffectRow] = []
    public var resultsNote: String?
    /// What will happen, how to sit and what the camera is used for.
    public var explanation: [String] = []
    /// What is special about a light this time.
    public var notes: [String] = []
    public var cameras: CameraChoice?
    /// Why a measurement cannot start now, and what to do.
    public var obstacle: Notice?
    public var start: ButtonState?
    public var cancel: ButtonState?
    /// The screen reader says it when it changes.
    public var spoken: String?
}
