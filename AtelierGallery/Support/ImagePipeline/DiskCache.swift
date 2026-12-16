import CryptoKit
import Foundation

/// Raw thumbnail JPEGs for one server, named by a hash of the key. Reads refresh a file's date, so trimming is LRU.
nonisolated struct DiskCache: Sendable {
  static let defaultLimit = 512 * 1024 * 1024

  let directory: URL

  @concurrent func data(for key: ThumbnailKey) async -> Data? {
    let url = fileURL(for: key)
    guard let data = try? Data(contentsOf: url) else { return nil }
    try? FileManager.default.setAttributes([.modificationDate: Date.now], ofItemAtPath: url.path(percentEncoded: false))
    return data
  }

  @concurrent func store(_ data: Data, for key: ThumbnailKey) async {
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try? data.write(to: fileURL(for: key), options: .atomic)
  }

  /// Deletes the least recently used files until the cache is at most `limit` bytes.
  @concurrent func trim(toBytes limit: Int = DiskCache.defaultLimit) async {
    let keys: [URLResourceKey] = [.contentModificationDateKey, .totalFileAllocatedSizeKey, .isRegularFileKey]
    guard
      let urls = try? FileManager.default.contentsOfDirectory(
        at: directory,
        includingPropertiesForKeys: keys,
        options: [.skipsHiddenFiles]
      )
    else { return }
    var files: [(url: URL, date: Date, size: Int)] = []
    for url in urls {
      guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
      files.append((url, values.contentModificationDate ?? .distantPast, values.totalFileAllocatedSize ?? 0))
    }
    var total = files.reduce(0) { $0 + $1.size }
    guard total > limit else { return }
    for file in files.sorted(by: { $0.date < $1.date }) {
      guard total > limit else { break }
      try? FileManager.default.removeItem(at: file.url)
      total -= file.size
    }
  }

  func fileURL(for key: ThumbnailKey) -> URL {
    let digest = SHA256.hash(data: Data(key.storageName.utf8))
    let name = digest.map { String(format: "%02x", $0) }.joined()
    return directory.appending(component: name, directoryHint: .notDirectory)
  }
}
