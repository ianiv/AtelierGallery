import SwiftUI

struct ProjectRow: View {
  let project: ProjectSummary
  let context: GalleryContext

  @Environment(\.displayScale) private var displayScale

  private static let coverSide: CGFloat = 60

  var body: some View {
    HStack(spacing: 14) {
      cover
        .frame(width: Self.coverSide, height: Self.coverSide)
        .clipShape(.rect(cornerRadius: 12))
      VStack(alignment: .leading, spacing: 3) {
        Text(project.name)
          .font(.headline)
          .lineLimit(2)
        Text("\(countText) · \(project.lastModified, format: .relative(presentation: .named))")
          .font(.subheadline)
          .foregroundStyle(.secondary)
          .lineLimit(2)
      }
      Spacer(minLength: 8)
      if project.isCurrent {
        CurrentBadge()
      }
    }
    .padding(.vertical, 4)
    .accessibilityElement(children: .combine)
  }

  @ViewBuilder
  private var cover: some View {
    if let coverID = project.coverImageID {
      let maxPixel = Int((Self.coverSide * displayScale).rounded(.up))
      ThumbnailImage(
        pipeline: context.thumbnails,
        key: context.thumbnailKey(coverID, in: project.id, maxPixel: maxPixel),
        maxPixel: maxPixel
      )
    } else {
      Rectangle()
        .fill(.fill.tertiary)
        .overlay {
          Image(systemName: "square.stack")
            .foregroundStyle(.tertiary)
        }
    }
  }

  /// The server omits the count for projects it can't count cheaply.
  private var countText: String {
    guard let count = project.imageCount else { return "—" }
    return count == 1 ? "1 image" : "\(count.formatted()) images"
  }
}

struct CurrentBadge: View {
  var body: some View {
    Text("Current")
      .font(.caption.weight(.semibold))
      .padding(.horizontal, 10)
      .padding(.vertical, 5)
      .glassEffect(.regular.tint(.accentColor.opacity(0.3)), in: .capsule)
      .accessibilityLabel("Current project in Atelier")
  }
}
