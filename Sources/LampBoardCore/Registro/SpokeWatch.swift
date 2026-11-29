import Foundation

/// Whether a line sent in the conversation opened from an item is the person's
/// own: one they typed with keys the Hub itself passed on (D199). Text pasted or
/// put there by anything else is not, and a line with any of it in is not told:
/// an app that cannot tell does not send `spoke`.
public struct SpokeWatch: Sendable, Equatable {

    public enum Key: Sendable, Equatable {
        /// A key that writes.
        case writes
        case backspace
        /// Return, alone: the line leaves.
        case enter
        /// Escape, ⌃C, ⌃U: the line is dropped.
        case drops
        /// Arrows, Tab, a shortcut: nothing of the line.
        case other
    }

    public private(set) var typed = 0
    public private(set) var foreign = false

    public init() {}

    /// A key of the person's; true when it sends a line that is theirs.
    public mutating func press(_ key: Key) -> Bool {
        switch key {
        case .writes: typed += 1
        case .backspace: typed = max(0, typed - 1)
        case .drops:
            typed = 0
            foreign = false
        case .enter:
            let theirs = typed > 0 && !foreign
            typed = 0
            foreign = false
            return theirs
        case .other: break
        }
        return false
    }

    /// Something that is not a key of theirs wrote in the line.
    public mutating func wrote() { foreign = true }
}
