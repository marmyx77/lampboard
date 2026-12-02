import Foundation
import LampBoardCore

/// What the accounts' limits hold (lane A): asked before any work of a role is admitted,
/// and again in the transaction that launches it.
struct LimitDesk {
    let paths: LampDPaths

    /// A cap that refused a run is looked at again after this, not at every look.
    static let capAgain: TimeInterval = ExecutorWindows.fresh

    /// Until when the account a role would run on is known to be at its limit; nil when it is
    /// not, or when the person asked for something since it was met: a repair can always be
    /// tried (E-L1).
    func until(_ spec: TaskSpec, scope: WakeDesk.Scope, asked: [Engine.Wake], now: Date) -> Date? {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return nil }
        return (try? store.read { tx -> Date? in
            guard let held = try Self.held(tx, account: TaskExecutor.accountKey(spec), model: spec.model, now: now) else { return nil }
            let persons = try WakeDesk.wakes(tx, scope, WakeDesk.waiting + [.queued]) + asked
            if persons.contains(where: { WakeDesk.isPersons($0) && $0.requestedAt > held.since && WakeDesk.hold($0)?.waitsForAnother != true }) { return nil }
            return held.until
        }) ?? nil
    }

    struct Held: Equatable {
        var until: Date
        /// When it was met.
        var since: Date
        var words: String
    }

    static func held(_ tx: StoreTransaction, account: String, model: String?, now: Date) throws -> Held? {
        if let limit = try limit(tx, account: account, model: model, now: now) {
            return Held(until: limit.resetsAt.addingTimeInterval(AccountLimit.afterReset), since: limit.observedAt, words: AccountLimit.words(limit))
        }
        // A run a cap would not launch: not asked again at every look.
        guard let last = try tx.all(Engine.Run.self, where: "account = ? AND errorCode = 'cap' AND endedAt > ?",
                                    [.text(account), .text(EngineRowCodec.stamp(now.addingTimeInterval(-capAgain)))], order: "endedAt DESC LIMIT 1").first,
              let at = last.endedAt, at <= now else { return nil }
        let later = try tx.query("SELECT 1 FROM runs WHERE account = ? AND launchedAt > ? LIMIT 1", [.text(account), .text(EngineRowCodec.stamp(at))])
        guard later.isEmpty else { return nil }
        return Held(until: at.addingTimeInterval(capAgain), since: at, words: last.detail ?? "a cap holds the account")
    }

    /// The account's own, from how its runs ended.
    static func limit(_ tx: StoreTransaction, account: String, model: String?, now: Date) throws -> AccountLimit.Limit? {
        let since = now.addingTimeInterval(-AccountLimit.evidenceLife)
        let rows = try tx.all(Engine.Run.self, where: "account = ? AND endedAt >= ? AND startedAt IS NOT NULL AND state IN ('succeeded', 'failed', 'timed_out')",
                              [.text(account), .text(EngineRowCodec.stamp(since))], order: "endedAt DESC LIMIT 200")
        guard rows.contains(where: { $0.failure != nil }) else { return nil }
        let ends = try rows.map { run in
            AccountLimit.End(run: run.id, startedAt: run.startedAt ?? run.createdAt, endedAt: run.endedAt ?? run.updatedAt, succeeded: run.state == .succeeded,
                             failure: run.failure, model: try tx.record(run.execution)?.spec.model)
        }
        let released = try tx.query("SELECT max(at) AS at FROM limitReleases WHERE account = ?", [.text(account)]).first?["at"]?.text.flatMap(EngineRowCodec.date)
        return AccountLimit.limit(ends, model: model, releasedAt: released, now: now)
    }

    /// A provider's rate limit with its reset said (a 429 that says when): every run on the account
    /// waits for it, the person's too, and goes once it has passed; a success since lifts it. Without
    /// a reset said it is a passing failure, and holds nothing.
    // theirs: server/src/services/native-runtime/native-startup-retry.ts#limitEvidence (rate_limit with its retryAt) at dadbc495
    static func rateLimit(_ tx: StoreTransaction, account: String, now: Date) throws -> Date? {
        let rows = try tx.all(Engine.Run.self, where: "account = ? AND endedAt >= ? AND state IN ('succeeded', 'failed', 'timed_out')",
                              [.text(account), .text(EngineRowCodec.stamp(now.addingTimeInterval(-AccountLimit.evidenceLife)))], order: "endedAt DESC LIMIT 20")
        for run in rows {
            if run.state == .succeeded { return nil }
            guard run.failure?.code == .busy, let at = run.failure?.resetsAt else { continue }
            let until = min(at, now.addingTimeInterval(AccountLimit.evidenceLife)).addingTimeInterval(AccountLimit.afterReset)
            return until > now ? until : nil
        }
        return nil
    }

    static func rateWords(_ until: Date) -> String {
        "the provider is limiting the account (429): it resets at \(ISO8601DateFormatter().string(from: until)), and the run goes then"
    }

    /// A word later than any end (E-L2): work on the account is looked at again now.
    static func release(_ tx: StoreTransaction, account: String, why: String, by: String) throws {
        try tx.query("INSERT INTO limitReleases (account, at, why, by) VALUES (?, ?, ?, ?) ON CONFLICT (account, at) DO NOTHING",
                     [.text(account), .text(EngineRowCodec.stamp(tx.at)), .text(why), .text(by)])
    }
}
