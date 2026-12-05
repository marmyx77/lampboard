// Follows Paperclip (github.com/paperclipai/paperclip) at dadbc495: the `interaction_pending`
// wakeup of `POST /issues/:id/interactions` and `queueResolvedInteractionContinuationWakeup`
// in server/src/routes/issues.ts, with `createDecisionWakeOriginAgent` of
// server/src/services/decision-wakeup.ts. MIT, Copyright (c) 2025 Paperclip AI. Changed: a wake
// is a row of the store written in the very write that files or settles the request, so it is
// never lost between the two; the roles' gates decide when it runs. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// The wakes a request writes: its addressee, to answer it (A-I21); the role that asked, when
/// it is settled and its continuation says to go on (A-I23); the decision's origin (A-D10).
enum RequestWakes {

    static func pendingKey(_ item: String) -> String { "interaction-pending:\(item)" }

    static func scope(_ agent: String) -> WakeDesk.Scope? {
        guard let slash = agent.firstIndex(of: "/") else { return nil }
        let project = String(agent[..<slash]), role = String(agent[agent.index(after: slash)...])
        return project.isEmpty || role.isEmpty ? nil : WakeDesk.Scope(project: project, role: role)
    }

    // theirs: server/src/routes/issues.ts#router.post("/issues/:id/interactions") (interaction_pending wakeup) at dadbc495
    /// The one agent a request is for, woken to answer it, once. Its words are a role's: slowed
    /// after runs that moved nothing, so that two agents asking each other cannot run away.
    static func addressed(_ tx: StoreTransaction, _ row: Engine.Request, title: String, asker: RequestAsker) throws {
        guard row.state == .pending, let addressee = row.addressee, let scope = scope(addressee) else { return }
        let from = asker.scope.map { "\($0.project)/\($0.role ?? "agent")" } ?? "\(row.project)/agent"
        let text = """
            \(from) asks you, in \(row.item): \(Untrusted.line(title))
            Read it with lampd item show --item \(row.item), and answer it with lampd item reply --item \(row.item) --response -
            """
        let wake = WakeDesk.make(scope, .interactionPending, source: .automation, item: row.item,
                                 payload: .object(["text": .string(text), "request": .string(row.item)]), by: .role, from, key: pendingKey(row.item), at: tx.at)
        try WakeDesk.request(tx, wake)
    }

    // theirs: server/src/routes/issues.ts#queueResolvedInteractionContinuationWakeup at dadbc495
    /// A request settled: its addressee is not woken for it any more, and the role that asked is,
    /// when its continuation says so. Written by whoever settled it, in the same write.
    /// - Parameters:
    ///   - row: the row as it is now settled.
    ///   - entry: its item; nil when the Registro has none.
    ///   - by: who settled it, as the row says.
    static func settled(_ tx: StoreTransaction, _ row: Engine.Request, entry: RegistroState.Entry?, newlyResolved: [String] = [], by: String) throws {
        guard row.state != .pending else { return }
        for wake in try tx.all(Engine.Wake.self, where: "idempotencyKey = ? AND state IN ('requested', 'held', 'returned')", [.text(pendingKey(row.item))]) {
            try WakeDesk.cancel(tx, wake, "the request was \(row.state.rawValue)")
        }
        guard row.kind != .decision, let entry, let role = entry.item.owner.role else { return }
        let work = try returned(tx, row, entry: entry)
        let settled = ContinuationPolicy.Settled(id: row.item, kind: row.kind, state: row.state, policy: row.continuation, isPlan: entry.item.source.via == "plan",
                                                 reason: field(row.result, "reason"), selected: list(row.result, "selectedOptionIds") + list(row.result, "selectedClientKeys"),
                                                 newlyResolved: newlyResolved + created(row.result))
        guard let wake = ContinuationPolicy.after(settled) else { return }
        let scope = WakeDesk.Scope(project: entry.item.owner.project, role: role)
        let about = work.flatMap { $0.role == role ? $0.item : nil } ?? row.item
        try WakeDesk.request(tx, WakeDesk.make(scope, .interactionResolved, source: .automation, item: about,
                                               payload: .object(["text": .string(wake.message), "request": .string(row.item)]),
                                               by: actor(by), by, key: wake.key, at: tx.at))
    }

    // theirs: server/src/services/decision-wakeup.ts#createDecisionWakeOriginAgent at dadbc495
    /// A decision ended: the role that proposed it is told, unless it asked for nothing.
    /// - Parameter told: it said it wants to hear when nobody chose (`tellsOrigin`).
    static func decided(_ tx: StoreTransaction, _ request: Engine.Request, entry: RegistroState.Entry?, outcome: ContinuationPolicy.Outcome, told: Bool = false,
                        words: String, by: String) throws {
        // Nobody chose: told only when it asked to be (the manual's `tellsOrigin`).
        guard outcome == .expired ? told : request.continuation != .none, let entry,
              let role = entry.item.owner.role, let made = ContinuationPolicy.decision(request.item, item: request.item, outcome: outcome, engineOn: true) else { return }
        var payload: [String: Engine.JSON] = [:]
        if case .object(let fields) = made.payload { payload = fields }
        payload["text"] = .string("\(request.item) was \(outcome.rawValue).\n\(words)")
        payload["request"] = .string(request.item)
        try WakeDesk.request(tx, WakeDesk.make(.init(project: entry.item.owner.project, role: role), made.reason, source: .automation, item: request.item,
                                               payload: .object(payload), by: actor(by), by, key: made.key, at: tx.at))
    }

    // theirs: server/src/services/issue-thread-interactions.ts#shouldReturnAcceptedConfirmationToCreatorAgent at dadbc495
    /// The piece of work a confirmation was asked from, given back to the role that asked when the
    /// person said yes while it waited in review (A-I26); what is blocked stays so.
    /// - Returns: the work as it is now, when there is one.
    static func returned(_ tx: StoreTransaction, _ row: Engine.Request, entry: RegistroState.Entry) throws -> Engine.Work? {
        guard let work = try work(of: row, tx) else { return nil }
        // A review card: its reviewers answer each their own (A-I27).
        if let reviewed = try WorkReviewDesk.answered(tx, row, entry: entry, by: row.resolvedBy ?? "lampd") { return reviewed }
        // theirs: server/src/services/issue-thread-interactions.ts#rejectRequestConfirmation (shouldResumeReviewedIssue) at dadbc495
        // A no to a confirmation asked from work in review, which says to go on (or is a plan's): the work is its
        // role's to do again, so that it can take it and hand it over again (A-I27).
        if [.requestConfirmation, .requestCheckboxConfirmation].contains(row.kind), row.state == .rejected, work.state == .inReview,
           row.continuation == .wakeAssignee || entry.item.source.via == "plan" {
            return try tx.move(Engine.Work.self, work.item, seen: .inReview, version: work.version, event: .release, by: "request rejected").won ?? work
        }
        guard actor(row.resolvedBy ?? "") == .person, work.state == .inReview, work.role == entry.item.owner.role else { return work }
        // A yes to a confirmation; the person's whole answer to a question, or their verdicts, all given: the
        // next step the work waited in review for is taken, so it is its role's to close or do again (96).
        // A no to a confirmation keeps the rule above.
        let confirmed = [.requestConfirmation, .requestCheckboxConfirmation].contains(row.kind) && row.state == .accepted
        let answered = [.requestItemVerdicts, .askUserQuestions].contains(row.kind) && [.answered, .rejected].contains(row.state)
        guard confirmed || answered else { return work }
        return try tx.move(Engine.Work.self, work.item, seen: .inReview, version: work.version, event: .release, by: confirmed ? "request accepted" : "request answered").won ?? work
    }

    /// The piece of work of the run a request was filed from.
    static func work(of row: Engine.Request, _ tx: StoreTransaction) throws -> Engine.Work? {
        guard let source = row.sourceRun, let run = try tx.get(Engine.Run.self, source), let execution = try tx.get(Engine.Execution.self, run.execution),
              let item = execution.item else { return nil }
        return try tx.get(Engine.Work.self, item)
    }

    /// The person's devices and words are the person's; an agent's answer and lampd's rules are
    /// lampd's, so that an answer from another team is still this team's own cause (D332).
    static func actor(_ by: String) -> RewakeThrottle.Actor {
        if by.hasPrefix(ItemActor.agentPrefix) || by.hasPrefix(WorkReviewDesk.systemPrefix) || by.contains("/") { return .lampd }
        switch ItemActor(by) {
        case .person, .commandLine: return .person
        case .agent, .rule: return .lampd
        }
    }

    static func field(_ json: Engine.JSON?, _ name: String) -> String? {
        guard case .object(let fields)? = json, case .string(let text)? = fields[name] else { return nil }
        return text
    }

    static func list(_ json: Engine.JSON?, _ name: String) -> [String] {
        guard case .object(let fields)? = json, case .array(let items)? = fields[name] else { return [] }
        return items.compactMap { if case .string(let text) = $0 { return text }; return nil }
    }

    /// The tasks a yes made (A-I08).
    static func created(_ json: Engine.JSON?) -> [String] {
        guard case .object(let fields)? = json, case .array(let items)? = fields["createdTasks"] else { return [] }
        return items.compactMap { if case .object(let one) = $0, case .string(let id)? = one["item"] { return id }; return nil }
    }
}
