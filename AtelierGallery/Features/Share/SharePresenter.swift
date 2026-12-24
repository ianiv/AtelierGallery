import SwiftUI
import UIKit

/// Presents `UIActivityViewController` from whatever is on top of the anchor's window.
final class SharePresenter: SharePresenting {
  weak var anchor: UIView?
  /// The anchor's last window, for when the anchor itself has gone, such as when the viewer hid its controls.
  fileprivate weak var window: UIWindow?

  /// How many times presenting waits for a controller on top to finish going away before giving up.
  static let presentationAttempts = 10
  static let presentationRetryDelay: Duration = .milliseconds(100)

  func present(_ item: ShareItem, completion: @escaping () -> Void) {
    let source = OriginalShareItem(url: item.file.url, title: item.title, icon: item.icon)
    present([source]) { _ in completion() }
  }

  func present(_ items: [ShareItem], title: String, completion: @escaping (_ completed: Bool) -> Void) {
    let sources = items.enumerated().map { index, item in
      OriginalShareItem(url: item.file.url, title: index == 0 ? title : nil, icon: index == 0 ? item.icon : nil)
    }
    present(sources, completion: completion)
  }

  private func present(_ sources: [OriginalShareItem], completion: @escaping (_ completed: Bool) -> Void) {
    guard let window = anchor?.window ?? window ?? Self.keyWindow else {
      completion(false)
      return
    }
    let controller = UIActivityViewController(activityItems: sources, applicationActivities: nil)
    controller.completionWithItemsHandler = { _, completed, _, _ in completion(completed) }
    present(controller, in: window, attemptsLeft: Self.presentationAttempts) { completion(false) }
  }

  /// UIKit refuses to present from a controller that is being dismissed or still presenting another, and then never
  /// calls the sheet's completion handler. So this waits for the dismissal to finish, and calls `completion` itself
  /// when the sheet can't be shown.
  private func present(
    _ controller: UIActivityViewController,
    in window: UIWindow,
    attemptsLeft: Int,
    completion: @escaping () -> Void
  ) {
    guard let host = Self.topViewController(in: window) else {
      completion()
      return
    }
    guard host.isBeingDismissed || host.presentedViewController != nil else {
      show(controller, from: host)
      return
    }
    guard attemptsLeft > 0 else {
      completion()
      return
    }
    let tryAgain = { [weak self] in
      guard let self else { return completion() }
      present(controller, in: window, attemptsLeft: attemptsLeft - 1, completion: completion)
    }
    let isQueued = host.transitionCoordinator?.animate(alongsideTransition: nil) { _ in tryAgain() } ?? false
    guard !isQueued else { return }
    Task {
      try? await Task.sleep(for: Self.presentationRetryDelay)
      tryAgain()
    }
  }

  private func show(_ controller: UIActivityViewController, from host: UIViewController) {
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
