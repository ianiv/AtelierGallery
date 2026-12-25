import Foundation

extension BatchShareModel {
  convenience init(context: GalleryContext) {
    self.init(
      store: context.originals,
      videos: context.videos,
      presenter: SharePresenter(),
      thumbnail: { image, project in
        let key = context.thumbnailKey(image, in: project, size: .small)
        return try? await context.thumbnails.image(for: key, maxPixel: 512)
      }
    )
  }

  var isIdle: Bool { phase == .idle }

  var isShowingModal: Bool {
    switch phase {
    case .working, .failed: true
    case .ready: isModalOnScreen
    case .idle, .checking, .handingOff, .presenting: false
    }
  }

  var servesVideos: Bool { source.servesVideos }

  var doneCount: Int { states.count { $0.file != nil } }

  /// The bytes of the files that are ready.
  var doneBytes: Int64 {
    states.reduce(0) { total, state in
      if case .done(_, let bytes) = state { total + bytes } else { total }
    }
  }

  /// How far the whole batch is: finished items, plus the part of each download under way.
  var fraction: Double {
    guard !requests.isEmpty else { return 0 }
    let sum = requests.indices.reduce(0.0) { total, index in
      switch states[index] {
      case .done, .preparing: total + 1
      case .fetching: total + downloadFraction(of: index)
      case .waiting, .failed: total
      }
    }
    return min(max(sum / Double(requests.count), 0), 1)
  }

  /// Whether any item waits out a busy Mac, so a countdown needs redrawing every second.
  var isWaitingToRetry: Bool {
    requests.indices.contains { index in
      guard states[index] == .fetching else { return false }
      return videoDownload(at: index)?.isWaitingToRetry ?? downloads.download(for: requests[index].key).isWaitingToRetry
    }
  }

  /// What the batch is waiting on, from the item furthest from done.
  func activity(at date: Date) -> String {
    let fetching = requests.indices.filter { states[$0] == .fetching }
    let retryDates = fetching.compactMap { index -> Date? in
      if let video = videoDownload(at: index) { return video.isWaitingToRetry ? video.retryDate ?? date : nil }
      let download = downloads.download(for: requests[index].key)
      return download.isWaitingToRetry ? download.retryDate ?? date : nil
    }
    if let soonest = retryDates.min() {
      return "Mac is busy. \(OriginalDownloadStatus.countdown(to: soonest, at: date))"
    }
    let encodes = fetching.compactMap { index -> Double?? in
      guard case .preparing(let progress) = videoDownload(at: index)?.state else { return nil }
      return progress
    }
    if let first = encodes.first {
      let subject = encodes.count == 1 ? "a video" : "\(encodes.count) videos"
      guard let progress = first else { return "Mac is encoding \(subject)…" }
      return "Mac is encoding \(subject) · \(OriginalDownloadStatus.percent(progress))"
    }
    let rendering = fetching.filter { index in
      guard videoDownload(at: index) == nil else { return false }
      let download = downloads.download(for: requests[index].key)
      return download.state != .downloading || download.fraction == 0
    }
    if !rendering.isEmpty {
      let posters = rendering.allSatisfy { requests[$0].image.isVideo }
      let noun = posters ? "poster frame" : "original"
      return rendering.count == 1 ? "Mac is preparing the \(noun)…" : "Mac is preparing \(rendering.count) \(noun)s…"
    }
    if !fetching.isEmpty { return "Downloading…" }
    if states.contains(.preparing) { return "Removing metadata" }
    return "Preparing…"
  }

  /// "5 Items", "3 Images", "1 Video": what the batch shares, counting poster frames as images.
  var noun: String {
    Self.noun(images: requests.count { !$0.sharesVideo }, videos: requests.count(where: \.sharesVideo))
  }

  static func noun(images: Int, videos: Int) -> String {
    switch (images, videos) {
    case (_, 0): images == 1 ? "1 Image" : "\(images) Images"
    case (0, _): videos == 1 ? "1 Video" : "\(videos) Videos"
    default: "\(images + videos) Items"
    }
  }

  /// The share sheet's header, such as "2 Images and 1 Video".
  static func sheetTitle(images: Int, videos: Int) -> String {
    let parts = [
      images == 0 ? nil : images == 1 ? "1 Image" : "\(images) Images",
      videos == 0 ? nil : videos == 1 ? "1 Video" : "\(videos) Videos",
    ]
    return parts.compactMap(\.self).joined(separator: " and ")
  }

  static func availableSpace() -> Int64? {
    let values = try? URL.temporaryDirectory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
    return values?.volumeAvailableCapacityForImportantUsage
  }

  func videoDownload(at index: Int) -> VideoDownload? {
    requests[index].sharesVideo ? videoDownloads?.download(for: requests[index].key) : nil
  }

  func downloadFraction(of index: Int) -> Double {
    videoDownload(at: index)?.fraction ?? downloads.download(for: requests[index].key).fraction
  }
}
