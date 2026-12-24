import SwiftUI

/// A square grid cell. Deliberately plain: no glass or blur, so thousands of cells scroll cheaply.
struct ThumbnailCell: View {
  let image: GalleryImage
  let pipeline: ThumbnailPipeline
  let key: ThumbnailKey
  let maxPixel: Int
  var isSelecting = false
  var isSelected = false

  /// Cells narrower than this are compact.
  static let compactSide: CGFloat = 70

  var body: some View {
    Color.clear
      .aspectRatio(1, contentMode: .fit)
      .overlay {
        ThumbnailImage(pipeline: pipeline, key: key, maxPixel: maxPixel)
      }
      .clipped()
      .contentShape(.rect)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(image.accessibilitySummary)
      .accessibilityHint(isSelecting ? (isSelected ? "Double-tap to deselect" : "Double-tap to select") : image.prompt)
      .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
  }
}

/// A cell's mark in selection mode: an accent checkmark in a white ring when selected, an empty ring otherwise. It sits
/// top-trailing, clear of the rating and video badges. Plain drawing, no glass, so the grid still scrolls cheaply.
struct SelectionMark: View {
  let isSelected: Bool

  var body: some View {
    ZStack(alignment: .topTrailing) {
      if isSelected { Color.white.opacity(0.15) }
      Group {
        if isSelected {
          Image(systemName: "checkmark.circle.fill")
            .symbolRenderingMode(.palette)
            .foregroundStyle(.white, Color.accentColor)
        } else {
          Image(systemName: "circle")
            .foregroundStyle(.white)
            .background(.black.opacity(0.2), in: .circle)
        }
      }
      .font(.system(size: 22))
      .overlay(Circle().stroke(.white, lineWidth: isSelected ? 1.5 : 0))
      .shadow(color: .black.opacity(0.3), radius: 1)
      .padding(5)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// A grid cell's rating and video badges, laid over the cell's link so UI tests can find them. The cell's label
/// already reads them out, so VoiceOver skips them.
struct ThumbnailBadges: View {
  let image: GalleryImage
  /// Leaves out the video's duration, so the rating and video badges fit side by side.
  var isCompact = false

  var body: some View {
    Color.clear
      .overlay(alignment: .bottomLeading) {
        if image.rating > 0 {
          RatingBadge(rating: image.rating)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("grid.ratingBadge.\(image.id.rawValue)")
            .padding(4)
        }
      }
      .overlay(alignment: .bottomTrailing) {
        if image.isVideo {
          VideoBadge(duration: isCompact ? nil : image.video?.durationSeconds)
            .accessibilityElement(children: .ignore)
            .accessibilityIdentifier("grid.videoBadge.\(image.id.rawValue)")
            .padding(4)
        }
      }
      .allowsHitTesting(false)
      .accessibilityHidden(!Self.areBadgesAccessible)
  }

  #if DEBUG
  private static let areBadgesAccessible = LaunchOptions.current.exposesGridBadges
  #else
  private static let areBadgesAccessible = false
  #endif
}

struct VideoBadge: View {
  let duration: Double?

  @ScaledMetric(relativeTo: .caption2) private var iconSize: CGFloat = 8

  var body: some View {
    HStack(spacing: 3) {
      Image(systemName: "play.fill")
        .font(.system(size: iconSize, weight: .bold))
      if let duration {
        Text(Self.format(duration))
          .font(.caption2.weight(.semibold).monospacedDigit())
      }
    }
    .foregroundStyle(.white)
    .padding(.horizontal, 5)
    .padding(.vertical, 2)
    .background(.black.opacity(0.55), in: .capsule)
  }

  static func format(_ seconds: Double) -> String {
    Duration.seconds(max(seconds, 0).rounded(.up)).formatted(.time(pattern: .minuteSecond))
  }
}
