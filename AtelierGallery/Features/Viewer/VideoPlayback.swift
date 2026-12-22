import AVFoundation
import Foundation
import Observation

/// Whether videos play muted. It lasts across launches and follows the player's own mute button.
struct VideoMutePreference {
  static let key = "videoMuted"

  let defaults: UserDefaults

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
  }

  var isMuted: Bool {
    get { defaults.bool(forKey: Self.key) }
    nonmutating set { defaults.set(newValue, forKey: Self.key) }
  }
}

/// The one player the viewer has, for the current page's video. It starts with the stored mute setting, stores any
/// change made with the player's own controls, and pauses at the end rather than looping.
@Observable
final class VideoPlayback {
  let player: AVPlayer
  private(set) var isPlaying = false
  private(set) var isMuted: Bool

  @ObservationIgnored private let preference: VideoMutePreference
  @ObservationIgnored private var observations: [NSKeyValueObservation] = []
  @ObservationIgnored private let audioSession: VideoAudioSession

  init(url: URL, preference: VideoMutePreference = VideoMutePreference(), audioSession: VideoAudioSession = .shared) {
    let player = AVPlayer(url: url)
    let isMuted = preference.isMuted
    player.isMuted = isMuted
    player.actionAtItemEnd = .pause
    self.player = player
    self.isMuted = isMuted
    self.preference = preference
    self.audioSession = audioSession
    observations = [
      player.observe(\.isMuted, options: [.new]) { [weak self] player, _ in
        let muted = player.isMuted
        Task { @MainActor in self?.muteChanged(muted) }
      },
      player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
        let playing = player.timeControlStatus != .paused
        Task { @MainActor in self?.isPlaying = playing }
      },
    ]
  }

  /// Takes over the audio session and starts playing.
  func play() {
    audioSession.activate()
    player.play()
  }

  func togglePlayback() {
    if player.timeControlStatus == .paused { play() } else { player.pause() }
  }

  /// Pauses and lets go of the video and the audio session. The playback can't be used again.
  func stop() {
    player.pause()
    for observation in observations { observation.invalidate() }
    observations = []
    player.replaceCurrentItem(with: nil)
    isPlaying = false
    audioSession.deactivate()
  }

  private func muteChanged(_ muted: Bool) {
    guard muted != isMuted else { return }
    isMuted = muted
    preference.isMuted = muted
  }
}

/// Plays sound even with the silent switch on, as a video someone chose to play should, unless it is muted.
final class VideoAudioSession {
  static let shared = VideoAudioSession()

  private var isActive = false

  func activate() {
    let session = AVAudioSession.sharedInstance()
    try? session.setCategory(.playback, mode: .moviePlayback)
    try? session.setActive(true)
    isActive = true
  }

  /// Lets other apps' audio resume.
  func deactivate() {
    guard isActive else { return }
    isActive = false
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }
}
