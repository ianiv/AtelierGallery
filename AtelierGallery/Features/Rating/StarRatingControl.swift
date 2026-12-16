import SwiftUI

/// Five stars in a glass capsule. Tapping a star sets that many; tapping the current rating clears it.
struct StarRatingControl: View {
  let rating: Int
  let onSet: (Int) -> Void

  /// Wide enough for a finger, narrow enough that the control (192 pt), the Share and Info buttons and a 12 pt gap
  /// on each side fit within a 375 pt screen's 20 pt margins.
  static let starWidth: CGFloat = 36
  static let height: CGFloat = 48

  @State private var taps = 0

  var body: some View {
    HStack(spacing: 0) {
      ForEach(1...5, id: \.self) { star in
        Button {
          set(RatingEditor.next(current: rating, tapped: star))
        } label: {
          Image(systemName: star <= rating ? "star.fill" : "star")
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(star <= rating ? AnyShapeStyle(.yellow) : AnyShapeStyle(.secondary))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: Self.starWidth, height: Self.height)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
      }
    }
    .padding(.horizontal, 6)
    .glassEffect(.regular.interactive(), in: .capsule)
    .sensoryFeedback(.selection, trigger: taps)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Rating")
    .accessibilityValue(RatingText.spoken(rating))
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment where rating < 5: onSet(rating + 1)
      case .decrement where rating > 0: onSet(rating - 1)
      default: break
      }
    }
    .accessibilityIdentifier("viewer.rating")
  }

  /// VoiceOver's adjustable action calls `onSet` directly: VoiceOver speaks the new value, so no haptic.
  private func set(_ value: Int) {
    taps += 1
    onSet(value)
  }
}

/// The rating on a grid cell, such as "★4". Plain like the cell, so thousands of them scroll cheaply.
struct RatingBadge: View {
  let rating: Int

  @ScaledMetric(relativeTo: .caption2) private var iconSize: CGFloat = 8

  var body: some View {
    HStack(spacing: 2) {
      Image(systemName: "star.fill")
        .font(.system(size: iconSize, weight: .bold))
      Text(String(rating))
        .font(.caption2.weight(.semibold).monospacedDigit())
    }
    .foregroundStyle(.white)
    .padding(.horizontal, 5)
    .padding(.vertical, 2)
    .background(.black.opacity(0.55), in: .capsule)
  }
}

/// Number keys 0–5 set the rating of the image on screen. Hidden buttons, because a key equivalent needs a control.
struct RatingShortcuts: View {
  let isEnabled: Bool
  let onSet: (Int) -> Void

  var body: some View {
    ZStack {
      ForEach(0...5, id: \.self) { rating in
        Button(rating == 0 ? "Clear Rating" : "Rate \(RatingText.spoken(rating))") { onSet(rating) }
          .keyboardShortcut(KeyEquivalent(Character(String(rating))), modifiers: [])
      }
    }
    .disabled(!isEnabled)
    .frame(width: 0, height: 0)
    .opacity(0)
    .accessibilityHidden(true)
    .allowsHitTesting(false)
  }
}

enum RatingText {
  /// "Not rated", "1 star", "3 stars".
  static func spoken(_ rating: Int) -> String {
    switch rating {
    case ...0: "Not rated"
    case 1: "1 star"
    default: "\(rating) stars"
    }
  }

  /// The context menu's choices: "None", then "★" to "★★★★★".
  static func stars(_ rating: Int) -> String {
    rating <= 0 ? "None" : String(repeating: "★", count: rating)
  }
}
