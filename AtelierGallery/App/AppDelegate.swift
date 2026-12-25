import UIKit

final class AppDelegate: UIResponder, UIApplicationDelegate {
  override func buildMenu(with builder: UIMenuBuilder) {
    super.buildMenu(with: builder)
    guard builder.system == .main, let command = EscapeCommand.command else { return }
    builder.insertChild(UIMenu(options: .displayInline, children: [command]), atEndOfMenu: .view)
  }

  override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
    if action == #selector(escape(_:)) { return EscapeCommand.current != nil }
    return super.canPerformAction(action, withSender: sender)
  }

  @objc func escape(_ sender: Any?) {
    EscapeCommand.current?.action()
  }
}

/// Escape on a hardware keyboard, for the screen that has claimed it.
///
/// The system keeps Escape for its own behaviours, so neither `keyboardShortcut` nor `onKeyPress` sees it. A main menu
/// command that asks for priority over system behaviour does. The command is in the menu only while claimed, so the
/// rest of the time Escape still closes sheets, popovers and menus.
@MainActor
enum EscapeCommand {
  struct Claim {
    let title: String
    let action: () -> Void
  }

  private(set) static var current: Claim? {
    didSet { UIMenuSystem.main.setNeedsRebuild() }
  }

  /// Escape calls `action` until `release(_:)`, replacing any earlier claim.
  static func claim(_ title: String, action: @escaping () -> Void) {
    current = Claim(title: title, action: action)
  }

  static func release() {
    guard current != nil else { return }
    current = nil
  }

  fileprivate static var command: UIKeyCommand? {
    guard let current else { return nil }
    let command = UIKeyCommand(
      title: current.title,
      action: #selector(AppDelegate.escape(_:)),
      input: UIKeyCommand.inputEscape
    )
    command.wantsPriorityOverSystemBehavior = true
    return command
  }
}
