import Foundation

/// A team as it runs now (§4.3, §9): its chart with each role's agent, state,
/// way of running and cost; the role proposals waiting for the person; the
/// brake's log of the wakes it skipped; and the absences, work nobody will pick
/// up. Made where the Registro is (`lampd`), sent to the Mac on the link, and
/// drawn in the Hub's team column.
public struct TeamLive: Codable, Sendable, Equatable {

    public enum State: String, Codable, Sendable {
        /// A run is going.
        case working
        /// It holds an item that waits on the person.
        case needsYou = "needs_you"
        /// It holds a blocked item: it waits on someone.
        case waiting
        case resting
    }

    public struct Role: Codable, Sendable, Equatable {
        public var slug: String
        public var name: String
        public var title: String?
        public var reportsTo: String?
        /// `RoleSettings.Agent`'s raw value.
        public var agent: String
        /// What its file says of how it wakes and lives: «every 2 hours · per task, then
        /// ends». Kept, and not active yet (`TeamStanding`).
        public var how: String
        public var host: String
        /// The cap, tokens a week.
        public var tokens: Int?
        /// It only checks (D380): no work is given to it, and it gives none.
        public var check: Bool?
        /// Spent in the last seven days, the headline (the cache read apart, D423), when the
        /// machine counted it (`measure`); nil when it has nothing to count.
        public var weekTokens: Int?
        /// What the machine counted of the role in those seven days.
        public var measure: Measure?
        /// The role's own conversation, when the machine ran it: its node opens it.
        public var session: String?
        /// What went wrong in its last runs, until one ends well (E-R23). Nil from a lampd that does not say it.
        public var trouble: RoleTrouble?
        public var state: State
        /// What it holds now: the title of its open item.
        public var doing: String?
        /// Its life, where the machine keeps one (`RoleLifecycle.State`), and how it is shown.
        public var life: String?
        public var badge: RoleBadge?
        /// What may be done with it, and why one of those cannot be chosen now.
        public var actions: [RoleRoster.Offered]?
        /// Its escalations go to a manager that does not work.
        public var warning: String?

        public init(slug: String, name: String, title: String? = nil, reportsTo: String? = nil, agent: String, how: String,
                    host: String = "node", tokens: Int? = nil, weekTokens: Int? = nil, state: State = .resting, doing: String? = nil) {
            self.slug = slug
            self.name = name
            self.title = title
            self.reportsTo = reportsTo
            self.agent = agent
            self.how = how
            self.host = host
            self.tokens = tokens
            self.weekTokens = weekTokens
            self.state = state
            self.doing = doing
        }

        /// What lampd starts it on: teams.json's adapter where it names one, else its file's agent (T-L29).
        public var agentLabel: String { CrewWords.adapterLabel(agent) }
    }

    /// What a machine counted of a role over the seven days: from the runs it
    /// made, and from the transcripts of its conversations.
    public struct Measure: Codable, Sendable, Equatable {
        /// The headline: input, cache written and output; the cache read is `reRead` (row 37).
        public var tokens: Int
        /// Read again from the cache, of what went in (`tokens` without the output).
        public var reRead: Int
        public var input: Int
        public var calls: Int
        /// Runs lampd made that ended in those days.
        public var runs: Int
        /// Runs among them that said no tokens: what they spent is not in here.
        public var uncounted: Int

        public init(tokens: Int = 0, reRead: Int = 0, input: Int = 0, calls: Int = 0, runs: Int = 0, uncounted: Int = 0) {
            self.tokens = tokens
            self.reRead = reRead
            self.input = input
            self.calls = calls
            self.runs = runs
            self.uncounted = uncounted
        }
    }

    public struct Proposal: Codable, Sendable, Equatable {
        /// The Registro item that carries it: «Add» and «Not now» answer it.
        public var item: String
        public var role: String
        public var name: String
        public var why: String
        public var tokens: Int
        public var estimatedTokens: Int?
        public var reportsTo: String?
        public var instructions: String
        public var agent: String
        /// Who proposed it: a role, or nil for a conversation of the person's.
        public var by: String?
        /// All of it, as it would be made.
        public var whole: RoleProposal?
        /// What was asked to be changed of the one before it.
        public var asked: String?

        public init(item: String, role: String, name: String, why: String, tokens: Int, estimatedTokens: Int? = nil,
                    reportsTo: String? = nil, instructions: String, agent: String = "claude", by: String? = nil) {
            self.item = item
            self.role = role
            self.name = name
            self.why = why
            self.tokens = tokens
            self.estimatedTokens = estimatedTokens
            self.reportsTo = reportsTo
            self.instructions = instructions
            self.agent = agent
            self.by = by
        }
    }

    /// The Registro's project: the folder's name.
    public var project: String
    /// The folder, absolute, on the machine that sent it.
    public var folder: String
    public var name: String
    public var mode: RegistroRouting.Mode
    public var director: String?
    public var account: String
    public var budget: Int?
    /// The chart's order: the director, then each role under its boss.
    public var roles: [Role]
    public var proposals: [Proposal]
    /// The brake's skips and holds, newest first: «14:02 · director · skip same_digest».
    public var brake: [String]
    /// One sentence each.
    public var absences: [String]
    /// What is wrong with the folder: the team cannot run until it is fixed.
    public var problems: [String]
    public var at: Date
    /// The director's conversation, from `teams.json`: the project page puts
    /// it first among the project's conversations and opens it from its node.
    public var directorSession: String?
    /// This team alone is stopped (`lampd stop --project`): nothing new starts in it.
    public var projectStopped: Bool?
    /// Whom the person talks to there (T-O12): teams.json's primary, else the director, else the
    /// first role. Nil from a machine that does not say.
    public var primary: String?
    /// Its roles start by themselves on its machine (D404): the person's switch is on and lampd's
    /// engine runs the project. Nil from a machine that does not say, or a team no lampd holds.
    public var startsByItself: Bool?
    /// Since when the roles' `measure` counts: seven days before `at`. Nil when
    /// nobody measures (a team read from a Mac's disk, a lampd before this).
    public var measuredSince: Date?
    /// When the machine last looked at the team's files for what nobody saved (D271).
    public var filesLookedAt: Date?
    /// What that look cannot see, as the team's page says it.
    public static let filesLimit = "The team's files are looked at every two minutes: a change made and undone in between is not seen, nor what a run read meanwhile."

    public init(project: String, folder: String, name: String, mode: RegistroRouting.Mode, director: String? = nil,
                account: String, budget: Int? = nil, roles: [Role], proposals: [Proposal] = [], brake: [String] = [],
                absences: [String] = [], problems: [String] = [], at: Date, directorSession: String? = nil) {
        self.project = project
        self.folder = folder
        self.name = name
        self.mode = mode
        self.director = director
        self.account = account
        self.budget = budget
        self.roles = roles
        self.proposals = proposals
        self.brake = brake
        self.absences = absences
        self.problems = problems
        self.at = at
        self.directorSession = directorSession
    }

    /// How many brake lines and proposals travel: the column shows the newest.
    public static let brakeKept = 8

    /// The team of `folder` as it runs, from what the machine knows.
    /// - Parameters:
    ///   - check: the folder checked (`TeamFolder.check`).
    ///   - ledgers: the brake's ledgers, keyed `project/role`.
    ///   - work: what the round judges by (`RecoveryDesk.facts`); without it nothing is said absent.
    public static func make(folder: String, check: TeamCheck, state: RegistroState, ledgers: [String: WakeBrake.Ledger],
                            work: AssignedWork.Facts? = nil, now: Date) -> TeamLive {
        let project = (folder as NSString).lastPathComponent
        guard let team = check.team else {
            return TeamLive(project: project, folder: folder, name: project, mode: .flat, account: "", roles: [],
                            problems: check.problems.map(\.description), at: now)
        }
        let open = state.all.filter { $0.isOpen && $0.item.owner.project == project }
        var roles: [Role] = []
        for role in chartOrder(team) {
            let ledger = ledgers["\(project)/\(role.slug)"]
            let held = open.filter { AssignedWork.assignee($0) == role.slug && $0.item.kind != .roleProposal }
            let state: State
            let doing: String?
            if ledger?.running != nil {
                state = .working
                doing = held.first?.item.title
            } else if let mine = held.first(where: { [.question, .onlyYou].contains($0.item.kind) }) {
                state = .needsYou
                doing = mine.item.title
            } else if let blocked = held.first(where: { $0.item.kind == .blocked }) {
                state = .waiting
                doing = blocked.item.title
            } else {
                state = .resting
                doing = nil
            }
            roles.append(Role(slug: role.slug, name: role.name, title: role.title, reportsTo: role.reportsTo,
                              agent: role.settings.agent.rawValue, how: how(role.settings), host: role.settings.host.rawValue,
                              tokens: role.settings.tokens, state: state, doing: doing))
            if role.settings.check { roles[roles.count - 1].check = true }
        }
        let proposals = open.compactMap { entry -> Proposal? in
            guard entry.item.kind == .roleProposal, let p = entry.item.proposal else { return nil }
            var proposal = Proposal(item: entry.item.id, role: p.role, name: p.name, why: p.why, tokens: p.tokens,
                                    estimatedTokens: p.estimatedTokens, reportsTo: p.reportsTo, instructions: p.instructions,
                                    agent: p.agent.rawValue, by: entry.item.owner.role)
            proposal.whole = p
            // Of the same role's, and not of any decision that is like it.
            if let before = entry.item.prior.flatMap({ state[$0.item] }), before.item.proposal?.role == p.role, before.closed?.reason == .answered { proposal.asked = entry.item.prior?.text }
            return proposal
        }
        var brake: [(Date, String)] = []
        for (key, ledger) in ledgers where key.hasPrefix(project + "/") {
            let who = String(key.dropFirst(project.count + 1))
            brake += ledger.skips.map { ($0.at, "\(clock($0.at)) · \(who) · \($0.reason)") }
        }
        return TeamLive(project: project, folder: folder, name: team.name, mode: team.mode, director: team.director,
                        account: team.account, budget: team.budget, roles: roles, proposals: proposals,
                        brake: brake.sorted { $0.0 > $1.0 }.prefix(brakeKept).map(\.1),
                        absences: work.map { AssignedWork.violations(state, project: project, facts: $0).map(\.detail) } ?? [],
                        problems: [], at: now)
    }

    /// The director first, then each role under its boss, depth first; the
    /// roles of a flat team in their order.
    public static func chartOrder(_ team: TeamPackage) -> [TeamRole] {
        guard team.mode == .org else {
            return team.roles.sorted { ($0.slug == team.manager ? 0 : 1, $0.slug) < ($1.slug == team.manager ? 0 : 1, $1.slug) }
        }
        var out: [TeamRole] = []
        var seen: Set<String> = []
        func visit(_ role: TeamRole) {
            guard seen.insert(role.slug).inserted else { return }
            out.append(role)
            for child in team.roles where child.reportsTo == role.slug { visit(child) }
        }
        if let top = team.role(team.manager) { visit(top) }
        for role in team.roles { visit(role) }
        return out
    }

    /// «suggested every 2 hours · per task, then ends»: the file's timer is a suggestion; the
    /// clock that rings is lampd's, and a machine that runs the team says it instead (G4, D404).
    public static func how(_ s: RoleSettings) -> String {
        (s.wake == .timer ? "suggested " : "") + "\(TeamChange.wake(s)) · \(TeamChange.runs(s.runs))" + (s.host == .mac ? " · on the Mac" : "")
    }

    static func clock(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    /// How deep a role sits under the director: 0 for the director, or for any
    /// role of a flat team.
    public func level(_ role: Role) -> Int {
        guard mode == .org else { return 0 }
        var depth = 0
        var current = role.reportsTo
        var seen: Set<String> = [role.slug]
        while let boss = current, let next = roles.first(where: { $0.slug == boss }), seen.insert(boss).inserted, depth < TeamFormat.maxLevels {
            depth += 1
            current = next.reportsTo
        }
        return depth
    }
}

/// The teams of a machine, as they travel on the link.
public struct TeamsWire: Codable, Sendable, Equatable {
    public var teams: [TeamLive]
    public init(_ teams: [TeamLive]) { self.teams = teams }
}
