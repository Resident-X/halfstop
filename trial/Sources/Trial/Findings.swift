// What the owner found, which step comes next, and which option the rule in DEC-CAMERA-OBSERVATION gives.
// The raw values are what the kept file holds: words from these fixed lists, numbers, and nothing else.

public enum CameraKind: String, Codable, CaseIterable, Sendable {
  case builtIn = "built-in"
  case external
}

public enum Way: String, Codable, CaseIterable, Sendable {
  case brief = "brief repeated observation"
  case continuous = "continuous sharing"
}

public enum Test: String, Codable, Sendable {
  case disturbance
  case end = "end of the call"
  case dimRoom = "dim room"
}

/// The two ways the system tells that a camera is in use.
public enum Sign: String, Codable, CaseIterable, Sendable {
  case running = "the camera is running at all"
  case usedByAnother = "another application is using the camera"
}

public enum CallApplication: String, Codable, CaseIterable, Sendable {
  case facetime, application, browser
}

public enum Outcome: String, Codable, Sendable {
  case disturbed
  case undisturbed = "not disturbed"
  case noticed
  case unnoticed = "not noticed"
  case stayed
  case faded
  case notCounted = "not counted"
  case notShown = "could not be shown"
}

/// Why a try did not count, or what else was found when the call was disturbed.
public enum Reason: String, Codable, Sendable {
  case notInUse = "No other application was using the camera."
  case notReallyUsed = "The call was not in an application that you really use."
  case noSecondDevice = "No second device had joined the call."
  case notNormal = "The call did not look normal before the camera was looked at."
  case noPictures = "No pictures came from the camera."
  case cameraLost = "The other application was no longer using the camera afterwards."
  case notSure = "You were not sure."
  case leftEarly = "You were no longer in the call when the test needed you to be."
  case notReleased = "The other application went on using the camera after you left the call."
}

public struct Colour: Codable, Equatable, Sendable {
  public var red, green, blue: Double
  public init(red: Double, green: Double, blue: Double) { (self.red, self.green, self.blue) = (red, green, blue) }

  static func average(_ all: [Colour]) -> Colour? {
    guard !all.isEmpty else { return nil }
    func mean(_ part: KeyPath<Colour, Double>) -> Double {
      (all.reduce(0) { $0 + $1[keyPath: part] } / Double(all.count) * 1000).rounded() / 1000
    }
    return Colour(red: mean(\.red), green: mean(\.green), blue: mean(\.blue))
  }

  func difference(from other: Colour) -> Double {
    let (r, g, b) = (red - other.red, green - other.green, blue - other.blue)
    return r * r + g * g + b * b
  }
}

public struct Step: Codable, Equatable, Sendable {
  public var test: Test
  public var way: Way?
  public var camera: CameraKind

  var title: String {
    let looking = "the guide " + (way == .brief ? "takes short looks at" : "looks all the time at") + " the \(camera.rawValue) camera"
    return switch test {
    case .disturbance: "a call while \(looking)"
    case .end: "leaving a call while \(looking)"
    case .dimRoom: "colour in a dim room with the \(camera.rawValue) camera"
    }
  }
}

/// How one try of a step came out.
public struct Answer: Codable, Equatable, Sendable {
  public var step: Step
  public var outcome: Outcome
  public var reasons: [Reason] = []
  public var application: CallApplication?
  public var picturesArrived: Bool?  // in the test of the end: until the owner was asked to leave
  public var signs: [Sign]?
  public var noticedAfterSeconds: Double?
  public var before, greatestDifference, settled: Colour?

  var finding: String {
    let text =
      switch outcome {
      case .disturbed: (["You saw the call disturbed."] + reasons.map(\.rawValue)).joined(separator: " ")
      case .undisturbed: "You saw no disturbance."
      case .noticed:
        "The end was noticed \(noticedAfterSeconds ?? 0) seconds after you said that you had left. What showed it: "
          + (signs ?? []).map { $0 == .running ? "the camera was off" : "no other application was using the camera" }
          .joined(separator: ", and ") + "."
      case .unnoticed: "The end was not noticed within \(Limits.notice / 1000) seconds."
      case .stayed: "The new colour stayed visible."
      case .faded: "The new colour faded as the camera adjusted."
      case .notCounted, .notShown: "This could not be shown. " + reasons.map(\.rawValue).joined(separator: " ")
      }
    return step.title.prefix(1).uppercased() + step.title.dropFirst() + ". " + text
  }
}

public struct Result: Codable, Equatable, Sendable {
  public enum Option: String, Codable, Sendable {
    case brief = "brief repeated observation"
    case continuous = "continuous sharing"
    case calibrateOnly = "calibrating before the call only"
  }
  public var finished: Bool
  public var option: Option?
  public var findings: [String]
  public var nextStep: String?

  var text: String {
    let meaning =
      switch option {
      case nil: ""
      case .brief: "Halfstop can take a short look at the camera every \(Limits.every / 1000) seconds during a call."
      case .continuous: "Halfstop can look at the camera all through a call."
      case .calibrateOnly:
        "Halfstop should not look at the camera during a call. Holding the look during a call has to be reconsidered."
      }
    return ([finished ? "Finished." : "Not finished."] + (option.map { ["The result is \($0.rawValue). \(meaning)"] } ?? [])
      + (findings.isEmpty ? [] : ["What you found:"]) + findings.map { "- \($0)" }
      + (nextStep.map { ["The next step is \($0)."] } ?? [])).joined(separator: "\n")
  }
}

public struct Findings: Equatable, Sendable {
  public internal(set) var answers: [Answer] = []

  /// The answer that ended a step. A try that did not count is not one.
  func answer(_ test: Test, _ way: Way?, _ camera: CameraKind) -> Answer? {
    answers.last { $0.step == Step(test: test, way: way, camera: camera) && $0.outcome != .notCounted }
  }

  /// The tries of a step without an answer: each one did not count.
  func uncounted(_ step: Step) -> [Answer] { answers.filter { $0.step == step } }

  private func firstOpen(_ way: Way) -> Step? {
    for camera in CameraKind.allCases {
      guard let seen = answer(.disturbance, way, camera) else { return Step(test: .disturbance, way: way, camera: camera) }
      if seen.outcome != .notShown, answer(.end, way, camera) == nil { return Step(test: .end, way: way, camera: camera) }
    }
    return nil
  }

  private func passes(_ way: Way) -> Bool {
    CameraKind.allCases.allSatisfy {
      answer(.disturbance, way, $0)?.outcome == .undisturbed && answer(.end, way, $0)?.outcome == .noticed
    }
  }

  var next: Step? {
    for way in Way.allCases {
      if let step = firstOpen(way) { return step }
      if passes(way) { break }
    }
    return CameraKind.allCases.first { answer(.dimRoom, nil, $0) == nil }.map { Step(test: .dimRoom, way: nil, camera: $0) }
  }

  public var result: Result {
    var option: Result.Option?
    if firstOpen(.brief) == nil {
      if passes(.brief) {
        option = .brief
      } else if firstOpen(.continuous) == nil {
        option = passes(.continuous) ? .continuous : .calibrateOnly
      }
    }
    let cautions = CameraKind.allCases.compactMap { camera -> String? in
      guard let answer = answer(.dimRoom, nil, camera), answer.outcome != .stayed else { return nil }
      return "With the \(camera.rawValue) camera, colour \(answer.outcome == .faded ? "does not last" : "could not be shown to last")"
        + " in a dim room. Holding skin colour in a dim room has to be reconsidered."
    }
    return Result(
      finished: option != nil && next == nil, option: option,
      findings: answers.filter { $0.outcome != .notCounted }.map(\.finding) + cautions, nextStep: next?.title)
  }
}
