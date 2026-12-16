import SwiftUI
import UIKit

/// Presents `UIActivityViewController` from whatever is on top of the anchor's window.
final class SharePresenter: SharePresenting {
  weak var anchor: UIView?
  /// The anchor's last window, for when the anchor itself has gone, such as when the viewer hid its controls.
  fileprivate weak var window: UIWindow?

  func present(_ item: ShareItem, completion: @escaping () -> Void) {
    guard let window = anchor?.window ?? window ?? Self.keyWindow, let top = Self.topViewController(in: window) else {
      completion()
      return
    }
    let controller = UIActivityViewController(
      activityItems: [OriginalShareItem(url: item.file.url, title: item.title, icon: item.icon)], applicationActivities: nil)
    controller.completionWithItemsHandler = { _, _, _, _ in completion() }
    guard top.isBeingDismissed else {
      show(controller, from: top, completion: completion)
      return
    }
    let fallback = top.presentingViewController ?? top
    guard let coordinator = top.transitionCoordinator else {
      show(controller, from: fallback, completion: completion)
      return
    }
    let isQueued = coordinator.animate(alongsideTransition: nil) { [weak self] _ in
      guard let self, let host = Self.topViewController(in: window) else { return completion() }
      show(controller, from: host, completion: completion)
    }
    if !isQueued { show(controller, from: fallback, completion: completion) }
  }

  /// UIKit refuses to present from a controller that is still presenting another, and then never calls the
  /// sheet's completion handler, so `completion` is called here instead.
  private func show(
    _ controller: UIActivityViewController,
    from host: UIViewController,
    completion: @escaping () -> Void
  ) {
    guard host.presentedViewController == nil else {
      completion()
      return
    }
    if let popover = controller.popoverPresentationController {
      if let anchor, anchor.window != nil {
        popover.sourceItem = anchor
      } else {
        popover.sourceView = host.view
        let bounds = host.view.bounds
        popover.sourceRect = CGRect(x: bounds.midX, y: bounds.maxY - host.view.safeAreaInsets.bottom - 44, width: 1, height: 1)
      }
    }
    host.present(controller, animated: true)
  }

  private static func topViewController(in window: UIWindow) -> UIViewController? {
    var top = window.rootViewController
    while let presented = top?.presentedViewController, !presented.isBeingDismissed {
      top = presented
    }
    if let presented = top?.presentedViewController { return presented }
    return top
  }

  private static var keyWindow: UIWindow? {
    UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap(\.windows)
      .first(where: \.isKeyWindow)
  }
}

/// Marks the view a share sheet points at on iPad. Put it in the background of the Share button.
struct ShareAnchor: UIViewRepresentable {
  let presenter: any SharePresenting

  func makeUIView(context: Context) -> AnchorView {
    let view = AnchorView()
    view.presenter = presenter
    view.isUserInteractionEnabled = false
    return view
  }

  func updateUIView(_ view: AnchorView, context: Context) {
    view.presenter = presenter
  }

  final class AnchorView: UIView {
    weak var presenter: (any SharePresenting)?

    override func didMoveToWindow() {
      super.didMoveToWindow()
      guard let window, let presenter else { return }
      presenter.anchor = self
      (presenter as? SharePresenter)?.window = window
    }
  }
}
