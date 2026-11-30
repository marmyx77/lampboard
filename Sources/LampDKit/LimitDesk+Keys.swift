import Foundation
import LampBoardCore

/// The key of the one card of an account's limit (D369), claimed in engine.db: what is open is
/// read and the new one written in the same transaction, so that two who meet the limit at the
/// same moment write one card.
extension TaskExecutor {

    /// Between the key and the card's write: a check holds every process here at once. Nothing
    /// sets it outside the checks.
    nonisolated(unsafe) package static var afterQuotaKey: (() -> Void)?

    /// Called outside any transaction of the store: it writes one of its own.
    static func quotaCardKey(_ paths: LampDPaths, account: String, resetsAt: Date?, now: Date) -> String {
        defer { afterQuotaKey?() }
        let fallback = LimitCard.resolve(account, resetsAt: resetsAt, open: openQuotaCards(paths))
        guard let store = try? Store.open(paths, now: { now }) else { return fallback }
        return (try? store.write { tx in try claimQuotaCard(tx, account: account, resetsAt: resetsAt) }) ?? fallback
    }

    static func claimQuotaCard(_ tx: StoreTransaction, account: String, resetsAt: Date?) throws -> String {
        let open = try tx.query("SELECT key FROM quotaCards WHERE account = ? AND closedAt IS NULL ORDER BY openedAt", [.text(account)]).compactMap { $0["key"]?.text }
        let key = LimitCard.resolve(account, resetsAt: resetsAt, open: open)
        guard !open.contains(key) else { return key }
        let reset: SQLValue = resetsAt.map { .text(EngineRowCodec.stamp($0)) } ?? .null
        try tx.query("INSERT INTO quotaCards (key, account, resetsAt, openedAt) VALUES (?, ?, ?, ?) ON CONFLICT (key) DO UPDATE SET closedAt = NULL, resetsAt = excluded.resetsAt, openedAt = excluded.openedAt",
                     [.text(key), .text(account), reset, .text(EngineRowCodec.stamp(tx.at))])
        return key
    }

    /// The card went: its key is free for a limit met again.
    static func releaseQuotaCard(_ tx: StoreTransaction, key: String) throws {
        try tx.query("UPDATE quotaCards SET closedAt = ? WHERE key = ? AND closedAt IS NULL", [.text(EngineRowCodec.stamp(tx.at)), .text(key)])
    }
}
