import Foundation

/// Why an entry cannot be chosen now, in its own words (P10): a menu shows no
/// tooltip, so a disabled entry that says nothing is a riddle.
public enum DisabledReason {

    /// Whether the machine that runs a team can be asked anything now.
    public enum TeamReach: Equatable, Sendable {
        case reached
        /// The team's files are on this Mac: no `lampd` holds it, and nothing runs it.
        case thisMac
        case notConnected(String)

        /// `host` is the machine that runs the team, nil when none does.
        public static func of(host: String?, connected: Bool) -> TeamReach {
            guard let host else { return .thisMac }
            return connected ? .reached : .notConnected(host)
        }

        /// What follows a disabled entry's name, in brackets.
        public var why: String? {
            switch self {
            case .reached: return nil
            case .thisMac: return "no lampd runs this team"
            case .notConnected(let host): return "\(host) is not connected"
            }
        }
    }

    /// The tooltip of *Run now*: why it cannot run, or what it does.
    public static func runNow(stopped: Bool, reach: TeamReach, running: Bool, isManager: Bool) -> (enabled: Bool, words: String) {
        if stopped { return (false, "This team is stopped: resume it first") }
        if case .notConnected(let host) = reach { return (false, "\(host) is not connected") }
        if running { return (false, "Running now") }
        if reach == .thisMac { return (false, "No lampd runs this team: nothing can wake it from here") }
        if !isManager { return (false, "Nothing starts this role yet: lampd wakes the manager only") }
        return (true, "Leaves a wake for the manager at lampd's next round, \(TeamStanding.wakesWhere)")
    }

    /// Over the manager's rules while the team is Flat.
    public static let flatTeam = "Only in Org chart: a flat team has no manager."

    /// Under *Start* and *Look* while the folder is not one.
    public static let folder = "Choose a folder that exists, as /path/to/project."
}

/// The question before *Remove from Projects…* (the mock's `removeAsk`). The phone's,
/// `message(hasTeam:)`: it only takes the project off its machine's Projects (`lampd
/// projects detach`), so it says what goes on: its conversations, its folder, its items
/// and a team. The Mac's, `message(host:working:)`, forgets the project and says so.
public enum RemoveProjectQuestion {
    public static func title(_ name: String) -> String { "Remove “\(name)” from Projects?" }

    public static func message(hasTeam: Bool) -> String {
        "Its conversations go on and its folder stays. Its items stay in the Inbox."
            + (hasTeam ? " Its team stays as it is: to hold it, \(ActionName.stopTeam.label) first." : "")
    }

    /// The Mac's question: one gesture, what goes and what stays said once (real use, 4 December 2026), never «Stop this
    /// team first». Since Remove forgets the project (the person's decision, 5 December 2026, rows 74–75): its sessions
    /// stop, its team and items go, its folder stays. An agent at work now is named first: it stops too.
    public static func message(host: String?, working: [String]) -> String {
        let forgets = host.map {
            "LampBoard forgets it: its conversations on \($0) stop, its team is forgotten and its items leave the Inbox. "
                + "Its folder stays on \($0): nothing in it is deleted."
        } ?? "LampBoard forgets it: its conversations stop and its items leave the Inbox. Its folder stays: nothing in it is deleted."
        guard let last = working.last else { return forgets }
        let names = working.count == 1 ? last : working.dropLast().joined(separator: ", ") + " and " + last
        return names + (working.count == 1 ? " is working now: it stops. " : " are working now: they stop. ") + forgets
    }

    /// «Stop and remove» while an agent works there; «Remove» otherwise.
    public static func confirm(working: [String]) -> String { working.isEmpty ? confirm : "Stop and remove" }

    public static let confirm = "Remove"
    public static let cancel = "Cancel"
}

/// The questions before a machine or a device is let go (P20, P21).
public enum ForgetQuestion {
    public static func disconnect(_ host: String) -> (title: String, message: String) {
        ("Disconnect \(host)?", "LampBoard takes its hooks out of that machine's Claude Code settings: its sessions are no longer heard here. They go on.")
    }
    public static func forget(machine host: String) -> (title: String, message: String) {
        ("Forget \(host)?", "Its rows leave the column. The hooks there stay until you disconnect it.")
    }
    public static func forget(device name: String) -> (title: String, message: String) {
        ("Forget “\(name)”?", "It does not reach this Mac again until it is paired anew.")
    }
}
