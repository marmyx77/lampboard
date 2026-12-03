import Foundation

/// What of a team's settings acts today, and what is only kept (D220). A setting
/// the sheets show and nothing reads is drawn not active, in its place, with the
/// reason from here; what a file already says stays in the file. When something
/// reads one, its entry leaves this list and its control comes back: the gate
/// «Every control of the team pages has a reader» compares the two lists.
public enum TeamStanding {

    public static let notActive = "Not active yet"

    /// Where a team is held: by the `lampd` of its machine, or by nobody, as a folder of
    /// this Mac, which keeps no Registro and runs no team. Every sentence that says what
    /// happens is said for one of the two.
    public enum Place: Equatable, Sendable, CaseIterable {
        case lampd, thisMac

        /// `host` is the machine whose `lampd` holds the team, or will; nil, this Mac.
        public static func of(host: String?) -> Place { host == nil ? .thisMac : .lampd }
    }

    /// A setting nothing reads to run, hold or refuse anything.
    public enum Inactive: String, CaseIterable, Sendable {
        // The project's (its account acts: lampd signs a team's runs in with it, J3)
        case fallback, budget
        // A role's
        case agent, when, runs, permissions, cap, host
        // The manager's
        case digest, fresh

        /// The plain reason, after «Not active yet».
        public func reason(_ place: Place) -> String {
            switch (self, place) {
            case (.fallback, _): return "nothing changes account when one runs out."
            case (.when, .thisMac): return "nothing runs a team of this Mac."
            case (.when, .lampd): return "a role's clock is its page's Wakes, kept by lampd and never in the team's file: the file's timer is what the team suggests."
            case (.cap, .lampd): return "lampd holds the role when what it spent in the week reaches it, and its page says so."
            case (.cap, .thisMac), (.budget, .thisMac): return "nothing compares it with what was spent."
            case (.host, _): return "nothing starts a role on the Mac."
            case (.agent, .thisMac), (.runs, .thisMac), (.permissions, .thisMac), (.digest, .thisMac), (.fresh, .thisMac):
                return "nothing runs a team of this Mac."
            case (.budget, .lampd): return "nothing compares it with what was spent. A task waits while its account's window is at 80%, whatever the budget."
            case (.agent, .lampd): return "lampd runs the manager alone, with Claude Code or the command in its teams.json."
            case (.runs, .lampd): return "lampd runs the manager as a task that ends."
            case (.permissions, .lampd): return "lampd runs the manager with edits accepted and the tools Read, Write, Edit, Glob, Grep and Skill; of commands, lampd skill, lampd work, its own project's lampd item, and its own lampd routine report and offer."
            case (.digest, .lampd): return "there is no timer. lampd looks at the digest at each of its rounds and wakes the manager when its class changed."
            case (.fresh, .lampd): return "a wake takes up the manager's last session, with what changed since."
            }
        }

        /// Whether it acts where it is: a role's cap where a lampd holds the team (J6).
        public func acts(_ place: Place) -> Bool { self == .cap && place == .lampd }

        public func sentence(_ place: Place) -> String { acts(place) ? "Enforced: " + reason(place) : TeamStanding.notActive + ": " + reason(place) }
    }

    /// What a control that acts where a lampd holds the team does on this Mac, where none
    /// does: written and drawn, and nothing follows.
    public enum ThisMac: String, CaseIterable, Sendable {
        case shape, manager, conversation, leaving, rule, you, news, lead, roles, account

        public var sentence: String {
            switch self {
            case .shape: return "Written, and drawn as a chart. No lampd holds a team of this Mac: nothing routes its questions and nothing wakes it."
            case .manager: return "Written, and drawn at the top. On this Mac nothing goes to it."
            case .conversation: return "The chart and the column put the conversation chosen first. Nothing is delivered to it: this Mac keeps no Registro."
            case .leaving: return "This Mac keeps no Registro: there are no items to pass on."
            case .rule: return "not here: no lampd holds this team"
            case .you: return "Nothing of this team comes to your Inbox: this Mac keeps no Registro"
            case .news: return "on Today, from its conversations · nothing of it comes to the Inbox: this Mac keeps no Registro"
            case .lead: return "No lampd holds this team: it is a folder of this Mac, and its chart is drawn from its files. This Mac keeps no Registro, "
                + "so nothing routes its roles' questions, nothing wakes its manager, and nothing of it comes to your Inbox."
            case .account: return "Written in the team's file. A team of this Mac is run by nothing, on any account."
            case .roles: return "\(notActive): a role's agent, when it wakes, how it runs, its permissions and its cap. "
                + "They are kept in the team's file. No lampd holds a team of this Mac: nothing starts its roles or its manager."
            }
        }
    }

    /// Where lampd wakes a manager at all.
    public static let wakesWhere = "where lampd's config.json has `executor` on and names this project in `teams`"

    /// Under a team's roles, in the sheets.
    public static func roles(_ place: Place) -> String {
        guard place == .lampd else { return ThisMac.roles.sentence }
        return "\(notActive): a role's agent, how it runs and its permissions, as the team's file says them. Its cap is enforced: lampd holds a role that reaches it. "
            + "When a role wakes is its page's Wakes, kept by lampd. Every role starts by itself once «Roles start by themselves» is on, on the team's page; "
            + "until then, in an org chart lampd wakes the manager, \(wakesWhere)."
    }

    /// Under *Shape*.
    public static func shape(_ mode: RegistroRouting.Mode, _ place: Place) -> String {
        guard place == .lampd else { return ThisMac.shape.sentence }
        return mode == .org
            ? "A role's questions and the steps only you can take go to the manager first. lampd wakes the manager when its digest changes of class, \(wakesWhere)."
            : "No manager: a role's questions come straight to you. Its roles start by themselves once «Roles start by themselves» is on, on the team's page."
    }

    /// Under the choice of the manager's conversation.
    public static func conversation(_ place: Place) -> String {
        guard place == .lampd else { return ThisMac.conversation.sentence }
        return "The manager's items go to the conversation chosen, and you are told when it is silent for half an hour with blocked items waiting. "
            + "A wake by lampd does not use it yet: the first one opens a conversation of its own."
    }

    /// A role's cap, beside it in the team's column and under a proposal (J6): lampd holds a
    /// role that reaches it; on this Mac nothing runs a team, so nothing does.
    public static func cap(_ tokens: Int, place: Place) -> String {
        "cap \(TeamChange.tokens(tokens)) tokens a week" + (place == .lampd ? "" : ", nothing runs it on this Mac")
    }

    /// What a team's account does (T-H15, J3): where a lampd holds it, the folder its runs sign in from.
    public static func account(_ place: Place) -> String {
        place == .lampd ? "lampd signs its runs in from the folder `lampd team account` registered for it; default is the machine's own sign-in."
            : ThisMac.account.sentence
    }

    /// Beside a role nothing starts.
    public static let notStarted = "nothing starts it by itself yet"
    /// Its team's roles start by themselves (D404).
    public static let startsByItself = "starts by itself: its work, a comment, an answer, its clock"
    /// Beside the manager of an org chart a lampd holds, and of one read from its files.
    public static func manager(_ place: Place) -> String {
        place == .lampd ? "lampd wakes it on a class change, if set to" : "no lampd holds this team: nothing wakes it"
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
            Kept(setting: .cap, label: "Cap, tokens a week", value: TeamChange.tokens(s.tokens)),
        ]
        // A consult role runs no tools: it has no permissions to show (D224).
        if s.agent != .consult {
            out.insert(Kept(setting: .permissions, label: "Permissions",
                            value: TeamPickers.permissions(attended: attended).first { $0.value == s.permissions }?.label ?? "Ask every time"), at: 3)
        }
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
        return "manager · " + role.agentLabel + ([RoleSettings.Agent.claude.rawValue, TaskAdapter.command.rawValue].contains(role.agent) ? "" : ", not active yet")
    }
}

/// «How it works», worked out for who holds the team: what is so is ticked, what is
/// not is not, each with its reason.
extension TeamStanding {

    public enum Rule: String, CaseIterable, Sendable {
        case write, blocked, everyMessage, fresh, reads, progress, propose

        public var text: String {
            switch self {
            case .write: return "Wakes when you write to it"
            case .blocked: return "Wakes when a role is blocked and goes up to it"
            case .everyMessage: return "Wakes on every message from a role"
            case .fresh: return "Each wake starts from the project brief plus what changed since the last one"
            case .reads: return "A wake reads in one turn what changed, what you gave the manager and the answers to its items, each marked delivered"
            case .progress: return "Roles report progress into the Registro, not into the manager's chat"
            case .propose: return "The manager and roles may propose new roles"
            }
        }

        /// Nothing of it is so where no lampd holds the team.
        public func isSo(_ place: Place) -> Bool {
            place == .lampd && [.blocked, .reads, .propose].contains(self)
        }

        public func note(_ place: Place) -> String? {
            guard place == .lampd else { return ThisMac.rule.sentence }
            switch self {
            case .write: return "not yet: your words reach its conversation, and Run now leaves a wake for lampd's next round"
            case .blocked: return "at lampd's next round, \(wakesWhere)"
            case .everyMessage: return "LampBoard's brake reads a role's message with the next digest, never one wake each"
            case .fresh: return Inactive.fresh.sentence(.lampd)
            case .reads: return wakesWhere
            case .progress: return "asked of agents in docs/09; nothing enforces it"
            case .propose: return "a role's proposal goes to the manager first; nothing is added without you; there is no switch for it"
            }
        }
    }

    public static func lead(_ place: Place) -> String {
        guard place == .lampd else { return ThisMac.lead.sentence }
        return "The manager is the filter. A blocked role writes a \"blocked\" item addressed to the manager, never to your Inbox; "
        + "a role that tries to write \"only you\" is refused and its item becomes \"blocked\" for the manager. A step only you can take "
        + "reaches you after the manager's thirty minutes, with its note. If a manager lampd knows (its conversation, or a run it made) is "
        + "silent for more than 30 minutes you get one Broken item, «Director not responding since …», with the count of blocked items "
        + "waiting: never the roles' questions in its place. In Flat mode there is no manager, so a role's \"only you\" comes straight to you."
    }

    /// Under «You», at the top of the chart.
    public static func you(_ place: Place) -> String {
        place == .lampd ? "Needs you, Broken and FYI come to your Inbox" : ThisMac.you.sentence
    }

    public static func digestHint(_ place: Place) -> String {
        Inactive.digest.sentence(place)
            + (place == .lampd ? " A class change is a block, a failure, a delivery or a deadline. Progress rows never wake it." : "")
    }

    /// «New session with a handoff past»: lampd's own rule, shown.
    public static func handoff(_ place: Place) -> (value: String, hint: String) {
        guard place == .lampd else { return ("—", "Nothing wakes a manager of this Mac.") }
        return ("150k", "LampBoard's own rule, not a setting: between two wakes, a Claude Code manager that wrote a handoff note "
                + "goes on in a new session past 150k of context, after 55 minutes at rest, or when its instructions changed.")
    }

    /// The whole page in lines, as the tests read it.
    public static func how(_ place: Place) -> [String] {
        [lead(place), you(place)] + Rule.allCases.map { ($0.isSo(place) ? "[x] " : "[ ] ") + $0.text + ($0.note(place).map { " · " + $0 } ?? "") }
            + [digestHint(place), handoff(place).value + " · " + handoff(place).hint]
    }
}
