import SwiftUI
import UIKit

/// A window's root: SwiftUI's hosting controller, plus the bare keys of the
/// queue on an iPad's keyboard (J K O A D, D74). They are offered only while no
/// text input has the keyboard: a key command without modifiers would otherwise
/// take the letter from the search field, a form or the terminal. `keyCommands`
/// is asked again at every key, so the rule holds as focus moves.
final class RootHostingController<Content: View>: UIHostingController<Content> {
    var router: SceneRouter?

    override var canBecomeFirstResponder: Bool { true }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Nothing holds the keyboard at launch: the root takes it, so its keys arrive.
        if UIResponder.current == nil { becomeFirstResponder() }
    }

    override var keyCommands: [UIKeyCommand]? {
        var commands = super.keyCommands ?? []
        guard let router, presentedViewController == nil,
              router.queueKeysApply(compact: traitCollection.horizontalSizeClass != .regular),
              !(UIResponder.current is UIKeyInput) else { return commands }
        for key in KeyQueue.Key.allCases {
            let command = UIKeyCommand(input: key.rawValue, modifierFlags: [], action: #selector(queueKey(_:)))
            command.discoverabilityTitle = Self.title(key)
            commands.append(command)
        }
        return commands
    }

    @objc private func queueKey(_ command: UIKeyCommand) {
        guard let input = command.input, let key = KeyQueue.Key(rawValue: input) else { return }
        router?.press(key, store: AppModel.store)
    }

    static func title(_ key: KeyQueue.Key) -> String {
        switch key {
        case .next: return "Next That Needs You"
        case .previous: return "Previous That Needs You"
        case .open: return "Open It"
        case .allow: return "Allow, or Open Its Terminal"
        case .deny: return "Deny, or Open Its Terminal"
        }
    }
}

extension UIResponder {
    @MainActor private static weak var found: UIResponder?

    /// The first responder of the app, if any.
    @MainActor static var current: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(UIResponder.lampboardCapture), to: nil, from: nil, for: nil)
        return found
    }

    @objc private func lampboardCapture() {
        UIResponder.found = self
    }
}
