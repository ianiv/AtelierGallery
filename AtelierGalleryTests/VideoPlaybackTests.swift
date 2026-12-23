import AVFoundation
import Foundation
import Testing

@testable import AtelierGallery

/// Records what the playback asks of the audio session.
final class FakeAudioSession: VideoAudioSessionControlling {
  enum Call: Equatable {
    case activate(muted: Bool)
    case deactivate
  }

  private(set) var calls: [Call] = []
  let events: AsyncStream<Call>
  private let continuation: AsyncStream<Call>.Continuation

  init() {
    (events, continuation) = AsyncStream.makeStream(of: Call.self)
  }

  func activate(muted: Bool) { record(.activate(muted: muted)) }
  func deactivate() { record(.deactivate) }

  private func record(_ call: Call) {
    calls.append(call)
    continuation.yield(call)
  }
}

/// Stands in for `AVAudioSession`, refusing `.moviePlayback` outside `.playback` and deactivation under a running
/// player as the real one does.
final class FakeAudioBackend: AudioSessionBackend {
  enum Call: Equatable {
    case category(AVAudioSession.Category, AVAudioSession.Mode)
    case active(Bool, notifyingOthers: Bool)
  }

  private(set) var calls: [Call] = []
  /// The next this many calls fail.
  var failures = 0
  /// While set, deactivating fails with `isBusy`, as it does on a device while an `AVPlayer` plays.
  var playerIsPlaying = false

  func setCategory(
    _ category: AVAudioSession.Category,
    mode: AVAudioSession.Mode,
    options: AVAudioSession.CategoryOptions
  ) throws {
    if mode == .moviePlayback, category != .playback {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(kAudio_ParamError))
    }
    try failIfAsked()
    calls.append(.category(category, mode))
  }

  func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws {
    if !active, playerIsPlaying {
      throw NSError(domain: NSOSStatusErrorDomain, code: AVAudioSession.ErrorCode.isBusy.rawValue)
    }
    try failIfAsked()
    calls.append(.active(active, notifyingOthers: options.contains(.notifyOthersOnDeactivation)))
  }

  private func failIfAsked() throws {
    guard failures > 0 else { return }
    failures -= 1
    throw NSError(domain: NSOSStatusErrorDomain, code: Int(AVAudioSession.ErrorCode.cannotStartPlaying.rawValue))
  }
}

@Suite
struct VideoAudioSessionTests {
  @Test func mutedIsAmbientInTheDefaultMode() {
    let backend = FakeAudioBackend()
    let session = VideoAudioSession(backend: backend)
    session.activate(muted: true)
    #expect(backend.calls == [.category(.ambient, .default), .active(true, notifyingOthers: false)])
    #expect(session.activeAsMuted == true)
  }

  @Test func soundIsMoviePlayback() {
    let backend = FakeAudioBackend()
    let session = VideoAudioSession(backend: backend)
    session.activate(muted: false)
    #expect(backend.calls == [.category(.playback, .moviePlayback), .active(true, notifyingOthers: false)])
    session.deactivate()
    #expect(backend.calls.last == .active(false, notifyingOthers: true))
    #expect(session.activeAsMuted == nil)
  }

  @Test func aMuteChangeMidPlaySwitchesTheCategoryInPlace() {
    let backend = FakeAudioBackend()
    let session = VideoAudioSession(backend: backend)
    session.activate(muted: false)
    backend.playerIsPlaying = true
    let before = backend.calls.count
    session.activate(muted: true)
    #expect(Array(backend.calls.dropFirst(before)) == [.category(.ambient, .default)], "Never deactivates mid-play")
    #expect(session.activeAsMuted == true)
    session.activate(muted: false)
    #expect(backend.calls.last == .category(.playback, .moviePlayback))
    #expect(session.activeAsMuted == false)
  }

  @Test func aBusySessionStaysActiveUntilThePause() {
    let backend = FakeAudioBackend()
    let session = VideoAudioSession(backend: backend)
    session.activate(muted: true)
    backend.playerIsPlaying = true
    session.deactivate()
    #expect(session.activeAsMuted == true, "isBusy means the session is still active")
    backend.playerIsPlaying = false
    session.deactivate()
    #expect(session.activeAsMuted == nil)
    #expect(backend.calls.last == .active(false, notifyingOthers: true))
  }

  @Test func aFailedCallIsTriedAgain() {
    let backend = FakeAudioBackend()
    let session = VideoAudioSession(backend: backend)
    backend.failures = 1
    session.activate(muted: true)
    #expect(session.activeAsMuted == nil)
    session.activate(muted: true)
    #expect(session.activeAsMuted == true)

    backend.failures = 1
    session.deactivate()
    #expect(session.activeAsMuted == true, "Still holding the session")
    session.deactivate()
    #expect(session.activeAsMuted == nil)
    #expect(backend.calls.last == .active(false, notifyingOthers: true))
  }
}

@Suite(.timeLimit(.minutes(1)))
struct VideoPlaybackTests {
  private let missing = URL(fileURLWithPath: "/nonexistent.mp4")

  private func preference() throws -> (VideoMutePreference, () -> Void) {
    let suite = "VideoPlaybackTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    return (VideoMutePreference(defaults: defaults), { defaults.removePersistentDomain(forName: suite) })
  }

  @Test func appliesTheStoredMuteAndStoresThePlayersChanges() async throws {
    let (preference, cleanUp) = try preference()
    defer { cleanUp() }
    #expect(!preference.isMuted, "Videos play with sound until muted")

    preference.isMuted = true
    let playback = VideoPlayback(url: missing, preference: preference, audioSession: FakeAudioSession())
    #expect(playback.player.isMuted)
    #expect(playback.isMuted)

    playback.player.isMuted = false
    while preference.isMuted { await Task.yield() }
    #expect(!playback.isMuted)
    #expect(preference.defaults.object(forKey: VideoMutePreference.key) as? Bool == false)

    let next = VideoPlayback(url: missing, preference: preference, audioSession: FakeAudioSession())
    #expect(!next.player.isMuted)
    playback.stop()
    next.stop()
  }

  @Test func aMutedVideoTakesAMixingSession() throws {
    let (preference, cleanUp) = try preference()
    defer { cleanUp() }
    preference.isMuted = true
    let session = FakeAudioSession()
    let playback = VideoPlayback(url: missing, preference: preference, audioSession: session)
    playback.play()
    #expect(session.calls == [.activate(muted: true)])
    playback.stop()
  }

  @Test func theSessionFollowsThePlayer() throws {
    let (preference, cleanUp) = try preference()
    defer { cleanUp() }
    let session = FakeAudioSession()
    let playback = VideoPlayback(url: missing, preference: preference, audioSession: session)

    playback.playingChanged(true)
    #expect(session.calls == [.activate(muted: false)], "The system controls' Play")
    playback.muteChanged(true)
    #expect(session.calls.last == .activate(muted: true), "Muting while playing lets other apps' audio mix")
    playback.playingChanged(false)
    #expect(session.calls.last == .deactivate, "Paused, or at the end")
    playback.muteChanged(false)
    #expect(session.calls.last == .deactivate, "Unmuting while paused takes nothing")
    playback.playingChanged(true)
    #expect(session.calls.last == .activate(muted: false))
    #expect(playback.isPlaying)

    playback.stop()
    #expect(session.calls.last == .deactivate)
    playback.playingChanged(true)
    #expect(session.calls.last == .deactivate, "A stopped playback ignores late updates")
  }

  @Test func reachingTheEndGivesTheSessionBack() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let url = directory.appending(component: "demo.mp4")
    let project = DemoFixtures.projects[0]
    try await DemoVideo.write(DemoFixtures.image(at: 16, in: project), index: 16, to: url)
    let (preference, cleanUp) = try preference()
    defer { cleanUp() }
    preference.isMuted = true
    let session = FakeAudioSession()
    let playback = VideoPlayback(url: url, preference: preference, audioSession: session)
    let duration = try await AVURLAsset(url: url).load(.duration)
    await playback.player.seek(to: duration - CMTime(value: 1, timescale: 2))
    playback.play()
    for await call in session.events where call == .deactivate { break }
    #expect(session.calls.first == .activate(muted: true))
    #expect(session.calls.last == .deactivate)
    #expect(!playback.isPlaying)
    #expect(playback.player.currentItem != nil, "Pauses at the end rather than looping or letting go")
    playback.stop()
  }

  @Test func stopLetsGoOfTheVideoAndItsLease() {
    let leases = VideoLeases()
    let key = OriginalKey(project: ProjectID("p"), image: ImageID("1"))
    let playback = VideoPlayback(url: missing, audioSession: FakeAudioSession(), lease: leases.hold(key))
    #expect(leases.heldKeys == [key])
    playback.stop()
    #expect(playback.player.currentItem == nil)
    #expect(!playback.isPlaying)
    #expect(leases.heldKeys.isEmpty)
  }
}
