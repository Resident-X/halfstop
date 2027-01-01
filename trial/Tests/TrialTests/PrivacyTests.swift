import Foundation
import Testing

@testable import Trial

// OBL-CAMERA-PRIVACY.C3: the camera is asked for before the first call, with the reason, and never used without permission.
@Test func permissionIsExplainedFirstAndNeeded() {
  let given = SimulatedMac()
  given.permission = .notAsked
  given.run()
  let explained = given.saidWhenAsked.last ?? ""
  #expect(explained.contains("needs to use your camera") && explained.contains("Terminal") && explained.contains("take it back"))
  #expect(!given.saidWhenAsked.contains { $0.contains("Join a call") } && given.saidAt("Join a call") != nil)

  for permission in [Permission.notAsked, .refused] {
    let refused = SimulatedMac(briefFailed)
    let before = refused.data
    (refused.permission, refused.permissionAfterAsking) = (permission, .refused)
    refused.replies["start again from the beginning"] = ["start again"]
    refused.run()
    #expect(refused.said.last!.text.contains("Switch Terminal on."))
    #expect(refused.openings.isEmpty && refused.data == before)
  }
}

// OBL-CAMERA-PRIVACY.C3: the camera is used only in a step the owner started, which says so, and is free after each step.
@Test func cameraIsUsedOnlyInsideAnnouncedSteps() {
  let mac = SimulatedMac()
  mac.onSay = { text in
    if text.contains("Next: ") || text.contains("Finished.") || text.contains("has stopped using") { #expect(!mac.isOpen) }
  }
  mac.run()
  for opening in mac.openings {
    let last = mac.said.last { $0.at <= opening.from && ($0.text.contains("is using the") || $0.text.contains("has stopped using")) }
    #expect(last?.text.contains("is using the \(opening.camera == "ID-BUILT-IN" ? "built-in" : "external") camera now") == true)
  }
}

// OBL-CAMERA-PRIVACY.C3: stopping at any moment frees the camera and leaves the step unanswered.
@Test(arguments: ["Watch the call", "call disturbed", "Stay in the call", "Leave the call now", "Thank you", "Change the light"])
func stoppingReleasesTheCamera(moment: String) {
  let mac = SimulatedMac()
  var kept = 0
  mac.onSay = {
    guard $0.contains(moment) else { return }
    (mac.stopped, kept) = (true, mac.keeps)
  }
  mac.run()
  #expect(!mac.openings.isEmpty && !mac.isOpen)
  #expect(mac.keeps == kept && mac.said.last!.text.contains("Stopped. The guide is not using the camera."))
}

// OBL-CAMERA-PRIVACY.C1: the kept file holds words from fixed lists, numbers and the result, and nothing about the devices.
@Test func keptFileHoldsOnlyWhatIsAllowed() throws {
  let mac = SimulatedMac()
  mac.replies = ["call disturbed": ["not sure", "yes"], "new colour in the picture": ["not sure", "not sure", "faded"]]
  mac.run()
  let data = try #require(mac.data)
  #expect(!String(decoding: data, as: UTF8.self).contains("ID-"))
  let file = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
  #expect(Set(file.keys) == ["answers", "result"])
  let allowed: Set = [
    "step", "outcome", "reasons", "application", "picturesArrived", "signs", "noticedAfterSeconds", "before",
    "greatestDifference", "settled",
  ]
  for answer in try #require(file["answers"] as? [[String: Any]]) { #expect(Set(answer.keys).isSubset(of: allowed)) }
}

// DEC-CAMERA-OBSERVATION: answers that cannot be read are the owner's only record, so they are never overwritten.
@Test func unreadableAnswersAreLeftAlone() {
  let mac = SimulatedMac()
  mac.data = Data("{ not ours".utf8)
  mac.run()
  #expect(mac.data == Data("{ not ours".utf8) && mac.keeps == 0 && mac.openings.isEmpty)
  #expect(mac.said.count == 1 && mac.said[0].text.contains("the kept file"))
}

// REQ-CALL-UNDISTURBED.C4, OBL-CAMERA-PRIVACY.C2: the real camera source changes no setting, and has no way to keep or send a picture.
@Test func cameraSourceTouchesNoSettingAndKeepsNoPicture() throws {
  let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../Sources/call-trial/Camera.swift")
  let text = try String(contentsOf: source, encoding: .utf8)
  #expect(text.contains("AVCaptureSession"))
  for word in [
    "lockForConfiguration", "activeFormat", "activeVideo", "sessionPreset", "exposureMode", "whiteBalanceMode", "focusMode",
    "videoSettings", "AVCapturePhotoOutput", "AVCaptureMovieFileOutput", "AVCaptureVideoPreviewLayer", "AVAssetWriter", "FileManager",
    "write", "URLSession", "print(", "Logger",
  ] { #expect(!text.contains(word), "\(word)") }
}

// DEC-CAMERA-OBSERVATION: the owner reads each text once, during a call, so every sentence is short.
@Test func everySentenceIsShort() {
  let mac = SimulatedMac()
  mac.permission = .notAsked
  mac.replies = ["call disturbed": ["not sure", "not sure"], "still in the call?": ["no", "yes", "no", "no"]]
  mac.run()
  for line in mac.said.flatMap({ $0.text.replacing("\n", with: ". ").split(separator: ". ") }) {
    #expect(line.split(separator: " ").count < 25, "\(line)")
  }
}
