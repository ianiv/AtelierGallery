import SwiftUI

/// Everything Atelier recorded about an image.
struct MetadataView: View {
  let image: GalleryImage

  var body: some View {
    List {
      Section("Prompt") {
        Text(image.prompt.isEmpty ? "No prompt" : image.prompt)
          .foregroundStyle(image.prompt.isEmpty ? .secondary : .primary)
          .textSelection(.enabled)
      }
      if !image.negativePrompt.isEmpty {
        Section("Negative Prompt") {
          Text(image.negativePrompt)
            .textSelection(.enabled)
        }
      }
      Section("Details") {
        LabeledContent("Model", value: image.model.isEmpty ? "—" : image.model)
        LabeledContent("Seed") {
          Text(String(image.seed))
            .monospacedDigit()
            .textSelection(.enabled)
        }
        LabeledContent("Size", value: "\(image.width) × \(image.height)")
        LabeledContent("Created", value: image.createdAt.formatted(date: .abbreviated, time: .shortened))
        LabeledContent("Rating") {
          RatingView(rating: image.rating)
        }
        if image.isDepthMap {
          LabeledContent("Kind", value: "Depth map")
        }
      }
      if image.isVideo {
        Section("Video") {
          if let video = image.video {
            LabeledContent("Duration", value: Duration.seconds(video.durationSeconds).formatted(.units(width: .abbreviated)))
            LabeledContent("Frames", value: video.frameCount.formatted())
            LabeledContent("Frame Rate", value: "\(video.fps.formatted(.number.precision(.fractionLength(0...2)))) fps")
            LabeledContent("Imported", value: video.imported ? "Yes" : "No")
          }
          Text("Atelier Gallery shows and shares the first frame of videos.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
      }
    }
    .accessibilityIdentifier("viewer.metadata")
  }
}

struct RatingView: View {
  let rating: Int

  var body: some View {
    HStack(spacing: 2) {
      ForEach(1...5, id: \.self) { star in
        Image(systemName: star <= rating ? "star.fill" : "star")
          .foregroundStyle(star <= rating ? AnyShapeStyle(.yellow) : AnyShapeStyle(.tertiary))
      }
    }
    .font(.caption)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(rating == 0 ? "Not rated" : "\(rating) of 5 stars")
  }
}
