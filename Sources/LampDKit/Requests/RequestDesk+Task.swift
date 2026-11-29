import Foundation
import LampBoardCore

/// A request and the task it was filed from: refused on a closed one, closed with it, and
/// said so. Closed with its task is not Done: it is the Expired place, and opens again (A-I14).
extension RequestDesk {

    static let closedOutcome = "task_closed"

    /// The task of the run a request was filed from; open when it came from no run.
    static func task(of row: Engine.Request, _ tx: StoreTransaction) throws -> RequestStanding.Task {
        guard let source = row.sourceRun, let run = try tx.get(Engine.Run.self, source),
              let execution = try tx.get(Engine.Execution.self, run.execution) else { return .open }
        if let item = execution.item, let work = try tx.get(Engine.Work.self, item) {
            return work.state == .done ? .done : work.state == .cancelled ? .cancelled : .open
        }
        // An execution that carries no item is its own task. One that failed, waits or is
        // not known may go on.
        return execution.status == "done" ? .done : .open
    }

    func isClosedWithTask(_ row: Engine.Request, _ entry: RegistroState.Entry, _ store: Store) throws -> Bool {
        let task = try store.read { try Self.task(of: row, $0) }
        return RequestStanding.closes(task, historical: RequestStanding.isHistorical(entry, kind: row.kind))
    }

    // theirs: server/src/services/issue-thread-interactions.ts#expirePendingInteractionsForTerminalIssue at dadbc495
    /// The pending requests whose task ended, each closed in a write of its own: one that
    /// cannot be, stops no other. Run again, it changes nothing.
    /// - Returns: what it closed, and how many it could not.
    @discardableResult
    public func closeWithTask(_ state: RegistroState, now: Date) throws -> (closed: [String], failed: Int) {
        guard Store.exists(paths) else { return ([], 0) }
        let store = try Store.open(paths)
        let pending = try store.read { try $0.all(Engine.Request.self, where: "state = 'pending' AND sourceRun IS NOT NULL", order: "createdAt, item") }
        var closed: [String] = [], failed = 0
        for row in pending {
            guard let entry = state[row.item], entry.isOpen else { continue }
            do {
                let historical = RequestStanding.isHistorical(entry, kind: row.kind)
                let won = try store.write { tx -> Bool in
                    guard RequestStanding.closes(try Self.task(of: row, tx), historical: historical) else { return false }
                    let result = Self.closing(over: row.result, ["outcome": .string(Self.closedOutcome)])
                    guard try tx.move(Engine.Request.self, row.item, seen: .pending, version: row.version, event: .expire, by: "task closed", change: {
                        $0.result = result
                        $0.resolvedBy = "lampd"
                        $0.resolvedAt = now
                    }).won != nil else { return false }
                    try DecisionDesk(paths: paths).cancelled(row.item, reason: Self.closedOutcome, tx, now: now)
                    try tx.post(RegistroEvent(at: now, .closed(item: row.item, reason: .taskClosed, by: "lampd")))
                    return true
                }
                if won { closed.append(row.item) }
            } catch { failed += 1 }
        }
        _ = try? store.flush([.registro])
        return (closed, failed)
    }
}
