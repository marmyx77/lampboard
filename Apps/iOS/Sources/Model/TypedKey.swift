import Foundation
import LampBoardCore

/// What the terminal's view sent for one press, read for `SpokeWatch` (D199): a key,
/// or something that is not one. A paste, a word the keyboard completed and text put
/// there by anything else come as several letters at once, and cannot be told from
/// one another: none of them is ever called the person's own key.
enum TypedKey: Equatable {
    case key(SpokeWatch.Key)
    case foreign

    static func of(_ bytes: [UInt8]) -> TypedKey {
        guard let first = bytes.first else { return .key(.other) }
        if bytes.count == 1 {
            switch first {
            case 0x0D: return .key(.enter)
            case 0x7F, 0x08: return .key(.backspace)
            case 0x1B, 0x03, 0x15: return .key(.drops)
            case 0x00..<0x20: return .key(.other)
            default: return .key(.writes)
            }
        }
        // A key the terminal spells with an escape; a bracketed paste begins with one too.
        if first == 0x1B {
            let text = String(decoding: bytes, as: UTF8.self)
            return text.contains("[200~") || text.dropFirst().contains("\u{1b}") ? .foreign : .key(.other)
        }
        return String(decoding: bytes, as: UTF8.self).count == 1 ? .key(.writes) : .foreign
    }
}
