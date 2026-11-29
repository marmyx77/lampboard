import Foundation
import LampBoardCore

/// Everything a run's end writes, as one: the run, its execution, the session
/// for the next one, its wakes, the answers it carried, its costs, its products,
/// the item it held, its successor, and what the Registro is told.
public struct RunEnd: Sendable {
    public var run: String
    /// The state its writer saw: `settling`, or `unknown` when proof came late.
    public var seen: RunState
    /// `succeed`, `fail`, `timeOut`, `cancel`, `interrupt`, `provenDead`.
    public var event: RunState.Event
    public var by: String
    public var execution: Engine.Execution?
    public var session: Engine.Session?
    /// Read by a run that ended well: delivered. Otherwise given back.
    public var delivered: [String] = []
    public var returned: [String] = []
    public var answers: [(id: String, seen: DeliveryState, event: DeliveryState.Event)] = []
    public var costs: [Engine.CostEvent] = []
    public var products: [Engine.Product] = []
    /// The item it had checked out, let go, and where it stands after.
    public var releases: (item: String, event: WorkState.Event)?
    /// Its retry or continuation; the wakes given back go with it.
    public var successor: Engine.Run?
    public var registro: [RegistroEvent] = []

    public init(run: String, seen: RunState = .settling, event: RunState.Event, by: String) {
        self.run = run
        self.seen = seen
        self.event = event
        self.by = by
    }
}

extension Store {

    /// The end of a run, one transaction. A writer that lost to another end
    /// writes nothing but its loss.
    @discardableResult
    public func end(_ end: RunEnd, change: (inout Engine.Run) -> Void = { _ in },
                    also: (StoreTransaction, Engine.Run) throws -> Void = { _, _ in }) throws -> MoveOutcome<Engine.Run> {
        let outcome = try write { tx -> MoveOutcome<Engine.Run> in
            let moved = try tx.move(Engine.Run.self, end.run, seen: end.seen, event: end.event, by: end.by) { run in
                run.endedAt = tx.at
                change(&run)
            }
            guard let run = moved.won else { return moved }
            guard run.state.isEnded else { throw StoreError.invalid("\(end.event.rawValue) does not end a run") }
            try tx.mirror(run)
            if let execution = end.execution { try tx.save(execution); try tx.mirror(execution) }
            if let successor = end.successor { try tx.insert(successor); try tx.mirror(successor) }
            if let session = end.session { try tx.save(session) }
            try tx.settle(wakes: end)
            for answer in end.answers {
                _ = try tx.move(Engine.AnswerDelivery.self, answer.id, seen: answer.seen, event: answer.event, by: end.by) {
                    if answer.event == .deliver { $0.acknowledgedAt = tx.at }
                }
            }
            for cost in end.costs {
                let said = try tx.insertOnce(cost, unique: ["idempotencyKey"], same: ["receiptHash"])
                if case .conflict = said { throw StoreError.invalid("a cost with the key \(cost.idempotencyKey) says something else") }
            }
            for product in end.products { try tx.save(product) }
            if let release = end.releases { try tx.letGo(item: release.item, run: end.run, event: release.event, by: end.by) }
            for event in end.registro { try tx.post(event) }
            // What another lane writes with it, in the same write.
            try also(tx, run)
            return moved
        }
        if outcome.won != nil { _ = try? flush() }
        return outcome
    }
}

extension StoreTransaction {

    fileprivate func settle(wakes end: RunEnd) throws {
        for id in end.delivered {
            _ = try move(Engine.Wake.self, id, seen: .claimed, event: .deliver, by: end.by) { $0.endedAt = at }
        }
        for id in end.returned {
            guard let back = try move(Engine.Wake.self, id, seen: .claimed, event: .giveBack, by: end.by).won, let successor = end.successor else { continue }
            _ = try move(Engine.Wake.self, back.id, seen: .returned, event: .queue, by: end.by) {
                $0.run = successor.id
                $0.claimedAt = nil
            }
        }
    }

    fileprivate func letGo(item: String, run: String, event: WorkState.Event, by: String) throws {
        guard let work = try get(Engine.Work.self, item) else { return }
        guard work.run == run else { return }
        let moved = try move(Engine.Work.self, item, seen: work.state, event: event, by: by) {
            $0.run = nil
            $0.lockedAt = nil
        }
        // Where it stands does not change: the hold goes all the same.
        if case .same = moved { _ = try claim(Engine.Work.self, item, column: "run", seen: .text(run), set: ["run": .null, "lockedAt": .null], by: by) }
    }

    /// The line an older `lampd` reads for a run or an execution. Every writer of
    /// `runs` and `executions` posts it, until going back is given up (docs/11).
    public func mirror(_ run: Engine.Run) throws {
        guard let record = TaskRunRecord(run) else { return }
        try post(String(decoding: try TaskLedger.encoder.encode(record), as: UTF8.self), to: .taskRuns)
    }

    public func mirror(_ execution: Engine.Execution) throws {
        guard let record = TaskRecord(execution) else { return }
        try post(String(decoding: try TaskLedger.encoder.encode(record), as: UTF8.self), to: .tasks)
    }
}
