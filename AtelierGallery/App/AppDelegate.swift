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

/// Escape on a hardware keyboard, for the screen that claimed it most recently.
///
/// The system keeps Escape for its own behaviours, so neither `keyboardShortcut` nor `onKeyPress` sees it. A main menu
/// command that asks for priority over system behaviour does. The command is in the menu only while claimed, so the
/// rest of the time Escape still closes sheets, popovers and menus.
@MainActor
enum EscapeCommand {
  struct Claim {
    let owner: UUID
    let title: String
    let action: () -> Void
  }

  /// Oldest first. Grids in other windows keep their claims, so one releasing hands Escape back to the one before.
  private static var claims: [Claim] = [] {
    didSet { UIMenuSystem.main.setNeedsRebuild() }
  }

  static var current: Claim? { claims.last }

  /// Escape calls `action` until `owner` releases it, unless another owner claims it later.
  static func claim(_ title: String, owner: UUID, action: @escaping () -> Void) {
    claims.removeAll { $0.owner == owner }
    claims.append(Claim(owner: owner, title: title, action: action))
  }

  /// Gives up `owner`'s claim, leaving other owners' in place.
  static func release(owner: UUID) {
    guard claims.contains(where: { $0.owner == owner }) else { return }
    claims.removeAll { $0.owner == owner }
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
