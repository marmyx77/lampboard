import GameController
import SwiftUI
import UIKit

/// A window's root: SwiftUI's hosting controller, plus the bare keys of the
/// queue on an iPad's keyboard (J K O A D, D74). They are offered only while no
/// text input has the keyboard: a key command without modifiers would otherwise
/// take the letter from the search field, a form or the terminal. `keyCommands`
/// is asked again at every key, so the rule holds as focus moves.
final class RootHostingController<Content: View>: UIHostingController<Content> {
    var router: SceneRouter?

    /// On an iPad alone: an iPhone's keys never apply (`queueKeysApply`), and a root that
    /// may be first responder is made one by UIKit on its own (more-fix4, bdb099a2: the
    /// root held it though this code never asked), and brought up the on-screen keyboard
    /// with the column's More menu, which then took no tap.
    override var canBecomeFirstResponder: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    private var keyboards: [NSObjectProtocol] = []

    /// Under `-ui-testing`: who made the root first responder, for the UI tests' probe.
    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if LaunchOptions.current.uiTesting { OrphanKeyboard.noteRootAsked(took) }
        return took
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        takeKeys()
        guard keyboards.isEmpty else { return }
        keyboards = [
            NotificationCenter.default.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.takeKeys() }
            },
            NotificationCenter.default.addObserver(forName: .GCKeyboardDidDisconnect, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self, self.isFirstResponder, GCKeyboard.coalesced == nil { self.resignFirstResponder() } }
            },
        ]
    }

    /// Nothing holds the keyboard: the root takes it, so the keys of a keyboard of keys
    /// arrive. Only on an iPad, and only with one: held otherwise, the root brought up the
    /// on-screen keyboard with the column's More menu, which then took no tap on an iPhone
    /// (node-run, 30 November: «before More: RootHostingController», no field focused,
    /// nothing let go). An iPhone never: its keys never apply (`queueKeysApply`), and its
    /// simulator says a keyboard of keys is there (more-fix3, af7889cb).
    private func takeKeys() {
        guard UIDevice.current.userInterfaceIdiom == .pad, GCKeyboard.coalesced != nil, UIResponder.current == nil else { return }
        becomeFirstResponder()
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
