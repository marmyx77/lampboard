// Follows Paperclip's native plan review (server/src/services/native-runtime/
// native-plan-review-card.ts) at dadbc495, `ensureNativePlanReviewCard`. MIT, Copyright (c) 2025
// Paperclip AI. Changed: a plan is a file of the run's folder, and who wrote a version is read
// from what the file was when each run began and ended. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A task that must plan first: when its run ends with a new version of the plan, one question
/// for that version and no other, whoever opened it (A-I43).
public struct PlanReview {

    /// The plan of a task, a path in its folder; nil when it plans in none. It is asked of the
    /// task's spec: the field is the executor's to have (`TaskSpec`), and nothing calls this yet.
    public typealias PlanFile = @Sendable (TaskSpec) -> String?

    let paths: LampDPaths
    let planFile: PlanFile

    public init(paths: LampDPaths, planFile: @escaping PlanFile) {
        self.paths = paths
        self.planFile = planFile
    }

    public enum Outcome: Equatable, Sendable {
        case created(String)
        /// A question waits already: this version's, or another the agent asked.
        case pending(String)
        /// The person has answered this very version.
        case reviewed
        /// It should have planned, and there is no plan.
        case noPlan
        /// It plans in no file, or the version there is nobody's run's.
        case notApplicable
    }

    // MARK: whose a version is

    /// When a run begins: what the plan was. What a run that never ended left is taken for its own.
    public func began(_ execution: String, run n: Int, spec: TaskSpec) throws {
        guard let path = planFile(spec) else { return }
        let sha = version(spec, path) ?? ""
        try Store.open(paths).write { tx in
            try keep(tx, execution, n, path, "before", sha)
            let last = try tx.query("SELECT after FROM planRuns WHERE execution = ? AND n < ? ORDER BY n DESC LIMIT 1", [.text(execution), .int(Int64(n))]).first
            if let last, last["after"]?.text == nil { try tx.query("UPDATE planRuns SET wrote = ? WHERE execution = ? AND n = ?", [.text(sha), .text(execution), .int(Int64(n))]) }
        }
    }

    private func keep(_ tx: StoreTransaction, _ execution: String, _ n: Int, _ path: String, _ column: String, _ sha: String) throws {
        try tx.query("INSERT INTO planRuns (execution, n, path, \"\(column)\") VALUES (?, ?, ?, ?) ON CONFLICT (execution, n) DO UPDATE SET \"\(column)\" = excluded.\"\(column)\"",
                     [.text(execution), .int(Int64(n)), .text(path), .text(sha)])
    }

    private func version(_ spec: TaskSpec, _ path: String) -> String? { TargetReader.file(spec.folder, path).map(TargetReader.sha256) }

    /// The version is a run's: one of them found another and left this, or never ended and left it there.
    private func isARuns(_ sha: String, _ execution: String, _ tx: StoreTransaction) throws -> Bool {
        try !tx.query("SELECT 1 FROM planRuns WHERE execution = ? AND (wrote = ? OR (after = ? AND ifnull(before, '') <> after)) LIMIT 1", [.text(execution), .text(sha), .text(sha)]).isEmpty
    }

    // MARK: when a run ends

    // theirs: server/src/services/native-runtime/native-plan-review-card.ts#ensureNativePlanReviewCard at dadbc495
    /// - Parameter seen: the version its caller read; another one by now is a newer run's to review.
    public func ended(_ execution: String, run n: Int, spec: TaskSpec, project: String, role: String?, session: String?, seen: String? = nil, now: Date) throws -> Outcome {
        guard let path = planFile(spec) else { return .notApplicable }
        try LampDPaths.makeDirectory(paths.stateDirectory)
        return try FileLock.with(paths.stateDirectory + "/plan.lock") {
            let store = try Store.open(paths)
            let sha = version(spec, path)
            try store.write { try keep($0, execution, n, path, "after", sha ?? "") }
            guard let sha else { return .noPlan }
            if let seen, seen != sha { return .notApplicable }
            guard try store.read({ try isARuns(sha, execution, $0) }) else { return .notApplicable }
            return try ensure(sha, path, execution, run: n, spec, project: project, role: role, session: session, store, now: now)
        }
    }

    private func ensure(_ sha: String, _ path: String, _ execution: String, run n: Int, _ spec: TaskSpec, project: String, role: String?, session: String?, _ store: Store, now: Date) throws -> Outcome {
        let state = RegistroStore(paths: paths).state()
        let plan = ItemTarget(kind: .file, folder: spec.folder, path: path)
        let all = try store.read { try $0.all(Engine.Request.self, where: "project = ?", [.text(project)], order: "createdAt, item") }
        let cards = all.filter { row in RequestBound(row.bound)?.whole.map { $0.target.isSameThing(plan) } ?? false }
        func isOf(_ row: Engine.Request, _ sha: String) -> Bool { RequestBound(row.bound)?.whole?.target.revision == sha }
        let open = cards.filter { $0.state == .pending && state[$0.item]?.isOpen == true }
        if let card = open.last(where: { isOf($0, sha) }) {
            try supersede(open.filter { $0.item != card.item }, by: card.item, store, now: now)
            return .pending(card.item)
        }
        // A question of the same agent that still holds it: one thing is asked at a time.
        if let asked = all.last(where: { row in
            guard row.state == .pending, row.kind == .askUserQuestions, row.sourceRun == Engine.Run.id(execution, n), let entry = state[row.item], entry.isOpen else { return false }
            return !RequestStanding.isHistorical(entry, kind: row.kind) && RequestDesk.outcome(row.result) != RequestDesk.Leave.dismiss.rawValue
        }) { return .pending(asked.item) }
        if cards.contains(where: { isOf($0, sha) && Self.isAnswered($0) }) { return .reviewed }
        return try ask(sha, path, cards.filter { isOf($0, sha) }.count, execution, run: n, spec, project: project, role: role, session: session, replacing: open, now: now)
    }

    /// The person's own end of a question: a yes, a no, or put away by them. What a rule or an
    /// agent ended was decided by nobody.
    static func isAnswered(_ row: Engine.Request) -> Bool {
        switch row.state {
        case .accepted, .rejected, .answered: return true
        case .cancelled: return RequestDesk.outcome(row.result) != "withdrawn" && row.resolvedBy.map { ItemAudit.actor($0) == .person } ?? false
        case .pending, .expired, .failed: return false
        }
    }

    private func ask(_ sha: String, _ path: String, _ before: Int, _ execution: String, run n: Int, _ spec: TaskSpec, project: String, role: String?, session: String?,
                      replacing: [Engine.Request], now: Date) throws -> Outcome {
        let payload: [String: Engine.JSON] = ["version": .number(1), "prompt": .string("Approve the plan \(path)?"), "acceptLabel": .string("Approve plan"), "rejectLabel": .string("Request changes"),
                                              "rejectRequiresReason": .bool(true), "target": .object(["type": .string("file"), "folder": .string(spec.folder), "path": .string(path), "sha256": .string(sha)])]
        let json = Engine.JSON.object(["kind": .string("request_confirmation"), "payload": .object(payload), "parallel": .bool(true),
                                       "idempotencyKey": .string("plan:\(execution):\(sha.prefix(32)):\(before)"), "sourceRun": .string(Engine.Run.id(execution, n))])
        guard let request = ItemRequest.read(json).request else { return .notApplicable }
        let id = "plan-\(execution)-\(sha.prefix(8))-\(before)"
        var item = RegistroItem(id: id, kind: .question, title: request.heading, detail: [RequestWords.plain(request), RequestTerminal.words(request, item: id)].compactMap { $0 }.joined(separator: "\n\n"), owner: ItemOwner(project: project, role: role, chain: session.map { [$0] } ?? []),
                                account: "default", author: role ?? project, source: ItemSource(session: session, text: request.heading, via: "plan"), createdAt: now)
        item.ifNothing = "The plan waits."
        switch try RequestDesk(paths: paths).file(request, item: item, events: [RegistroEvent(at: now, .created(item))], by: RequestAsker(session: session, scope: RunScope(project: project, role: role, run: Engine.Run.id(execution, n))), now: now) {
        case .written:
            try supersede(replacing, by: id, try Store.open(paths), now: now)
            return .created(id)
        case .again(let known): return .pending(known)
        case .refused: return .notApplicable
        }
    }

    /// The older versions' own: nobody can answer them any more.
    private func supersede(_ rows: [Engine.Request], by item: String, _ store: Store, now: Date) throws {
        for row in rows {
            let result = ItemRequest.result("superseded_by_newer_request", ["supersededBy": .string(item)])
            try store.write { tx in
                guard try tx.move(Engine.Request.self, row.item, seen: .pending, version: row.version, event: .expire, by: "plan review", change: {
                    $0.result = result
                    $0.resolvedBy = "lampd"
                    $0.resolvedAt = now
                }).won != nil else { return }
                try tx.post(RegistroEvent(at: now, .withdrawn(item: row.item, by: "lampd")))
            }
        }
        _ = try? store.flush([.registro])
    }
}
