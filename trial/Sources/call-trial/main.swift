import AVFoundation
import Trial

/// This Mac as the guide sees it.
final class Mac: Desk, @unchecked Sendable {
  private let camera = Camera()
  private let keptFile: KeptFile
  private let lock = NSLock()
  private var lines: [String] = []
  private var isStopped = false
  private var signals: [DispatchSourceSignal] = []

  init(folder: String) {
    keptFile = KeptFile(folder: folder)
    signal(SIGPIPE, SIG_IGN)
    // Control-C, a closed window, and being ended or suspended all stop the guide and release the camera.
    for number in [SIGINT, SIGHUP, SIGTERM, SIGTSTP, SIGQUIT] {
      signal(number, SIG_IGN)
      let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
      source.setEventHandler { [self] in
        lock.withLock { isStopped = true }
        // If anything hangs, ending the program still makes the system release the camera.
        DispatchQueue.global().asyncAfter(deadline: .now() + 5) { _exit(1) }
      }
      source.resume()
      signals.append(source)
    }
    Thread.detachNewThread { [self] in
      while let line = readLine() { lock.withLock { lines.append(line) } }
      lock.withLock { isStopped = true }
    }
  }

  var now: Int { Int(DispatchTime.now().uptimeNanoseconds / 1_000_000) }
  // The signs only change while the main run loop turns.
  func wait() {
    let end = Date(timeIntervalSinceNow: 0.1)
    while end.timeIntervalSinceNow > 0 {
      if !RunLoop.main.run(mode: .default, before: end) { Thread.sleep(until: end) }
    }
  }
  var stopped: Bool { lock.withLock { isStopped } }

  func say(_ text: String) {
    print("\n" + text)
    fflush(stdout)
  }
  func typed() -> String? { lock.withLock { lines.isEmpty ? nil : lines.removeFirst() } }

  var permission: Permission {
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized: .given
    case .notDetermined: .notAsked
    default: .refused
    }
  }
  func askPermission() { AVCaptureDevice.requestAccess(for: .video) { _ in } }

  func cameras() -> [Listed] { camera.listed() }
  func start(_ listed: Listed) { camera.start(listed.id) }
  func stop() { camera.stop() }
  func colours() -> [Colour] { camera.colours() }
  func reads(_ sign: Sign, _ listed: Listed) -> Bool { camera.reads(sign, listed.id) }

  func claim() throws -> Bool { try keptFile.claim() }
  var keptPath: String { keptFile.file.path }
  func kept() throws -> Data? { try keptFile.read() }
  func keep(_ data: Data) throws { try keptFile.write(data) }
}

guard CommandLine.arguments.count == 2 else {
  print("Start the guide with scripts/call-trial.")
  exit(2)
}
Guide(Mac(folder: CommandLine.arguments[1])).run()
