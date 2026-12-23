import AVFoundation
import Foundation
import Observation
import os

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

/// What `VideoPlayback` needs from the audio session, so tests can watch it.
protocol VideoAudioSessionControlling: AnyObject {
  /// Takes the session for playback: sound that ignores the silent switch, or, while muted, a session that mixes with
  /// other apps' audio so a silent video doesn't stop their music.
  func activate(muted: Bool)
  /// Gives the session back so other apps' audio resumes.
  func deactivate()
}

/// The one player the viewer has, for the current page's video. It starts with the stored mute setting, stores any
/// change made with the player's own controls, and pauses at the end rather than looping.
///
/// The audio session follows the player rather than this class's own calls, because the system controls play and
/// pause the `AVPlayer` directly: it is taken while the player plays and given back whenever it pauses or reaches the
/// end.
@Observable
final class VideoPlayback {
  let player: AVPlayer
  private(set) var isPlaying = false
  private(set) var isMuted: Bool

  @ObservationIgnored private let preference: VideoMutePreference
  @ObservationIgnored private var observations: [NSKeyValueObservation] = []
  @ObservationIgnored private let audioSession: any VideoAudioSessionControlling
  @ObservationIgnored private let lease: VideoLease?

  init(
    url: URL,
    preference: VideoMutePreference = VideoMutePreference(),
    audioSession: any VideoAudioSessionControlling = VideoAudioSession.shared,
    lease: VideoLease? = nil
  ) {
    let player = AVPlayer(url: url)
    let isMuted = preference.isMuted
    player.isMuted = isMuted
    player.actionAtItemEnd = .pause
    self.player = player
    self.isMuted = isMuted
    self.preference = preference
    self.audioSession = audioSession
    self.lease = lease
    observations = [
      player.observe(\.isMuted, options: [.new]) { [weak self] player, _ in
        let muted = player.isMuted
        Task { @MainActor in self?.muteChanged(muted) }
      },
      player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
        let playing = player.timeControlStatus != .paused
        Task { @MainActor in self?.playingChanged(playing) }
      },
    ]
  }

  /// Takes the audio session and starts playing.
  func play() {
    audioSession.activate(muted: isMuted)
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
    if isPlaying { isPlaying = false }
    audioSession.deactivate()
    lease?.end()
  }

  func muteChanged(_ muted: Bool) {
    guard muted != isMuted else { return }
    isMuted = muted
    preference.isMuted = muted
    if isPlaying { audioSession.activate(muted: muted) }
  }

  func playingChanged(_ playing: Bool) {
    guard playing != isPlaying, !observations.isEmpty else { return }
    isPlaying = playing
    if playing {
      audioSession.activate(muted: isMuted)
    } else {
      audioSession.deactivate()
    }
  }
}

/// The calls `VideoAudioSession` makes on `AVAudioSession`, so tests can stand in for it and refuse what it refuses.
protocol AudioSessionBackend: AnyObject {
  func setCategory(
    _ category: AVAudioSession.Category,
    mode: AVAudioSession.Mode,
    options: AVAudioSession.CategoryOptions
  ) throws
  func setActive(_ active: Bool, options: AVAudioSession.SetActiveOptions) throws
}

extension AVAudioSession: AudioSessionBackend {}

/// The app's audio session for video. Sound plays even with the silent switch on, as a video someone chose to play
/// should; muted, the session is ambient so other apps keep playing.
///
/// `.moviePlayback` is only valid with `.playback`; the ambient session uses the default mode. A mute change while
/// the session is active switches the category in place: deactivating under a running player stops it and fails with
/// `isBusy`, so other apps get their audio back at the next pause or the end. A call that fails, `isBusy` included,
/// leaves the recorded state alone, so the next play, pause or mute change tries again.
final class VideoAudioSession: VideoAudioSessionControlling {
  static let shared = VideoAudioSession()

  private static let logger = Logger(subsystem: "AtelierGallery", category: "VideoAudioSession")

  private let backend: any AudioSessionBackend
  /// Whether the session is active as muted (ambient) or with sound; `nil` while it isn't active.
  private(set) var activeAsMuted: Bool?

  init(backend: any AudioSessionBackend = AVAudioSession.sharedInstance()) {
    self.backend = backend
  }

  func activate(muted: Bool) {
    guard activeAsMuted != muted else { return }
    do {
      if muted {
        try backend.setCategory(.ambient, mode: .default, options: [])
      } else {
        try backend.setCategory(.playback, mode: .moviePlayback, options: [])
      }
      if activeAsMuted == nil { try backend.setActive(true, options: []) }
      activeAsMuted = muted
    } catch {
      Self.logger.error("Couldn't take the audio session (muted: \(muted)): \(error.localizedDescription)")
    }
  }

  func deactivate() {
    guard activeAsMuted != nil else { return }
    do {
      try backend.setActive(false, options: .notifyOthersOnDeactivation)
      activeAsMuted = nil
    } catch {
      Self.logger.error("Couldn't give the audio session back: \(error.localizedDescription)")
    }
  }
}
