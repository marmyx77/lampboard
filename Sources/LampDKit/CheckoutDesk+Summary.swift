import Foundation
import LampBoardCore

/// Where a piece of work stands (E-S10), made again in the write that ends each of its runs.
extension CheckoutDesk {

    func summarise(_ tx: StoreTransaction, _ run: Engine.Run) throws {
        guard let item = try tx.get(Engine.Execution.self, run.execution)?.item, let row = try tx.get(Engine.Work.self, item), let role = run.role,
              let entry = RegistroStore(paths: paths).state()[item] else { return }
        // A run in which nothing worked has nothing to say of the work.
        guard run.workStarted != false || run.stopRequestedAt != nil else { return }
        let state: WorkState = entry.isOpen ? row.state : .done
        let result = FileManager.default.contents(atPath: TaskExecutor.resultFile(paths, run.execution, run.n))
            .flatMap { try? TaskContract.decoder.decode(TaskResult.self, from: $0) }
        let failure = run.state == .succeeded ? nil : run.failure.map { Untrusted.line(String($0.detail.prefix(300))) } ?? run.detail.map { Untrusted.line(String($0.prefix(300))) }
        let body = ContinuationSummary.build(.init(item: item, title: entry.item.title, detail: entry.item.detail, state: state, priority: row.priority),
                                             run: .init(state: run.state, endedAt: run.endedAt ?? tx.at, error: failure, code: run.errorCode, result: result?.text),
                                             role: role, before: try tx.summary(item), at: EngineRowCodec.stamp)
        try tx.query("""
            INSERT INTO workSummaries (item, body, run, revision, updatedAt) VALUES (?, ?, ?, 1, ?)
            ON CONFLICT (item) DO UPDATE SET body = excluded.body, run = excluded.run, revision = revision + 1, updatedAt = excluded.updatedAt
            """, [.text(item), .text(body), .text(run.id), .text(EngineRowCodec.stamp(tx.at))])
    }
}

extension StoreTransaction {
    func summary(_ item: String) throws -> String? { try query("SELECT body FROM workSummaries WHERE item = ?", [.text(item)]).first?["body"]?.text }
}
