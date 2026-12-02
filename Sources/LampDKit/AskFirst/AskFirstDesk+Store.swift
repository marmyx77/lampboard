// Follows Paperclip (github.com/paperclipai/paperclip) at dadbc495: server/src/services/tool-review-expiry.ts,
// tool-review-recovery.ts and tool-action-delivery.ts. MIT, Copyright (c) 2025 Paperclip AI. Changed: one wake
// of the run's role carries every outcome of one run. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

extension AskFirstDesk {

    // MARK: the rows

    public func row(_ id: String) throws -> Row? { try store.read { try Self.rows($0, "id = ?", [.text(id)]).first } }

    public func list(state: AskFirst.State? = nil) throws -> [Row] {
        try store.read { tx in
            if let state { return try Self.rows(tx, "state = ?", [.text(state.rawValue)]) }
            return try Self.rows(tx, "1 = 1", [])
        }
    }

    static func rows(_ tx: StoreTransaction, _ condition: String, _ values: [SQLValue]) throws -> [Row] {
        try tx.query("SELECT * FROM askFirstActions WHERE \(condition) ORDER BY createdAt, id", values).compactMap { r in
            guard let id = r["id"]?.text, let task = r["task"]?.text, let run = r["run"]?.text, let project = r["project"]?.text,
                  let text = r["call"]?.text, let call = try? JSONDecoder().decode(AskFirst.Call.self, from: Data(text.utf8)),
                  let state = r["state"]?.text.flatMap(AskFirst.State.init), let created = r["createdAt"]?.text.flatMap(EngineRowCodec.date),
                  let expires = r["expiresAt"]?.text.flatMap(EngineRowCodec.date) else { return nil }
            return Row(id: id, task: task, run: run, project: project, role: r["role"]?.text, call: call, digest: r["digest"]?.text ?? "",
                       signature: r["signature"]?.text ?? "", item: r["item"]?.text ?? "", state: state, version: r["version"]?.int ?? 1,
                       createdAt: created, expiresAt: expires, decidedBy: r["decidedBy"]?.text, result: r["result"]?.text,
                       deliveredAt: r["deliveredAt"]?.text.flatMap(EngineRowCodec.date))
        }
    }

    static func insert(_ tx: StoreTransaction, _ row: Row) throws {
        let call = (try? JSONEncoder().encode(row.call)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
        try tx.query("""
            INSERT INTO askFirstActions (id, task, run, project, role, tool, call, digest, signature, item, state, version, createdAt, expiresAt, decidedBy)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?, ?, ?)
            """, [.text(row.id), .text(row.task), .text(row.run), .text(row.project), row.role.map(SQLValue.text) ?? .null, .text(row.call.tool), .text(call),
                  .text(row.digest), .text(row.signature), .text(row.item), .text(row.state.rawValue), .text(EngineRowCodec.stamp(row.createdAt)),
                  .text(EngineRowCodec.stamp(row.expiresAt)), row.decidedBy.map(SQLValue.text) ?? .null])
    }

    /// One step of its state, taken only from the state it was seen in: two who take it, one wins.
    static func move(_ tx: StoreTransaction, _ id: String, from: AskFirst.State, to: AskFirst.State, set: [String: SQLValue] = [:]) throws -> Bool {
        let names = set.keys.sorted()
        let extra = names.map { ", \($0) = ?" }.joined()
        return try !tx.query("UPDATE askFirstActions SET state = ?, version = version + 1\(extra) WHERE id = ? AND state = ? RETURNING id",
                             [.text(to.rawValue)] + names.map { set[$0]! } + [.text(id), .text(from.rawValue)]).isEmpty
    }

    // theirs: «refuses to execute an approved action after its issue closes» at dadbc495
    /// Why the task a call was asked for is closed, or nil: dropped, or its piece of work over.
    static func closed(_ tx: StoreTransaction, task: String) throws -> String? {
        guard let execution = try tx.get(Engine.Execution.self, task) else { return "no task \(task): nothing is run for it" }
        if execution.status == TaskRecord.Status.dropped.rawValue { return "\(task) was dropped: nothing is run for it" }
        if let item = execution.item, let work = try tx.get(Engine.Work.self, item), [.done, .cancelled].contains(work.state) {
            return "\(item) is \(work.state.rawValue): nothing is run for it"
        }
        return nil
    }

    static func remembered(_ tx: StoreTransaction, project: String, role: String, tool: String) throws -> Bool {
        try !tx.query("SELECT 1 FROM askFirstRemembered WHERE project = ? AND role = ? AND tool = ?", [.text(project), .text(role), .text(tool)]).isEmpty
    }

    /// «Remember» taken back, by the person.
    public func forget(project: String, role: String, tool: String) throws -> Bool {
        try store.write { try !$0.query("DELETE FROM askFirstRemembered WHERE project = ? AND role = ? AND tool = ? RETURNING tool", [.text(project), .text(role), .text(tool)]).isEmpty }
    }

    // MARK: given back

    // theirs: server/src/services/tool-action-delivery.ts («waits for all reviews, then delivers both outcomes in one durable continuation»;
    // «keeps reviewed results from different source runs in separate non-coalescing wakes») at dadbc495
    /// Once nothing of a run's asks is still open, one wake of its role with every outcome not yet given,
    /// written in the same write that marks them given: never lost, never given twice.
    func deliver(run: String) throws {
        let at = now()
        try store.write { tx in
            let all = try Self.rows(tx, "run = ?", [.text(run)])
            guard !all.isEmpty, all.allSatisfy({ $0.state.isOver }) else { return }
            let fresh = all.filter { $0.deliveredAt == nil }
            guard !fresh.isEmpty, let first = fresh.first else { return }
            for row in fresh { try tx.query("UPDATE askFirstActions SET deliveredAt = ? WHERE id = ?", [.text(EngineRowCodec.stamp(at)), .text(row.id)]) }
            guard let role = first.role else { return }
            let text = (["What became of the actions you asked the person for:"] + fresh.map { "- \($0.id): " + AskFirst.outcome($0.state, tool: $0.call.tool, result: $0.result) })
                .joined(separator: "\n")
            // What came of the person's yes or no is the person's word (D329): never held, nor cancelled, as a
            // repair while retries are off (the collaudo on dc072100). Only an ask that expired is lampd's.
            let persons = fresh.contains { $0.decidedBy != nil }
            let wake = WakeDesk.make(.init(project: first.project, role: role), .continuationNeeded, source: .automation, item: nil,
                                     payload: .object(["text": .string(text), "actions": .array(fresh.map { .string($0.id) })]),
                                     by: persons ? .person : .lampd, persons ? "you" : "lampd", key: "ask-first:\(run):\(fresh.map(\.id).joined(separator: ","))", at: at)
            _ = try WakeDesk.request(tx, wake)
        }
    }

    // MARK: by itself

    // theirs: server/src/services/tool-review-expiry.ts, tool-review-recovery.ts («settles expired reviews and interrupted
    // execution without replaying an uncertain external action») at dadbc495
    /// What waited past its hour is expired; a card the person closed otherwise is a no; a run cut while it went is
    /// settled as failed, never run again. Each one's run is told.
    @discardableResult
    public func sweep() throws -> [Row] {
        guard Store.exists(paths) else { return [] }
        let at = now(), state = RegistroStore(paths: paths).state()
        let stamp = EngineRowCodec.stamp(at)
        let moved: [Row] = try store.write { tx in
            var out: [Row] = []
            for row in try Self.rows(tx, "state IN ('pending', 'executing', 'approved')", []) {
                switch row.state {
                case .pending where row.expiresAt <= at:
                    if try Self.move(tx, row.id, from: .pending, to: .expired, set: ["endedAt": .text(stamp)]) { out.append(row) }
                case .pending where state[row.item].map({ !$0.isOpen }) == true:
                    if try Self.move(tx, row.id, from: .pending, to: .declined, set: ["decidedBy": .text("you, by closing its card"), "endedAt": .text(stamp)]) { out.append(row) }
                case .executing, .approved:
                    let since = try tx.query("SELECT coalesce(startedAt, decidedAt, createdAt) AS t FROM askFirstActions WHERE id = ?", [.text(row.id)]).first?["t"]?.text.flatMap(EngineRowCodec.date) ?? at
                    guard at.timeIntervalSince(since) > AskFirst.deadline + 60 else { continue }
                    if try Self.move(tx, row.id, from: row.state, to: .failed,
                                     set: ["result": .text("uncertain: lampd stopped while it ran; it is not run again"), "endedAt": .text(stamp)]) { out.append(row) }
                default: continue
                }
            }
            return out
        }
        for row in moved {
            guard let now = try self.row(row.id) else { continue }
            if now.state == .expired, state[now.item]?.isOpen == true {
                try? RegistroStore(paths: paths).append([RegistroEvent(at: at, .closed(item: now.item, reason: .lapsed, by: "lampd"))])
            }
            if now.state == .failed { try finish(now) } else { try deliver(run: now.run) }
        }
        return moved
    }
}
