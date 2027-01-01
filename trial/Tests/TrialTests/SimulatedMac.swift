import Foundation
import Testing

@testable import Trial

/// A Mac with a call on it, an owner who answers, and time that only moves when the guide waits.
/// Unless a test says otherwise, everything goes well.
final class SimulatedMac: Desk {
  struct Opening {
    var camera: String
    var from: Int
    var to: Int?
  }
  struct Kept: Codable {
    var answers: [Answer]
    var result: Result
  }

  static let builtIn = Listed(id: "ID-BUILT-IN", kind: .builtIn, isPhone: false, transport: "bltn")
  static let external = Listed(id: "ID-EXTERNAL", kind: .external, isPhone: false, transport: "usb ")

  var now = 0
  var stopped = false
  var said: [(text: String, at: Int)] = []
  var openings: [Opening] = []
  var isOpen: Bool { openings.last.map { $0.to == nil } ?? false }

  /// Replies to questions that hold the given words, used up one at a time before the usual ones.
  var replies: [String: [String]] = [:]
  private let usual = [
    ("Where is the call?", "browser"), ("call disturbed", "no"), ("new colour in the picture", "stayed"),
    ("give it up", "give up"), ("start again from the beginning", "keep"), ("Type yes or no", "yes"), ("Press Return", ""),
  ]
  var onSay: (String) -> Void = { _ in }
  var lines: [String] = []

  var listed = [builtIn, external]
  var joinsWhenAsked = true
  var inCall = false
  var leftAt = Int.min / 2
  var releasesAfter = 1_000  // the other application, after the owner said that they left
  var firstPictureAfter: (_ opening: Int) -> Int = { _ in 300 }
  var colour: (_ now: Int) -> Colour = { _ in Colour(red: 0.5, green: 0.4, blue: 0.3) }
  /// Replaces what a sign reads.
  var sign: (Sign) -> Bool? = { _ in nil }
  var othersUse: Bool { inCall || now < leftAt + releasesAfter }

  var permission = Permission.given
  var permissionAfterAsking = Permission.given
  var saidWhenAsked: [String] = []
  struct Broken: Error {}
  var isFree = true
  var claimFails = false
  var keepFails = false
  var keptPath = "the kept file"
  var data: Data?
  var keeps = 0
  let before: Int

  /// Starts with the given answers kept from before.
  init(_ answers: [Answer] = []) {
    before = answers.count
    if !answers.isEmpty { data = try? JSONEncoder().encode(Kept(answers: answers, result: Findings(answers: answers).result)) }
  }

  @discardableResult func run() -> Self {
    Guide(self).run()
    return self
  }

  var file: Kept? { data.flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } }
  var answers: [Answer] { file?.answers ?? [] }
  var newAnswers: [Answer] { Array(answers.dropFirst(before)) }
  func saidAt(_ words: String) -> Int? { said.first { $0.text.contains(words) }?.at }

  func wait() {
    now += 100
    if now > 7_200_000 {
      Issue.record("the guide never ended")
      stopped = true
    }
  }

  func say(_ text: String) {
    said.append((text, now))
    if let key = replies.keys.first(where: { text.contains($0) && replies[$0]?.isEmpty == false }) {
      lines.append(replies[key]!.removeFirst())
    } else if let reply = usual.first(where: { text.contains($0.0) }) {
      lines.append(reply.1)
    }
    if joinsWhenAsked, text.contains("oin a call") || text.contains("Photo Booth's") { inCall = true }
    if text.contains("Leave the call now") { (inCall, leftAt) = (false, now + 100) }
    onSay(text)
  }
  func typed() -> String? { lines.isEmpty ? nil : lines.removeFirst() }

  func askPermission() { (saidWhenAsked, permission) = (said.map(\.text), permissionAfterAsking) }
  func cameras() -> [Listed] { listed }
  func start(_ camera: Listed) {
    #expect(!isOpen)
    openings.append(Opening(camera: camera.id, from: now))
  }
  func stop() { openings[openings.count - 1].to = now }
  func colours() -> [Colour] {
    guard isOpen, let from = openings.last?.from, now - from >= firstPictureAfter(openings.count) else { return [] }
    return [colour(now)]
  }
  func reads(_ sign: Sign, _ camera: Listed) -> Bool {
    // REQ-CALL-LIGHTS-RETURN.C3: the guide's own use must never pass for another application's.
    if sign == .running, isOpen { Issue.record("read while the guide itself used the camera") }
    let ownUse = now < (openings.last?.to ?? .min / 2) + 2_000
    return self.sign(sign) ?? (othersUse || (sign == .running && ownUse))
  }

  func claim() throws -> Bool {
    if claimFails { throw Broken() }
    return isFree
  }
  func kept() throws -> Data? { data }
  func keep(_ data: Data) throws {
    if keepFails { throw Broken() }
    (self.data, keeps) = (data, keeps + 1)
  }
}

/// Answers for a way of observing, in the order the guide asks: both tests on the built-in camera, then on the external one.
func answers(_ way: Way, _ outcomes: Outcome...) -> [Answer] {
  let steps = CameraKind.allCases.flatMap { [Step(test: .disturbance, way: way, camera: $0), Step(test: .end, way: way, camera: $0)] }
  return zip(steps, outcomes).map { Answer(step: $0, outcome: $1) }
}
func dimRoom(_ outcomes: Outcome...) -> [Answer] {
  zip(CameraKind.allCases, outcomes).map { Answer(step: Step(test: .dimRoom, way: nil, camera: $0), outcome: $1) }
}
let briefPassed = answers(.brief, .undisturbed, .noticed, .undisturbed, .noticed)
let briefFailed = answers(.brief, .disturbed, .noticed, .undisturbed, .noticed)
