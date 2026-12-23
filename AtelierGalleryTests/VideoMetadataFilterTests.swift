import AVFoundation
import Foundation
import Testing

@testable import AtelierGallery

@Suite(.timeLimit(.minutes(1)))
struct VideoMetadataFilterTests {
  private let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)

  private struct Track: Equatable {
    let mediaType: AVMediaType
    let codec: FourCharCode
    let colorPrimaries: String?
    let transferFunction: String?
    let matrix: String?
  }

  private func demoVideo() async throws -> URL {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let project = DemoFixtures.projects[0]
    let url = directory.appending(component: "demo.mp4")
    try await DemoVideo.write(DemoFixtures.image(at: 16, in: project), index: 16, to: url)
    return url
  }

  private func tracks(of url: URL) async throws -> [Track] {
    var tracks: [Track] = []
    for track in try await AVURLAsset(url: url).load(.tracks) {
      let format = try #require(try await track.load(.formatDescriptions).first)
      func value(_ key: CFString) -> String? {
        CMFormatDescriptionGetExtension(format, extensionKey: key) as? String
      }
      tracks.append(
        Track(
          mediaType: track.mediaType,
          codec: CMFormatDescriptionGetMediaSubType(format),
          colorPrimaries: value(kCMFormatDescriptionExtension_ColorPrimaries),
          transferFunction: value(kCMFormatDescriptionExtension_TransferFunction),
          matrix: value(kCMFormatDescriptionExtension_YCbCrMatrix)
        )
      )
    }
    return tracks.sorted { $0.mediaType.rawValue < $1.mediaType.rawValue }
  }

  private func strings(in items: [AVMetadataItem]) async throws -> [String] {
    var values: [String] = []
    for item in items {
      if let value = try await item.load(.stringValue) { values.append(value) }
    }
    return values
  }

  @Test func demoVideoCarriesAtelierMetadata() async throws {
    let url = try await demoVideo()
    let asset = AVURLAsset(url: url)
    let identifiers = try await asset.load(.metadata).compactMap(\.identifier)
    #expect(identifiers.contains(.iTunesMetadataUserComment))
    #expect(identifiers.contains(.iTunesMetadataReleaseDate))
    #expect(try await strings(in: asset.load(.metadata)).contains { $0.contains(DemoVideo.settingsMarker) })
    let tracks = try await tracks(of: url)
    #expect(tracks.map(\.mediaType) == [.audio, .video])
    #expect(tracks.last?.codec == kCMVideoCodecType_HEVC)
    #expect(tracks.last?.colorPrimaries == kCMFormatDescriptionColorPrimaries_ITU_R_709_2 as String)
  }

  @Test func stripRemovesSettingsAndDatesButKeepsTracksAndColour() async throws {
    let source = try await demoVideo()
    let stripped = directory.appending(component: "stripped.mp4")
    try await VideoMetadataFilter.strip(source, to: stripped)

    let asset = AVURLAsset(url: stripped)
    #expect(try await asset.load(.metadata).isEmpty)
    #expect(try await asset.load(.commonMetadata).isEmpty)
    for track in try await asset.load(.tracks) {
      #expect(try await track.load(.metadata).isEmpty)
    }
    let bytes = try Data(contentsOf: stripped)
    for marker in ["udta", "ilst", DemoVideo.settingsMarker, "Atelier"] {
      #expect(bytes.range(of: Data(marker.utf8)) == nil, "\(marker) should be gone")
    }
    #expect(bytes.range(of: Data([0xA9]) + Data("day".utf8)) == nil)
    #expect(bytes.range(of: Data([0xA9]) + Data("cmt".utf8)) == nil)

    #expect(try await tracks(of: stripped) == tracks(of: source))
    let sourceDuration = try await AVURLAsset(url: source).load(.duration).seconds
    #expect(abs(try await asset.load(.duration).seconds - sourceDuration) < 0.05)
    #expect(try await asset.load(.isPlayable))
  }

  @Test func cacheKeepsTheStrippedCopyBesideTheVideo() async throws {
    let source = try await demoVideo()
    let cache = VideoCache(directory: directory.appending(component: "cache"))
    let key = OriginalKey(project: ProjectID("UG9ydHJhaXRz"), image: ImageID("12984"))
    let staging = cache.makeStagingFolder()
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: source, to: staging.appending(component: "Portraits 16.mp4"))
    let file = try cache.install(
      OriginalFile(url: staging, filename: "Portraits 16.mp4", isPoster: false), stagedIn: staging, for: key
    )
    let copy = try await cache.strippedCopy(of: file, for: key)
    #expect(copy.filename == "Portraits 16.mp4")
    #expect(copy.url.deletingLastPathComponent().lastPathComponent == "stripped")
    #expect(try await AVURLAsset(url: copy.url).load(.metadata).isEmpty)
    #expect(cache.file(for: key) == file)
    #expect(try await cache.strippedCopy(of: file, for: key) == copy)
  }

  @Test(arguments: [("hlg", VideoFixture.Colour.hlg), ("pq", VideoFixture.Colour.perceptualQuantizer)])
  func keepsHDRColour(name: String, colour: VideoFixture.Colour) async throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let source = directory.appending(component: "\(name).mp4")
    try await VideoFixture.write(to: source, colour: colour)
    let stripped = directory.appending(component: "\(name)-stripped.mp4")
    try await VideoMetadataFilter.strip(source, to: stripped)
    let track = try #require(try await tracks(of: stripped).first)
    #expect(track.codec == kCMVideoCodecType_HEVC)
    #expect(track.transferFunction == colour.transfer)
    #expect(track.colorPrimaries == colour.primaries)
    #expect(track.matrix == colour.matrix)
    let bitDepth: (URL) async throws -> Int? = { url in
      let format = try await AVURLAsset(url: url).load(.tracks).first?.load(.formatDescriptions).first
      return format.flatMap { CMFormatDescriptionGetExtension($0, extensionKey: kCMFormatDescriptionExtension_BitsPerComponent) as? Int }
    }
    #expect(try await bitDepth(stripped) == bitDepth(source))
  }

  @Test func keepsAudioAndVideoAligned() async throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let half = CMTime(value: 1, timescale: 2)
    let layouts: [(video: CMTime, audio: CMTime)] = [
      (.zero, half), (half, .zero), (CMTime(value: 2, timescale: 1), CMTime(value: 2, timescale: 1)),
    ]
    for (index, layout) in layouts.enumerated() {
      let source = directory.appending(component: "aligned-\(index).mp4")
      try await VideoFixture.write(to: source, colour: .hlg, videoStart: layout.video, audioStart: layout.audio)
      let stripped = directory.appending(component: "aligned-\(index)-stripped.mp4")
      try await VideoMetadataFilter.strip(source, to: stripped)
      let before = try await VideoFixture.firstSampleTimes(of: source)
      let after = try await VideoFixture.firstSampleTimes(of: stripped)
      let offset: ([AVMediaType: CMTime]) throws -> Double = { times in
        try #require(times[.audio]).seconds - #require(times[.video]).seconds
      }
      #expect(abs(try offset(after) - offset(before)) < 0.03, "Layout \(index): audio stays in step with video")
      #expect(abs(try #require(after[.video]).seconds - #require(before[.video]).seconds) < 0.03, "Layout \(index)")
      let sourceDuration = try await AVURLAsset(url: source).load(.duration).seconds
      #expect(abs(try await AVURLAsset(url: stripped).load(.duration).seconds - sourceDuration) < 0.05, "Layout \(index)")
    }
  }

  @Test func aFullDiskIsAStorageFailure() {
    let full = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOSPC))
    #expect(VideoMetadataFilter.isOutOfSpace(full))
    #expect(VideoMetadataFilter.isOutOfSpace(NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)))
    #expect(VideoMetadataFilter.isOutOfSpace(AVError(.diskFull)))
    #expect(VideoMetadataFilter.isOutOfSpace(NSError(domain: "Wrapper", code: 1, userInfo: [NSUnderlyingErrorKey: full])))
    #expect(!VideoMetadataFilter.isOutOfSpace(NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))))
    #expect(!VideoMetadataFilter.isOutOfSpace(nil))
    for code in [URLError.Code.cannotWriteToFile, .cannotCreateFile] {
      #expect(GalleryError.mapTransport(URLError(code)) as? GalleryError == .storageFailure(URLError(code).localizedDescription))
    }
  }

  @Test func refusesAFileWithoutVideo() async throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let bogus = directory.appending(component: "bogus.mp4")
    try Data("not a movie".utf8).write(to: bogus)
    await #expect(throws: GalleryError.self) {
      try await VideoMetadataFilter.strip(bogus, to: directory.appending(component: "out.mp4"))
    }
  }
}
