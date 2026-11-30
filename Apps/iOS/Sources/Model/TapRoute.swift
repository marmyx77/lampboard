import Foundation

/// What a source lets the phone do with a session's terminal.
enum TerminalAvailability: String, Sendable, Equatable {
    /// The phone may attach.
    case available
    /// A Mac with «Terminal and actions» off (decision Q17: off until turned on).
    case offOnThisMac
    /// Not reachable right now.
    case unavailable
    /// The session runs outside tmux: there is nothing to attach to from here.
    case notInTmux
    /// A row a Mac relays for a machine the phone is not paired with (W5): its
    /// terminal is that machine's, not the Mac's.
    case elsewhere

    /// What the phone says instead of a terminal.
    var explanation: String? {
        switch self {
        case .available: return nil
        case .offOnThisMac:
            return "Terminal and actions from iPhone & iPad are off on this Mac. Turn them on in LampBoard › Settings › iPhone & iPad."
        case .unavailable:
            return "This machine cannot be reached right now, so its terminal cannot be opened. The rows show its last state."
        case .elsewhere:
            return "This session runs on a machine this phone sees only through your Mac. Add that machine in Settings › Machines to open its terminal from here."
        case .notInTmux:
            return "This session does not run inside tmux on its machine, so there is no terminal to attach to from here. Start sessions in tmux to answer them from the phone."
        }
    }
}

/// Where a tap leads.
enum Destination: Hashable, Sendable {
    /// The last answer, to read (decision Q4).
    case reading(String)
    /// The session's terminal.
    case terminal(String)
    /// A terminal that is not a row's yet: a session just started, a project's shell (W3).
    case live(LiveTerminal)
    /// A project of a machine: its sessions, its files, its shell (H1.1-4).
    case project(ProjectPlace)
    /// A project's team, goal, caps and usage (mock 8).
    case pocket(PocketPlace)

    var pocket: PocketPlace? { if case .pocket(let place) = self { return place }; return nil }

    var sessionId: String? {
        switch self {
        case .reading(let id), .terminal(let id): return id
        case .live(let terminal): return terminal.sessionId
        case .project, .pocket: return nil
        }
    }
}

enum TapAction: Equatable, Sendable {
    /// A project of several conversations opens and closes, as on the Mac.
    case toggleBlock(String)
    case open(Destination)
}

/// The primary gesture (decision Q4): green opens the last answer to read; amber
/// and red open the terminal; the quiet colours open the terminal when the source
/// allows it and the reading otherwise. A Mac whose terminal is off (Q17) is read.
enum TapRoute {

    static func action(for row: LightRow, terminal: TerminalAvailability) -> TapAction {
        if row.count > 1 { return .toggleBlock(row.id) }
        return .open(destination(for: row.primary, terminal: terminal))
    }

    static func destination(for session: LightSession, terminal: TerminalAvailability) -> Destination {
        if session.status == .ready { return .reading(session.id) }
        return terminal == .available ? .terminal(session.id) : .reading(session.id)
    }
}
