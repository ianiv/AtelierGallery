import SwiftUI
import UIKit

/// Pinch, pan and double-tap zoom for one image. SwiftUI has no zoomable container, so this wraps UIScrollView.
struct ZoomableImageView: UIViewRepresentable {
  let image: UIImage?
  var maximumZoomScale: CGFloat = 6
  var doubleTapZoomScale: CGFloat = 2.5
  let onZoomScaleChange: (CGFloat) -> Void
  let onSingleTap: () -> Void

  func makeUIView(context: Context) -> ZoomingScrollView {
    let view = ZoomingScrollView()
    view.delegate = context.coordinator
    view.maximumZoomScale = maximumZoomScale

    let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTapped(_:)))
    doubleTap.numberOfTapsRequired = 2
    view.addGestureRecognizer(doubleTap)

    let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.singleTapped(_:)))
    singleTap.require(toFail: doubleTap)
    view.addGestureRecognizer(singleTap)
    return view
  }

  func updateUIView(_ view: ZoomingScrollView, context: Context) {
    context.coordinator.parent = self
    view.maximumZoomScale = maximumZoomScale
    view.display(image)
  }

  func makeCoordinator() -> Coordinator {
    Coordinator(parent: self)
  }

  final class Coordinator: NSObject, UIScrollViewDelegate {
    var parent: ZoomableImageView
    private var reportedScale: CGFloat = 1

    init(parent: ZoomableImageView) {
      self.parent = parent
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
      (scrollView as? ZoomingScrollView)?.imageView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
      (scrollView as? ZoomingScrollView)?.centerContent()
      guard scrollView.zoomScale != reportedScale else { return }
      reportedScale = scrollView.zoomScale
      parent.onZoomScaleChange(scrollView.zoomScale)
    }

    @objc func doubleTapped(_ recognizer: UITapGestureRecognizer) {
      guard let view = recognizer.view as? ZoomingScrollView else { return }
      if view.zoomScale > view.minimumZoomScale + 0.01 {
        view.setZoomScale(view.minimumZoomScale, animated: true)
      } else {
        view.zoom(at: recognizer.location(in: view.imageView), scale: parent.doubleTapZoomScale)
      }
    }

    @objc func singleTapped(_ recognizer: UITapGestureRecognizer) {
      parent.onSingleTap()
    }
  }
}

/// Lays the image out aspect-fit at zoom 1 and keeps it centred while zoomed out.
final class ZoomingScrollView: UIScrollView {
  let imageView = UIImageView()
  private var laidOutBounds = CGSize.zero
  private var laidOutAspect: CGFloat?

  override init(frame: CGRect) {
    super.init(frame: frame)
    showsHorizontalScrollIndicator = false
    showsVerticalScrollIndicator = false
    contentInsetAdjustmentBehavior = .never
    decelerationRate = .fast
    bouncesZoom = true
    minimumZoomScale = 1
    backgroundColor = .clear
    imageView.contentMode = .scaleAspectFit
    imageView.accessibilityIgnoresInvertColors = true
    addSubview(imageView)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) {
    fatalError("init(coder:) is not supported")
  }

  /// Swapping in a sharper image of the same aspect keeps the current zoom and position.
  func display(_ image: UIImage?) {
    guard image !== imageView.image else { return }
    imageView.image = image
    let aspect = image.map { $0.size.width / max($0.size.height, 1) }
    if let aspect, let laidOutAspect, abs(aspect - laidOutAspect) < 0.01 { return }
    resetLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    if bounds.size != laidOutBounds { resetLayout() }
  }

  func centerContent() {
    let horizontal = max(0, (bounds.width - contentSize.width) / 2)
    let vertical = max(0, (bounds.height - contentSize.height) / 2)
    contentInset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
  }

  /// Zooms so `point`, in image view coordinates, ends up centred at `scale`.
  func zoom(at point: CGPoint, scale: CGFloat) {
    let scale = min(scale, maximumZoomScale)
    let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
    let rect = CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height)
    zoom(to: rect, animated: true)
  }

  private func resetLayout() {
    laidOutBounds = bounds.size
    zoomScale = minimumZoomScale
    guard let image = imageView.image, bounds.width > 0, bounds.height > 0, image.size.width > 0, image.size.height > 0
    else {
      laidOutAspect = nil
      imageView.frame = CGRect(origin: .zero, size: bounds.size)
      contentSize = bounds.size
      centerContent()
      return
    }
    laidOutAspect = image.size.width / image.size.height
    let fit = min(bounds.width / image.size.width, bounds.height / image.size.height)
    let fitted = CGSize(width: image.size.width * fit, height: image.size.height * fit)
    imageView.frame = CGRect(origin: .zero, size: fitted)
    contentSize = fitted
    centerContent()
  }
}
