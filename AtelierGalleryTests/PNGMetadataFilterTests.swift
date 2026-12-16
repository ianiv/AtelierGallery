import CoreGraphics
import Foundation
import ImageIO
import Testing

@testable import AtelierGallery

struct PNGMetadataFilterTests {
  /// A demo original plus every other kind of chunk the filter must drop.
  nonisolated static func metadataPNG(side: Int = 64) throws -> Data {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(
      CGContext(
        data: nil,
        width: side,
        height: side,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: space,
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
      )
    )
    context.setFillColor(red: 0.9, green: 0.4, blue: 0.1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: side, height: side / 2))
    let image = try #require(context.makeImage())
    let demo = try #require(DemoPNG.encode(image, prompt: "A secret prompt", model: "H3 Image", seed: 42))
    let extra =
      PNGMetadataFilter.encodeChunk("zTXt", Data("Comment\0\0compressed".utf8))
      + PNGMetadataFilter.encodeChunk("prVt", Data("private".utf8))
      + PNGMetadataFilter.encodeChunk("sRGB", Data([0]))
      + PNGMetadataFilter.encodeChunk("pHYs", Data([0, 0, 0x0B, 0x13, 0, 0, 0x0B, 0x13, 1]))
    return try #require(DemoPNG.insertAfterHeader(demo, extra))
  }

  private func types(_ png: Data) throws -> [String] {
    try PNGMetadataFilter.chunks(of: png).map(\.type)
  }

  private func pixels(_ png: Data) throws -> Data {
    let source = try #require(CGImageSourceCreateWithData(png as CFData, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    return try #require(image.dataProvider?.data as Data?)
  }

  @Test func demoOriginalsCarryMetadata() throws {
    let types = try types(Self.metadataPNG())
    for type in ["tEXt", "iTXt", "eXIf", "tIME", "iCCP", "IDAT"] {
      #expect(types.contains(type), "missing \(type)")
    }
  }

  @Test func keepsColourChunksAndImageDataByteForByte() throws {
    let png = try Self.metadataPNG()
    let stripped = try PNGMetadataFilter.strip(png)
    let kept = try PNGMetadataFilter.chunks(of: stripped)
    #expect(kept.map(\.type).allSatisfy { ["IHDR", "iCCP", "cICP", "sRGB", "pHYs", "IDAT", "IEND"].contains($0) })
    #expect(kept.first?.type == "IHDR")
    #expect(kept.last?.type == "IEND")
    for type in ["iCCP", "cICP", "sRGB", "pHYs"] {
      #expect(kept.contains { $0.type == type }, "dropped \(type)")
    }
    let original = try PNGMetadataFilter.chunks(of: png).filter(\.isKept)
    #expect(original.count == kept.count)
    for (before, after) in zip(original, kept) {
      #expect(png[before.range] == stripped[after.range])
    }
    #expect(try pixels(png) == pixels(stripped))
  }

  @Test func dropsTextExifTimeAndUnknownChunks() throws {
    let png = try Self.metadataPNG()
    let stripped = try PNGMetadataFilter.strip(png)
    let types = try types(stripped)
    for type in ["tEXt", "zTXt", "iTXt", "eXIf", "tIME", "prVt"] {
      #expect(!types.contains(type), "kept \(type)")
    }
    #expect(stripped.firstRange(of: Data("A secret prompt".utf8)) == nil)
    #expect(stripped.firstRange(of: Data("Seed: 42".utf8)) == nil)
    #expect(stripped.firstRange(of: Data("x:xmpmeta".utf8)) == nil)
    #expect(stripped.count < png.count)
  }

  @Test func stripsAPNGThatHasNoMetadataToNoChange() throws {
    let stripped = try PNGMetadataFilter.strip(Self.metadataPNG())
    #expect(try PNGMetadataFilter.strip(stripped) == stripped)
  }

  @Test func dropsBytesAfterTheEnd() throws {
    let png = try Self.metadataPNG()
    let stripped = try PNGMetadataFilter.strip(png + Data("trailing".utf8))
    #expect(stripped == (try PNGMetadataFilter.strip(png)))
  }

  @Test func rejectsAFileThatIsNotAPNG() {
    #expect(throws: PNGMetadataFilter.Failure.notPNG) { try PNGMetadataFilter.strip(Data("GIF89a".utf8)) }
    #expect(throws: PNGMetadataFilter.Failure.notPNG) { try PNGMetadataFilter.strip(Data()) }
  }

  @Test func rejectsACorruptChunk() throws {
    var png = try Self.metadataPNG()
    let idat = try #require(try PNGMetadataFilter.chunks(of: png).first { $0.type == "IDAT" })
    png[idat.range.lowerBound + 10] ^= 0xFF
    #expect(throws: PNGMetadataFilter.Failure.badCRC("IDAT")) { try PNGMetadataFilter.strip(png) }
  }

  @Test func rejectsATruncatedPNG() throws {
    let png = try Self.metadataPNG()
    let idat = try #require(try PNGMetadataFilter.chunks(of: png).first { $0.type == "IDAT" })
    #expect(throws: PNGMetadataFilter.Failure.truncated) { try PNGMetadataFilter.strip(png.prefix(idat.range.upperBound - 3)) }
    let end = try #require(try PNGMetadataFilter.chunks(of: png).last)
    #expect(throws: PNGMetadataFilter.Failure.missingEnd) { try PNGMetadataFilter.strip(png.prefix(end.range.lowerBound)) }
  }

  @Test func rejectsAnUnknownCriticalChunk() throws {
    let png = try Self.metadataPNG()
    let header = try #require(try PNGMetadataFilter.chunks(of: png).first { $0.type == "IHDR" })
    var withCgBI = Data(png.prefix(header.range.upperBound))
    withCgBI.append(PNGMetadataFilter.encodeChunk("CgBI", Data([0x50, 0x00, 0x20, 0x06])))
    withCgBI.append(png.dropFirst(header.range.upperBound))
    #expect(throws: PNGMetadataFilter.Failure.unknownCriticalChunk("CgBI")) { try PNGMetadataFilter.strip(withCgBI) }
  }

  @Test func rejectsAChunkTypeThatIsNotLetters() throws {
    let png = try Self.metadataPNG()
    let header = try #require(try PNGMetadataFilter.chunks(of: png).first { $0.type == "IHDR" })
    var bad = Data(png.prefix(header.range.upperBound))
    bad.append(PNGMetadataFilter.encodeChunk("ab1d", Data()))
    bad.append(png.dropFirst(header.range.upperBound))
    #expect(throws: PNGMetadataFilter.Failure.badChunkType) { try PNGMetadataFilter.strip(bad) }
  }

  @Test func rejectsAPNGThatDoesNotStartWithAHeader() {
    let png = OriginalCache.pngSignature + PNGMetadataFilter.encodeChunk("IEND", Data())
    #expect(throws: PNGMetadataFilter.Failure.missingHeader) { try PNGMetadataFilter.strip(png) }
  }

  @Test func readsASliceOfLargerData() throws {
    let png = try Self.metadataPNG()
    let slice = (Data("prefix".utf8) + png).dropFirst(6)
    #expect(try PNGMetadataFilter.strip(slice) == PNGMetadataFilter.strip(png))
  }
}

@Suite(.timeLimit(.minutes(1)))
struct StrippedCopyTests {
  private let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
  private let key = OriginalKey(project: ProjectID("UG9ydHJhaXRz"), image: ImageID("42"))

  private func install(_ body: Data, in cache: OriginalCache) throws -> OriginalFile {
    let staging = cache.makeStagingFolder()
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    let url = staging.appending(component: "Portraits 30-42.png")
    try body.write(to: url)
    return try cache.install(OriginalFile(url: url, filename: "Portraits 30-42.png", isPoster: false), stagedIn: staging, for: key)
  }

  @Test func writesTheCopyBesideTheOriginalUnderTheSameName() async throws {
    let cache = OriginalCache(directory: directory)
    let png = try PNGMetadataFilterTests.metadataPNG()
    let original = try install(png, in: cache)
    let copy = try await cache.strippedCopy(of: original, for: key)
    #expect(copy.filename == original.filename)
    #expect(copy.url == cache.folder(for: key).appending(components: "stripped", "Portraits 30-42.png"))
    #expect(try Data(contentsOf: copy.url) == PNGMetadataFilter.strip(png))
    #expect(cache.file(for: key) == original)
    let staged = try FileManager.default.contentsOfDirectory(atPath: directory.appending(component: ".staging").path())
    #expect(staged.isEmpty)
  }

  @Test func reusesAnExistingCopy() async throws {
    let cache = OriginalCache(directory: directory)
    let original = try install(PNGMetadataFilterTests.metadataPNG(), in: cache)
    let first = try await cache.strippedCopy(of: original, for: key)
    let date = Date(timeIntervalSince1970: 1_000_000)
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: first.url.path(percentEncoded: false))
    let second = try await cache.strippedCopy(of: original, for: key)
    #expect(second == first)
    let values = try second.url.resourceValues(forKeys: [.contentModificationDateKey])
    #expect(values.contentModificationDate == date)
  }

  @Test func failsClearlyForAnOriginalThatIsNotAValidPNG() async throws {
    let cache = OriginalCache(directory: directory)
    let original = try install(OriginalCache.pngSignature + Data("junk".utf8), in: cache)
    await #expect(throws: GalleryError.self) { _ = try await cache.strippedCopy(of: original, for: key) }
    #expect(!FileManager.default.fileExists(atPath: cache.folder(for: key).appending(component: "stripped").path()))
  }

  @Test func trimCountsAndRemovesTheCopy() async throws {
    let cache = OriginalCache(directory: directory)
    let png = try PNGMetadataFilterTests.metadataPNG(side: 256)
    let original = try install(png, in: cache)
    let copy = try await cache.strippedCopy(of: original, for: key)
    let copySize = try #require(try copy.url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize)
    let originalSize = try #require(
      try original.url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize
    )
    await cache.trim(toBytes: originalSize + copySize)
    #expect(FileManager.default.fileExists(atPath: copy.url.path(percentEncoded: false)))
    await cache.trim(toBytes: originalSize + copySize - 1)
    #expect(!FileManager.default.fileExists(atPath: copy.url.path(percentEncoded: false)))
    #expect(cache.file(for: key) == nil)
  }

  @Test func purgeRemovesAForgottenServersCopies() async throws {
    let root = directory
    let server = UUID()
    let cache = OriginalCache(directory: CacheLocations.originals(for: server, root: root))
    let original = try install(PNGMetadataFilterTests.metadataPNG(), in: cache)
    let copy = try await cache.strippedCopy(of: original, for: key)
    try await Task.sleep(for: .milliseconds(20))
    await CacheLocations.purge(keeping: nil, root: root)
    #expect(!FileManager.default.fileExists(atPath: copy.url.path(percentEncoded: false)))
  }
}
