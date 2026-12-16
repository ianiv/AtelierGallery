import Foundation
import UIKit

/// Decoded images by key and pixel bucket. NSCache is thread-safe, which is what makes the unchecked Sendable sound.
nonisolated final class ImageMemoryCache: @unchecked Sendable {
  private let cache = NSCache<NSString, UIImage>()

  init(totalCostLimit: Int = 150 * 1024 * 1024) {
    cache.totalCostLimit = totalCostLimit
  }

  func image(for key: ThumbnailKey, maxPixel: Int) -> UIImage? {
    cache.object(forKey: Self.cacheKey(key, maxPixel: maxPixel))
  }

  func insert(_ image: UIImage, for key: ThumbnailKey, maxPixel: Int) {
    cache.setObject(image, forKey: Self.cacheKey(key, maxPixel: maxPixel), cost: Self.cost(of: image))
  }

  func removeAll() {
    cache.removeAllObjects()
  }

  private static func cacheKey(_ key: ThumbnailKey, maxPixel: Int) -> NSString {
    "\(key.serverID.uuidString)/\(key.storageName)@\(PixelBucket.bucket(for: maxPixel))" as NSString
  }

  private static func cost(of image: UIImage) -> Int {
    guard let cgImage = image.cgImage else { return 1 }
    return max(cgImage.bytesPerRow * cgImage.height, 1)
  }
}
