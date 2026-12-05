import Foundation

/// What the project page at the Hub's centre says (the mock's `projView`,
/// §4.3): the line under the name, the goal, the team as an org chart with the
/// director on top, the headings of the Inbox's items of the project, and its
/// rules. Worked out here so the tests read it; the Hub only draws it.
public enum ProjectPage {

    /// The line under the name: the machine, the team's mode, the account, the folder.
    public static func meta(host: String?, team: TeamLive?, account: String?, folder: String, home: String?) -> [String] {
        let mode = team.map { $0.mode == .org ? "Org chart" : "Flat" } ?? "No team"
        return [host ?? "This Mac", mode, "account " + Self.account(team: team, written: account), tilde(folder, home: home)]
    }

    /// A folder under `home` written from `~`: `~/Development/shop`.
    public static func tilde(_ path: String, home: String?) -> String {
        guard let home, !home.isEmpty, path == home || path.hasPrefix(home.hasSuffix("/") ? home : home + "/") else { return path }
        return "~" + path.dropFirst(home.hasSuffix("/") ? home.count - 1 : home.count)
    }

    /// The team section's heading, before the mock's uppercase.
    /// A team of this Mac's disk is read from its files, and nothing runs it.
    public static func teamHeading(_ team: TeamLive?, place: TeamStanding.Place = .lampd) -> String {
        guard let team else { return "Team · only your conversations · live" }
        return "Team · " + (team.mode == .org ? "org chart" : "flat") + (place == .lampd ? " · live" : " · from its files")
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

    public static func nodes(_ team: TeamLive, place: TeamStanding.Place = .lampd) -> [Node] {
        team.roles.map { role in
            let director = team.mode == .org && role.slug == team.director
            return Node(slug: role.slug, level: team.mode == .org ? team.level(role) + 1 : 1, name: role.name,
                        badge: TeamStanding.badge(role, in: team), state: role.state, stateText: state(role),
                        how: how(role, in: team, place: place), cost: role.weekTokens.map { "\(TeamChange.tokens($0)) tokens this week" },
                        isDirector: director)
        }
    }

    /// The role as its own live session shows it (item 110): lampd says «resting» for a role whose
    /// session the person started, while that session works. A session at rest, or none, changes nothing.
    public static func live(_ role: TeamLive.Role, session: SessionStatus?) -> TeamLive.Role {
        guard role.state == .resting, let session else { return role }
        var shown = role
        switch session {
        case .working: shown.state = .working
        case .awaiting, .ready: shown.state = .needsYou
        case .waiting: shown.state = .waiting
        case .idle, .failed: return role
        }
        return shown
    }

    /// «working · Weekly priorities», «resting».
    public static func state(_ role: TeamLive.Role) -> String {
        switch role.state {
        case .working: return "working" + (role.doing.map { " · \($0)" } ?? "")
        case .needsYou: return "needs you" + (role.doing.map { " · \($0)" } ?? "")
        case .waiting: return "waiting" + (role.doing.map { " · \($0)" } ?? "")
        case .resting: return "resting"
        }
    }

    /// What starts it today, then whom it reports to; what its file says of when and
    /// how it runs is not repeated as if it were so (D220).
    /// - Parameter starts: its machine says the team's roles start by themselves (D404); not said,
    ///   what the team's machine sent says it (J3), and a machine that sent nothing starts nothing.
    public static func how(_ role: TeamLive.Role, in team: TeamLive, place: TeamStanding.Place = .lampd, starts: Bool? = nil) -> String {
        let starts = starts ?? (team.startsByItself == true)
        let boss = role.reportsTo.flatMap { slug in team.roles.first { $0.slug == slug }?.name }
        let start = team.mode == .org && role.slug == team.director ? TeamStanding.manager(place)
            : starts ? TeamStanding.startsByItself : TeamStanding.notStarted
        return start + (boss.map { " · reports to \($0)" } ?? "")
    }

    /// The box under «How it works» (the mock's `.measure`): the shown team's own
    /// figures over seven days, role by role, as its machine counted them. The
    /// bold lead, what was counted, then the bold close and the rest.
    public struct Measured: Equatable, Sendable {
        public var lead: String
        public var figures: String
        public var close: String
        public var rest: String
    }

    public static func measured(_ team: TeamLive) -> Measured {
        let why = team.mode == .org ? "Why the Org chart mode has these rules. " : ""
        guard let since = team.measuredSince else {
            return Measured(lead: why + "Measured on \(team.project)", figures: ": nothing yet. No lampd counts this team's tokens.", close: "", rest: "")
        }
        let lead = why + "Measured on \(team.project), \(days(since, team.at))"
        let counted = team.roles.filter { $0.measure != nil }
        guard !counted.isEmpty else {
            return Measured(lead: lead, figures: ": nothing yet. lampd counts a role from the runs it makes and from the manager's conversation on its machine.",
                            close: "", rest: "")
        }
        var parts = counted.map { role in "\(role.name) \(figures(role.measure ?? .init()))" }
        let not = team.roles.filter { $0.measure == nil }.map(\.name)
        if !not.isEmpty { parts.append("not measured: \(not.joined(separator: ", "))") }
        return Measured(lead: lead, figures: " (lampd's own count): " + parts.joined(separator: "; ") + ".",
                        close: "The same count", rest: " runs over the last seven days, again every ten minutes: no saving is claimed.")
    }

    /// «48k tokens, 1.2 M read again from the cache (96.0% of the input), 210k of context a call, 34 calls, 5 runs».
    static func figures(_ m: TeamLive.Measure) -> String {
        guard m.calls > 0 || m.tokens > 0 else {
            return m.uncounted > 0 ? "\(m.uncounted) run\(m.uncounted == 1 ? "" : "s") that said no tokens" : "no tokens in these days"
        }
        var out = ["\(TeamChange.tokens(m.tokens)) tokens"]
        // Apart from the headline (row 37), and how much of what went in it was.
        if m.input > 0 { out.append("\(TeamChange.tokens(m.reRead)) read again from the cache (" + String(format: "%.1f%%", 100 * Double(m.reRead) / Double(m.input)) + " of the input)") }
        if m.calls > 0 {
            out.append("\(TeamChange.tokens(m.input / m.calls)) of context a call")
            out.append("\(m.calls) call\(m.calls == 1 ? "" : "s")")
        }
        if m.runs > 0 { out.append("\(m.runs) run\(m.runs == 1 ? "" : "s")") }
        if m.uncounted > 0 { out.append("\(m.uncounted) of them said no tokens") }
        return out.joined(separator: ", ")
    }

    /// «22–29 Nov», «28 Nov – 5 Dec».
    static func days(_ from: Date, _ to: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "d MMM"
        let a = f.string(from: from), b = f.string(from: to)
        return a.suffix(3) == b.suffix(3) ? "\(a.dropLast(4))–\(b)" : "\(a) – \(b)"
    }

    /// The team's own conversations: the director's, and each role's that its machine ran.
    public static func teamSessions(_ team: TeamLive) -> Set<String> {
        Set([team.directorSession].compactMap { $0 } + team.roles.compactMap(\.session))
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

    /// The project's account, one for the header and the Rules row (J2).
    /// lampd's word for the team first, as the picker leaves it; CLAUDE.md's only where lampd says none.
    public static func account(team: TeamLive?, charter: Charter) -> String { account(team: team, written: charter.account) }

    static func account(team: TeamLive?, written: String?) -> String {
        if let said = team?.account, !said.isEmpty { return said }
        if let written, !written.isEmpty { return written }
        return "default"
    }

    /// The Rules card, label then value, in the mock's order; `place` is the project's.
    public static func rules(team: TeamLive?, charter: Charter, place: TeamStanding.Place) -> [(label: String, value: String)] {
        let account = Self.account(team: team, charter: charter)
        return [
            ("Account", "\(account) · \(TeamStanding.account(place))"),
            ("Agents decide alone", charter.decideAlone.map { "\($0) · \(NewProject.instruction)" } ?? "nothing written yet"),
            ("Always yours", NewProject.alwaysYours + " · " + NewProject.alwaysYoursHow(place)),
            ("Weekly budget", (team?.budget.map { "\(TeamChange.tokens($0)) tokens" } ?? charter.budget).map {
                "\($0) · not active yet: \(TeamStanding.Inactive.budget.reason(place))"
            } ?? "not set"),
            ("Its news comes", place == .lampd ? "in the Inbox and on Today, where its machine runs lampd" : TeamStanding.ThisMac.news.sentence),
        ]
    }
}
