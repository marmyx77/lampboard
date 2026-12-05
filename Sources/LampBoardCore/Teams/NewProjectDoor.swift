import Foundation

/// The four ways into «New project…» ⇧⌘N (parity mock 7, choice c6), and what each does once the
/// project is made. The words are the page's; `follow` is what the page then shows.
///
/// «Start empty» promises «A folder and a conversation.»: on 3.0.100 it made the folder and left the
/// centre on «Choose a project…», with no conversation until New session (item 103).
public enum NewProjectDoor: Int, CaseIterable, Sendable {
    case talk, task, team, none

    /// What the page does once the project is made.
    public enum Follow: Equatable, Sendable {
        /// The team gallery, to choose one.
        case gallery
        /// Its first conversation with the team's chief, kept by the machine's lampd.
        case interview
        /// The project's team column, and nothing started.
        case project
        /// A conversation started in the new folder, open at the centre.
        case conversation
    }

    public var title: String { ["Talk it through", "Give it one task", "Take a ready-made team", "Start empty"][rawValue] }

    public var about: String {
        ["3 or 4 questions, then a proposal. Nothing is created before your yes.", "Say what you need first. The team comes later, if it is worth it.",
         "Five of them, and yours.", "A folder and a conversation."][rawValue]
    }

    public var create: String { ["Create and talk", "Create and give the task", "Choose a team", "Create"][rawValue] }

    public var follow: Follow { [.interview, .interview, .gallery, .conversation][rawValue] }

    /// Why it is not here, and the machine one click switches to: a first conversation is kept by a
    /// machine's lampd, with a team's chief.
    public func place(machine: String, hosts: [String]) -> (text: String, switchTo: String?)? {
        guard self == .talk || self == .task else { return nil }
        return FirstTaskPlace.why(machine: machine, hosts: hosts)
    }

    public func why(machine: String, hosts: [String]) -> String? { place(machine: machine, hosts: hosts)?.text }
}
