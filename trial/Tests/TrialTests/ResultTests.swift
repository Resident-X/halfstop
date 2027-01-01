import Foundation
import Testing

@testable import Trial
@testable import call_trial

// DEC-CAMERA-OBSERVATION: the rule that was fixed before the test, and no option while an answer it needs is missing.
@Test func optionFollowsTheRuleFixedBeforehand() {
  func result(_ answers: [Answer]) -> Result { Findings(answers: answers).result }
  let continuousPassed = answers(.continuous, .undisturbed, .noticed, .undisturbed, .noticed)
  #expect(result(briefPassed).option == .brief)
  #expect(result(briefFailed + continuousPassed).option == .continuous)
  for position in 0..<4 {
    // Any one answer missing: no option. Any one that is not good: the way does not pass.
    var missing = briefPassed
    missing.remove(at: position)
    #expect(result(missing).option == nil && !result(missing).finished && result(missing).nextStep == briefPassed[position].step.title)
    for outcome in position % 2 == 0 ? [Outcome.disturbed, .notShown] : [.unnoticed, .notShown] {
      var (brief, continuous) = (briefPassed, continuousPassed)
      brief[position].outcome = outcome
      #expect(result(brief).option == nil)
      #expect(result(brief + continuousPassed).option == .continuous)
      continuous[position].outcome = outcome
      #expect(result(briefFailed + continuous).option == .calibrateOnly)
    }
  }
  #expect(result(briefFailed + answers(.continuous, .disturbed, .noticed)).option == nil)
}

// DEC-CAMERA-OBSERVATION: the dim room finishes the trial and is reported beside the option, which it never changes.
@Test func dimRoomIsReportedBesideTheOption() {
  let waiting = Findings(answers: briefPassed + dimRoom(.stayed)).result
  #expect(waiting.option == .brief && !waiting.finished)
  #expect(waiting.text.contains("Not finished.") && waiting.text.contains("dim room with the external camera"))

  let good = Findings(answers: briefPassed + dimRoom(.stayed, .stayed)).result
  #expect(good.finished && good.nextStep == nil && !good.text.contains("reconsidered"))
  for outcome in [Outcome.faded, .notShown] {
    let bad = Findings(answers: briefPassed + dimRoom(.stayed, outcome)).result
    #expect(bad.finished && bad.option == .brief)
    #expect(bad.findings.last?.contains("With the external camera") == true && bad.findings.last?.contains("reconsidered") == true)
  }
}

// DEC-CAMERA-OBSERVATION: every kind of step that fails twice in a row can be given up, which is never a pass.
@Test(arguments: [
  ([Answer](), "call disturbed", "not sure", Reason.notSure), (answers(.brief, .undisturbed), "still in the call?", "no", .leftEarly),
  (briefPassed, "new colour in the picture", "not sure", .notSure),
])
func stepThatKeepsFailingCanBeGivenUp(before: [Answer], question: String, reply: String, reason: Reason) throws {
  let mac = SimulatedMac(before)
  mac.replies = [question: [reply, reply, reply], "give it up": ["try again", "give up"]]
  var triesWhenOffered: [Int] = []
  mac.onSay = { if $0.contains("give it up") { triesWhenOffered.append(mac.answers.count - before.count) } }
  mac.run()
  #expect(triesWhenOffered == [2, 3])
  let tried = mac.newAnswers
  #expect(tried.prefix(4).map(\.outcome) == [.notCounted, .notCounted, .notCounted, .notShown])
  let givenUp = try #require(tried.dropFirst(3).first)
  #expect(givenUp.reasons == [reason])
  #expect(mac.file?.result.findings.contains(givenUp.finding) == true && givenUp.finding.contains("could not be shown"))
  if before.count < 4 { #expect(mac.file?.result.option == .continuous) }
  // Without an answer about disturbance, the end of the call is not tested for that way and camera.
  #expect(mac.answers.contains { $0.step == Step(test: .end, way: .brief, camera: .builtIn) } == !before.isEmpty)
}

// DEC-CAMERA-OBSERVATION: the kept file alone says how the trial stands after every answer, and a later run goes on from it.
@Test func answersAndResultAreKeptAndResumed() throws {
  let first = SimulatedMac()
  first.replies["call disturbed"] = ["not sure"]
  first.onSay = { _ in
    guard let file = first.file else { return }
    #expect(file.result == Findings(answers: file.answers).result)
    if file.answers.count == 2 { first.stopped = true }
  }
  first.run()
  #expect(first.keeps == 2 && first.file?.result.nextStep?.contains("leaving a call") == true)

  let second = SimulatedMac()
  second.data = first.data
  second.run()
  #expect(second.answers.map(\.step.test) == [.disturbance, .disturbance, .end, .disturbance, .end, .dimRoom, .dimRoom])
  #expect(second.file?.result.finished == true)

  for (sure, count) in [("no", 7), ("yes", 6)] {
    let again = SimulatedMac()
    again.data = second.data
    again.replies = ["start again from the beginning": ["start again"], "Are you sure?": [sure]]
    #expect(again.run().answers.count == count)
  }
}

// DEC-CAMERA-OBSERVATION: what was typed before a question is no answer to it, and a word that is no answer is asked again.
@Test func onlyAnAnswerToTheQuestionCounts() {
  let mac = SimulatedMac(answers(.brief, .undisturbed))
  mac.replies["still in the call?"] = ["perhaps", " YES "]
  mac.onSay = { if $0.contains("Stay in the call") { mac.lines = ["no", ""] } }
  mac.replies["not one of the answers"] = ["Yes"]
  mac.run()
  #expect(mac.answers[1].outcome == .noticed)
  #expect(mac.saidAt("not one of the answers") != nil)
}

// DEC-CAMERA-OBSERVATION: two guides would disturb each other's test, so the second leaves everything alone.
@Test func secondGuideStopsAndChangesNothing() {
  let mac = SimulatedMac(briefPassed)
  mac.isFree = false
  mac.run()
  #expect(mac.said.count == 1 && mac.said[0].text.contains("already running"))
  #expect(mac.keeps == 0 && mac.openings.isEmpty)
}

// DEC-CAMERA-OBSERVATION: the kept answers are what the trial is for, so a guide that cannot keep them says so and stops.
@Test func guideThatCannotKeepAnswersStops() {
  let locked = SimulatedMac()
  locked.claimFails = true
  locked.run()
  #expect(locked.said.count == 1 && locked.said[0].text.contains("cannot write") && locked.openings.isEmpty)

  let full = SimulatedMac()
  full.keepFails = true
  full.run()
  #expect(full.said.last!.text.contains("could not be kept") && full.said.last!.text.contains("the kept file"))
  // Only the six looks of the first step were taken.
  #expect(full.openings.count == 6 && !full.isOpen && full.data == nil)
}

// DEC-CAMERA-OBSERVATION: a guide that has ended, however it ended, no longer keeps the next one out.
@Test func lockEndsWithTheGuideThatHeldIt() throws {
  let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: folder) }
  var first: KeptFile? = KeptFile(folder: folder.path)
  #expect(try first?.claim() == true)
  #expect(try !KeptFile(folder: folder.path).claim())
  // The system closes an ended program's files. Nothing else is done here to free the lock.
  first = nil
  let next = KeptFile(folder: folder.path)
  #expect(try next.claim())
  #expect(try next.read() == nil)
  try next.write(Data("kept".utf8))
  #expect(try next.read() == Data("kept".utf8))
  // A lock file that cannot be made is not another guide.
  #expect(throws: (any Error).self) { try KeptFile(folder: folder.path + "/missing").claim() }
}
