import Foundation
import Synchronization

typealias VideoLeases = FileLeases
typealias VideoLease = FileLease

/// The cached files in use, such as a video playing or the files being shared, which trimming must leave alone.
nonisolated final class FileLeases: Sendable {
  private let counts = Mutex<[OriginalKey: Int]>([:])

  /// Keeps `key`'s file until the lease ends.
  func hold(_ key: OriginalKey) -> FileLease {
    counts.withLock { $0[key, default: 0] += 1 }
    return FileLease(key: key, leases: self)
  }

  var heldKeys: Set<OriginalKey> {
    counts.withLock { Set($0.keys) }
  }

  fileprivate func release(_ key: OriginalKey) {
    counts.withLock { counts in
      let remaining = (counts[key] ?? 1) - 1
      counts[key] = remaining > 0 ? remaining : nil
    }
  }
}

/// One hold on a cached file. Ending it more than once, or letting it go, releases it once.
nonisolated final class FileLease: Sendable {
  let key: OriginalKey
  private let leases: FileLeases
  private let isHeld = Mutex(true)

  fileprivate init(key: OriginalKey, leases: FileLeases) {
    self.key = key
    self.leases = leases
  }

  func end() {
    guard
      isHeld.withLock({ held in
        defer { held = false }; return held
      })
    else { return }
    leases.release(key)
  }

  deinit { end() }
}
