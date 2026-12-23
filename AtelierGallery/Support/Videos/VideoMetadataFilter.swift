@preconcurrency import AVFoundation
import Foundation

/// Removes metadata from a video by copying its video and audio samples into a new file, without decoding them.
///
/// Only the video and audio tracks are copied, so timed metadata tracks such as location go too. The new file gets no
/// movie or track metadata: no settings comment, prompt, encoder or dates. Colour, HDR and audio settings live in each
/// track's format description, which is copied with the samples, so the picture and sound are unchanged.
///
/// Samples are re-muxed rather than exported because `AVAssetExportSession`'s passthrough preset keeps the MP4's
/// encoding tool tag (©too) even with `metadata = []` and `.forSharing()`.
nonisolated enum VideoMetadataFilter {
  /// Writes `source` without its metadata to `destination`, as an MP4 or, for a `.mov` source, a QuickTime movie.
  @concurrent static func strip(_ source: URL, to destination: URL) async throws {
    let asset = AVURLAsset(url: source)
    let tracks: [AVAssetTrack]
    do {
      tracks = try await asset.load(.tracks).filter { $0.mediaType == .video || $0.mediaType == .audio }
    } catch {
      throw GalleryError.invalidResponse("The video couldn't be read, so its metadata couldn't be removed.")
    }
    guard tracks.contains(where: { $0.mediaType == .video }) else {
      throw GalleryError.invalidResponse("The file has no video, so its metadata couldn't be removed.")
    }
    let fileType: AVFileType = source.pathExtension.lowercased() == "mov" ? .mov : .mp4
    try? FileManager.default.removeItem(at: destination)
    let copier: Remux
    do {
      copier = try await Remux(asset: asset, tracks: tracks, destination: destination, fileType: fileType)
    } catch let error as GalleryError {
      throw error
    } catch {
      throw GalleryError.storageFailure(error.localizedDescription)
    }
    try await copier.run()
  }

  /// Whether `error`, or one it wraps, means the disk is full.
  static func isOutOfSpace(_ error: (any Error)?) -> Bool {
    guard let error = error as NSError? else { return false }
    switch (error.domain, error.code) {
    case (NSPOSIXErrorDomain, Int(ENOSPC)), (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError),
      (AVFoundationErrorDomain, AVError.Code.diskFull.rawValue):
      return true
    default:
      return isOutOfSpace(error.userInfo[NSUnderlyingErrorKey] as? any Error)
    }
  }
}

/// One copy from a reader to a writer, one task per track.
private nonisolated final class Remux {
  private let reader: AVAssetReader
  private let writer: AVAssetWriter
  private let pumps: [Pump]
  /// Where the earliest track starts, so a source whose samples don't begin at zero keeps its timing.
  private let start: CMTime

  init(asset: AVAsset, tracks: [AVAssetTrack], destination: URL, fileType: AVFileType) async throws {
    reader = try AVAssetReader(asset: asset)
    writer = try AVAssetWriter(outputURL: destination, fileType: fileType)
    writer.metadata = []
    writer.shouldOptimizeForNetworkUse = true
    var pumps: [Pump] = []
    var start = CMTime.positiveInfinity
    for track in tracks {
      start = CMTimeMinimum(start, try await track.load(.timeRange).start)
      let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
      let format = try await track.load(.formatDescriptions).first
      let input = AVAssetWriterInput(mediaType: track.mediaType, outputSettings: nil, sourceFormatHint: format)
      input.metadata = []
      if track.mediaType == .video {
        input.transform = try await track.load(.preferredTransform)
        input.mediaTimeScale = try await track.load(.naturalTimeScale)
      }
      guard reader.canAdd(output), writer.canAdd(input) else {
        throw GalleryError.invalidResponse("The video's tracks couldn't be copied, so its metadata couldn't be removed.")
      }
      pumps.append(Pump(provider: reader.outputProvider(for: output), receiver: writer.inputReceiver(for: input)))
    }
    self.pumps = pumps
    self.start = start.isNumeric ? start : .zero
  }

  func run() async throws {
    do {
      try reader.start()
      try writer.start()
    } catch {
      throw GalleryError.storageFailure(error.localizedDescription)
    }
    writer.startSession(atSourceTime: start)
    do {
      try await withThrowingTaskGroup(of: Void.self) { group in
        for pump in pumps {
          group.addTask { try await pump.run() }
        }
        try await group.waitForAll()
      }
    } catch {
      let writerError = writer.error
      reader.cancelReading()
      writer.cancelWriting()
      if error is CancellationError || Task.isCancelled { throw CancellationError() }
      if VideoMetadataFilter.isOutOfSpace(error) || VideoMetadataFilter.isOutOfSpace(writerError) {
        throw GalleryError.storageFailure((writerError ?? error).localizedDescription)
      }
      throw GalleryError.invalidResponse("The video's metadata couldn't be removed. \(error.localizedDescription)")
    }
    await writer.finishWriting()
    guard writer.status == .completed else {
      throw GalleryError.storageFailure(writer.error?.localizedDescription ?? "The video couldn't be copied.")
    }
  }
}

/// Moves one track's samples across. Each pump is used by one task only, so it can be handed to it.
private nonisolated final class Pump: @unchecked Sendable {
  private let provider: AVAssetReaderOutput.Provider<CMReadySampleBuffer<CMSampleBuffer.DynamicContent>>
  private let receiver: AVAssetWriterInput.SampleBufferReceiver

  init(
    provider: AVAssetReaderOutput.Provider<CMReadySampleBuffer<CMSampleBuffer.DynamicContent>>,
    receiver: AVAssetWriterInput.SampleBufferReceiver
  ) {
    self.provider = provider
    self.receiver = receiver
  }

  func run() async throws {
    while let sample = try await provider.next() {
      try Task.checkCancellation()
      try await receiver.append(sample)
    }
    receiver.finish()
  }
}
