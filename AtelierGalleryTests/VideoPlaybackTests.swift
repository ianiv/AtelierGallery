import AVFoundation
import Foundation
import Testing

@testable import AtelierGallery

@Suite(.timeLimit(.minutes(1)))
struct VideoPlaybackTests {
  @Test func appliesTheStoredMuteAndStoresThePlayersChanges() async throws {
    let suite = "VideoPlaybackTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let preference = VideoMutePreference(defaults: defaults)
    #expect(!preference.isMuted, "Videos play with sound until muted")

    preference.isMuted = true
    let playback = VideoPlayback(
      url: URL(fileURLWithPath: "/nonexistent.mp4"),
      preference: preference,
      audioSession: VideoAudioSession()
    )
    #expect(playback.player.isMuted)
    #expect(playback.isMuted)

    playback.player.isMuted = false
    while preference.isMuted { await Task.yield() }
    #expect(!playback.isMuted)
    #expect(defaults.object(forKey: VideoMutePreference.key) as? Bool == false)

    let next = VideoPlayback(url: URL(fileURLWithPath: "/nonexistent.mp4"), preference: preference)
    #expect(!next.player.isMuted)
    playback.stop()
    next.stop()
  }

  @Test func stopLetsGoOfTheVideo() {
    let playback = VideoPlayback(url: URL(fileURLWithPath: "/nonexistent.mp4"), audioSession: VideoAudioSession())
    playback.stop()
    #expect(playback.player.currentItem == nil)
    #expect(!playback.isPlaying)
  }
}
