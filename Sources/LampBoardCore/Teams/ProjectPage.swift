import Foundation

/// What the project page at the Hub's centre says (the mock's `projView`,
/// §4.3): the line under the name, the goal, the team as an org chart with the
/// director on top, the headings of the Inbox's items of the project, and its
/// rules. Worked out here so the tests read it; the Hub only draws it.
public enum ProjectPage {

    /// The line under the name: the machine, the team's mode, the account, the folder.
    public static func meta(host: String?, team: TeamLive?, account: String?, folder: String, home: String?) -> [String] {
        let mode = team.map { $0.mode == .org ? "Org chart" : "Flat" } ?? "No team"
        return [host ?? "This Mac", mode, "account " + (account ?? team?.account ?? "default"), tilde(folder, home: home)]
    }

    /// `/Users/x/Development/shop` as `~/Development/shop` when it is under `home`.
    public static func tilde(_ path: String, home: String?) -> String {
        guard let home, !home.isEmpty, path == home || path.hasPrefix(home.hasSuffix("/") ? home : home + "/") else { return path }
        return "~" + path.dropFirst(home.hasSuffix("/") ? home.count - 1 : home.count)
    }

    /// The team section's heading, before the mock's uppercase.
    public static func teamHeading(_ team: TeamLive?) -> String {
        guard let team else { return "Team · only your conversations · live" }
        return "Team · " + (team.mode == .org ? "org chart" : "flat") + " · live"
    }

    /// The «You» node's line: what waits here, or, with no team, how many conversations.
    public static func you(needs: Int, team: Bool = true, conversations: Int = 0) -> String {
        guard team else { return "\(conversations) conversation\(conversations == 1 ? "" : "s")" }
        return needs > 0 ? "\(needs) need\(needs == 1 ? "s" : "") you in this project" : "nothing needs you here"
    }

    /// A conversation's state in one or two words, as the chart says it with no team.
    public static func state(_ status: SessionStatus) -> String {
        switch status {
        case .working: return "working"
        case .awaiting: return "needs you"
        case .ready: return "answer to read"
        case .failed: return "stopped"
        case .waiting: return "waiting on a job"
        case .idle: return "resting"
        }
    }

    /// The heading of the items that wait on the person here.
    public static func needsHeading(needs: Int, broken: Int) -> String {
        let parts = [needs > 0 ? "\(needs) need\(needs == 1 ? "s" : "") you" : nil, broken > 0 ? "\(broken) broken" : nil].compactMap { $0 }
        return parts.isEmpty ? "Nothing needs you here" : parts.joined(separator: " · ")
    }

    /// The project's conversations in the order the column lists them: the
    /// team's director first, the others as they came.
    public static func conversations(_ ids: [String], director: String?) -> [String] {
        guard let director, let at = ids.firstIndex(of: director) else { return ids }
        var out = ids
        out.remove(at: at)
        return [director] + out
    }

    /// A node of the chart, as the page draws it.
    public struct Node: Equatable, Sendable {
        public var slug: String
        /// 1 for the director and a flat team's roles, one more each level under it.
        public var level: Int
        public var name: String
        /// Beside the name, smaller: «manager · Claude Code», or the agent.
        public var badge: String
        public var state: TeamLive.State
        public var stateText: String
        /// How it wakes and runs, and whom it reports to.
        public var how: String
        /// What it spent this week, when counted.
        public var cost: String?
        public var isDirector: Bool
    }

    public static func nodes(_ team: TeamLive) -> [Node] {
        team.roles.map { role in
            let director = team.mode == .org && role.slug == team.director
            return Node(slug: role.slug, level: team.mode == .org ? team.level(role) + 1 : 1, name: role.name,
                        badge: (director ? "manager · " : "") + role.agentLabel, state: role.state, stateText: state(role),
                        how: how(role, in: team), cost: role.weekTokens.map { "\(TeamChange.tokens($0)) tokens this week" },
                        isDirector: director)
        }
    }

    /// «working · Weekly priorities», «resting · wakes when given a task».
    public static func state(_ role: TeamLive.Role) -> String {
        switch role.state {
        case .working: return "working" + (role.doing.map { " · \($0)" } ?? "")
        case .needsYou: return "needs you" + (role.doing.map { " · \($0)" } ?? "")
        case .waiting: return "waiting" + (role.doing.map { " · \($0)" } ?? "")
        // A timer role's cadence is said on the line under it, once.
        case .resting: return role.how.hasPrefix("wakes by task") ? "resting · wakes when given a task" : "resting"
        }
    }

    public static func how(_ role: TeamLive.Role, in team: TeamLive) -> String {
        let boss = role.reportsTo.flatMap { slug in team.roles.first { $0.slug == slug }?.name }
        return role.how + (boss.map { " · reports to \($0)" } ?? "")
    }

    /// What the project's CLAUDE.md says of it: the lines «New project…» writes.
    public struct Charter: Equatable, Sendable {
        public var goal: String?
        public var decideAlone: String?
        public var account: String?
        public var budget: String?
        public init(goal: String? = nil, decideAlone: String? = nil, account: String? = nil, budget: String? = nil) {
            self.goal = goal
            self.decideAlone = decideAlone
            self.account = account
            self.budget = budget
        }
    }

    /// Reads `- Goal:`, `- Agents decide alone:`, `- Account:` and `- Budget:`.
    public static func charter(claudeMD: String) -> Charter {
        var out = Charter()
        for raw in claudeMD.split(whereSeparator: \.isNewline).prefix(200) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            func value(_ key: String) -> String? {
                guard line.hasPrefix("- \(key):") else { return nil }
                var v = line.dropFirst(key.count + 3).trimmingCharacters(in: .whitespaces)
                if v.hasSuffix(".") { v.removeLast() }
                return v.isEmpty ? nil : v
            }
            if out.goal == nil, let v = value("Goal") { out.goal = v }
            if out.decideAlone == nil, let v = value("Agents decide alone") {
                out.decideAlone = v.replacingOccurrences(of: "; ", with: " · ")
            }
            if out.account == nil, let v = value("Account") {
                out.account = String(v.prefix { $0 != "," && $0 != " " })
            }
            if out.budget == nil, let v = value("Budget") {
                out.budget = v.components(separatedBy: ". ").first
            }
        }
        return out
    }

    /// The Rules card, label then value, in the mock's order.
    public static func rules(team: TeamLive?, charter: Charter) -> [(label: String, value: String)] {
        let account = team?.account ?? charter.account ?? "default"
        return [
            ("Account", "\(account) · roles inherit it"),
            ("Agents decide alone", charter.decideAlone ?? "nothing written yet: they ask"),
            ("Always yours", NewProject.alwaysYours),
            ("Weekly budget", team?.budget.map { "\(TeamChange.tokens($0)) tokens" } ?? charter.budget ?? "not set"),
            ("Its news comes", "in the Inbox and on Today"),
        ]
    }
}
