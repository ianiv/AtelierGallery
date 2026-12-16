import Foundation

extension GalleryImage {
  /// A short VoiceOver label, such as "Video, 12 seconds, 3 Dec 2026 at 4:12 PM, rated 4 stars". The prompt, often
  /// long, goes in the hint.
  var accessibilitySummary: String {
    let date = createdAt.formatted(date: .abbreviated, time: .shortened)
    let rated = rating > 0 ? ", rated \(RatingText.spoken(rating))" : ""
    guard isVideo else { return "Image, \(date)\(rated)" }
    guard let video else { return "Video, \(date)\(rated)" }
    let duration = Duration.seconds(max(video.durationSeconds, 0).rounded(.up)).formatted(.units(width: .wide))
    return "Video, \(duration), \(date)\(rated)"
  }
}
