import Foundation

/// What the terminal view says back to the program about itself, never typed by
/// the person.
///
/// Two kinds, told apart because they are handled apart:
///
/// - **Dropped**: Device Attributes (`ESC [ ? … c`, `ESC [ > … c`) and the
///   terminal's version (`ESC P > | … ESC \`). tmux asks for these three when a
///   client attaches. When the answer arrives later than tmux waits for it (a
///   slow link, a phone on cellular), tmux hands it to the pane as keys: seen
///   twice on the fake node, as `^[[?65;4;1;2;6;21;22;17;28c^[[>65;20;1c^[P>|SwiftTerm 1.99.0…`
///   typed into the session's prompt. To Claude Code the leading Esc is a key that
///   interrupts it, or cancels a permission dialog. tmux works without the
///   answers (it falls back to the terminal's description), so they are not sent.
/// - **Replies**: everything else the view answers on its own: a colour (OSC 10,
///   11, 12, 4; tmux asks for the background at attach), the cursor's position, a
///   mode's state, a capability, the keyboard protocol's flags, and the focus
///   reports `ESC [ I` and `ESC [ O` that `focus-events on` asks for (E14). These
///   are sent, but they are not the person typing: an armed Control stays armed
///   for the next key (build 8: the OSC 11 answer at attach disarmed it).
enum TerminalReports {
    enum Kind: Equatable {
        /// The person typing, or anything not wholly made of reports.
        case typed
        /// Only reports that are not sent at all.
        case dropped
        /// Reports to send, without touching the keyboard's state: these bytes.
        case reply([UInt8])
    }

    static func kind(of bytes: [UInt8]) -> Kind {
        var index = 0
        var sent: [UInt8] = []
        var found = false
        while index < bytes.count {
            guard let (end, dropped) = report(bytes, from: index) else { return .typed }
            if !dropped { sent += bytes[index..<end] }
            index = end
            found = true
        }
        guard found else { return .typed }
        return sent.isEmpty ? .dropped : .reply(sent)
    }

    /// `true` when `bytes` hold nothing but reports that are not sent.
    static func isOnlyReports(_ bytes: [UInt8]) -> Bool { kind(of: bytes) == .dropped }

    private static let escape: UInt8 = 0x1B
    private static let bell: UInt8 = 0x07
    private static let digits = UInt8(ascii: "0")...UInt8(ascii: "9")

    /// The index just past the report starting at `start`, and whether it is one
    /// that is dropped; `nil` when no report starts there.
    private static func report(_ bytes: [UInt8], from start: Int) -> (Int, Bool)? {
        guard start + 2 <= bytes.count, bytes[start] == escape else { return nil }
        switch bytes[start + 1] {
        case UInt8(ascii: "["): return csi(bytes, from: start)
        case UInt8(ascii: "]"): return osc(bytes, from: start).map { ($0, false) }
        case UInt8(ascii: "P"): return dcs(bytes, from: start)
        default: return nil
        }
    }

    /// `ESC [ I`, `ESC [ O` (focus); `ESC [ ? … c`, `ESC [ > … c` (attributes, dropped);
    /// `ESC [ row ; col R` (cursor); `ESC [ ? … $ y` (a mode); `ESC [ ? flags u` (keyboard).
    private static func csi(_ bytes: [UInt8], from start: Int) -> (Int, Bool)? {
        let first = start + 2
        guard first < bytes.count else { return nil }
        if bytes[first] == UInt8(ascii: "I") || bytes[first] == UInt8(ascii: "O") { return (first + 1, false) }
        let marker = bytes[first]
        let isPrivate = marker == UInt8(ascii: "?") || marker == UInt8(ascii: ">")
        var index = isPrivate ? first + 1 : first
        let numbersStart = index
        while index < bytes.count, digits.contains(bytes[index]) || bytes[index] == UInt8(ascii: ";") { index += 1 }
        guard index < bytes.count, index > numbersStart else { return nil }
        switch bytes[index] {
        case UInt8(ascii: "c") where isPrivate: return (index + 1, true)
        case UInt8(ascii: "R") where !isPrivate: return (index + 1, false)
        case UInt8(ascii: "u") where marker == UInt8(ascii: "?"): return (index + 1, false)
        case UInt8(ascii: "$") where marker == UInt8(ascii: "?"):
            guard index + 1 < bytes.count, bytes[index + 1] == UInt8(ascii: "y") else { return nil }
            return (index + 2, false)
        default: return nil
        }
    }

    /// A colour's answer: `ESC ] 10|11|12|4 ; … (BEL | ESC \)`.
    private static func osc(_ bytes: [UInt8], from start: Int) -> Int? {
        var index = start + 2
        let numberStart = index
        while index < bytes.count, digits.contains(bytes[index]) { index += 1 }
        let number = String(decoding: bytes[numberStart..<index], as: UTF8.self)
        guard ["10", "11", "12", "4"].contains(number), index < bytes.count, bytes[index] == UInt8(ascii: ";")
        else { return nil }
        while index < bytes.count {
            if bytes[index] == bell { return index + 1 }
            if bytes[index] == escape {
                return index + 1 < bytes.count && bytes[index + 1] == UInt8(ascii: "\\") ? index + 2 : nil
            }
            index += 1
        }
        return nil
    }

    /// `ESC P > | … ESC \` (the version, dropped); `ESC P 1|0 + r … ESC \` (a
    /// capability); `ESC P 1|0 $ r … ESC \` (a setting).
    private static func dcs(_ bytes: [UInt8], from start: Int) -> (Int, Bool)? {
        guard start + 3 < bytes.count else { return nil }
        let a = bytes[start + 2], b = bytes[start + 3]
        let dropped: Bool
        if a == UInt8(ascii: ">") && b == UInt8(ascii: "|") {
            dropped = true
        } else if (a == UInt8(ascii: "0") || a == UInt8(ascii: "1")) && (b == UInt8(ascii: "+") || b == UInt8(ascii: "$")) {
            dropped = false
        } else {
            return nil
        }
        var index = start + 4
        while index + 1 < bytes.count {
            if bytes[index] == escape { return bytes[index + 1] == UInt8(ascii: "\\") ? (index + 2, dropped) : nil }
            index += 1
        }
        return nil
    }
}
