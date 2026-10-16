import Foundation

/// What the terminal view says back to the program about itself, never typed by
/// the person: Device Attributes (`ESC [ ? … c`, `ESC [ > … c`) and the
/// terminal's version (`ESC P > | … ESC \`).
///
/// tmux asks for these three when a client attaches. When the answer arrives
/// later than tmux waits for it (a slow link, a phone on cellular), tmux hands it
/// to the pane as keys: seen twice on the fake node, as
/// `^[[?65;4;1;2;6;21;22;17;28c^[[>65;20;1c^[P>|SwiftTerm 1.99.0…` typed into
/// the session's prompt. To Claude Code the leading Esc is a key that
/// interrupts it, or cancels a permission dialog. tmux works without the answers
/// (it falls back to the terminal's description), so they are not sent.
enum TerminalReports {
    /// `true` when `bytes` hold nothing but such reports.
    static func isOnlyReports(_ bytes: [UInt8]) -> Bool {
        var index = 0
        var found = false
        while index < bytes.count {
            guard let end = reportEnd(bytes, from: index) else { return false }
            index = end
            found = true
        }
        return found
    }

    private static let escape: UInt8 = 0x1B

    /// The index just past the report starting at `start`, or `nil`.
    private static func reportEnd(_ bytes: [UInt8], from start: Int) -> Int? {
        guard start + 2 < bytes.count, bytes[start] == escape else { return nil }
        switch bytes[start + 1] {
        case UInt8(ascii: "["):
            // ESC [ ? digits;… c  or  ESC [ > digits;… c
            let marker = bytes[start + 2]
            guard marker == UInt8(ascii: "?") || marker == UInt8(ascii: ">") else { return nil }
            var index = start + 3
            while index < bytes.count {
                let byte = bytes[index]
                if byte == UInt8(ascii: "c") { return index > start + 3 ? index + 1 : nil }
                guard (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte) || byte == UInt8(ascii: ";") else { return nil }
                index += 1
            }
            return nil
        case UInt8(ascii: "P"):
            // ESC P > | text ESC \
            guard start + 3 < bytes.count, bytes[start + 2] == UInt8(ascii: ">"),
                  bytes[start + 3] == UInt8(ascii: "|") else { return nil }
            var index = start + 4
            while index + 1 < bytes.count {
                if bytes[index] == escape { return bytes[index + 1] == UInt8(ascii: "\\") ? index + 2 : nil }
                index += 1
            }
            return nil
        default:
            return nil
        }
    }
}
