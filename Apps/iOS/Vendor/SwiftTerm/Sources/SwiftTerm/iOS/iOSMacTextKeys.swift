//
// Vendored patch 3 (LampBoard): the Mac's text keys from an iPad's keyboard, as
// Terminal and iTerm send them and as LampBoard's Mac view does (its own patch 3).
// Upstream lets Command go by, so Command-←/→ and Command-Delete moved nothing in
// the program, and Option-Delete deleted one character.
//
#if os(iOS) || os(visionOS)
import UIKit

/// The bytes a Mac text key sends, or `nil` for a key that is not one of them.
public enum MacTextKeys {
    public static func bytes(keyCode: UIKeyboardHIDUsage, modifiers: UIKeyModifierFlags) -> [UInt8]? {
        let command = modifiers.contains(.command)
        let option = modifiers.contains(.alternate)
        guard command != option, !modifiers.contains(.control) else { return nil }
        switch keyCode {
        case .keyboardLeftArrow where command: return [0x01]           // Ctrl-A: start of the line
        case .keyboardRightArrow where command: return [0x05]          // Ctrl-E: end of the line
        case .keyboardDeleteOrBackspace where command: return [0x15]   // Ctrl-U: the line before the cursor
        case .keyboardDeleteOrBackspace where option: return [0x1b, 0x7f]  // ESC DEL: the word before
        default: return nil
        }
    }
}

extension TerminalView {
    // Vendored patch 3: Option-Delete and Command-Delete are text-editing commands
    // the system takes for a text input before `pressesBegan` sees them (measured:
    // ⌥⌫ from an iPad keyboard sent nothing). As key commands with priority over
    // the system's, they reach the program as the Mac sends them.
    open override var keyCommands: [UIKeyCommand]? {
        let deletes = [UIKeyModifierFlags.alternate, .command].map { flags in
            let command = UIKeyCommand(input: UIKeyCommand.inputDelete, modifierFlags: flags, action: #selector(macDelete(_:)))
            command.wantsPriorityOverSystemBehavior = true
            return command
        }
        return (super.keyCommands ?? []) + deletes
    }

    @objc func macDelete(_ command: UIKeyCommand) {
        guard let bytes = MacTextKeys.bytes(keyCode: .keyboardDeleteOrBackspace, modifiers: command.modifierFlags) else { return }
        send(bytes)
    }
}
#endif
