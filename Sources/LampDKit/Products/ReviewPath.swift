// Follows Paperclip (github.com/paperclipai/paperclip) at dadbc495: the review attention of
// server/src/services/issues.ts (`listReviewAttention`, its paths) and the stalled rows of
// server/src/services/attention.ts. MIT, Copyright (c) 2025 Paperclip AI. Changed: the person is
// every review's reviewer, so what is looked for is anything else that has the next step: a
// request asked from the work, a run, a wake, a monitor, a recovery. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// What looks after a piece of work in review besides the person (A-A18). With nothing, the
/// review is stalled: its verdict is the person's, on its row, with the three verbs. With
/// something, the review is answered there, and a verdict on the row is refused.
enum ReviewPath {

    struct Found: Equatable {
        var kind: ItemReview.Path
        /// The request, when it is one.
        var item: String?

        var words: String {
            switch kind {
            case .request: return "it waits on the request \(item ?? "")"
            case .run: return "a run of it is going"
            case .wake: return "its role is woken for it"
            case .monitor: return "a monitor looks at it"
            case .recovery: return "lampd is mending it"
            }
        }
    }

    // theirs: server/src/services/issues.ts#listReviewAttention at dadbc495
    /// The first thing that looks after it, or nil when nothing does.
    static func of(_ tx: StoreTransaction, item: String, now: Date) throws -> Found? {
        for row in try tx.all(Engine.Request.self, where: "state = 'pending'", order: "createdAt, item") {
            if try RequestWakes.work(of: row, tx)?.item == item { return Found(kind: .request, item: row.item) }
        }
        let going = RunState.allCases.filter { !$0.isEnded }.map { "'\($0.rawValue)'" }.joined(separator: ", ")
        if try !tx.query("SELECT 1 FROM runs r JOIN executions e ON e.id = r.execution WHERE e.item = ? AND r.state IN (\(going)) LIMIT 1", [.text(item)]).isEmpty {
            return Found(kind: .run)
        }
        let waiting = (WakeDesk.waiting + [.queued, .claimed]).map { "'\($0.rawValue)'" }.joined(separator: ", ")
        if try !tx.query("SELECT 1 FROM wakes WHERE item = ? AND state IN (\(waiting)) LIMIT 1", [.text(item)]).isEmpty { return Found(kind: .wake) }
        if let next = try tx.query("SELECT nextAt FROM itemMonitors WHERE item = ?", [.text(item)]).first?["nextAt"]?.text.flatMap(EngineRowCodec.date), next > now {
            return Found(kind: .monitor)
        }
        // Recovery looks after it only when it will act: lampd tries work again by itself (D410); a
        // wake of its own queued is a wake, above. Off, nobody mends it, and the review is stalled.
        if try RetrySwitch.isOn(word: tx.setting(RetrySwitch.name)),
           try !tx.query("SELECT 1 FROM recoveryActions WHERE item = ? AND state IN ('active', 'escalated') LIMIT 1", [.text(item)]).isEmpty {
            return Found(kind: .recovery)
        }
        return nil
    }

    /// The review facts of a piece of work, with what looks after it.
    static func review(_ tx: StoreTransaction, _ work: Engine.Work?, products: [Engine.Product], now: Date) throws -> ItemReview? {
        guard var out = ItemReview.of(work: work, products: products) else { return nil }
        guard let work, work.state == .inReview else { return out }
        let found = try of(tx, item: work.item, now: now)
        out.path = found?.kind.rawValue
        out.pathItem = found?.item
        out.stalled = found == nil
        return out
    }
}
