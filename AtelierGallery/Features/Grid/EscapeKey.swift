import SwiftUI
import UIKit

/// Calls `action` when Escape is pressed on a hardware keyboard while `isActive`.
///
/// The system keeps Escape for its own behaviours, so neither `keyboardShortcut` nor `onKeyPress` sees it. A key
/// command that asks for priority over system behaviour does, but only from the responder chain, so this view becomes
/// first responder while active.
struct EscapeKey: UIViewRepresentable {
  let isActive: Bool
  let action: () -> Void

  func makeUIView(context: Context) -> KeyView {
    KeyView()
  }

  func updateUIView(_ view: KeyView, context: Context) {
    view.action = action
    view.isActive = isActive
  }

  final class KeyView: UIView {
    var action: () -> Void = {}
    var isActive = false {
      didSet { updateResponder() }
    }

    override var canBecomeFirstResponder: Bool { isActive }

    override var keyCommands: [UIKeyCommand]? {
      guard isActive else { return nil }
      let command = UIKeyCommand(input: UIKeyCommand.inputEscape, modifierFlags: [], action: #selector(escape))
      command.wantsPriorityOverSystemBehavior = true
      return [command]
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      updateResponder()
    }

    private func updateResponder() {
      guard window != nil else { return }
      if isActive, !isFirstResponder {
        becomeFirstResponder()
      } else if !isActive, isFirstResponder {
        resignFirstResponder()
      }
    }

    @objc private func escape() {
      action()
    }
  }
}
