import Foundation

/// What of a team's settings acts today, and what is only kept (D220). A setting
/// the sheets show and nothing reads is drawn not active, in its place, with the
/// reason from here; what a file already says stays in the file. When something
/// reads one, its entry leaves this list and its control comes back: the gate
/// «Every control of the team pages has a reader» compares the two lists.
public enum TeamStanding {

    public static let notActive = "Not active yet"

    /// A setting nothing reads to run, hold or refuse anything.
    public enum Inactive: String, CaseIterable, Sendable {
        // The project's
        case account, fallback, budget
        // A role's
        case agent, when, runs, permissions, cap, host
        // The manager's
        case digest, fresh

        /// The plain reason, after «Not active yet».
        public var reason: String {
            switch self {
            case .account: return "a run uses the account lampd is signed in to, or `configDir` in its teams.json. The name is kept in the team's file and on its items."
            case .fallback: return "nothing changes account when one runs out."
            case .budget: return "nothing compares it with what was spent. A task waits while its account's window is at 80%, whatever the budget."
            case .agent: return "lampd runs the manager alone, with Claude Code or the command in its teams.json."
            case .when: return "no timer starts a role."
            case .runs: return "lampd runs the manager as a task that ends."
            case .permissions: return "lampd runs the manager with edits accepted and the tools Read, Write, Edit, Glob, Grep and Skill; of commands, lampd skill and its own project's lampd item."
            case .cap: return "nothing compares it with what was spent."
            case .host: return "nothing starts a role on the Mac."
            case .digest: return "there is no timer. lampd looks at the digest at each of its rounds and wakes the manager when its class changed."
            case .fresh: return "a wake takes up the manager's last session, with what changed since."
            }
        }

        public var sentence: String { TeamStanding.notActive + ": " + reason }
    }

    /// Where lampd wakes a manager at all.
    public static let wakesWhere = "where lampd's config.json has `executor` on and names this project in `teams`"

    /// Under a team's roles, in the sheets.
    public static let roles = "\(notActive): a role's agent, when it wakes, how it runs, its permissions and its cap. "
        + "They are kept in the team's file. No role starts by itself; in an org chart lampd wakes the manager, \(wakesWhere)."

    /// Beside a role nothing starts.
    public static let notStarted = "nothing starts it by itself yet"
    /// Beside the manager of an org chart a lampd holds, and of one read from its files.
    public static func manager(lampd: Bool) -> String {
        lampd ? "lampd wakes it on a class change, if set to" : "no lampd holds this team: nothing wakes it"
    }

    /// A template's pieces that are written and have no effect: the skills its roles
    /// name and it does not carry, and its starter tasks.
    public static func templateNotes(_ team: TeamPackage) -> [String] {
        var out: [String] = []
        let missing = Set(team.roles.flatMap(\.skills)).subtracting(team.localSkills).sorted()
        if !missing.isEmpty {
            out.append("Skills its roles name and nobody has: \(missing.joined(separator: ", ")). The names are written; no role gets them.")
        }
        if !team.localSkills.isEmpty {
            out.append("Its own skill\(team.localSkills.count == 1 ? "" : "s"), written as \(team.localSkills.count == 1 ? "a file" : "files"): "
                       + "\(team.localSkills.joined(separator: ", ")). Nothing loads \(team.localSkills.count == 1 ? "it" : "them") into a role.")
        }
        if team.tasks > 0 {
            out.append("\(team.tasks) starter task\(team.tasks == 1 ? "" : "s")"
                       + (team.recurring > 0 ? ", \(team.recurring) marked recurring" : "")
                       + ": written as \(team.tasks == 1 ? "a file. Nothing starts it" : "files. Nothing starts them").")
        }
        return out
    }
}

extension TeamStanding {

    /// One kept value of a role, as the sheets draw it: not active, in its place.
    public struct Kept: Equatable, Sendable {
        public let setting: Inactive
        public let label: String
        public let value: String
    }

    /// What a role's file holds, in the pickers' words.
    public static func kept(_ s: RoleSettings = RoleSettings()) -> [Kept] {
        let attended = s.wake == .task && s.runs != .task
        var out = [
            Kept(setting: .agent, label: "Agent", value: s.agent == .consult ? "Claude Code, no tools" : AgentChoice(s.agent).label),
            Kept(setting: .when, label: "When", value: when(s)),
            Kept(setting: .runs, label: "Runs", value: TeamPickers.runs(s.runs)),
            Kept(setting: .permissions, label: "Permissions",
                 value: TeamPickers.permissions(attended: attended).first { $0.value == s.permissions }?.label ?? "Ask every time"),
            Kept(setting: .cap, label: "Cap, tokens a week", value: TeamChange.tokens(s.tokens)),
        ]
        if s.host == .mac { out.append(Kept(setting: .host, label: "Where", value: "on the Mac")) }
        return out
    }

    static func when(_ s: RoleSettings) -> String {
        let every = s.wake == .timer ? s.every ?? 0 : 0
        return TeamPickers.whens.first { $0.value == every }?.label ?? TeamChange.wake(s)
    }

    /// The manager's badge: an agent that is not Claude Code is kept, and not what lampd runs.
    public static func badge(_ role: TeamLive.Role, in team: TeamLive) -> String {
        guard team.mode == .org, role.slug == team.director else { return role.agentLabel }
        return "manager · " + role.agentLabel + (role.agent == RoleSettings.Agent.claude.rawValue ? "" : ", not active yet")
    }
}
