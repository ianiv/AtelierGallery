import Foundation
import zlib

/// Removes metadata from a PNG by dropping chunks, without decoding or re-encoding the image.
///
/// The standard critical chunks and the ancillary chunks that change how pixels look are copied byte for byte; every
/// other ancillary chunk, such as text (prompts, XMP), EXIF and timestamps, is dropped. A critical chunk this filter
/// doesn't know, such as Apple's CgBI, fails the strip: dropping it or keeping it could leave an unreadable image.
/// Each chunk's CRC is checked as it is copied.
nonisolated enum PNGMetadataFilter {
  enum Failure: Error, Equatable {
    case notPNG
    case truncated
    case badCRC(String)
    case missingHeader
    case missingEnd
    /// A chunk type made of something other than ASCII letters.
    case badChunkType
    case unknownCriticalChunk(String)
  }

  static let criticalTypes: Set<String> = ["IHDR", "PLTE", "IDAT", "IEND"]

  /// Ancillary chunks about colour, transparency and rendering, kept because dropping them changes how an image looks.
  static let keptAncillaryTypes: Set<String> = [
    "iCCP", "sRGB", "gAMA", "cHRM", "cICP", "mDCv", "cLLi", "sBIT", "tRNS", "bKGD", "pHYs",
  ]

  struct Chunk: Equatable {
    let type: String
    /// The whole chunk, length, type, data and CRC, as offsets from the start of the PNG.
    let range: Range<Int>

    /// Critical chunks have an uppercase first letter; a decoder must understand them to show the image.
    var isCritical: Bool { type.first?.isUppercase == true }

    var isKept: Bool {
      PNGMetadataFilter.criticalTypes.contains(type) || PNGMetadataFilter.keptAncillaryTypes.contains(type)
    }
  }

  /// `png` without its metadata chunks. Anything after IEND is dropped too.
  static func strip(_ png: Data) throws(Failure) -> Data {
    let chunks = try chunks(of: png)
    var output = Data(capacity: png.count)
    output.append(OriginalCache.pngSignature)
    if let unknown = chunks.first(where: { $0.isCritical && !criticalTypes.contains($0.type) }) {
      throw .unknownCriticalChunk(unknown.type)
    }
    for chunk in chunks where chunk.isKept {
      output.append(png[(png.startIndex + chunk.range.lowerBound)..<(png.startIndex + chunk.range.upperBound)])
    }
    return output
  }

  /// Every chunk in `png` up to and including IEND, after checking the signature, lengths and CRCs.
  static func chunks(of png: Data) throws(Failure) -> [Chunk] {
    let bytes = png.startIndex
    guard png.count >= OriginalCache.pngSignature.count, png.prefix(OriginalCache.pngSignature.count) == OriginalCache.pngSignature
    else { throw .notPNG }
    var chunks: [Chunk] = []
    var offset = OriginalCache.pngSignature.count
    while true {
      guard png.count - offset >= 12 else { throw chunks.isEmpty ? .missingHeader : .missingEnd }
      let length = Int(readUInt32(png, at: bytes + offset))
      let dataStart = offset + 8
      guard length <= Int(Int32.max), png.count - dataStart - 4 >= length else { throw .truncated }
      let typeBytes = png[(bytes + offset + 4)..<(bytes + dataStart)]
      guard typeBytes.allSatisfy({ (0x41...0x5A).contains($0) || (0x61...0x7A).contains($0) }),
        let type = String(bytes: typeBytes, encoding: .ascii)
      else { throw .badChunkType }
      let end = dataStart + length + 4
      let expected = readUInt32(png, at: bytes + dataStart + length)
      guard crc(of: png, in: (offset + 4)..<(dataStart + length)) == expected else { throw .badCRC(type) }
      if chunks.isEmpty, type != "IHDR" { throw .missingHeader }
      chunks.append(Chunk(type: type, range: offset..<end))
      if type == "IEND" { return chunks }
      offset = end
    }
  }

  /// A chunk's bytes, for building PNGs: length, type, `data` and the CRC of type and data.
  static func encodeChunk(_ type: String, _ data: Data) -> Data {
    var chunk = Data()
    appendUInt32(&chunk, UInt32(data.count))
    var body = Data(type.utf8)
    body.append(data)
    chunk.append(body)
    appendUInt32(&chunk, crc(of: body, in: 0..<body.count))
    return chunk
  }

  // MARK: - Private

  private static func readUInt32(_ data: Data, at index: Data.Index) -> UInt32 {
    data[index..<(index + 4)].reduce(0) { $0 << 8 | UInt32($1) }
  }

  private static func appendUInt32(_ data: inout Data, _ value: UInt32) {
    data.append(contentsOf: [UInt8(value >> 24), UInt8(value >> 16 & 0xFF), UInt8(value >> 8 & 0xFF), UInt8(value & 0xFF)])
  }

  /// zlib's CRC-32, which PNG uses, over `range` counted from the start of `data`.
  private static func crc(of data: Data, in range: Range<Int>) -> UInt32 {
    data.withUnsafeBytes { buffer in
      var crc = crc32(0, nil, 0)
      var start = range.lowerBound
      while start < range.upperBound {
        let count = min(range.upperBound - start, Int(UInt32.max))
        crc = crc32(crc, buffer.baseAddress?.advanced(by: start).assumingMemoryBound(to: Bytef.self), uInt(count))
        start += count
      }
      return UInt32(crc)
    }
  }
}
