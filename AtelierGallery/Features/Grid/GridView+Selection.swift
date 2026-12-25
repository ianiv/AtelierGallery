import SwiftUI

extension GridView {
  @ToolbarContentBuilder
  var toolbar: some ToolbarContent {
    @Bindable var app = app
    ToolbarItem(placement: .topBarTrailing) {
      GridFilterMenu(filter: $app.gridFilter)
    }
    if selection.isSelecting {
      ToolbarItem(placement: .topBarTrailing) {
        Button("Done", systemImage: "xmark", role: .close) { selection.end() }
          .accessibilityIdentifier("grid.selectDone")
      }
      ToolbarItem(placement: .bottomBar) {
        shareMenu
      }
      ToolbarSpacer(.flexible, placement: .bottomBar)
      if !selection.selected.isEmpty {
        ToolbarItem(placement: .bottomBar) {
          Button("Deselect All") { selection.deselectAll() }
            .accessibilityIdentifier("grid.deselectAll")
        }
      }
    } else if !model.images.isEmpty {
      ToolbarItem(placement: .topBarTrailing) {
        Button {
          selection.begin()
        } label: {
          Label("Select", systemImage: "checkmark.circle")
        }
        .labelStyle(.iconOnly)
        .accessibilityIdentifier("grid.select")
      }
    }
  }

  /// Shares the selection; a long press offers the opposite of the "Remove Metadata When Sharing" setting once. The
  /// label never changes: the system closes a toolbar menu whose label changes.
  private var shareMenu: some View {
    Menu {
      Button(alternateShareTitle, systemImage: "square.and.arrow.up") {
        share(removingMetadata: !removesMetadata)
      }
    } label: {
      Label("Share", systemImage: "square.and.arrow.up")
    } primaryAction: {
      share(removingMetadata: removesMetadata)
    }
    .disabled(selection.selected.isEmpty || !batch.isIdle)
    .background(ShareAnchor(presenter: batch.presenter))
    .accessibilityIdentifier("grid.share")
  }

  private var selectedImages: [GalleryImage] {
    selection.selected.compactMap(model.image(withID:))
  }

  var selectionTitle: String {
    let images = selectedImages
    let videos = images.count(where: \.isVideo)
    return GridSelection.title(images: images.count - videos, videos: videos)
  }

  var selectionSubtitle: String {
    let limit = "Up to \(GridSelection.limit)"
    return model.filter.isActive ? "\(limit) · \(model.filter.summary)" : limit
  }

  private var alternateShareTitle: String {
    let images = selectedImages
    let videos = images.count { sharesVideo($0) }
    let subject = BatchShareModel.noun(images: images.count - videos, videos: videos)
    return removesMetadata ? "Share \(subject) with Metadata" : "Share \(subject) without Metadata"
  }

  @ViewBuilder
  var limitHint: some View {
    if showsLimitHint {
      Text(Self.limitMessage)
        .font(.footnote.weight(.medium))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
        .padding(.bottom, 12)
        .transition(.move(edge: .bottom).combined(with: .opacity))
        .accessibilityIdentifier("grid.selectLimit")
    }
  }

  func showLimitHint() async {
    guard selection.limitHintCount > 0 else { return }
    AccessibilityNotification.Announcement(Self.limitMessage).post()
    withAnimation(.smooth) { showsLimitHint = true }
    try? await Task.sleep(for: .seconds(2))
    guard !Task.isCancelled else { return }
    withAnimation(.smooth) { showsLimitHint = false }
  }

  func selectionDrag(_ layout: GridLayout) -> SelectionDragGesture {
    SelectionDragGesture(
      isEnabled: selection.isSelecting,
      began: { start in
        drag.begin(at: start, layout: layout, order: model.images.map(\.id), selection: selection) { y in
          position.scrollTo(y: y)
        }
      },
      changed: { drag.move(to: $0) },
      ended: { drag.end() }
    )
  }

  /// After a refresh, loads the selected items again and drops those the Mac no longer lists.
  func reconcileSelection() async {
    guard selection.isSelecting else { return }
    let gone = await model.unshown(among: selection.selected)
    guard !gone.isEmpty else { return }
    selection.prune { !gone.contains($0) }
  }

  /// Escape leaves selection mode, but not while a batch's sheet, the share sheet or one of RootView's sheets or
  /// alerts is up: it closes those.
  var escapeEndsSelection: Bool {
    selection.isSelecting && batch.isIdle && app.pendingPairing == nil && !app.isShowingConnect && app.linkError == nil
  }

  func claimEscape() {
    if escapeEndsSelection {
      EscapeCommand.claim("Done Selecting", owner: escapeOwner) { selection.end() }
    } else {
      EscapeCommand.release(owner: escapeOwner)
    }
  }

  /// Drops selected items the grid no longer shows, after a filter change.
  func pruneSelection() {
    guard selection.isSelecting else { return }
    selection.prune { model.image(withID: $0) != nil }
    if model.images.isEmpty { selection.end() }
  }

  /// Whether a video shares its file rather than its poster frame: when the Mac serves videos or, offline, when the
  /// file is already on this device.
  private func sharesVideo(_ image: GalleryImage) -> Bool {
    guard image.isVideo, batch.servesVideos else { return false }
    if let info = app.serverInfo { return info.supportsVideo }
    return context.videos.cache.hasFile(for: OriginalKey(project: model.project, image: image.id))
  }

  private func share(removingMetadata: Bool) {
    let requests = model.images.filter { selection.isSelected($0.id) }.map { image in
      ShareModel.Request(
        image: image,
        project: model.project,
        removesMetadata: removingMetadata,
        sharesVideo: sharesVideo(image)
      )
    }
    batch.start(requests) { [selection] in selection.end() }
  }
}
