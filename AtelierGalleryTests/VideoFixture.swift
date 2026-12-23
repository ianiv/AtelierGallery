import AVFoundation
import CoreVideo
import Foundation
import VideoToolbox

/// Small movies written with `AVAssetWriter` for tests: HDR colour tags, and tracks that start at chosen times.
nonisolated enum VideoFixture {
  struct Colour: Sendable {
    let primaries: String
    let transfer: String
    let matrix: String

    static let hlg = Colour(
      primaries: AVVideoColorPrimaries_ITU_R_2020,
      transfer: AVVideoTransferFunction_ITU_R_2100_HLG,
      matrix: AVVideoYCbCrMatrix_ITU_R_2020
    )
    static let perceptualQuantizer = Colour(
      primaries: AVVideoColorPrimaries_ITU_R_2020,
      transfer: AVVideoTransferFunction_SMPTE_ST_2084_PQ,
      matrix: AVVideoYCbCrMatrix_ITU_R_2020
    )
  }

  static let size = 128
  static let framesPerSecond: Int32 = 12
  static let sampleRate = 44_100

  /// Writes a 10-bit HEVC movie with `colour`, its frames from `videoStart` for `seconds`, and, when `audioStart` is
  /// set, a tone from then to the video's end. The writer's session starts at the earlier of the two.
  static func write(
    to url: URL,
    colour: Colour,
    seconds: Int = 1,
    videoStart: CMTime = .zero,
    audioStart: CMTime? = nil
  ) async throws {
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let videoInput = AVAssetWriterInput(
      mediaType: .video,
      outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.hevc,
        AVVideoWidthKey: size,
        AVVideoHeightKey: size,
        AVVideoCompressionPropertiesKey: [AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main10_AutoLevel],
        AVVideoColorPropertiesKey: [
          AVVideoColorPrimariesKey: colour.primaries,
          AVVideoTransferFunctionKey: colour.transfer,
          AVVideoYCbCrMatrixKey: colour.matrix,
        ],
      ]
    )
    guard writer.canAdd(videoInput) else { throw URLError(.cannotCreateFile) }
    let video = FramePump(writer.inputPixelBufferReceiver(for: videoInput, pixelBufferAttributes: nil))
    var tone: TonePump?
    if audioStart != nil {
      let audioInput = AVAssetWriterInput(
        mediaType: .audio,
        outputSettings: [
          AVFormatIDKey: kAudioFormatMPEG4AAC,
          AVSampleRateKey: sampleRate,
          AVNumberOfChannelsKey: 1,
        ]
      )
      guard writer.canAdd(audioInput) else { throw URLError(.cannotCreateFile) }
      tone = TonePump(writer.inputReceiver(for: audioInput))
    }
    try writer.start()
    writer.startSession(atSourceTime: CMTimeMinimum(videoStart, audioStart ?? videoStart))
    let end = videoStart + CMTime(value: CMTimeValue(seconds), timescale: 1)
    try await withThrowingTaskGroup(of: Void.self) { group in
      group.addTask { try await video.feed(from: videoStart, frames: seconds * Int(framesPerSecond)) }
      if let tone, let audioStart {
        group.addTask { try await tone.feed(from: audioStart, to: end) }
      }
      try await group.waitForAll()
    }
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? URLError(.cannotCreateFile) }
  }

  /// Each track's first presentation time, read back from the file, by media type.
  static func firstSampleTimes(of url: URL) async throws -> [AVMediaType: CMTime] {
    let asset = AVURLAsset(url: url)
    var times: [AVMediaType: CMTime] = [:]
    for track in try await asset.load(.tracks) {
      let reader = try AVAssetReader(asset: asset)
      let provider = reader.outputProvider(for: AVAssetReaderTrackOutput(track: track, outputSettings: nil))
      try reader.start()
      if let sample = try await provider.next() {
        times[track.mediaType] = sample.presentationTimeStamp
      }
      reader.cancelReading()
    }
    return times
  }
}

/// Each pump is used by one task only.
private nonisolated final class FramePump: @unchecked Sendable {
  private let receiver: AVAssetWriterInput.PixelBufferReceiver

  init(_ receiver: AVAssetWriterInput.PixelBufferReceiver) {
    self.receiver = receiver
  }

  func feed(from start: CMTime, frames: Int) async throws {
    for index in 0..<frames {
      var buffer: CVPixelBuffer?
      let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
      CVPixelBufferCreate(
        nil, VideoFixture.size, VideoFixture.size, kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange, attributes, &buffer
      )
      guard let buffer else { throw URLError(.cannotCreateFile) }
      fill(buffer, shade: UInt16(64 + index * 8))
      let time = start + CMTime(value: CMTimeValue(index), timescale: VideoFixture.framesPerSecond)
      try await receiver.append(CVReadOnlyPixelBuffer(unsafeBuffer: buffer), with: time)
    }
    receiver.finish()
  }

  /// 10-bit samples sit in the top bits of each 16-bit word.
  private func fill(_ buffer: CVPixelBuffer, shade: UInt16) {
    CVPixelBufferLockBaseAddress(buffer, [])
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    for plane in 0..<CVPixelBufferGetPlaneCount(buffer) {
      guard let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane) else { continue }
      let words = CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane) / 2
      let value = (plane == 0 ? shade : 512) << 6
      base.bindMemory(to: UInt16.self, capacity: words).update(repeating: value, count: words)
    }
  }
}

private nonisolated final class TonePump: @unchecked Sendable {
  private let receiver: AVAssetWriterInput.SampleBufferReceiver

  init(_ receiver: AVAssetWriterInput.SampleBufferReceiver) {
    self.receiver = receiver
  }

  func feed(from start: CMTime, to end: CMTime) async throws {
    let rate = VideoFixture.sampleRate
    let first = Int(CMTimeConvertScale(start, timescale: CMTimeScale(rate), method: .roundHalfAwayFromZero).value)
    let last = Int(CMTimeConvertScale(end, timescale: CMTimeScale(rate), method: .roundHalfAwayFromZero).value)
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
    var offset = first
    while offset < last {
      let count = min(4096, last - offset)
      let samples = (0..<count).map { Int16(sin(Double(offset + $0) * 2 * .pi * 440 / Double(rate)) * 4000) }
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
