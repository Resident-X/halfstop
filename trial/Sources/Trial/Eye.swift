/// Thrown when a step that needs pictures gets none.
struct NoPictures: Error {}

/// The guide's own use of a camera, and what the signs say meanwhile. `turn` is called every tenth of a second.
final class Eye {
  private let desk: Desk
  private var camera: Listed?
  private var way = Way.continuous
  private var isOpen = false
  private var openedAt = 0
  private var latest = 0
  private var firstPicture: Int?  // of this opening
  /// The camera is open and its last turn brought no picture. This ends with a picture, or with `NoPictures`.
  private(set) var owesPicture = false
  private var releasedAt = -Limits.ownRelease
  private(set) var pictures: [(at: Int, colour: Colour)] = []

  /// Until this is off, an observation without pictures ends the step.
  var picturesNeeded = true
  /// No look starts from this time on, and what a sign reports after it comes too late.
  var until = Int.max
  private var endedSince: [Sign: Int] = [:]
  private var early: Set<Sign> = []
  private var leaving = false

  init(_ desk: Desk) { self.desk = desk }

  var isLooking: Bool { camera != nil }

  func look(at camera: Listed, _ way: Way) {
    (self.camera, self.way, picturesNeeded, leaving, until) = (camera, way, true, false, .max)
    (pictures, endedSince, early) = ([], [:], [])
    open()
  }

  func release() {
    close()
    camera = nil
  }

  /// The owner is asked to leave: from here on a sign may report the end, unless it already has.
  func expectEnd() { (leaving, picturesNeeded) = (true, false) }

  /// The signs that reported the end in time and did not take it back, with the time of the first.
  var noticed: (signs: [Sign], at: Int)? {
    let signs = Sign.allCases.filter { endedSince[$0] != nil && !early.contains($0) }
    return signs.compactMap { endedSince[$0] }.min().map { (signs, $0) }
  }

  /// "Running at all" includes the guide's own use, so it says something only once that has cleared.
  func mayReadRunning() -> Bool { !isOpen && desk.now - releasedAt >= Limits.ownRelease }

  func turn() throws {
    guard let camera else { return }
    let now = desk.now
    var missing = false
    if isOpen {
      let new = desk.colours()
      owesPicture = new.isEmpty
      if !new.isEmpty {
        latest = now
        firstPicture = firstPicture ?? now
        pictures += new.map { (now, $0) }
      }
      missing = now - latest >= Limits.noPicture
      if way == .brief, missing || firstPicture.map({ now - $0 >= Limits.glance }) == true { close() }
    } else if now - openedAt >= Limits.every, now < until {
      open()
    }
    for sign in Sign.allCases where now <= until && (sign == .usedByAnother || mayReadRunning()) {
      let ended = !desk.reads(sign, camera)
      endedSince[sign] = ended ? endedSince[sign] ?? now : nil
      if ended, !leaving { early.insert(sign) }
    }
    if missing, picturesNeeded { throw NoPictures() }
  }

  private func open() {
    guard let camera else { return }
    (isOpen, openedAt, latest, firstPicture, owesPicture) = (true, desk.now, desk.now, nil, true)
    desk.start(camera)
  }

  private func close() {
    guard isOpen else { return }
    desk.stop()
    (isOpen, releasedAt, owesPicture) = (false, desk.now, false)
  }
}
