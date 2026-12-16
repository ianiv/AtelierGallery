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

  private func makeStore() -> ConnectionStore {
    ConnectionStore(defaults: defaults, secrets: secrets, cacheRoot: cacheRoot)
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
