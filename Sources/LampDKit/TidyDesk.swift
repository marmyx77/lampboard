// Follows Paperclip's server/src/services/inbox-agent-policy.ts, the inbox archive routes of
// server/src/routes/issues.ts and the archive proposal of server/src/routes/decisions.ts at
// dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: the policy is a word of the person's in
// lampd's store; a proposal is a decision of the Registro's. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// Agents putting away the person's cards (D420): by themselves under the person's policy, or by
/// a proposal the person accepts. Each card put away says who, in which run, and why, and comes
/// back when it changes.
public struct TidyDesk {
    public let paths: LampDPaths

    public init(paths: LampDPaths) { self.paths = paths }

    /// The name of the person's word in lampd's store.
    public static let setting = "inboxTidy"

    // MARK: the person's policy

    // theirs: server/src/services/inbox-agent-policy.ts#get at dadbc495
    public func policy() -> InboxTidy.Policy {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return .standard }
        return InboxTidy.Policy.read((try? store.read { try $0.setting(Self.setting) }) ?? nil)
    }

    // theirs: server/src/services/inbox-agent-policy.ts#update (inbox_agent_policy_invalid_agents) at dadbc495
    /// Kept as the person said it. Whether who says it is the person is asked before (`PersonOnly`).
    /// - Returns: why it is not kept, or nil.
    public func set(_ policy: InboxTidy.Policy, by: String, now: Date) throws -> String? {
        let teams = TeamsConfig.load(paths.teamsFile).projects
        let unknown = policy.allowed.filter { key in
            let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
            return parts.count != 2 || !(teams[parts[0]]?.roles ?? []).contains(parts[1])
        }
        if !unknown.isEmpty { return "inbox_agent_policy_invalid_agents: \(unknown.joined(separator: ", ")) \(unknown.count == 1 ? "is" : "are") no role of a team here" }
        try Store.open(paths, now: { now }).write { try $0.set(Self.setting, to: policy.json, by: by) }
        return nil
    }

    /// The roles the person may name, as `project/role`.
    public func roles() -> [String] {
        TeamsConfig.load(paths.teamsFile).projects.flatMap { project, team in (team.roles ?? []).map { "\(project)/\($0)" } }.sorted()
    }

    // MARK: an agent's own hand

    /// Who an actor is to the policy; nil, the person.
    public static func agent(_ actor: RoleAssignment.Actor) -> InboxTidy.Agent? {
        switch actor {
        case .person: return nil
        case .agent(let role?): return .role(role)
        case .agent(nil): return .conversation
        case .stranger: return .unknown
        }
    }

    public enum Outcome: Equatable {
        case done(String)
        case refused(String)
    }

    // theirs: server/src/routes/issues.ts (POST /issues/:id/inbox-archive) at dadbc495
    /// Put away by an agent: under the policy, a card of its own project's when it is a run's,
    /// open, not away, not kept by the person; with who, which run and why.
    public func archive(_ id: String, why: String?, agent: InboxTidy.Agent, scope: RunScope?, now: Date) throws -> Outcome {
        guard let why = why?.trimmed.nilIfEmpty, why.count <= 500 else { return .refused("--reason is needed, at most 500 characters: the person reads why") }
        let policy = policy()
        if let no = InboxTidy.refusal(agent, under: policy) { return .refused(no.line) }
        guard let entry = RegistroStore(paths: paths).state()[id] else { return .refused("no such item: \(id)") }
        if let no = Self.refusal(entry, scope: scope) ?? InboxTidy.refusal(card: entry) { return .refused(no.line) }
        try RegistroStore(paths: paths).append(RegistroEvent(at: now, .tidied(item: id, by: ItemActor.agentPrefix + agent.name, run: scope?.run, why: why, how: policy.mode.rawValue)))
        return .done("\(id) put away: it comes back when it changes, and the person sees who put it away and why")
    }

    // theirs: server/src/routes/issues.ts (DELETE /issues/:id/inbox-archive) at dadbc495
    /// Brought back by an agent, under the same policy.
    public func restore(_ id: String, agent: InboxTidy.Agent, scope: RunScope?, now: Date) throws -> Outcome {
        if let no = InboxTidy.refusal(agent, under: policy()) { return .refused(no.line) }
        guard let entry = RegistroStore(paths: paths).state()[id] else { return .refused("no such item: \(id)") }
        if let no = Self.refusal(entry, scope: scope) { return .refused(no.line) }
        guard entry.isOpen, entry.archive != nil else { return .refused(InboxTidy.Denial.notAway.line) }
        try RegistroStore(paths: paths).append(RegistroEvent(at: now, .restored(item: id, by: ItemActor.agentPrefix + agent.name)))
        return .done("\(id) is back")
    }

    /// A run's own project's cards, and no other.
    static func refusal(_ entry: RegistroState.Entry, scope: RunScope?) -> InboxTidy.Denial? {
        guard let scope, !scope.project.isEmpty else { return nil }
        return entry.item.owner.project == scope.project ? nil : .another
    }

    // MARK: a proposal

    /// Why a decision that puts away cards is not proposed, or nil: at most fifty, each open, not
    /// away, not kept, and of the decision's project (theirs: «on the current aging shelf»).
    static func refusal(proposing decision: Decision, _ state: RegistroState) -> String? {
        let cards = decision.effects.filter { $0.kind == .archive }.flatMap(\.cards)
        guard !cards.isEmpty else { return nil }
        if cards.count > InboxTidy.proposalMost { return InboxTidy.Denial.tooMany.line }
        for card in cards {
            guard let entry = state[card.item] else { return "\(card.item) is not there" }
            if let no = InboxTidy.refusal(card: entry) { return "\(card.item): \(no.line)" }
        }
        return nil
    }

    // theirs: server/src/routes/decisions.ts (archive-proposals) at dadbc495
    /// The request a proposal files: «Put away N cards?», all the cards in one signed effect, the
    /// person's choice of which, and its agent told how it ended.
    public static func request(_ cards: [DecisionEffect.Card], project: String, run: String?, state: RegistroState) -> Engine.JSON {
        let lines = cards.map { card in "- \(state[card.item]?.item.title ?? card.item) (\(card.item)): \(card.reason)" + (card.ticked ? "" : " — starts left out") }
        let effect: Engine.JSON = .object([
            "type": .string(DecisionEffect.Kind.archive.rawValue), "item": .string(cards.first?.item ?? ""), "staleness": .string("strict"),
            "cards": .array(cards.map { .object(["item": .string($0.item), "reason": .string($0.reason), "ticked": .bool($0.ticked)]) }),
        ])
        let title = "Put away \(cards.count) card\(cards.count == 1 ? "" : "s")?"
        let payload: Engine.JSON = .object([
            "version": .number(1), "title": .string(title), "ruleKey": .string(InboxTidy.ruleKey), "tellsOrigin": .bool(true),
            "body": .string("Each with its reason. Exactly these, as they are now: if one changes before you choose, nothing is put away.\n\n" + lines.joined(separator: "\n")),
            "inputs": .array([.object(["id": .string(InboxTidy.leftOut), "label": .string("Left out"), "placeholder": .string("the ids to keep, separated by commas")])]),
            "options": .array([
                .object(["id": .string(InboxTidy.archiveOption), "label": .string("Put them away"), "style": .string("destructive"), "effects": .array([effect])]),
                .object(["id": .string(InboxTidy.keepOption), "label": .string("None of them"), "effects": .array([])]),
            ]),
        ])
        let key = "attention-archive:" + cards.map { "\($0.item)=\($0.ticked)" }.joined(separator: ",").stableHash + ":" + (run ?? project)
        return .object(["kind": .string(Engine.RequestKind.decision.rawValue), "idempotencyKey": .string(key), "payload": payload])
    }

    /// The cards the person left out of a proposal of this project before, or said no to whole:
    /// they start unticked, and say so.
    public func declined(project: String) -> Set<String> {
        guard Store.exists(paths), let store = try? Store.open(paths),
              let rows = try? store.read({ try $0.all(Engine.Decision.self, where: "project = ? AND ruleKey = ?", [.text(project), .text(InboxTidy.ruleKey)]) }) else { return [] }
        let desk = DecisionDesk(paths: paths)
        var out: Set<String> = []
        for row in rows where [.succeeded, .partial, .failed, .dismissed].contains(row.state) {
            guard let decision = (try? desk.load(row.item))?.decision else { continue }
            let cards = decision.effects.filter { $0.kind == .archive }.flatMap(\.cards).map(\.item)
            if row.chosen == InboxTidy.archiveOption {
                let left = DecisionDesk.values(row.inputs)[InboxTidy.leftOut] ?? ""
                out.formUnion(left.split(separator: ",").map { String($0).trimmed }.filter(cards.contains))
            } else {
                out.formUnion(cards)
            }
        }
        return out
    }

    /// The scan: every open card of a project not put away, in one bucket each.
    public func candidates(project: String?, staleDays: Int, now: Date) -> [InboxGarden.Candidate] {
        let state = RegistroStore(paths: paths).state()
        let reach = ItemReach(paths: paths, state: state)
        let entries = state.all.filter { entry in entry.item.kind != .blocked && project.map { entry.item.owner.project == $0 } ?? true }
        var declined: Set<String> = []
        for name in Set(entries.map(\.item.owner.project)) { declined.formUnion(self.declined(project: name)) }
        return InboxGarden.scan(entries, look: { InboxGarden.Look(taskClosed: reach.tasksClosed.contains($0.item.id), holds: reach.holds[$0.item.id] ?? 0) },
                                declined: declined, staleDays: staleDays, now: now)
    }
}

extension String {
    /// The same words, the same sixteen letters.
    var stableHash: String {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return String(format: "%016llx", hash)
    }
}
