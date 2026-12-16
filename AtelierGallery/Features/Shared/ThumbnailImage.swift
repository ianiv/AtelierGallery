import SwiftUI
import UIKit

/// Shows one thumbnail from the pipeline, filling its frame. Seeded from the memory cache so recycled
/// cells never flash a placeholder. When only the size changes, as during a pinch, the previous image stays
/// until the new one arrives.
struct ThumbnailImage: View {
  let pipeline: ThumbnailPipeline
  let key: ThumbnailKey
  let maxPixel: Int

  @State private var image: UIImage?
  @State private var shownKey: ThumbnailKey?
  @State private var failed = false

  init(pipeline: ThumbnailPipeline, key: ThumbnailKey, maxPixel: Int) {
    self.pipeline = pipeline
    self.key = key
    self.maxPixel = maxPixel
    let cached = pipeline.cached(key, maxPixel: maxPixel)
    _image = State(initialValue: cached)
    _shownKey = State(initialValue: cached == nil ? nil : key)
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
          show(cached)
          return
        }
        if let shownKey, !shownKey.isSameImage(as: key) {
          image = nil
          self.shownKey = nil
        }
        failed = false
        do {
          show(try await pipeline.image(for: key, maxPixel: maxPixel))
        } catch is CancellationError {
          return
        } catch {
          failed = true
        }
      }
  }

  private func show(_ loaded: UIImage) {
    image = loaded
    shownKey = key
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
