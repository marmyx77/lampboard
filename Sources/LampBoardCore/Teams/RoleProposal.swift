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

    public init(role: String, name: String, why: String, instructions: String, tools: [String] = [], tokens: Int,
                reportsTo: String? = nil, agent: RoleSettings.Agent = .claude, estimatedTokens: Int? = nil) {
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

    enum CodingKeys: String, CodingKey { case role, name, why, instructions, tools, tokens, reportsTo, agent, estimatedTokens }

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
    }

    /// The options of its item: the only yes, and «Not now».
    public var options: [ItemOption] {
        [ItemOption(id: Self.add, label: "Add \(name)", detail: Self.addDetail), ItemOption(id: Self.notNow, label: "Not now")]
    }

    /// What a yes does: only the Mac app writes a role, and only its yes is taken (D221, D223).
    public static let addDetail = "The role is added on the Mac. A yes from another device is refused, and this stays open."

    /// The option that adds the role. The only yes: an answer with any other
    /// option, or with words, adds nothing.
    public static let add = "add"
    public static let notNow = "not_now"

    /// Why a yes to it is not taken from `device`, or nil. Only the Mac app writes a role
    /// into a team: a yes from elsewhere would close the proposal with no role (D223).
    /// «Not now», and a no in words, are taken from anywhere.
    public static func refusal(yes option: String?, from device: String) -> String? {
        guard device != mac, let option, option == add || option.hasPrefix(add + "@") else { return nil }
        return "a role is added on the Mac: nothing was written, and the proposal stays open"
    }

    /// The device the Mac's answers name (`MacLinkClient`).
    public static let mac = "mac"

    /// What is wrong with it, against the team it would join; empty when nothing.
    public func problems(joining team: TeamPackage? = nil) -> [String] {
        var out: [String] = []
        if !TeamFormat.isSlug(role) { out.append("role \"\(role)\" is not a lowercase slug (words joined by -)") }
        if name.trimmingCharacters(in: .whitespaces).isEmpty { out.append("the role needs a name") }
        if why.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append("say why the team needs it") }
        if instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append("the role needs its instructions") }
        if tokens <= 0 { out.append("the budget is a number of tokens a week, above zero") }
        if let estimate = estimatedTokens, estimate < 0 { out.append("the estimate cannot be below zero") }
        if let team {
            if team.role(role) != nil { out.append("\(role) is already a role of \(team.slug)") }
            if let boss = reportsTo, team.role(boss) == nil { out.append("reportsTo names \"\(boss)\", which is not a role of \(team.slug)") }
            if team.mode == .org, reportsTo == nil { out.append("in an org chart the new role reports to someone (reportsTo)") }
            if team.mode == .flat, reportsTo != nil { out.append("a flat team has no chart: leave reportsTo out") }
        }
        return out
    }

    /// The Registro item that carries it: in Needs you, two options and neither
    /// recommended, no deadline and nothing frozen to run (P13).
    /// - Parameter by: the proposing role (the director, or a role), nil for a
    ///   conversation of the person's that belongs to no role.
    public func item(id: String, project: String, by proposer: String?, account: String, session: String? = nil,
                     now: Date) -> RegistroItem {
        var detail = "Why: \(why)\nCap: \(tokens) tokens a week"
        if let estimate = estimatedTokens { detail += ", expected \(estimate)" }
        detail += " (not enforced yet)"
        if let boss = reportsTo { detail += "\nReports to: \(boss)" }
        if !tools.isEmpty { detail += "\nNeeds: \(tools.joined(separator: ", "))" }
        return RegistroItem(
            id: id, kind: .roleProposal, title: "Add a role: \(name)", detail: detail,
            owner: ItemOwner(project: project, role: proposer, chain: session.map { [$0] } ?? []),
            account: account, author: proposer ?? "agent",
            source: ItemSource(session: session, text: "\(name): \(why)", via: "role proposal"),
            createdAt: now, identityKey: "\(project):role:\(role)",
            options: options,
            proposal: self)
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

        public var isFinal: Bool { [.ready, .rejected, .notNow, .withdrawn].contains(self) }
    }

    public enum Command: String, Sendable, CaseIterable {
        case approve, reject, notNow = "not_now", withdraw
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

    /// The next stage, or why not. Only the person approves, rejects or retries;
    /// a rule says «not now» only after `RegistroSweep.proposalLife`.
    public static func transition(_ stage: Stage, _ command: Command, by actor: Actor,
                                  proposedAt: Date, now: Date) -> Result<Stage, Conflict> {
        func no(_ why: String) -> Result<Stage, Conflict> { .failure(Conflict(description: why)) }
        switch command {
        case .approve, .reject, .retry:
            guard actor == .person else { return no("only the person may \(command.rawValue) a role proposal") }
        case .notNow:
            if actor == .rule, now.timeIntervalSince(proposedAt) < RegistroSweep.proposalLife {
                return no("a proposal becomes Not now by itself only after seven days")
            }
            if case .agent = actor { return no("an agent withdraws its proposal; Not now is the person's") }
        case .withdraw:
            if actor == .rule { return no("a rule does not withdraw a proposal") }
        case .complete, .fail:
            break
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
        default: return no("cannot \(command.rawValue) a role proposal that is \(stage.rawValue)")
        }
    }

    /// The decision, read from the Registro: open is proposed; the person's
    /// answer `add` is the one yes (preparing); `not_now` by the person or by the
    /// week's rule is «Not now»; taken back is withdrawn; anything else is a no.
    /// nil for an item that is not a role proposal.
    public static func stage(of entry: RegistroState.Entry) -> Stage? {
        guard entry.item.kind == .roleProposal else { return nil }
        guard let closed = entry.closed else { return .proposed }
        switch closed.reason {
        case .answered: return entry.answer == add ? .preparing : (entry.answer == notNow ? .notNow : .rejected)
        case .notNow: return .notNow
        case .superseded: return .withdrawn
        default: return .rejected
        }
    }
}
