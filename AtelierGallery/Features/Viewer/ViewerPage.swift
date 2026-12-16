import SwiftUI
import UIKit

/// One image in the viewer: the grid's thumbnail at once, then the large thumbnail, then the original when the
/// zoom gate fires and an `OriginalUpgrader` supplies one.
///
/// The pager keeps neighbouring pages alive, so the upgrade runs only while the page is `isCurrent`.
struct ViewerPage: View {
  let image: GalleryImage
  let project: ProjectID
  let context: GalleryContext
  let isCurrent: Bool
  /// The screen's safe area. The pager ignores it so images can fill the screen, but the page's controls keep to it.
  let safeArea: EdgeInsets
  let onSingleTap: () -> Void
  let onZoomChange: (Bool) -> Void

  @Environment(\.originalUpgrader) private var upgrader
  @State private var displayed: UIImage?
  @State private var failure: GalleryError?
  @State private var gateBox = LazyBox<ZoomUpgradeGate>()
  @State private var isShowingOriginal = false
  @State private var wantsOriginal = false
  @State private var maxPixel: Int?
  @State private var upgradeProgress: Double?

  init(
    image: GalleryImage,
    project: ProjectID,
    context: GalleryContext,
    isCurrent: Bool,
    safeArea: EdgeInsets,
    gridSpec: GridThumbnailSpec?,
    onSingleTap: @escaping () -> Void,
    onZoomChange: @escaping (Bool) -> Void
  ) {
    self.image = image
    self.project = project
    self.context = context
    self.isCurrent = isCurrent
    self.safeArea = safeArea
    self.onSingleTap = onSingleTap
    self.onZoomChange = onZoomChange
    let seed = gridSpec.flatMap { spec in
      context.thumbnails.cached(context.thumbnailKey(image.id, in: project, size: spec.size), maxPixel: spec.maxPixel)
    }
    _displayed = State(initialValue: seed)
  }

  private var gate: ZoomUpgradeGate {
    gateBox { ZoomUpgradeGate() }
  }

  var body: some View {
    ZoomableImageView(
      image: displayed,
      onZoomScaleChange: { scale in
        gate.update(scale: scale)
        onZoomChange(scale > 1.01)
      },
      onSingleTap: onSingleTap
    )
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(image.accessibilitySummary)
    .accessibilityHint(image.prompt)
    .accessibilityAddTraits(.isImage)
    .overlay {
      if displayed == nil {
        if let failure {
          ContentUnavailableView(failure.title, systemImage: failure.symbolName, description: Text(failure.recovery))
        } else {
          ProgressView()
        }
      }
    }
    .overlay(alignment: .topTrailing) {
      if let upgradeProgress, !isStoreDownloadVisible {
        UpgradeProgressRing(progress: upgradeProgress)
          .padding(.top, safeArea.top + 12)
          .padding(.trailing, safeArea.trailing + 16)
          .transition(.opacity)
      }
    }
    .animation(.easeInOut(duration: 0.2), value: upgradeProgress == nil)
    .onGeometryChange(for: Int.self, of: { ViewerSizing.maxPixel(for: $0.size) }) { maxPixel = $0 }
    .task(id: maxPixel) { await loadLarge() }
    .task(id: gate.isArmed) {
      if await gate.waitForHold() { wantsOriginal = true }
    }
    .task(id: wantsOriginal && isCurrent) {
      guard wantsOriginal, isCurrent else { return }
      await upgrade()
      wantsOriginal = false
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("viewer.page.\(image.id.rawValue)")
  }

  /// The viewer shows a store download in its own status capsule, so the ring would repeat it.
  private var isStoreDownloadVisible: Bool {
    context.originals.downloads.download(for: image.id, in: project).isActive
  }

  private func loadLarge() async {
    guard let maxPixel, !isShowingOriginal else { return }
    let key = context.thumbnailKey(image.id, in: project, size: .large)
    if let cached = context.thumbnails.cached(key, maxPixel: maxPixel) {
      displayed = cached
      return
    }
    do {
      let large = try await context.thumbnails.image(for: key, maxPixel: maxPixel)
      if !isShowingOriginal { displayed = large }
      failure = nil
    } catch let error as GalleryError {
      failure = error
    } catch {
      return
    }
  }

  private func upgrade() async {
    guard let maxPixel else { return }
    let progress = $upgradeProgress
    progress.wrappedValue = 0
    defer { progress.wrappedValue = nil }
    do {
      let original = try await upgrader.originalImage(for: image, in: project, maxPixel: maxPixel) { fraction in
        if progress.wrappedValue != nil { progress.wrappedValue = fraction }
      }
      if let original {
        displayed = original
        isShowingOriginal = true
      }
    } catch {
      gate.reset()
    }
  }
}
