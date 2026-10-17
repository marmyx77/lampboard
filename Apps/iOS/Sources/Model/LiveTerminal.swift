import Foundation

/// A terminal opened on a machine that is not (yet) a row's (W3): the tmux
/// session a New session or a Resume just started, before its row arrives, or a
/// shell in a project's folder (H1.7-4).
struct LiveTerminal: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        /// A tmux session on that machine, by its name.
        case tmux(String)
        /// A shell in this folder.
        case shell(root: String)
    }

    /// The machine's source.
    let sourceId: String
    let kind: Kind
    /// What the bar calls it.
    let title: String
    /// The conversation it runs, when it is one: its row, once the machine reports it.
    var sessionId: String?
}

/// A project of a machine, opened from Projects (H1.1-4).
struct ProjectPlace: Hashable, Sendable {
    let sourceId: String
    let path: String

    var name: String { (path as NSString).lastPathComponent }
}
