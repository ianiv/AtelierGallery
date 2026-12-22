#if DEBUG
@preconcurrency import AVFoundation
import CoreMedia
import Foundation
import Synchronization
import UIKit

extension DemoServer {
  /// How many times a video is answered "preparing" before its file is served.
  static let videoPreparingAnswers = 3
  static let slowVideoPreparingAnswers = 10

  /// Answers 202 a few times while "encoding", then serves an MP4 made from the fixture's frames, as contract v1.3
  /// describes. The file carries Atelier-like metadata, so stripping it can be seen.
  func video(at index: Int, in project: DemoFixtures.Project, ifNoneMatch: String?) async -> DemoResponse {
    let image = DemoFixtures.image(at: index, in: project)
    guard image.isVideo else { return error(404, "not_a_video", "This item is a still image.") }
    let etag = "\"v1-\(image.id.rawValue)-hevc\""
    if ifNoneMatch == etag { return DemoResponse(status: 304, headers: ["ETag": etag]) }
    let requests = videoRequests.count("\(project.id)/\(image.id)")
    if scenario == .videoFails, requests.isMultiple(of: 2) {
      return error(500, "internal", "The video couldn't be encoded.")
    }
    let preparing = scenario == .videoSlow ? Self.slowVideoPreparingAnswers : Self.videoPreparingAnswers
    let file = Task { try await DemoVideo.file(for: image, index: index, in: project) }
    if requests <= preparing || scenario == .videoFails {
      let unknown = scenario == .videoSlow ? 2 : 0
      let progress: Double? = requests <= unknown ? nil : Double(requests) / Double(preparing + 1)
      var response = json(VideoPreparing(progress: progress))
      response.status = 202
      response.headers["Retry-After"] = "1"
      return response
    }
    guard let url = try? await file.value, let body = try? Data(contentsOf: url, options: .alwaysMapped) else {
      return error(500, "internal", "The demo video couldn't be written.")
    }
    return DemoResponse(
      status: 200,
      headers: [
        "Content-Type": "video/mp4",
        "Cache-Control": "private, max-age=31536000, immutable",
        "ETag": etag,
        "Content-Disposition": Self.contentDisposition("\(project.name) \(index)-\(image.seed).mp4"),
      ],
      body: body,
      transferTime: scenario == .videoSlow ? .seconds(6) : originalTime / 2
    )
  }
}

private nonisolated struct VideoPreparing: Encodable {
  let status = "preparing"
  let progress: Double?

  func encode(to encoder: any Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(status, forKey: .status)
    try container.encode(progress, forKey: .progress)
  }

  enum CodingKeys: String, CodingKey {
    case status
    case progress
  }
}

/// Writes small HEVC MP4s for the demo server: a few seconds of a fixture's frame with a moving dot, a tone, and
/// metadata like Atelier's (settings in the comment, the prompt, the encoder and a date). Each is written once into
/// temporary storage and reused.
nonisolated enum DemoVideo {
  static let framesPerSecond = 12
  static let frameCount = 72
  static let sampleRate = 44_100
  static let settingsMarker = "atelier-demo-settings"

  private static let writes = Mutex<[String: Task<URL, any Error>]>([:])

  static var directory: URL {
    FileManager.default.temporaryDirectory.appending(component: "DemoVideos", directoryHint: .isDirectory)
  }

  static func file(for image: GalleryImage, index: Int, in project: DemoFixtures.Project) async throws -> URL {
    let name = "\(project.id.rawValue)-\(image.id.rawValue)-\(frameCount).mp4"
    let url = directory.appending(component: name, directoryHint: .notDirectory)
    let task = writes.withLock { writes in
      if let task = writes[name] { return task }
      let task = Task<URL, any Error> {
        if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) { return url }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let staged = directory.appending(component: "\(UUID().uuidString).mp4", directoryHint: .notDirectory)
        try await write(image, index: index, to: staged)
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: staged, to: url)
        return url
      }
      writes[name] = task
      return task
    }
    do {
      return try await task.value
    } catch {
      _ = writes.withLock { $0.removeValue(forKey: name) }
      throw error
    }
  }

  /// The metadata the demo server's videos carry, as Atelier writes it into MP4s.
  static func metadata(for image: GalleryImage) -> [AVMetadataItem] {
    func item(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
      let item = AVMutableMetadataItem()
      item.identifier = identifier
      item.value = value as NSString
      item.dataType = kCMMetadataBaseDataType_UTF8 as String
      return item
    }
    let settings = #"{"\#(settingsMarker)":true,"prompt":"\#(image.prompt)","seed":\#(image.seed)}"#
    return [
      item(.iTunesMetadataUserComment, settings),
      item(.iTunesMetadataDescription, image.prompt),
      item(.iTunesMetadataEncodingTool, "Atelier"),
      item(.iTunesMetadataReleaseDate, image.createdAt.formatted(.iso8601)),
    ]
  }

  static func write(_ image: GalleryImage, index: Int, to url: URL) async throws {
    let base = DemoServer.render(image, index: index, shortSide: 360)
    guard let frame = base.cgImage else { throw URLError(.cannotCreateFile) }
    let width = frame.width / 16 * 16
    let height = frame.height / 16 * 16
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    writer.metadata = metadata(for: image)
    var videoSettings: [String: Any] = [
      AVVideoCodecKey: AVVideoCodecType.hevc,
      AVVideoWidthKey: width,
      AVVideoHeightKey: height,
      AVVideoColorPropertiesKey: [
        AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
        AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
        AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
      ],
    ]
    if !writer.canApply(outputSettings: videoSettings, forMediaType: .video) {
      videoSettings[AVVideoCodecKey] = AVVideoCodecType.h264
    }
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
    let audioInput = AVAssetWriterInput(
      mediaType: .audio,
      outputSettings: [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVSampleRateKey: sampleRate,
        AVNumberOfChannelsKey: 1,
        AVEncoderBitRateKey: 64_000,
      ]
    )
    guard writer.canAdd(videoInput), writer.canAdd(audioInput) else { throw URLError(.cannotCreateFile) }
    let frames = FrameSource(base: frame, width: width, height: height)
    let video = Feeder(writer.inputPixelBufferReceiver(for: videoInput, pixelBufferAttributes: nil))
    let audio = AudioFeeder(writer.inputReceiver(for: audioInput))
    try writer.start()
    writer.startSession(atSourceTime: .zero)
    do {
      try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask { try await video.feed(frames) }
        group.addTask { try await audio.feed() }
        try await group.waitForAll()
      }
    } catch {
      writer.cancelWriting()
      throw error
    }
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? URLError(.cannotCreateFile) }
  }
}

/// Draws the demo frames: the fixture's picture with a dot crossing it.
private nonisolated struct FrameSource: @unchecked Sendable {
  let base: CGImage
  let width: Int
  let height: Int

  func pixelBuffer(_ index: Int) throws -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
    CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, attributes, &buffer)
    guard let buffer else { throw URLError(.cannotCreateFile) }
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard
      let context = CGContext(
        data: CVPixelBufferGetBaseAddress(buffer),
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
        space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
      )
    else { throw URLError(.cannotCreateFile) }
    context.draw(base, in: CGRect(x: 0, y: 0, width: width, height: height))
    let fraction = Double(index) / Double(DemoVideo.frameCount - 1)
    let diameter = Double(min(width, height)) * 0.12
    let x = (Double(width) - diameter) * fraction
    context.setFillColor(UIColor.white.withAlphaComponent(0.9).cgColor)
    context.fillEllipse(in: CGRect(x: x, y: diameter * 0.5, width: diameter, height: diameter))
    return buffer
  }
}

/// Each feeder is used by one task only.
private nonisolated final class Feeder: @unchecked Sendable {
  private let receiver: AVAssetWriterInput.PixelBufferReceiver

  init(_ receiver: AVAssetWriterInput.PixelBufferReceiver) {
    self.receiver = receiver
  }

  func feed(_ frames: FrameSource) async throws {
    for index in 0..<DemoVideo.frameCount {
      let buffer = CVReadOnlyPixelBuffer(unsafeBuffer: try frames.pixelBuffer(index))
      try await receiver.append(buffer, with: CMTime(value: CMTimeValue(index), timescale: CMTimeScale(DemoVideo.framesPerSecond)))
    }
    receiver.finish()
  }
}

private nonisolated final class AudioFeeder: @unchecked Sendable {
  private let receiver: AVAssetWriterInput.SampleBufferReceiver

  init(_ receiver: AVAssetWriterInput.SampleBufferReceiver) {
    self.receiver = receiver
  }

  /// A quiet 440 Hz tone as long as the video, as 16-bit PCM for the writer to encode.
  func feed() async throws {
    let rate = DemoVideo.sampleRate
    let total = rate * DemoVideo.frameCount / DemoVideo.framesPerSecond
    var description = AudioStreamBasicDescription(
      mSampleRate: Double(rate),
      mFormatID: kAudioFormatLinearPCM,
      mFormatFlags: kAudioFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
      mBytesPerPacket: 2,
      mFramesPerPacket: 1,
      mBytesPerFrame: 2,
      mChannelsPerFrame: 1,
      mBitsPerChannel: 16,
      mReserved: 0
    )
    var format: CMAudioFormatDescription?
    CMAudioFormatDescriptionCreate(
      allocator: nil, asbd: &description, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
      extensions: nil, formatDescriptionOut: &format
    )
    guard let format else { throw URLError(.cannotCreateFile) }
    var offset = 0
    while offset < total {
      let count = min(4096, total - offset)
      var samples = [Int16](repeating: 0, count: count)
      for sample in 0..<count {
        samples[sample] = Int16(sin(Double(offset + sample) * 2 * .pi * 440 / Double(rate)) * 4000)
      }
      var block: CMBlockBuffer?
      CMBlockBufferCreateWithMemoryBlock(
        allocator: nil, memoryBlock: nil, blockLength: count * 2, blockAllocator: nil, customBlockSource: nil,
        offsetToData: 0, dataLength: count * 2, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block
      )
      guard let block else { throw URLError(.cannotCreateFile) }
      samples.withUnsafeBytes { bytes in
        if let base = bytes.baseAddress {
          _ = CMBlockBufferReplaceDataBytes(with: base, blockBuffer: block, offsetIntoDestination: 0, dataLength: count * 2)
        }
      }
      var buffer: CMSampleBuffer?
      CMAudioSampleBufferCreateReadyWithPacketDescriptions(
        allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: count,
        presentationTimeStamp: CMTime(value: CMTimeValue(offset), timescale: CMTimeScale(rate)),
        packetDescriptions: nil, sampleBufferOut: &buffer
      )
      guard let buffer else { throw URLError(.cannotCreateFile) }
      try await receiver.append(CMReadySampleBuffer(unsafeBuffer: buffer))
      offset += count
    }
    receiver.finish()
  }
}
#endif
