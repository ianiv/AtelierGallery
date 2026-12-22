import Foundation
import Testing

@testable import AtelierGallery

@MainActor
struct ConnectionStoreTests {
  private let suiteName = "ConnectionStoreTests.\(UUID().uuidString)"
  private let defaults: UserDefaults
  private let secrets = InMemorySecretStore()
  private let cacheRoot = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)

  init() {
    defaults = UserDefaults(suiteName: suiteName)!
  }

  private func makeStore(allowsLoopbackHTTP: Bool = PairingLink.allowsLoopbackHTTP) -> ConnectionStore {
    ConnectionStore(defaults: defaults, secrets: secrets, cacheRoot: cacheRoot, allowsLoopbackHTTP: allowsLoopbackHTTP)
  }

  private func exists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path(percentEncoded: false))
  }

  private func makeDirectories(_ urls: [URL]) throws {
    for url in urls {
      try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
      try Data([1]).write(to: url.appending(component: "file"))
    }
  }

  private func link(_ host: String, token: String = "abc", name: String = "Mac") -> PairingLink {
    PairingLink(name: name, baseURL: URL(string: "https://\(host)/gallery/v1")!, token: token)
  }

  @Test func startsUnpaired() {
    let store = makeStore()
    #expect(store.server == nil)
    #expect(throws: ConnectionStoreError.notPaired) { try store.endpoint() }
  }

  @Test func pairingStoresRecordAndToken() throws {
    let store = makeStore()
    let record = try store.pair(link("a.ts.net", token: "tok1", name: "Studio"))
    #expect(store.server == record)
    #expect(record.name == "Studio")
    #expect(try secrets.read(account: record.id.uuidString) == "tok1")
    #expect(try store.endpoint() == GalleryEndpoint(baseURL: URL(string: "https://a.ts.net/gallery/v1")!, token: "tok1"))
  }

  @Test func persistsAcrossInstances() throws {
    let record = try makeStore().pair(link("a.ts.net"))
    let reloaded = makeStore()
    #expect(reloaded.server == record)
    #expect(try reloaded.endpoint().token == "abc")
  }

  @Test func rePairingTheSameMacKeepsItsIDAndCaches() throws {
    let store = makeStore()
    let first = try store.pair(link("a.ts.net", token: "old"))
    let thumbs = CacheLocations.thumbnails(for: first.id, root: cacheRoot)
    try FileManager.default.createDirectory(at: thumbs, withIntermediateDirectories: true)
    let second = try store.pair(link("a.ts.net", token: "new", name: "Renamed"))
    #expect(second.id == first.id)
    #expect(second.name == "Renamed")
    #expect(try store.endpoint().token == "new")
    #expect(FileManager.default.fileExists(atPath: thumbs.path(percentEncoded: false)))
  }

  @Test func pairingAnotherMacReplacesTheOldOne() throws {
    let store = makeStore()
    let first = try store.pair(link("a.ts.net", token: "old"))
    let thumbs = CacheLocations.thumbnails(for: first.id, root: cacheRoot)
    try FileManager.default.createDirectory(at: thumbs, withIntermediateDirectories: true)
    let second = try store.pair(link("b.ts.net", token: "new"))
    #expect(second.id != first.id)
    #expect(store.server == second)
    #expect(try secrets.read(account: first.id.uuidString) == nil)
    #expect(!FileManager.default.fileExists(atPath: thumbs.path(percentEncoded: false)))
  }

  @Test func disconnectForgetsEverything() throws {
    let store = makeStore()
    let record = try store.pair(link("a.ts.net"))
    let originals = CacheLocations.originals(for: record.id, root: cacheRoot)
    try FileManager.default.createDirectory(at: originals, withIntermediateDirectories: true)
    store.disconnect()
    #expect(store.server == nil)
    #expect(makeStore().server == nil)
    #expect(try secrets.read(account: record.id.uuidString) == nil)
    #expect(!FileManager.default.fileExists(atPath: originals.path(percentEncoded: false)))
  }

  @Test func forgettingAMacSetsItsCachesAsideUntilThePurge() async throws {
    let store = makeStore()
    let first = try store.pair(link("a.ts.net"))
    try makeDirectories(CacheLocations.all(for: first.id, root: cacheRoot))
    let second = try store.pair(link("b.ts.net"))
    #expect(CacheLocations.all(for: first.id, root: cacheRoot).allSatisfy { !exists($0) })
    let trash = CacheLocations.trash(root: cacheRoot)
    let kinds = CacheLocations.all(for: first.id, root: cacheRoot).count
    #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path(percentEncoded: false)).count == kinds)
    try makeDirectories(CacheLocations.all(for: second.id, root: cacheRoot))
    await store.purgeStaleCaches()
    #expect(!exists(trash))
    #expect(CacheLocations.all(for: second.id, root: cacheRoot).allSatisfy(exists))
  }

  @Test func purgeRemovesFoldersALateWriteRecreated() async throws {
    let store = makeStore()
    let record = try store.pair(link("a.ts.net"))
    let stray = UUID()
    try makeDirectories(CacheLocations.all(for: record.id, root: cacheRoot) + CacheLocations.all(for: stray, root: cacheRoot))
    await store.purgeStaleCaches()
    #expect(CacheLocations.all(for: stray, root: cacheRoot).allSatisfy { !exists($0) })
    #expect(CacheLocations.all(for: record.id, root: cacheRoot).allSatisfy(exists))
  }

  @Test func purgeAfterDisconnectRemovesEverything() async throws {
    let store = makeStore()
    let record = try store.pair(link("a.ts.net"))
    try makeDirectories(CacheLocations.all(for: record.id, root: cacheRoot))
    store.disconnect()
    try makeDirectories([CacheLocations.thumbnails(for: record.id, root: cacheRoot)])
    await store.purgeStaleCaches()
    #expect(!exists(CacheLocations.trash(root: cacheRoot)))
    #expect(CacheLocations.all(for: record.id, root: cacheRoot).allSatisfy { !exists($0) })
  }

  @Test func purgeKeepsFoldersCreatedAfterItStarted() async throws {
    let stale = UUID()
    let fresh = UUID()
    try makeDirectories(CacheLocations.all(for: stale, root: cacheRoot) + CacheLocations.all(for: fresh, root: cacheRoot))
    for url in CacheLocations.all(for: fresh, root: cacheRoot) {
      try FileManager.default.setAttributes([.creationDate: Date.now.addingTimeInterval(60)], ofItemAtPath: url.path(percentEncoded: false))
    }
    await CacheLocations.purge(keeping: nil, root: cacheRoot)
    #expect(CacheLocations.all(for: stale, root: cacheRoot).allSatisfy { !exists($0) })
    #expect(CacheLocations.all(for: fresh, root: cacheRoot).allSatisfy(exists))
  }

  @Test func cancelledPurgeEmptiesTheTrashAndStops() async throws {
    let store = makeStore()
    let record = try store.pair(link("a.ts.net"))
    try makeDirectories(CacheLocations.all(for: record.id, root: cacheRoot))
    store.disconnect()
    let stray = UUID()
    try makeDirectories(CacheLocations.all(for: stray, root: cacheRoot))
    let root = cacheRoot
    let purge = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      await CacheLocations.purge(keeping: nil, root: root)
    }
    await purge.value
    #expect(!exists(CacheLocations.trash(root: cacheRoot)))
    #expect(CacheLocations.all(for: stray, root: cacheRoot).allSatisfy(exists))
  }

  @Test func loopbackHTTPRecordsLoadOnlyWhereAllowed() throws {
    let loopback = PairingLink(name: "Local", baseURL: URL(string: "http://127.0.0.1:7862/gallery/v1")!, token: "abc")
    let record = try makeStore(allowsLoopbackHTTP: true).pair(loopback)
    #expect(makeStore(allowsLoopbackHTTP: true).server == record)
    let release = makeStore(allowsLoopbackHTTP: false)
    #expect(release.server == nil)
    #expect(throws: ConnectionStoreError.notPaired) { try release.endpoint() }
    #expect(try secrets.read(account: record.id.uuidString) == nil)
    #expect(makeStore(allowsLoopbackHTTP: true).server == nil)
  }

  @Test func plainHTTPToAnotherHostNeverLoads() throws {
    let remote = PairingLink(name: "LAN", baseURL: URL(string: "http://192.168.1.5:7862/gallery/v1")!, token: "abc")
    try makeStore(allowsLoopbackHTTP: true).pair(remote)
    #expect(makeStore(allowsLoopbackHTTP: true).server == nil)
  }

  @Test func missingTokenIsReported() throws {
    let store = makeStore()
    let record = try store.pair(link("a.ts.net"))
    try secrets.delete(account: record.id.uuidString)
    #expect(throws: ConnectionStoreError.missingToken) { try store.endpoint() }
  }

  @Test func recordsTheAppVersion() throws {
    let store = makeStore()
    try store.pair(link("a.ts.net"))
    store.updateAppVersion("3.4.1")
    #expect(makeStore().server?.lastAppVersion == "3.4.1")
  }
}
