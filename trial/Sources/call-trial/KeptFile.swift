import Foundation

/// The kept answers, and the lock that lets only one guide run. The system drops the lock when the guide ends, however it ends.
final class KeptFile {
  let file: URL
  private let lockPath: String
  private var lock: Int32 = -1

  init(folder: String) {
    file = URL(fileURLWithPath: folder).appendingPathComponent("halfstop-call-trial.json")
    lockPath = file.deletingPathExtension().appendingPathExtension("lock").path
  }

  deinit { if lock >= 0 { close(lock) } }

  /// False when another guide holds the lock. Any other trouble with the lock file is an error.
  func claim() throws -> Bool {
    lock = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    if lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 { return true }
    guard lock >= 0, errno == EWOULDBLOCK else { throw CocoaError(.fileWriteUnknown) }
    return false
  }

  func read() throws -> Data? {
    do { return try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { return nil }
  }

  func write(_ data: Data) throws { try data.write(to: file, options: .atomic) }
}
