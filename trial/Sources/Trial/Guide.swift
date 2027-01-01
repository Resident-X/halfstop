import Foundation

enum YesNo: String, CaseIterable { case yes, no }
enum Seen: String, CaseIterable { case yes, no, notSure = "not sure" }
enum Colours: String, CaseIterable { case stayed, faded, notSure = "not sure" }
enum Retry: String, CaseIterable { case tryAgain = "try again", giveUp = "give up" }
enum Resume: String, CaseIterable { case keep, startAgain = "start again" }

/// Leads the owner through the trial, one step at a time.
public final class Guide {
  private struct Stopped: Error {}
  private struct Kept: Codable {
    var answers: [Answer]
    var result: Result
  }

  private let desk: Desk
  private let eye: Eye
  private var findings = Findings()

  public init(_ desk: Desk) { (self.desk, eye) = (desk, Eye(desk)) }

  public func run() {
    do {
      guard try desk.claim() else {
        return desk.say("The guide is already running in another window. Go on there, or close it first.")
      }
    } catch {
      return desk.say("The guide cannot write to the folder where it keeps your answers, so it stops here.\nThe file is:\n\(desk.keptPath)")
    }
    do {
      if let data = try desk.kept() { findings.answers = try JSONDecoder().decode(Kept.self, from: data).answers }
    } catch {
      return desk.say(
        "Your kept answers cannot be read, so nothing was changed.\nThey are in this file:\n\(desk.keptPath)\n"
          + "Move that file away to start from the beginning.")
    }
    do {
      try lead()
    } catch is Stopped {
      desk.say("Stopped. The guide is not using the camera. Your answers are kept.\nStart the guide again to go on.\n\n" + findings.result.text)
    } catch {
      desk.say("Your last answer could not be kept, so the guide has stopped. It is not using the camera.\nThe file is:\n\(desk.keptPath)")
    }
  }

  private func lead() throws {
    desk.say(
      "This guide finds out whether looking at your camera disturbs a video call.\n"
        + "You need three things:\n- a second device that can join a call, such as a phone\n- one external camera\n- a light whose colour you can change\n"
        + "Press Control and C at any time to stop. Your answers are kept.")
    var startAgain = false
    if !findings.answers.isEmpty {
      desk.say("You have answers from before.\n\n" + findings.result.text)
      startAgain = try choose("Do you want to keep them, or start again from the beginning?", Resume.self) == .startAgain
      if startAgain { startAgain = try yes("Starting again deletes the answers you have given. Are you sure?") }
    }
    if startAgain || findings.next != nil {
      guard try mayUseCamera() else { return }
      if startAgain {
        findings = Findings()
        try keep()
      }
      while let step = findings.next { try carryOut(step) }
      desk.say(findings.result.text)
    }
    desk.say(
      "Your answers are kept on this Mac. That was everything.\n"
        + "To take the camera permission back, open System Settings, Privacy & Security, Camera. Switch Terminal off there.")
  }

  private func mayUseCamera() throws -> Bool {
    if desk.permission == .notAsked {
      try pressReturn(
        "The guide needs to use your camera, only during the steps that you start.\n"
          + "It measures colour and whether pictures arrive. It shows, keeps and sends no picture.\n"
          + "The permission goes to the application you are typing in. Use Apple's Terminal, because others may not be able to ask.\n"
          + "You can take it back later in System Settings, Privacy & Security, Camera.\n"
          + "macOS asks you next. Choose to allow it.")
      desk.askPermission()
      while desk.permission == .notAsked { try pause() }
    }
    if desk.permission == .given { return true }
    desk.say(
      "The guide may not use the camera, so it stops here. Your answers are kept.\n"
        + "Open System Settings, then Privacy & Security, then Camera.\nSwitch Terminal on.\n"
        + "Quit Terminal and open it again.\nStart the guide again.")
    return false
  }

  // MARK: One step

  /// The one way through every kind of step: try it, keep how it came out, and offer a way out when it keeps failing.
  private func carryOut(_ step: Step) throws {
    let tries = findings.uncounted(step)
    if tries.count >= Limits.tries {
      let answer = try choose(
        "\(tries.count) tries of this step in a row did not count.\nYou can try again or give it up.\n"
          + "Giving up is kept as \"could not be shown\". It never counts as good.", Retry.self)
      if answer == .giveUp {
        var reasons: [Reason] = []
        for reason in tries.flatMap(\.reasons) where !reasons.contains(reason) { reasons.append(reason) }
        let given = Answer(step: step, outcome: .notShown, reasons: reasons)
        try keep(given)
        return desk.say(given.finding)
      }
    }
    defer { eye.release() }
    desk.say("Next: \(step.title).")
    let camera = try find(step.camera)
    var answer: Answer
    do {
      switch step.test {
      case .disturbance: answer = try disturbance(step, camera)
      case .end: answer = try end(step, camera)
      case .dimRoom: answer = try dimRoom(step, camera)
      }
    } catch is NoPictures {
      release()
      answer = Answer(step: step, outcome: .notCounted, reasons: [.noPictures], picturesArrived: false)
    }
    try keep(answer)
    guard answer.outcome == .notCounted else { return desk.say(answer.finding) }
    var lines = ["This try does not count."] + answer.reasons.map(\.rawValue)
    if answer.reasons.contains(.notReleased) { lines.append("Close the call page, or quit that application.") }
    if answer.reasons.contains(.notInUse) {
      lines.append("This step needs the \(step.camera.rawValue) camera. Check which camera is chosen in the other application.")
    }
    desk.say(lines.joined(separator: "\n"))
  }

  private func disturbance(_ step: Step, _ camera: Listed) throws -> Answer {
    func notCounted(_ reason: Reason) -> Answer { Answer(step: step, outcome: .notCounted, reasons: [reason]) }
    try pressReturn(
      "Join a call in an application that you really use.\nChoose the \(step.camera.rawValue) camera in it.\n"
        + "Join the same call from a second device.")
    guard try inUse(camera) else { return notCounted(.notInUse) }
    let application = try choose(
      "Where is the call?\nBrowser means a page in a web browser. Application means any other application than FaceTime.",
      CallApplication.self)
    guard try yes("Do you really use this for your calls?") else { return notCounted(.notReallyUsed) }
    guard try yes("Has the second device joined the call?") else { return notCounted(.noSecondDevice) }
    guard try yes("Does the call look normal on both screens?") else { return notCounted(.notNormal) }
    guard try inUse(camera) else { return notCounted(.notInUse) }

    var pictures = true
    look(at: camera, step, "Watch the call on both screens for \(Limits.watch / 1000) seconds.")
    eye.until = desk.now + Limits.watch
    do {
      try wait(until: eye.until)
      try finishLook()
    } catch is NoPictures { pictures = false }
    release()
    let lost = try !inUse(camera)
    let seen = try choose(
      "Was the call disturbed, on the second device or on your own screen?\n"
        + "For example, it froze, went dark, flickered or lost the picture.\n"
        + "Something you did yourself, such as ending the call, is not a disturbance.", Seen.self)
    let reasons = (pictures ? [] : [Reason.noPictures]) + (lost ? [.cameraLost] : []) + (seen == .notSure ? [.notSure] : [])
    let outcome: Outcome = seen == .yes ? .disturbed : reasons.isEmpty ? .undisturbed : .notCounted
    return Answer(step: step, outcome: outcome, reasons: reasons, application: application, picturesArrived: pictures)
  }

  private func end(_ step: Step, _ camera: Listed) throws -> Answer {
    try pressReturn(
      "This step tests whether the end of a call is noticed.\nJoin a call, or stay in the one you are in.\n"
        + "Check that it uses the \(step.camera.rawValue) camera. Do not leave until you are asked to.")
    guard try inUse(camera) else { return Answer(step: step, outcome: .notCounted, reasons: [.notInUse]) }
    look(at: camera, step, "Stay in the call for \(Limits.beforeLeaving / 1000) seconds.")
    try wait(until: desk.now + Limits.beforeLeaving)
    let inCall = try yes("Are you still in the call?")
    try finishLook()
    guard inCall else {
      release()
      return Answer(step: step, outcome: .notCounted, reasons: [.leftEarly], picturesArrived: true)
    }
    eye.expectEnd()
    try pressReturn(
      "Leave the call now.\nIf its window still shows your camera, close that too.", then: "Press Return as soon as you have left.")
    let left = desk.now
    eye.until = left + Limits.notice
    desk.say("Thank you. Wait for \((Limits.notice + Limits.release) / 1000) seconds.")
    try wait(until: eye.until)
    release()
    let released = desk.now
    while desk.reads(.running, camera) {
      guard desk.now - released < Limits.release else {
        return Answer(step: step, outcome: .notCounted, reasons: [.notReleased], picturesArrived: true)
      }
      try pause()
    }
    guard let noticed = eye.noticed else { return Answer(step: step, outcome: .unnoticed, picturesArrived: true) }
    return Answer(
      step: step, outcome: .noticed, picturesArrived: true, signs: noticed.signs,
      noticedAfterSeconds: Double(max(0, noticed.at - left)) / 1000)
  }

  private func dimRoom(_ step: Step, _ camera: Listed) throws -> Answer {
    try pressReturn(
      "You need no call for this step.\nMake the room dim.\nSwitch on one light whose colour you can change.\n"
        + "Open Photo Booth. This guide shows no picture itself.\n"
        + "Choose the \(step.camera.rawValue) camera in Photo Booth's Camera menu.\nCheck that you can see yourself.")
    guard try inUse(camera) else { return Answer(step: step, outcome: .notCounted, reasons: [.notInUse]) }
    look(at: camera, step, "Keep the light as it is for a moment.")
    while eye.pictures.first.map({ desk.now - $0.at < Limits.average }) ?? true { try pause() }
    let asked = desk.now
    try pressReturn(
      "Watch your face in Photo Booth.\nChange the light to a clearly different colour.",
      then: "Press Return as soon as you have changed it.")
    let changed = desk.now
    desk.say("Keep watching the picture for \(Limits.settled / 1000) seconds. Do not change the light again.")
    try wait(until: changed + Limits.settled)
    release()
    guard let colours = Guide.colours(eye.pictures, asked: asked, changed: changed) else { throw NoPictures() }
    let seen = try choose(
      "What happened to the new colour in the picture?\n"
        + "Choose stayed if it stayed visible. Choose faded if it faded as the camera adjusted.", Colours.self)
    let outcome: Outcome = seen == .stayed ? .stayed : seen == .faded ? .faded : .notCounted
    return Answer(
      step: step, outcome: outcome, reasons: seen == .notSure ? [.notSure] : [], picturesArrived: true,
      before: colours.before, greatestDifference: colours.greatest, settled: colours.settled)
  }

  /// The average over the second before the owner was asked, the second that differs most from it, and the settled second.
  static func colours(_ pictures: [(at: Int, colour: Colour)], asked: Int, changed: Int)
    -> (before: Colour, greatest: Colour, settled: Colour)?
  {
    let end = changed + Limits.settled
    let seconds = Dictionary(grouping: pictures.filter { $0.at > asked && $0.at <= end }) { (end - $0.at) / Limits.average }
      .compactMapValues { Colour.average($0.map(\.colour)) }
    guard let before = Colour.average(pictures.filter { $0.at > asked - Limits.average && $0.at <= asked }.map(\.colour)),
      let settled = seconds[0],
      let greatest = seconds.values.max(by: { $0.difference(from: before) < $1.difference(from: before) })
    else { return nil }
    return (before, greatest, settled)
  }

  // MARK: The camera

  private func find(_ wanted: CameraKind) throws -> Listed {
    while true {
      let listed = desk.cameras()
      let external = listed.filter { $0.isOf(.external) }
      if let builtIn = listed.first(where: { $0.isOf(.builtIn) }) {
        if external.count == 1 { return wanted == .builtIn ? builtIn : external[0] }
        try pressReturn(
          external.isEmpty
            ? "No external camera is connected.\nConnect exactly one."
            : "More than one external camera is connected.\nLeave exactly one connected.")
      } else {
        try pressReturn("The built-in camera cannot be found.\nOpen the lid of your Mac.")
      }
    }
  }

  private func look(at camera: Listed, _ step: Step, _ request: String) {
    let how = step.way == .brief ? ", for about a second every \(Limits.every / 1000) seconds" : ", all the time"
    desk.say("The guide is using the \(step.camera.rawValue) camera now\(how).\n\(request)")
    eye.look(at: camera, step.way ?? .continuous)
  }

  /// Before pictures stop being needed, a look that is still open gets its picture, or ends the step without one.
  private func finishLook() throws { while eye.owesPicture { try pause() } }

  private func release() {
    guard eye.isLooking else { return }
    eye.release()
    desk.say("The guide has stopped using the camera.")
  }

  /// Whether another application is using the camera. It is only read once the guide's own use has cleared.
  private func inUse(_ camera: Listed) throws -> Bool {
    while !eye.mayReadRunning() { try pause() }
    return desk.reads(.running, camera)
  }

  // MARK: Time and answers

  private func pause() throws {
    desk.wait()
    if desk.stopped { throw Stopped() }
    try eye.turn()
  }

  private func wait(until end: Int) throws { while desk.now < end { try pause() } }

  /// Anything typed before the question is not an answer to it.
  private func ask(_ question: String) throws -> String {
    while desk.typed() != nil {}
    desk.say(question)
    while true {
      try pause()
      if let line = desk.typed() { return line.trimmingCharacters(in: .whitespaces).lowercased() }
    }
  }

  private func pressReturn(_ request: String, then: String = "Press Return when you are ready.") throws {
    _ = try ask(request + "\n" + then)
  }

  private func yes(_ question: String) throws -> Bool { try choose(question, YesNo.self) == .yes }

  private func choose<Choice: RawRepresentable & CaseIterable>(_ question: String, _: Choice.Type) throws -> Choice
  where Choice.RawValue == String {
    let words = Choice.allCases.map(\.rawValue)
    let request = "Type \(words.dropLast().joined(separator: ", ")) or \(words.last ?? ""). Then press Return."
    var line = try ask(question + "\n" + request)
    while true {
      if let choice = Choice(rawValue: line) { return choice }
      line = try ask("That was not one of the answers.\n" + request)
    }
  }

  private func keep(_ answer: Answer) throws {
    findings.answers.append(answer)
    try keep()
  }

  private func keep() throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try desk.keep(encoder.encode(Kept(answers: findings.answers, result: findings.result)))
  }
}
