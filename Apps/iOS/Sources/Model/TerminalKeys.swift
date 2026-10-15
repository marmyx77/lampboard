import Foundation

/// The keys of the bar above the keyboard, and the bytes each one sends.
///
/// Measured in the simulator with SwiftTerm 1.99 (probe S-J): Esc `1b`, ⇧⇥ `1b 5b 5a`
/// (Claude Code's mode cycle), ⇥ `09`, ⌃C `03`, ⌃J `0a` (a new line in the prompt),
/// Return `0d`, arrows `1b 5b 41…44` (or `1b 4f …` in application cursor mode).
enum BarKey: String, CaseIterable, Sendable {
    case esc
    case shiftTab
    case tab
    case ctrl
    case ctrlC
    case up
    case down
    case left
    case right
    case slash
    case at
    case ctrlJ
    case enter

    /// The bar's scrolling part, left to right: what Claude Code needs most comes first.
    static let bar: [BarKey] = [.esc, .shiftTab, .tab, .ctrl, .ctrlC, .up, .down, .left, .right, .slash, .at, .ctrlJ]

    /// Pinned at the bar's right end, never scrolled away: Return sends what was typed.
    static let pinned: [BarKey] = [.enter]

    var title: String {
        switch self {
        case .esc: return "esc"
        case .shiftTab: return "⇧⇥"
        case .tab: return "⇥"
        case .ctrl: return "ctrl"
        case .ctrlC: return "⌃C"
        case .up: return "↑"
        case .down: return "↓"
        case .left: return "←"
        case .right: return "→"
        case .slash: return "/"
        case .at: return "@"
        case .ctrlJ: return "⌃J"
        case .enter: return "⏎"
        }
    }

    /// The SF Symbol drawn for the key, when the key is not a legend of letters.
    var symbol: String? {
        switch self {
        case .shiftTab: return "arrow.left.to.line"
        case .tab: return "arrow.right.to.line"
        case .up: return "arrow.up"
        case .down: return "arrow.down"
        case .left: return "arrow.left"
        case .right: return "arrow.right"
        case .enter: return "return"
        default: return nil
        }
    }

    var accessibilityName: String {
        switch self {
        case .esc: return "Escape"
        case .shiftTab: return "Shift Tab"
        case .tab: return "Tab"
        case .ctrl: return "Control"
        case .ctrlC: return "Control C"
        case .up: return "Up arrow"
        case .down: return "Down arrow"
        case .left: return "Left arrow"
        case .right: return "Right arrow"
        case .slash: return "Slash"
        case .at: return "At sign"
        case .ctrlJ: return "New line"
        case .enter: return "Return"
        }
    }

    /// The bytes it sends, or nil for Control, which arms the next key instead.
    func bytes(applicationCursor: Bool = false) -> [UInt8]? {
        let cursor: UInt8 = applicationCursor ? 0x4f : 0x5b
        switch self {
        case .esc: return [0x1b]
        case .shiftTab: return [0x1b, 0x5b, 0x5a]
        case .tab: return [0x09]
        case .ctrl: return nil
        case .ctrlC: return [0x03]
        case .up: return [0x1b, cursor, 0x41]
        case .down: return [0x1b, cursor, 0x42]
        case .right: return [0x1b, cursor, 0x43]
        case .left: return [0x1b, cursor, 0x44]
        case .slash: return [0x2f]
        case .at: return [0x40]
        case .ctrlJ: return [0x0a]
        case .enter: return [0x0d]
        }
    }

    /// The control character for a letter typed while Control is armed, if it has one.
    static func control(of bytes: [UInt8]) -> [UInt8]? {
        guard bytes.count == 1 else { return nil }
        let byte = bytes[0]
        switch byte {
        case 0x61...0x7a: return [byte - 0x60]          // a…z
        case 0x40...0x5f: return [byte - 0x40]          // @ A…Z [ \ ] ^ _
        case 0x20: return [0x00]
        default: return nil
        }
    }

    /// ⌘. on an iPad keyboard: iPadOS hands it over as an escape the terminal does
    /// not translate (S-J), so the app sends `1b` itself.
    static let commandPeriodBytes: [UInt8] = [0x1b]
}

/// Bytes as the tests and the debug line read them: `1b 5b 41`.
enum HexBytes {
    static func string(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined(separator: " ")
    }
}
