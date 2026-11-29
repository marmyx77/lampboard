// Ported from Paperclip (github.com/paperclipai/paperclip),
// ui/src/lib/agent-order.ts, duplicate-agent-payload.ts, agent-roster-filters.ts and
// ui/src/components/AgentLifecycleStatus.tsx at dadbc495. MIT, Copyright (c) 2025
// Paperclip AI. Changed: a team's roles; a copy is a proposal of the person's, so
// nothing of it is written before its yes; no polling, the team travels when it changes.
// See Ported/PAPERCLIP.md.
import Foundation

/// The roles of a team as a screen lists them, and what may be done with each (T-L28,
/// T-L29).
public enum RoleRoster {

    // MARK: in which order

    /// The roles that lead, first among those beside them.
    static let leads = ["ceo": 0, "cto": 1, "cfo": 2, "cmo": 3]

    // theirs: ui/src/lib/agent-order.ts#sortAgentsByDefaultSidebarOrder at dadbc495
    /// Who answers to nobody, then those below them, level by level; by name, the leads
    /// first when asked. One whose manager is not there stands at the top; nobody is left out.
    public static func order(_ members: [RoleChain.Member], leadershipFirst: Bool = true) -> [RoleChain.Member] {
        let known = Set(members.map(\.slug))
        func rank(_ m: RoleChain.Member) -> Int { leadershipFirst ? leads[m.slug] ?? Int.max : 0 }
        var below: [String?: [RoleChain.Member]] = [:]
        for member in members { below[member.reportsTo.flatMap { known.contains($0) ? $0 : nil }, default: []].append(member) }
        for key in below.keys { below[key]?.sort { (rank($0), $0.name.lowercased(), $0.slug) < (rank($1), $1.name.lowercased(), $1.slug) } }
        var out: [RoleChain.Member] = []
        var placed: Set<String> = []
        func walk(_ from: [RoleChain.Member]) {
            var queue = from[...]
            while let next = queue.popFirst() {
                guard placed.insert(next.slug).inserted else { continue }
                out.append(next)
                queue += below[next.slug] ?? []
            }
        }
        walk(below[nil] ?? [])
        // A loop has no top: its roles after the others, rather than nowhere.
        for member in members.sorted(by: { $0.slug < $1.slug }) where !placed.contains(member.slug) { walk([member]) }
        return out
    }

    // theirs: ui/src/lib/agent-order.ts#sortAgentsByStoredOrder at dadbc495
    public static func order(_ members: [RoleChain.Member], stored: [String], leadershipFirst: Bool = true) -> [RoleChain.Member] {
        let rest = order(members, leadershipFirst: leadershipFirst)
        var taken: Set<String> = []
        let first = stored.compactMap { slug in taken.insert(slug).inserted ? rest.first { $0.slug == slug } : nil }
        return first + rest.filter { !taken.contains($0.slug) }
    }

    // MARK: what may be done

    public enum Action: String, Codable, Sendable, CaseIterable {
        case open, run, pause, resume, retry, duplicate, change, terminate, purge
    }

    public struct Offered: Codable, Equatable, Sendable {
        public var action: Action
        /// Why it cannot be chosen now; nil when it can.
        public var why: String?
        /// It is asked again before it is done.
        public var confirms: Bool
        public init(_ action: Action, why: String? = nil, confirms: Bool = false) {
            self.action = action
            self.why = why
            self.confirms = confirms
        }
    }

    /// The actions of one role, in a menu's order: only those its life has, and why one of
    /// them cannot be chosen.
    /// - Parameter gate: why it may not be started now; nil when it may.
    public static func actions(state: RoleLifecycle.State, holds: [RoleHold], error: String?, gate: String?) -> [Offered] {
        switch state {
        case .pendingApproval: return [Offered(.open)]
        case .terminated, .rejected: return [Offered(.purge, confirms: true)]
        case .terminating, .cleaningUp: return [Offered(.open), Offered(.retry, why: error == nil ? "it is ending" : nil)]
        default: break
        }
        var out = [Offered(.open), Offered(.run, why: gate)]
        let still: Set<RoleLifecycle.State> = [.pausing, .paused]
        if still.contains(state) {
            let lifted = holds.filter { !$0.outlivesResume }
            let why = state == .pausing ? "it is still stopping" : lifted.isEmpty && !holds.isEmpty ? RoleHold.sentence(holds) : nil
            out.append(Offered(.resume, why: why))
        } else if state != .resuming {
            out.append(Offered(.pause))
        }
        if state.isPending { out.append(Offered(.retry, why: error == nil ? "it is being done" : nil)) }
        out += [Offered(.duplicate), Offered(.change), Offered(.terminate, confirms: true)]
        return out
    }

    // MARK: a copy of one

    // theirs: ui/src/lib/duplicate-agent-payload.ts#duplicateAgentName at dadbc495
    public static func copyName(_ name: String) -> String { (name.trimmed.nilIfEmpty ?? "Role") + " Copy" }

    // theirs: ui/src/lib/duplicate-agent-payload.ts#buildDuplicateAgentPayload at dadbc495
    /// The role as another one, proposed: its words and its settings, not its name, its
    /// folder, its conversations nor what it may do.
    /// - Parameter taken: the slugs there are.
    public static func copy(_ role: TeamRole, of project: String, taken: Set<String>) -> RoleProposal {
        let (name, slug) = RoleNames.free(copyName(role.name), taken: taken)
        return RoleProposal(role: slug, name: name, why: "A copy of \(role.name).", instructions: role.instructions, tokens: role.settings.tokens ?? RoleNames.copyTokens,
                            reportsTo: role.reportsTo, agent: role.settings.agent, title: role.title, skills: role.skills, wake: role.settings.wake,
                            every: role.settings.every, runs: role.settings.runs, permissions: role.settings.permissions, host: role.settings.host)
    }

    // MARK: which of them

    /// What a list may be narrowed by.
    public enum FilterField: String, Codable, Sendable, CaseIterable { case agent, status, account, host }

    public struct Choice: Codable, Equatable, Hashable, Sendable {
        public var value: String
        public var label: String
        public init(_ value: String, _ label: String) {
            self.value = value
            self.label = label
        }
    }

    public struct Filtered: Sendable {
        public var slug: String
        public var status: RoleLifecycle.Status
        public var agent: RoleSettings.Agent
        public var account: String
        public var host: RoleSettings.Host
        public init(slug: String, status: RoleLifecycle.Status, agent: RoleSettings.Agent, account: String, host: RoleSettings.Host) {
            self.slug = slug
            self.status = status
            self.agent = agent
            self.account = account
            self.host = host
        }
    }

    // theirs: ui/src/lib/agent-roster-filters.ts#buildAgentRosterIndex at dadbc495
    /// Each role's values, and the choices there are for them: a role that is over, or
    /// waits for a yes, is in neither.
    public static func index(_ roles: [Filtered]) -> (of: [String: [FilterField: Choice]], choices: [FilterField: [Choice]]) {
        var of: [String: [FilterField: Choice]] = [:]
        var choices: [FilterField: Set<Choice>] = [:]
        for role in roles where role.status != .terminated && role.status != .pendingApproval {
            let label = AgentChoice(role.agent).label
            let values: [FilterField: Choice] = [
                .agent: Choice(role.agent.rawValue, label), .status: Choice(role.status.rawValue, role.status.rawValue.prefix(1).uppercased() + role.status.rawValue.dropFirst()),
                .account: Choice(role.account, role.account), .host: Choice(role.host.rawValue, role.host == .mac ? "On the Mac" : "On this machine"),
            ]
            of[role.slug] = values
            for (field, choice) in values { choices[field, default: []].insert(choice) }
        }
        return (of, choices.mapValues { $0.sorted { ($0.label, $0.value) < ($1.label, $1.value) } })
    }

    // theirs: ui/src/lib/agent-roster-filters.ts#matchesAgentRosterFilters at dadbc495
    public static func matches(_ values: [FilterField: Choice]?, _ filters: [FilterField: String]) -> Bool {
        filters.allSatisfy { field, wanted in wanted.isEmpty || values?[field]?.value == wanted }
    }
}

/// A role's life as a screen shows it (T-L28).
public struct RoleBadge: Codable, Equatable, Sendable {

    public enum Tone: String, Codable, Sendable { case working, failed, still, over }

    public var label: String
    /// What is being done, or why it failed.
    public var detail: String?
    public var tone: Tone
    /// Something is being done: shown as such.
    public var busy: Bool
    /// What «Retry now» does, when there is a retry to ask.
    public var retry: String?

    public init(label: String, detail: String?, tone: Tone, busy: Bool, retry: String?) {
        self.label = label
        self.detail = detail
        self.tone = tone
        self.busy = busy
        self.retry = retry
    }

    // theirs: ui/src/components/AgentLifecycleStatus.tsx#phases at dadbc495
    static let phases: [RoleLifecycle.State: (going: String, detail: String, failed: String)] = [
        .preparing: ("Preparing", "What it needs is being prepared. Its work stays queued.", "Preparing failed"),
        .verifying: ("Testing", "Its agent is asked to say hello. Its work stays queued.", "Its test failed"),
        .pausing: ("Pausing", "Waiting for its runs to stop.", "Pausing failed"),
        .resuming: ("Resuming", "It is being started again. Its work stays queued.", "Resuming failed"),
        .terminating: ("Ending", "Waiting for its runs to stop.", "Ending failed"),
        .cleaningUp: ("Ending", "What it leaves is being closed. It is not over yet.", "Ending failed"),
    ]

    // theirs: ui/src/components/AgentLifecycleStatus.tsx#AgentLifecycleStatus at dadbc495
    /// Nil for a role that stands and nothing holds.
    public static func of(_ state: RoleLifecycle.State, holds: [RoleHold], error: String?, waiting: String? = nil) -> RoleBadge? {
        if let phase = phases[state] {
            guard let error else { return RoleBadge(label: phase.going, detail: waiting ?? phase.detail, tone: .working, busy: true, retry: nil) }
            let again = state == .verifying ? "Retry now tests it again: it spends." : "It is tried again by itself; Retry now tries at once."
            return RoleBadge(label: phase.failed, detail: error, tone: .failed, busy: false, retry: again)
        }
        switch state {
        case .pendingApproval: return RoleBadge(label: "Waits for your yes", detail: nil, tone: .still, busy: false, retry: nil)
        case .terminated: return RoleBadge(label: "Ended", detail: nil, tone: .over, busy: false, retry: nil)
        case .rejected: return RoleBadge(label: "Not added", detail: nil, tone: .over, busy: false, retry: nil)
        case .ready where holds.isEmpty: return nil
        default:
            let sentence = RoleHold.sentence(holds) ?? "Paused"
            return RoleBadge(label: sentence, detail: detail(holds), tone: .still, busy: false, retry: nil)
        }
    }

    /// What lifts each hold.
    static func detail(_ holds: [RoleHold]) -> String? {
        let words = holds.map { hold -> String in
            switch hold {
            case .manual: return "Resume it to go on."
            case .budget: return "Raise its cap, or wait for the next window."
            case .stop: return "STOP is on: resume everything first."
            case .projectStop: return "The project is stopped: resume it first."
            case .setup: return "Finish setting it up."
            }
        }
        return words.isEmpty ? nil : words.joined(separator: " ")
    }
}
