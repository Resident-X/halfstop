import Testing

@testable import Trial

// DEC-CAMERA-OBSERVATION: both cameras, brief observation first, and continuous sharing only when brief did not pass.
@Test func stepsFollowTheFixedOrder() {
  let passed = SimulatedMac().run()
  #expect(passed.answers.map(\.step) == (briefPassed + dimRoom(.stayed, .stayed)).map(\.step))
  #expect(passed.answers.map(\.outcome) == [.undisturbed, .noticed, .undisturbed, .noticed, .stayed, .stayed])
  #expect(passed.answers[0].application == .browser && passed.answers[0].picturesArrived == true)
  #expect(passed.file?.result.option == .brief && passed.file?.result.finished == true)
  // Each finding is told as soon as its step is done.
  let told = passed.answers.map(\.finding)
  #expect(passed.said.map(\.text).filter(told.contains) == told)

  let failed = SimulatedMac()
  failed.replies["call disturbed"] = ["yes"]
  failed.run()
  let continuous = answers(.continuous, .undisturbed, .noticed, .undisturbed, .noticed)
  #expect(failed.answers.map(\.step) == (briefFailed + continuous + dimRoom(.stayed, .stayed)).map(\.step))
  #expect(failed.file?.result.option == .continuous)
}

// DEC-CAMERA-OBSERVATION: the test is a normal call in an application the owner really uses, seen on a second device.
@Test(arguments: [
  ("really use this", Reason.notReallyUsed), ("second device joined", .noSecondDevice), ("look normal", .notNormal), ("", .notInUse),
])
func nothingIsObservedUntilTheCallIsReady(question: String, reason: Reason) {
  let mac = SimulatedMac()
  mac.replies[question] = ["no"]
  mac.joinsWhenAsked = reason != .notInUse
  mac.onSay = { if $0.contains("does not count") { mac.stopped = true } }
  mac.run()
  #expect(mac.answers.map(\.reasons) == [[reason]])
  #expect(mac.openings.isEmpty)
}

// DEC-CAMERA-OBSERVATION: a call that drops while the owner answers is not observed, and the guide names the camera it needs.
@Test func callThatDropsDuringTheQuestionsIsNotObserved() {
  let mac = SimulatedMac()
  mac.onSay = {
    if $0.contains("look normal") { mac.inCall = false }
    if $0.contains("does not count") { mac.stopped = true }
  }
  mac.run()
  #expect(mac.answers.map(\.reasons) == [[.notInUse]] && mac.openings.isEmpty)
  #expect(mac.said.contains { $0.text.contains("does not count") && $0.text.contains("needs the built-in camera") })
}

// DEC-CAMERA-OBSERVATION: the trial's cameras are the built-in and one real external one.
@Test(arguments: [0, 2])
func exactlyOneRealExternalCameraIsNeeded(count: Int) {
  let mac = SimulatedMac()
  let notExternal = [
    Listed(id: "phone", kind: .builtIn, isPhone: true, transport: "ntwk"),
    Listed(id: "phone by cable", kind: .external, isPhone: true, transport: "usb "),
    Listed(id: "virtual", kind: .external, isPhone: false, transport: "virt"),
    Listed(id: "desk view", kind: .other, isPhone: false, transport: "bltn"),
  ]
  mac.listed = notExternal + [SimulatedMac.builtIn] + Array(repeating: SimulatedMac.external, count: count)
  var openedBefore: Int?
  mac.onSay = {
    guard $0.contains("external camera") && $0.contains("xactly one") else { return }
    openedBefore = mac.openings.count
    mac.listed = notExternal + [SimulatedMac.builtIn, SimulatedMac.external]
  }
  mac.run()
  #expect(openedBefore == 0)
  #expect(Set(mac.openings.map(\.camera)) == ["ID-BUILT-IN", "ID-EXTERNAL"])
}

// DEC-CAMERA-OBSERVATION: brief observation is a second of pictures every 10 seconds, watched for a minute.
@Test func briefObservationTakesShortLooksForAMinute() {
  let mac = SimulatedMac()
  mac.onSay = { if $0.contains("call disturbed") { mac.stopped = true } }
  mac.run()
  let start = mac.openings[0].from
  #expect(mac.openings.map { $0.from - start } == [0, 10_000, 20_000, 30_000, 40_000, 50_000])
  #expect(mac.openings.allSatisfy { $0.to! - $0.from == 1_300 })
  #expect(mac.saidAt("has stopped using")! - start == 60_000)
}

// DEC-CAMERA-OBSERVATION: what the owner sees is the finding. "Not sure" is no pass, and losing the camera is a disturbance.
@Test(arguments: [
  ("yes", true, false, Outcome.disturbed, []), ("yes", false, true, .disturbed, [Reason.noPictures, .cameraLost]),
  ("no", true, false, .undisturbed, []), ("no", false, false, .notCounted, [.noPictures]),
  ("no", true, true, .notCounted, [.cameraLost]), ("not sure", true, false, .notCounted, [.notSure]),
])
func disturbanceCountsOnlyWhenItWasReallySeen(reply: String, pictures: Bool, lost: Bool, outcome: Outcome, reasons: [Reason]) {
  let mac = SimulatedMac()
  mac.replies["call disturbed"] = [reply]
  // The third look is the one without pictures: any single one is enough.
  mac.firstPictureAfter = { $0 == 3 && !pictures ? .max : 300 }
  mac.onSay = { if lost, $0.contains("using the built-in camera now") { mac.inCall = false } }
  mac.run()
  #expect(mac.answers[0].outcome == outcome)
  #expect(mac.answers[0].reasons == reasons)
  #expect(mac.answers[0].picturesArrived == pictures)
  #expect(mac.answers[1].step.test == (outcome == .notCounted ? .disturbance : .end))
}

// REQ-CALL-LIGHTS-RETURN.C3: the guide's own use takes 2 seconds to clear, and never passes for the other application's.
@Test func lostCameraIsSeenOnceOwnUseHasCleared() {
  let mac = SimulatedMac(briefFailed)
  mac.onSay = { if $0.contains("using the built-in camera now") { mac.inCall = false } }
  mac.replies["Was the call disturbed"] = ["yes"]
  mac.run()
  #expect(mac.saidAt("Was the call disturbed")! - mac.openings[0].to! == 2_000)
  #expect(mac.newAnswers.first?.reasons == [.cameraLost])
}

// DEC-CAMERA-OBSERVATION: an observation has no pictures when none came for 5 seconds.
@Test(arguments: [(5_000, true), (5_100, false)])
func picturesAreGivenFiveSeconds(firstAfter: Int, arrived: Bool) {
  let mac = SimulatedMac()
  mac.firstPictureAfter = { $0 == 1 ? firstAfter : 300 }
  mac.run()
  #expect(mac.answers[0].picturesArrived == arrived)
}

// DEC-CAMERA-OBSERVATION: pictures that stop just before the minute is over are given their 5 seconds, and then missed.
@Test func picturesThatStopAtTheEndOfTheMinuteAreMissed() {
  let mac = SimulatedMac(briefFailed)
  mac.firstPictureAfter = { _ in mac.keeps == 0 && mac.now - mac.openings[0].from > 58_000 ? .max : 300 }
  mac.run()
  #expect(mac.newAnswers.first?.reasons == [.noPictures])
}

/// Starts at the test of the end of the call, on the built-in camera.
private func atTheEnd(_ way: Way) -> SimulatedMac {
  SimulatedMac((way == .brief ? [] : briefFailed) + answers(way, .undisturbed))
}
private func endAnswers(_ mac: SimulatedMac) -> [Answer] { mac.newAnswers.filter { $0.step.test == .end && $0.step.camera == .builtIn } }

// DEC-CAMERA-OBSERVATION: the end is noticed within 10 seconds of the owner saying that they left, or not at all.
@Test(arguments: [(10_000, Outcome.noticed), (10_100, .unnoticed)])
func endIsNoticedWithinTenSeconds(delay: Int, outcome: Outcome) {
  let mac = atTheEnd(.continuous)
  mac.releasesAfter = delay
  mac.run()
  let answer = endAnswers(mac).last
  #expect(answer?.outcome == outcome)
  #expect(answer?.noticedAfterSeconds == (outcome == .noticed ? 10 : nil))
  #expect(answer?.signs == (outcome == .noticed ? [.usedByAnother] : nil))
}

// DEC-CAMERA-OBSERVATION: the owner is asked to leave after 20 seconds, and the guide goes on observing while they do.
@Test func ownerIsAskedToLeaveAfterTwentySeconds() {
  let mac = atTheEnd(.continuous)
  mac.onSay = { if $0.contains("has stopped using") { mac.stopped = true } }
  mac.run()
  #expect(mac.saidAt("still in the call?")! - mac.openings[0].from == 20_000)
  #expect(mac.openings.count == 1)
  #expect(mac.openings[0].to! - mac.leftAt == 10_000)
}

// REQ-CALL-LIGHTS-RETURN.C3: between two looks "running at all" tells the end even when the other sign is blind.
@Test func cameraOffBetweenLooksShowsTheEnd() {
  let mac = atTheEnd(.brief)
  mac.sign = { $0 == .usedByAnother ? true : nil }
  mac.run()
  #expect(endAnswers(mac).map(\.outcome) == [.noticed])
  #expect(endAnswers(mac).last?.signs == [.running])
}

// DEC-CAMERA-OBSERVATION: a sign that was wrong before the owner left, or takes the end back, has not noticed it.
@Test(arguments: [true, false])
func unreliableSignDoesNotCount(early: Bool) {
  let mac = atTheEnd(.continuous)
  mac.sign = { sign in
    guard sign == .usedByAnother, let from = mac.openings.last?.from else { return nil }
    if early, mac.now == from + 3_000 { return false }
    return early ? nil : mac.now < mac.leftAt + 2_000 || mac.now >= mac.leftAt + 9_000
  }
  mac.run()
  #expect(endAnswers(mac).map(\.outcome) == [.unnoticed])
}

// DEC-CAMERA-OBSERVATION: the end is only tested when the other application lets go of the camera, for which it has 5 seconds.
@Test(arguments: [(15_000, [Reason]()), (15_100, [.notReleased])])
func otherApplicationHasFiveSecondsToRelease(delay: Int, reasons: [Reason]) {
  let mac = atTheEnd(.continuous)
  mac.sign = { $0 == .running && mac.leftAt > 0 ? mac.othersUse : nil }
  mac.releasesAfter = delay
  mac.run()
  #expect(endAnswers(mac).first?.reasons == reasons)
  #expect(endAnswers(mac).first?.outcome == (reasons.isEmpty ? .unnoticed : .notCounted))
}

// DEC-CAMERA-OBSERVATION: the end is tested from a running call, with pictures until the owner is asked to leave.
@Test func endTestThatStartedWrongIsRepeated() {
  let gone = atTheEnd(.brief)
  gone.replies["still in the call?"] = ["no"]
  gone.run()
  #expect(endAnswers(gone).map(\.outcome) == [.notCounted, .noticed])
  #expect(endAnswers(gone)[0].reasons == [.leftEarly])

  // The third look starts just as the owner is asked whether they are still in the call.
  for look in [2, 3] {
    let blind = atTheEnd(.brief)
    blind.firstPictureAfter = { $0 == look ? .max : 300 }
    blind.run()
    #expect(endAnswers(blind).map(\.reasons) == [[.noPictures], []])
  }
  let stalled = atTheEnd(.continuous)
  stalled.firstPictureAfter = { _ in stalled.keeps == 0 && stalled.saidAt("still in the call?") != nil ? .max : 300 }
  stalled.run()
  #expect(endAnswers(stalled).map(\.reasons) == [[.noPictures], []])

  let notJoined = atTheEnd(.brief)
  notJoined.joinsWhenAsked = false
  notJoined.onSay = { if $0.contains("does not count") { notJoined.joinsWhenAsked = true } }
  notJoined.run()
  #expect(endAnswers(notJoined)[0].reasons == [.notInUse])
  #expect(notJoined.openings[0].from > notJoined.saidAt("does not count")!)

  // Once the owner is asked to leave, missing pictures no longer matter.
  let late = atTheEnd(.continuous)
  late.firstPictureAfter = { _ in late.leftAt > 0 && late.keeps == 0 ? .max : 300 }
  late.run()
  #expect(endAnswers(late).map(\.outcome) == [.noticed])
}

// DEC-CAMERA-OBSERVATION: the colour is kept as it was, at its greatest difference, and averaged over the 15th second.
@Test func dimRoomColourIsMeasuredBeforeAtItsGreatestAndSettled() {
  let (white, red, pink, other) = (
    Colour(red: 0.5, green: 0.5, blue: 0.5), Colour(red: 0.9, green: 0.1, blue: 0.1), Colour(red: 0.6, green: 0.4, blue: 0.4),
    Colour(red: 0.5, green: 0.5, blue: 0.6)
  )
  let mac = SimulatedMac(briefPassed)
  mac.colour = { now in
    // The first picture is a full second old when the owner is asked, so it is not part of the second before.
    if now == mac.openings[0].from + 300 { return red }
    guard let asked = mac.saidAt("Change the light"), now > asked, let changed = mac.saidAt("Keep watching") else { return white }
    // The settled second opens with one red picture, so an average over less or more than that second shows.
    if now <= changed + 3_000 || now == changed + 14_100 { return red }
    return now > changed + 14_100 && now <= changed + 15_000 ? pink : other
  }
  mac.replies["new colour in the picture"] = ["faded"]
  mac.run()
  let answer = mac.answers.first { $0.step.test == .dimRoom }
  #expect(answer?.outcome == .faded)
  #expect(answer?.before == white && answer?.greatestDifference == red)
  #expect(abs((answer?.settled?.red ?? 0) - 0.63) < 0.001 && abs((answer?.settled?.green ?? 0) - 0.37) < 0.001)
  #expect(mac.openings[0].to! - mac.saidAt("Keep watching")! == 15_000)
  #expect(mac.said.contains { $0.text.contains("Photo Booth") })
}

// DEC-CAMERA-OBSERVATION: the dim room is judged on the tested camera, with pictures, by an owner who is sure.
@Test func dimRoomTryThatShowsNothingIsRepeated() {
  let unsure = SimulatedMac(briefPassed)
  unsure.replies["new colour in the picture"] = ["not sure"]
  #expect(unsure.run().newAnswers.map(\.reasons) == [[.notSure], [], []])

  let blind = SimulatedMac(briefPassed)
  blind.firstPictureAfter = { $0 == 1 ? .max : 300 }
  #expect(blind.run().newAnswers.map(\.reasons) == [[.noPictures], [], []])

  // No picture in the settled second. The guide says once that it has stopped using the camera.
  let gap = SimulatedMac(briefPassed)
  gap.firstPictureAfter = { _ in gap.keeps == 0 && gap.saidAt("Keep watching").map { gap.now > $0 + 14_000 } == true ? .max : 300 }
  #expect(gap.run().newAnswers.map(\.reasons) == [[.noPictures], [], []])
  #expect(gap.said.filter { $0.text.contains("has stopped using") }.count == gap.openings.count)

  let notChosen = SimulatedMac(briefPassed)
  notChosen.joinsWhenAsked = false
  notChosen.run()
  #expect(notChosen.newAnswers.first?.reasons == [.notInUse])
  #expect(notChosen.openings.isEmpty)
}
