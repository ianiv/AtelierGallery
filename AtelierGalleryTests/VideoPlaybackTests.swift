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

  func activate(muted: Bool) { calls.append(.activate(muted: muted)) }
  func deactivate() { calls.append(.deactivate) }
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
    while !playback.isPlaying { try await Task.sleep(for: .milliseconds(20)) }
    while playback.isPlaying { try await Task.sleep(for: .milliseconds(20)) }
    #expect(session.calls.first == .activate(muted: true))
    #expect(session.calls.last == .deactivate)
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
