// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/modules/agent-lifecycle/domain/policy.ts at dadbc495, `transition`
// (the hire's states: pending approval, preparing, verifying, ready), and the
// fields of `createAgentHireSchema` in packages/shared/src/validators/agent.ts.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: only the hire's part of the machine; «not now» and withdrawn as ends;
// who may move it (the person, a rule, an agent) checked; a budget in tokens, not
// cents. See Ported/PAPERCLIP.md.
import Foundation

/// A new role, proposed by a director or a role (§9): what the person reads
/// before saying yes. It travels in the Registro as a `role_proposal` item, in
/// Needs you, with no default: nothing happens unless the person adds it, and
/// after seven days unanswered it becomes «Not now» by itself (P13).
public struct RoleProposal: Codable, Sendable, Hashable {
    /// The role's slug, its folder under `agents/`.
    public var role: String
    public var name: String
    /// Why the team needs it: what is not getting done without it.
    public var why: String
    /// What the role will read: its AGENTS.md body.
    public var instructions: String
    /// The tools and skills it needs.
    public var tools: [String]
    /// Its cap, in tokens a week.
    public var tokens: Int
    /// In an org chart, the role it reports to.
    public var reportsTo: String?
    public var agent: RoleSettings.Agent
    /// What the proposer expects it to spend, in tokens a week.
    public var estimatedTokens: Int?
    public var title: String?
    /// The skills it carries, by name.
    public var skills: [String]
    /// When it wakes and how it runs; a role somebody proposes wakes for a task
    /// unless it says otherwise, and the person reads it.
    public var wake: RoleSettings.Wake
    public var every: Int?
    public var runs: RoleSettings.Runs
    public var permissions: RoleSettings.Permissions
    public var host: RoleSettings.Host
    /// The items it comes from.
    public var from: [String]

    public init(role: String, name: String, why: String, instructions: String, tools: [String] = [], tokens: Int,
                reportsTo: String? = nil, agent: RoleSettings.Agent = .claude, estimatedTokens: Int? = nil, title: String? = nil,
                skills: [String] = [], wake: RoleSettings.Wake = .task, every: Int? = nil, runs: RoleSettings.Runs = .task,
                permissions: RoleSettings.Permissions = .deny, host: RoleSettings.Host = .node, from: [String] = []) {
        self.title = title
        self.skills = skills
        self.wake = wake
        self.every = every
        self.runs = runs
        self.permissions = permissions
        self.host = host
        self.from = from
        self.role = role
        self.name = name
        self.why = why
        self.instructions = instructions
        self.tools = tools
        self.tokens = tokens
        self.reportsTo = reportsTo
        self.agent = agent
        self.estimatedTokens = estimatedTokens
    }

    enum CodingKeys: String, CodingKey, CaseIterable {
        case role, name, why, instructions, tools, tokens, reportsTo, agent, estimatedTokens, title, skills, wake, every, runs, permissions, host, from
    }

    /// Every field of a proposal, by its name.
    public static let fieldNames = Set(CodingKeys.allCases.map(\.rawValue))

    /// The tools and the agent may be left out: none, and Claude Code.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = try c.decode(String.self, forKey: .role)
        name = try c.decode(String.self, forKey: .name)
        why = try c.decode(String.self, forKey: .why)
        instructions = try c.decode(String.self, forKey: .instructions)
        tools = try c.decodeIfPresent([String].self, forKey: .tools) ?? []
        tokens = try c.decode(Int.self, forKey: .tokens)
        reportsTo = try c.decodeIfPresent(String.self, forKey: .reportsTo)
        agent = try c.decodeIfPresent(RoleSettings.Agent.self, forKey: .agent) ?? .claude
        estimatedTokens = try c.decodeIfPresent(Int.self, forKey: .estimatedTokens)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        skills = try c.decodeIfPresent([String].self, forKey: .skills) ?? []
        wake = try c.decodeIfPresent(RoleSettings.Wake.self, forKey: .wake) ?? .task
        every = try c.decodeIfPresent(Int.self, forKey: .every)
        runs = try c.decodeIfPresent(RoleSettings.Runs.self, forKey: .runs) ?? .task
        permissions = try c.decodeIfPresent(RoleSettings.Permissions.self, forKey: .permissions) ?? .deny
        host = try c.decodeIfPresent(RoleSettings.Host.self, forKey: .host) ?? .node
        from = try c.decodeIfPresent([String].self, forKey: .from) ?? []
    }

    /// Only what it says is written: an older reader finds what it always found.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(role, forKey: .role)
        try c.encode(name, forKey: .name)
        try c.encode(why, forKey: .why)
        try c.encode(instructions, forKey: .instructions)
        try c.encode(tools, forKey: .tools)
        try c.encode(tokens, forKey: .tokens)
        try c.encodeIfPresent(reportsTo, forKey: .reportsTo)
        try c.encode(agent, forKey: .agent)
        try c.encodeIfPresent(estimatedTokens, forKey: .estimatedTokens)
        try c.encodeIfPresent(title, forKey: .title)
        if !skills.isEmpty { try c.encode(skills, forKey: .skills) }
        if wake != .task { try c.encode(wake, forKey: .wake) }
        try c.encodeIfPresent(every, forKey: .every)
        if runs != .task { try c.encode(runs, forKey: .runs) }
        if permissions != .deny { try c.encode(permissions, forKey: .permissions) }
        if host != .node { try c.encode(host, forKey: .host) }
        if !from.isEmpty { try c.encode(from, forKey: .from) }
    }

    /// The options of its item: the only yes, and «Not now».
    public var options: [ItemOption] {
        [ItemOption(id: Self.add, label: "Add \(name)", detail: Self.addDetail), ItemOption(id: Self.notNow, label: "Not now")]
    }

    /// What a yes does, from any device: the node writes the role (D234).
    public static let addDetail = "The role is written into the team on its machine and says hello once; this says when it is ready, or why not."

    /// The option that adds the role. The only yes: an answer with any other
    /// option, or with words, adds nothing.
    public static let add = "add"
    public static let notNow = "not_now"

    /// What is wrong with it, against the team it would join; empty when nothing.
    public func problems(joining team: TeamPackage? = nil) -> [String] {
        var out: [String] = []
        if !TeamFormat.isSlug(role) { out.append("role \"\(role)\" is not a lowercase slug (words joined by -)") }
        if name.trimmingCharacters(in: .whitespaces).isEmpty { out.append("the role needs a name") }
        if why.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append("say why the team needs it") }
        if instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append("the role needs its instructions") }
        if tokens <= 0 { out.append("the budget is a number of tokens a week, above zero") }
        if let estimate = estimatedTokens, estimate < 0 { out.append("the estimate cannot be below zero") }
        out += shapeProblems
        if let team {
            if let boss = reportsTo, boss == role { out.append("\(role) cannot report to itself") }
            if team.role(role) != nil { out.append("\(role) is already a role of \(team.slug)") }
            if let boss = reportsTo, team.role(boss) == nil { out.append("reportsTo names \"\(boss)\", which is not a role of \(team.slug)") }
            if team.mode == .org, reportsTo == nil { out.append("in an org chart the new role reports to someone (reportsTo)") }
            if team.mode == .flat, reportsTo != nil { out.append("a flat team has no chart: leave reportsTo out") }
        }
        return out
    }

    /// What the person reads of it, a line each.
    public var words: String {
        var detail = "Why: \(why)\nBudget: \(tokens) tokens a week"
        if let estimate = estimatedTokens { detail += ", expected \(estimate)" }
        if let boss = reportsTo { detail += "\nReports to: \(boss)" }
        return detail + moreDetail
    }

    /// The Registro item that carries it: in Needs you, two options and neither
    /// recommended, no deadline and nothing frozen to run (P13).
    /// - Parameter by: the proposing role (the director, or a role), nil for a
    ///   conversation of the person's that belongs to no role.
    public func item(id: String, project: String, by proposer: String?, account: String, session: String? = nil,
                     now: Date) -> RegistroItem {
        var item = RegistroItem(
            id: id, kind: .roleProposal, title: "Add a role: \(name)", detail: words,
            owner: ItemOwner(project: project, role: proposer, chain: session.map { [$0] } ?? []),
            account: account, author: proposer ?? "agent",
            source: ItemSource(session: session, text: "\(name): \(why)", via: "role proposal"),
            createdAt: now, identityKey: identity(project),
            options: options,
            proposal: self)
        item.steps = Self.steps
        return item
    }

    /// Why a `role_proposal` item may not be written as it is, or nil: a proposal
    /// is never a default, so it carries no recommended option, no deadline, and
    /// nothing frozen to run.
    public static func refusal(_ item: RegistroItem) -> String? {
        guard item.kind == .roleProposal else { return nil }
        if item.recommended != nil { return "a role proposal has no default: nothing is recommended" }
        if item.deadline != nil { return "a role proposal has no deadline: unanswered, it becomes Not now after seven days" }
        if item.act != nil { return "a role proposal runs nothing: the role is added only by the person's yes" }
        return nil
    }
}

extension RoleProposal {

    /// The proposal's life (Paperclip's hire): proposed, then — only on the
    /// person's yes — preparing, verifying (the «hello» check with the agent and
    /// the account chosen), ready. A failed check leaves no role behind.
    public enum Stage: String, Codable, Sendable, CaseIterable {
        case proposed
        case preparing
        /// The «hello» check runs.
        case verifying
        case ready
        /// The «hello» check failed: the role was not made.
        case failed
        case rejected
        case notNow = "not_now"
        case withdrawn
        /// The person said what to change, and it is its proposer's to propose again (T-H08).
        case revisionRequested = "revision_requested"

        public var isFinal: Bool { [.ready, .rejected, .notNow, .withdrawn].contains(self) }

        /// As a list says it.
        public var words: String {
            switch self {
            case .proposed: return "waits for your yes"
            case .preparing: return "said yes to, being made"
            case .verifying: return "said yes to, being tested"
            case .ready: return "in the team"
            case .failed: return "not made: its test failed"
            case .rejected: return "not added"
            case .notNow: return "not now"
            case .withdrawn: return "taken back"
            case .revisionRequested: return "changes asked for"
            }
        }
    }

    public enum Command: String, Sendable, CaseIterable {
        case approve, reject, notNow = "not_now", withdraw
        /// The person asks for changes; its proposer proposes it again.
        case requestRevision = "request_revision", resubmit
        /// Preparing finished, or the check passed.
        case complete
        /// The check failed.
        case fail
        case retry
    }

    /// Who moves it.
    public enum Actor: Sendable, Equatable {
        case person
        /// A rule of time: «Not now» after seven days.
        case rule
        /// An agent: its proposer, or whatever sets the role up.
        case agent(String)
    }

    public struct Conflict: Error, Equatable, CustomStringConvertible {
        public var description: String
    }

    // theirs: server/src/modules/agent-lifecycle/domain/policy.ts#transition at dadbc495
    /// The next stage, or why not. Only the person approves, rejects or retries;
    /// a rule says «not now» only after `RegistroSweep.proposalLife`.
    public static func transition(_ stage: Stage, _ command: Command, by actor: Actor,
                                  proposedAt: Date, now: Date) -> Result<Stage, Conflict> {
        func no(_ why: String) -> Result<Stage, Conflict> { .failure(Conflict(description: why)) }
        switch command {
        case .approve, .reject, .retry, .requestRevision:
            guard actor == .person else { return no("only the person may \(command.rawValue) a role proposal") }
        case .notNow:
            if actor == .rule, now.timeIntervalSince(proposedAt) < RegistroSweep.proposalLife {
                return no("a proposal becomes Not now by itself only after seven days")
            }
            if case .agent = actor { return no("an agent withdraws its proposal; Not now is the person's") }
        case .withdraw:
            if actor == .rule { return no("a rule does not withdraw a proposal") }
        case .complete, .fail, .resubmit:
            if command == .resubmit, actor == .rule { return no("a rule does not propose a role") }
        }
        switch (stage, command) {
        case (.proposed, .approve): return .success(.preparing)
        case (.proposed, .reject), (.rejected, .reject): return .success(.rejected)
        case (.proposed, .notNow), (.notNow, .notNow): return .success(.notNow)
        case (.proposed, .withdraw), (.withdrawn, .withdraw): return .success(.withdrawn)
        case (.preparing, .complete): return .success(.verifying)
        case (.verifying, .complete): return .success(.ready)
        case (.preparing, .fail), (.verifying, .fail): return .success(.failed)
        case (.failed, .retry): return .success(.preparing)
        case (.failed, .reject): return .success(.rejected)
        // theirs: server/src/services/approvals.ts#requestRevision at dadbc495
        case (.proposed, .requestRevision): return .success(.revisionRequested)
        // theirs: server/src/services/approvals.ts#resubmit at dadbc495
        case (.revisionRequested, .resubmit): return .success(.proposed)
        case (.revisionRequested, .approve): return .success(.preparing)
        case (.revisionRequested, .reject): return .success(.rejected)
        case (.revisionRequested, .withdraw): return .success(.withdrawn)
        default: return no("cannot \(command.rawValue) a role proposal that is \(stage.rawValue)")
        }
    }

    /// A role's own proposal in an org chart: it waits for its director. The person's yes
    /// to it, when they come to it first, is a yes all the same (D273).
    public static func isRouted(_ item: RegistroItem) -> Bool { item.kind == .blocked && item.proposal != nil }

    /// The decision, read from the Registro: open is proposed; the person's
    /// answer `add` is the one yes (preparing); `not_now` by the person or by the
    /// week's rule is «Not now»; taken back is withdrawn; their words are what to change;
    /// anything else is a no. nil for an item that is not a role proposal, and for one
    /// that still waits for its director.
    public static func stage(of entry: RegistroState.Entry) -> Stage? {
        let routed = isRouted(entry.item)
        guard entry.item.kind == .roleProposal || routed else { return nil }
        guard let closed = entry.closed else { return routed ? nil : .proposed }
        switch closed.reason {
        case .answered:
            if entry.answer == add { return entry.settledAt == nil ? .preparing : entry.settledBy == Self.maker ? .ready : .withdrawn }
            if entry.answer == notNow { return .notNow }
            // An option that is not one of these two says nothing to change.
            if entry.item.options.contains(where: { $0.id == entry.answer }) { return .rejected }
            return entry.settledAt == nil ? .revisionRequested : .withdrawn
        case .notNow: return .notNow
        case .superseded: return .withdrawn
        // Said not ready, and ready since by the person's retry.
        case .resolved where entry.settledBy == Self.maker: return .ready
        default: return .rejected
        }
    }

    /// Who says that a yes was carried out.
    public static let maker = "lampd"

    /// What the person asked to be changed, while nobody has proposed it again.
    public static func note(of entry: RegistroState.Entry) -> String? { stage(of: entry) == .revisionRequested ? entry.answer : nil }

    /// What a yes does, as the item's steps (T-L27): each ticked by the machine as it is done.
    public static let steps = [
        ItemStep(text: "Write the role into the team", who: "agent"),
        ItemStep(text: "Say hello, to test its agent and its account", who: "agent"),
        ItemStep(text: "The role is ready", who: "agent"),
    ]
    public enum Step: Int, Sendable { case written, tested, ready }
}
