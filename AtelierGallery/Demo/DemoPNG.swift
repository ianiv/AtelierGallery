#if DEBUG
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// PNGs carrying the kinds of metadata Atelier writes into originals, so removing it can be tried against the demo.
nonisolated enum DemoPNG {
  /// `image` as a Display P3 PNG with an ICC profile (iCCP, cICP), EXIF (eXIf), XMP (iTXt), the generation settings
  /// as text (tEXt) and a timestamp (tIME).
  static func encode(_ image: CGImage, prompt: String, model: String, seed: UInt32) -> Data? {
    guard let displayP3 = CGColorSpace(name: CGColorSpace.displayP3), let tagged = image.copy(colorSpace: displayP3) else { return nil }
    let output = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
    else { return nil }
    let properties: [CFString: Any] = [
      kCGImagePropertyPNGDictionary: [
        kCGImagePropertyPNGDescription: prompt,
        kCGImagePropertyPNGSoftware: "Atelier",
      ],
      kCGImagePropertyExifDictionary: [
        kCGImagePropertyExifUserComment: "Seed: \(seed)",
        kCGImagePropertyExifDateTimeOriginal: "2026:12:16 10:00:00",
      ],
    ]
    CGImageDestinationAddImage(destination, tagged, properties as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return insertAfterHeader(
      output as Data,
      PNGMetadataFilter.encodeChunk("tEXt", Data("parameters\0\(prompt)\nModel: \(model), Seed: \(seed)".utf8))
        + PNGMetadataFilter.encodeChunk("tIME", Data([0x07, 0xEA, 12, 16, 10, 0, 0]))
    )
  }

  /// `chunks` inserted right after IHDR.
  static func insertAfterHeader(_ png: Data, _ chunks: Data) -> Data? {
    guard let header = (try? PNGMetadataFilter.chunks(of: png))?.first else { return nil }
    var result = png
    result.insert(contentsOf: chunks, at: png.startIndex + header.range.upperBound)
    return result
  }
}
#endif
