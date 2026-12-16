import SwiftUI
import UIKit

/// Shows one thumbnail from the pipeline, filling its frame. Seeded from the memory cache so recycled
/// cells never flash a placeholder.
struct ThumbnailImage: View {
  let pipeline: ThumbnailPipeline
  let key: ThumbnailKey
  let maxPixel: Int

  @State private var image: UIImage?
  @State private var failed = false

  init(pipeline: ThumbnailPipeline, key: ThumbnailKey, maxPixel: Int) {
    self.pipeline = pipeline
    self.key = key
    self.maxPixel = maxPixel
    _image = State(initialValue: pipeline.cached(key, maxPixel: maxPixel))
  }

  private struct LoadID: Hashable {
    let key: ThumbnailKey
    let maxPixel: Int
  }

  var body: some View {
    Color.clear
      .overlay {
        if let image {
          Image(uiImage: image)
            .resizable()
            .scaledToFill()
        } else {
          ThumbnailPlaceholder(failed: failed)
        }
      }
      .clipped()
      .task(id: LoadID(key: key, maxPixel: maxPixel)) {
        if let cached = pipeline.cached(key, maxPixel: maxPixel) {
          image = cached
          return
        }
        image = nil
        failed = false
        do {
          image = try await pipeline.image(for: key, maxPixel: maxPixel)
        } catch is CancellationError {
          return
        } catch {
          failed = true
        }
      }
  }
}

struct ThumbnailPlaceholder: View {
  var failed = false

  var body: some View {
    Rectangle()
      .fill(.fill.tertiary)
      .overlay {
        Image(systemName: failed ? "exclamationmark.triangle" : "photo")
          .font(.body)
          .foregroundStyle(.tertiary)
      }
  }
}
