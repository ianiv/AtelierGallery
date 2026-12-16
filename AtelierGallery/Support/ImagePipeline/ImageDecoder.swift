import Foundation
import ImageIO
import UIKit

nonisolated enum ImageDecoder {
  struct DecodeError: Error, Hashable, Sendable {}

  /// Decodes and downsamples so the longer side is at most `maxPixel`, fully decoded off the main thread.
  @concurrent static func downsample(_ data: Data, maxPixel: Int) async throws -> UIImage {
    let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { throw DecodeError() }
    let options =
      [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceThumbnailMaxPixelSize: max(maxPixel, 1),
      ] as CFDictionary
    guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { throw DecodeError() }
    return UIImage(cgImage: cgImage)
  }
}
