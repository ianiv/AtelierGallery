import Foundation

/// Which of a project's images the grid and viewer show. One filter is shared by every project for the session.
nonisolated struct GalleryFilter: Hashable, Sendable {
  enum Kind: String, CaseIterable, Hashable, Sendable {
    case all
    case images
    case videos
  }

  /// The ratings to show, 0 for unrated and 1...5 for stars. Empty, like all six, shows every rating.
  var ratings: Set<Int> = []
  var kind = Kind.all

  var isActive: Bool { filtersRatings || kind != .all }

  /// The same filter with every rating selected written as none, so equal filters compare equal.
  var normalized: GalleryFilter {
    GalleryFilter(ratings: filtersRatings ? ratings : [], kind: kind)
  }

  private var filtersRatings: Bool { !ratings.isEmpty && !ratings.isSuperset(of: 0...5) }

  func matches(_ image: GalleryImage) -> Bool {
    matches(rating: image.rating, isVideo: image.isVideo)
  }

  /// Depth maps aren't videos, so they count as images.
  func matches(rating: Int, isVideo: Bool) -> Bool {
    guard !filtersRatings || ratings.contains(rating) else { return false }
    switch kind {
    case .all: return true
    case .images: return !isVideo
    case .videos: return isVideo
    }
  }

  mutating func toggle(_ rating: Int) {
    if ratings.remove(rating) == nil { ratings.insert(rating) }
  }

  // MARK: - Summaries

  /// "★4–5 · Videos", "Unrated, ★3, ★5", or "" when the filter is off.
  var summary: String {
    [ratingSummary, kindSummary].compactMap(\.self).joined(separator: " · ")
  }

  /// "4 to 5 stars, videos only", "unrated, 3 stars or 5 stars", or "" when the filter is off.
  var spokenSummary: String {
    [spokenRatingSummary, spokenKindSummary].compactMap(\.self).joined(separator: ", ")
  }

  private var ratingSummary: String? {
    guard filtersRatings else { return nil }
    let parts =
      (ratings.contains(0) ? ["Unrated"] : [])
      + starRuns.map { run in
        run.count == 1 ? "★\(run.lowerBound)" : "★\(run.lowerBound)–\(run.upperBound)"
      }
    return parts.joined(separator: ", ")
  }

  private var spokenRatingSummary: String? {
    guard filtersRatings else { return nil }
    let parts =
      (ratings.contains(0) ? ["unrated"] : [])
      + starRuns.map { run in
        switch (run.lowerBound, run.count) {
        case (1, 1): "1 star"
        case (let rating, 1): "\(rating) stars"
        default: "\(run.lowerBound) to \(run.upperBound) stars"
        }
      }
    guard let last = parts.last, parts.count > 1 else { return parts.first }
    return parts.dropLast().joined(separator: ", ") + " or " + last
  }

  private var kindSummary: String? {
    switch kind {
    case .all: nil
    case .images: "Images"
    case .videos: "Videos"
    }
  }

  private var spokenKindSummary: String? {
    switch kind {
    case .all: nil
    case .images: "images only"
    case .videos: "videos only"
    }
  }

  /// The selected star ratings as runs of consecutive values, lowest first.
  private var starRuns: [ClosedRange<Int>] {
    var runs: [ClosedRange<Int>] = []
    for rating in ratings.filter({ (1...5).contains($0) }).sorted() {
      if let last = runs.last, last.upperBound == rating - 1 {
        runs[runs.count - 1] = last.lowerBound...rating
      } else {
        runs.append(rating...rating)
      }
    }
    return runs
  }
}
