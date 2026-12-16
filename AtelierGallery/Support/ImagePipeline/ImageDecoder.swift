import Foundation
import ImageIO
import UIKit

nonisolated enum ImageDecoder {
  struct DecodeError: Error, Hashable, Sendable {}

  /// Decodes and downsamples so the longer side is at most `maxPixel`, fully decoded off the main thread.
  @concurrent static func downsample(_ data: Data, maxPixel: Int) async throws -> UIImage {
    guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { throw DecodeError() }
    return try thumbnail(of: source, maxPixel: maxPixel)
  }

  /// Like `downsample(_:maxPixel:)`, reading the file directly so a large original is never held in memory whole.
  @concurrent static func downsample(fileAt url: URL, maxPixel: Int) async throws -> UIImage {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { throw DecodeError() }
    return try thumbnail(of: source, maxPixel: maxPixel)
  }

  private static var sourceOptions: CFDictionary { [kCGImageSourceShouldCache: false] as CFDictionary }

  private static func thumbnail(of source: CGImageSource, maxPixel: Int) throws -> UIImage {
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
