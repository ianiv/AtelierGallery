import Foundation

extension GalleryImage {
  /// A short VoiceOver label, such as "Video, 0:12, 3 Dec 2026 at 4:12 PM". The prompt, often long, goes in the hint.
  var accessibilitySummary: String {
    let date = createdAt.formatted(date: .abbreviated, time: .shortened)
    guard isVideo else { return "Image, \(date)" }
    guard let video else { return "Video, \(date)" }
    return "Video, \(VideoBadge.format(video.durationSeconds)), \(date)"
  }
}
