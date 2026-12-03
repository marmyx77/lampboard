import Foundation

/// The team as the project page draws it: each role where it answers, with what its
/// machine says of its life; the roles proposed, and those not finished, among them.
public enum CrewChart {

    public enum Kind: String, Sendable { case role, proposal, draft }
    /// `.tn`'s frame: none of the lamp's colour but these.
    public enum Frame: String, Sendable { case plain, working, awaiting, failed, ghost }

    public struct Node: Equatable, Sendable, Identifiable {
        public var id: String
        public var slug: String
        public var kind: Kind
        public var level: Int
        public var name: String
        public var badge: String
        public var lamp: CrewWords.Lamp
        public var text: String
        public var tone: CrewWords.Tone
        public var frame: Frame
        public var how: String
        public var cost: String?
        public var heat: CrewWords.Heat
        /// Amber: its boss is paused. Red: it has none.
        public var boss: String?
        public var lost: String?
        public var session: String?
        public var isDirector: Bool
        public var isRunning: Bool
        public var isHeld: Bool
        public var isBad: Bool
        /// Its agent, as the person reads it: what the roster's agent filter keys on (T-L29).
        public var agent = ""

        public init(id: String, slug: String, kind: Kind, level: Int, name: String, badge: String, lamp: CrewWords.Lamp, text: String, tone: CrewWords.Tone,
                    frame: Frame, how: String, cost: String?, heat: CrewWords.Heat, boss: String?, lost: String?, session: String?, isDirector: Bool,
                    isRunning: Bool, isHeld: Bool, isBad: Bool, agent: String = "") {
            (self.id, self.slug, self.kind, self.level, self.name, self.badge, self.lamp, self.text, self.tone) = (id, slug, kind, level, name, badge, lamp, text, tone)
            (self.frame, self.how, self.cost, self.heat, self.boss, self.lost, self.session) = (frame, how, cost, heat, boss, lost, session)
            (self.isDirector, self.isRunning, self.isHeld, self.isBad, self.agent) = (isDirector, isRunning, isHeld, isBad, agent)
        }
    }

    /// What a role's own conversation shows, when it is open and not at rest.
    public struct Awake: Equatable, Sendable {
        public var lamp: CrewWords.Lamp
        public var text: String
        public init(lamp: CrewWords.Lamp, text: String) { self.lamp = lamp; self.text = text }
    }

    public struct Draft: Equatable, Sendable {
        public var id: String
        public var name: String
        public var agent: String
        public var saved: String
        public init(id: String, name: String, agent: String, saved: String) { self.id = id; self.name = name; self.agent = agent; self.saved = saved }
    }

    public enum Filter: String, CaseIterable, Sendable {
        case all, running, held, bad
        public var label: String {
            switch self {
            case .all: return "All"
            case .running: return "Running"
            case .held: return "Held"
            case .bad: return "Not working"
            }
        }
    }

    /// Past this many roles the chart offers to find one, and to see only some.
    public static let many = 12
    /// Drawn before «Show the other …».
    public static let shown = 20

    /// The roles that left, still kept: shown only when they are asked for.
    public static func left(_ team: TeamLive, _ crew: CrewTeam?) -> [Node] {
        (crew?.roles ?? []).filter { gone in gone.state == .terminated && !team.roles.contains { $0.slug == gone.slug } }.map { gone in
            Node(id: gone.slug, slug: gone.slug, kind: .role, level: 1, name: gone.slug, badge: "", lamp: .off, text: "left the team", tone: .plain, frame: .plain,
                 how: "what it did and what it cost are kept", cost: nil, heat: .plain, boss: nil, lost: nil, session: nil, isDirector: false, isRunning: false, isHeld: false, isBad: false)
        }
    }

    public static func nodes(_ team: TeamLive, crew: CrewTeam? = nil, awake: [String: Awake] = [:], drafts: [Draft] = [], machine: String = "this machine",
                             clock: CrewWords.Clock = .init()) -> [Node] {
        func name(_ slug: String) -> String { team.roles.first { $0.slug == slug }?.name ?? slug }
        var out: [Node] = []
        for role in team.roles {
            let director = team.mode == .org && role.slug == team.director
            var mine = crew?.role(role.slug) ?? CrewRole(slug: role.slug)
            // A machine whose lampd says nothing of its life: as the team has it.
            if crew == nil, role.state == .working { mine.run = CrewRun(run: "#", task: "", title: role.doing ?? "", state: .running) }
            var state = CrewWords.state(mine, needs: role.state == .needsYou ? role.doing ?? "you" : nil, waiting: role.state == .waiting ? role.doing ?? "" : nil,
                                        resting: ProjectPage.state(resting(role)), agent: role.agentLabel, machine: machine, clock: clock)
            if state.text == "working · " || state.text == "waiting · " { state.text = String(state.text.dropLast(3)) }
            // What its conversation shows is said when nothing of its life is in the way: an error is (T-L20).
            if let seen = awake[role.slug], mine.state == .ready, mine.holds.isEmpty, mine.run == nil, mine.error == nil {
                state = CrewWords.State(seen.lamp, seen.text, seen.lamp == .awaiting ? .awaiting : seen.lamp == .working ? .working : seen.lamp == .stopped ? .failed : .plain)
            }
            let cost = CrewWords.cost(mine)
            out.append(Node(id: role.slug, slug: role.slug, kind: .role, level: team.mode == .org ? min(2, team.level(role)) : 1, name: role.name,
                            badge: (director ? "manager · " : "") + role.agentLabel, lamp: state.lamp, text: state.text, tone: state.tone,
                            frame: frame(state), how: ProjectPage.how(role, in: team, starts: crew?.rolesRun == true && crew?.engineOn == true),
                            cost: cost?.text ?? role.weekTokens.map { "\(TeamChange.tokens($0)) tokens this week" } ?? role.tokens.map { "cap \(TeamChange.tokens($0)) tokens a week" },
                            heat: cost?.heat ?? .plain, boss: CrewWords.bossPaused(mine, names: name), lost: CrewWords.lost(mine), session: role.session, isDirector: director,
                            isRunning: mine.run?.state.isLive == true || (mine.holds.isEmpty && awake[role.slug]?.lamp == .working), isHeld: !mine.holds.isEmpty, isBad: state.lamp == .stopped,
                            agent: role.agentLabel))
        }
        // Those that are leaving and are no longer in the team's files.
        for gone in crew?.roles ?? [] where !team.roles.contains(where: { $0.slug == gone.slug }) && [.terminating, .cleaningUp].contains(gone.state) {
            let state = CrewWords.state(gone)
            out.append(Node(id: gone.slug, slug: gone.slug, kind: .role, level: 1, name: gone.slug, badge: "", lamp: state.lamp, text: state.text, tone: state.tone, frame: .plain,
                            how: "leaving the team", cost: nil, heat: .plain, boss: nil, lost: nil, session: nil, isDirector: false, isRunning: gone.run != nil, isHeld: false, isBad: false))
        }
        for p in team.proposals where !team.roles.contains(where: { $0.slug == p.role }) {
            out.append(Node(id: "proposal:" + p.item, slug: p.role, kind: .proposal, level: 1, name: p.name, badge: AgentChoice(RoleSettings.Agent(rawValue: p.agent) ?? .claude).label,
                            lamp: .ghost, text: "waiting for your yes", tone: .held, frame: .ghost, how: "proposed by \(p.by.map(name) ?? "a conversation of yours")",
                            cost: "cap \(TeamChange.tokens(p.tokens)) tokens a week, if you say yes", heat: .plain, boss: nil, lost: nil, session: nil, isDirector: false,
                            isRunning: false, isHeld: false, isBad: false))
        }
        for draft in drafts {
            out.append(Node(id: "draft:" + draft.id, slug: draft.id, kind: .draft, level: 1, name: draft.name.isEmpty ? "new role" : draft.name, badge: draft.agent, lamp: .off,
                            text: "draft, not in the team yet", tone: .plain, frame: .plain, how: "a draft, saved \(draft.saved)", cost: nil, heat: .plain, boss: nil, lost: nil,
                            session: nil, isDirector: false, isRunning: false, isHeld: false, isBad: false))
        }
        return out
    }

    private static func resting(_ role: TeamLive.Role) -> TeamLive.Role {
        var role = role
        role.state = .resting
        return role
    }

    static func frame(_ state: CrewWords.State) -> Frame {
        switch state.lamp {
        case .stopped: return .failed
        case .awaiting: return .awaiting
        case .working: return state.tone == .working ? .working : .plain
        case .ghost: return .ghost
        default: return .plain
        }
    }

    public static func filtered(_ nodes: [Node], _ filter: Filter, find: String = "", agent: String? = nil) -> [Node] {
        let find = find.trimmed.lowercased()
        return nodes.filter { node in
            (find.isEmpty || node.name.lowercased().contains(find) || node.slug.lowercased().contains(find))
                && (agent == nil || node.agent == agent)
                && (filter == .all || (filter == .running && node.isRunning) || (filter == .held && node.isHeld) || (filter == .bad && node.isBad))
        }
    }

    public static let legend: [(lamp: CrewWords.Lamp, word: String)] = [
        (.working, "working"), (.awaiting, "needs you"), (.waiting, "being prepared"), (.paused, "paused"), (.idle, "resting"), (.stopped, "not working"),
    ]
}
