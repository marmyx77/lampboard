// Follows Paperclip's server/src/services/decision-expiry.ts and decision-targets.ts at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI. Changed: a look of the round over the open ones, in
// pages, where theirs is a queue of hints. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A decision that nobody took: its time came, or what it was about is gone or over (A-D08).
/// Nothing of it is done; it is not Done, and its question opens again.
extension DecisionDesk {

    enum Ending: String {
        case time = "ttl"
        case gone = "target_gone"
        case over = "target_completed"

        var words: String {
            switch self {
            case .time: return "its time came and nobody chose"
            case .gone: return "what it was about is gone"
            case .over: return "what it was about is done already"
            }
        }
        var reason: CloseReason { self == .time ? .lapsed : .staleTarget }
    }

    // theirs: server/src/services/decision-targets.ts#reason at dadbc495
    /// Only what a strict effect names: a lenient one stands whatever came of it, and one that was
    /// over when it was proposed was chosen so.
    static func ending(_ decision: Decision, _ row: Engine.Decision, _ state: RegistroState, _ tx: StoreTransaction) throws -> Ending? {
        var ids: [String] = []
        for id in decision.effects.filter({ $0.staleness == .strict }).flatMap(\.items) where !ids.contains(id) { ids.append(id) }
        guard !ids.isEmpty else { return nil }
        let now = try ids.map { try snapshot($0, tree: false, state, tx) }
        if now.contains(where: { $0?.isGone ?? true }) { return .gone }
        let then = ItemSnapshot.read(row.snapshots)
        guard now.allSatisfy({ $0?.isOver == true }), ids.contains(where: { then[$0]?.isOver != true }) else { return nil }
        return .over
    }

    // theirs: server/src/services/decision-expiry.ts#expire at dadbc495
    func expire(_ row: Engine.Decision, _ request: Engine.Request, _ ending: Ending, now: Date) throws -> Bool {
        let store = try Store.open(paths)
        let result = RequestDesk.closing(over: request.result, ["outcome": .string("expired"), "reason": .string(ending.rawValue)])
        do {
            return try store.write { tx in
                guard try tx.move(Engine.Decision.self, row.item, seen: .open, version: row.version, event: .expire, by: "expiry", change: { $0.reason = ending.rawValue }).won != nil,
                      try tx.move(Engine.Request.self, row.item, seen: .pending, version: request.version, event: .expire, by: "expiry", change: {
                          $0.result = result
                          $0.resolvedBy = "lampd"
                          $0.resolvedAt = now
                      }).won != nil else { throw Lost() }
                if row.tellsOrigin != nil {
                    let told = ItemMessage(id: "m-" + UUID().uuidString.lowercased(), by: "rule", name: "lampd", text: "Expired: \(ending.words). Nothing of it was done.", at: now, what: RequestDesk.outcomeWord)
                    try tx.post(RegistroEvent(at: now, .said(item: row.item, message: told, back: nil)))
                }
                try tx.post(RegistroEvent(at: now, .closed(item: row.item, reason: ending.reason, by: "lampd")))
                try RequestWakes.decided(tx, request, entry: RegistroStore(paths: paths).state()[row.item], outcome: .expired, told: row.tellsOrigin != nil,
                                         words: "Expired: \(ending.words). Nothing of it was done.", by: "lampd")
                return true
            }
        } catch is Lost { return false }
    }

    // theirs: server/src/services/decision-targets.ts#sweep at dadbc495
    /// A page of the open ones: the place it stopped at, for the next.
    public struct Cursor: Equatable, Sendable {
        var expiresAt: String
        var item: String
    }

    /// At most `limit` looked at, the soonest to end first. One that cannot be written stops no
    /// other; whatever is left is left open, and the next look finds it.
    /// - Returns: what expired, how many could not, and where to go on from when there is more.
    @discardableResult
    public func sweep(now: Date, after cursor: Cursor? = nil, limit: Int = 100) throws -> (expired: [String], failed: Int, next: Cursor?) {
        guard Store.exists(paths) else { return ([], 0, nil) }
        let store = try Store.open(paths), limit = max(1, limit), state = RegistroStore(paths: paths).state()
        let rows = try store.read {
            try $0.all(Engine.Decision.self, where: "state = 'open'" + (cursor == nil ? "" : " AND (expiresAt, item) > (?, ?)"),
                       cursor.map { [.text($0.expiresAt), .text($0.item)] } ?? [], order: "expiresAt, item LIMIT \(limit)")
        }
        var expired: [String] = [], failed = 0
        for row in rows {
            do {
                guard let (_, row, request, decision) = try load(row.item), state[row.item]?.isOpen == true else { continue }
                let ending: Ending? = row.expiresAt <= now ? .time : try store.read { try Self.ending(decision, row, state, $0) }
                if let ending, try expire(row, request, ending, now: now) { expired.append(row.item) }
            } catch { failed += 1 }
        }
        _ = try? store.flush([.registro])
        return (expired, failed, rows.count == limit ? rows.last.map { Cursor(expiresAt: EngineRowCodec.stamp($0.expiresAt), item: $0.item) } : nil)
    }

    /// Every page of one look.
    @discardableResult
    public func sweepAll(now: Date, limit: Int = 100) throws -> (expired: [String], failed: Int) {
        var out: [String] = [], failed = 0, at: Cursor?
        repeat {
            let page = try sweep(now: now, after: at, limit: limit)
            out += page.expired
            failed += page.failed
            at = page.next
        } while at != nil
        return (out, failed)
    }

    // theirs: server/src/services/decisions.ts#list at dadbc495
    /// Of the open ones, what moved since each was proposed, by item (A-D13): read in one look.
    public func changed() throws -> [String: [String]] {
        guard Store.exists(paths) else { return [:] }
        let state = RegistroStore(paths: paths).state()
        return try Store.open(paths).read { tx in
            var out: [String: [String]] = [:]
            for row in try tx.all(Engine.Decision.self, where: "state = 'open'") {
                let moved = try ItemSnapshot.read(row.snapshots).filter { id, shot in
                    try Self.snapshot(id, tree: false, pinned: shot.print != nil, state, tx)?.moved(from: shot) ?? true
                }.keys.sorted()
                if !moved.isEmpty { out[row.item] = moved }
            }
            return out
        }
    }
}
