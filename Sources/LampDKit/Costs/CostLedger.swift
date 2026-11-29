#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import LampBoardCore

/// The cost events, written: what a chain says now is its last event, the ones
/// before it are superseded and in no total. Nothing here is a counter.
struct CostLedger {
    let tx: StoreTransaction

    /// Whose an event is. The same for every event of a run.
    struct Scope: Equatable {
        var run: String?
        var execution: String?
        var item: String?
        var project: String?
        var role: String?
        var goal: String?
        var account: String
        var kind: CostKind = .work
        var session: String?
        var source: String
    }

    struct Tip {
        var event: Engine.CostEvent
        var chain: String
        var complete: Bool
    }

    /// Not superseded, and so in a total.
    static let current = "NOT EXISTS (SELECT 1 FROM costEvents later WHERE later.supersedes = costEvents.id)"

    static func chain(_ key: String) -> String {
        guard let mark = key.lastIndex(of: "~") else { return key }
        return String(key[..<mark])
    }

    func tip(_ chain: String) throws -> Tip? {
        // The chain's events are its key, then «key~2», «key~3»…: each superseding the one before.
        guard var event = try tx.all(Engine.CostEvent.self, where: "idempotencyKey = ?", [.text(chain)]).first else { return nil }
        while let next = try tx.all(Engine.CostEvent.self, where: "supersedes = ?", [.text(event.id)]).first { event = next }
        return Tip(event: event, chain: Self.chain(event.idempotencyKey), complete: try isComplete(event.id))
    }

    func tips(run: String) throws -> [Tip] {
        try tx.all(Engine.CostEvent.self, where: "run = ? AND \(Self.current)", [.text(run)], order: "rowid").map {
            Tip(event: $0, chain: Self.chain($0.idempotencyKey), complete: try isComplete($0.id))
        }
    }

    private func isComplete(_ event: String) throws -> Bool {
        (try tx.query("SELECT complete FROM costDetails WHERE event = ?", [.text(event)]).first?["complete"]?.int ?? 1) == 1
    }

    /// The event of one part of a receipt, as it would be written.
    static func event(_ share: CostReceipt.Share, of receipt: CostReceipt, scope: Scope, key: String, supersedes: Tip?, occurredAt: Date,
                      at: Date) -> Engine.CostEvent {
        var revision = 1
        var name = key
        if let supersedes {
            let said = supersedes.event.idempotencyKey
            revision = (said.lastIndex(of: "~").flatMap { Int(said[said.index(after: $0)...]) } ?? 1) + 1
            name = supersedes.chain == key ? "\(key)~\(revision)" : key
        }
        let state: CostState = share.microUsd == nil ? .unpriced : receipt.estimated ? .estimated : .reported
        var event = Engine.CostEvent(id: name, idempotencyKey: name, receiptHash: "", account: scope.account, provider: receipt.provider, biller: receipt.biller,
                                     billing: receipt.billing, state: state, model: share.model, tokens: share.tokens, microUsd: share.microUsd,
                                     source: scope.source, occurredAt: occurredAt, createdAt: at)
        event.supersedes = supersedes?.event.id
        event.run = scope.run; event.execution = scope.execution; event.item = scope.item
        event.project = scope.project; event.role = scope.role; event.goal = scope.goal
        event.receiptHash = hash(event)
        return event
    }

    /// Of what it says: the same receipt heard again has the same.
    static func hash(_ e: Engine.CostEvent) -> String {
        let said: [String] = [e.run, e.execution, e.item, e.project, e.role, e.goal, e.account, e.provider, e.biller, e.billing.rawValue, e.state.rawValue,
                              e.model, "\(e.input)", "\(e.cacheWrite)", "\(e.cacheRead)", "\(e.output)", e.microUsd.map(String.init), e.providerRequest]
            .map { $0.map { "\($0.utf8.count):\($0)" } ?? "-" }
        return SHA256.hash(data: Data(said.joined(separator: "|").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// What was said before under this key, or written now.
    @discardableResult
    func insert(_ event: Engine.CostEvent, receipt: CostReceipt, scope: Scope) throws -> InsertOutcome<Engine.CostEvent> {
        let outcome = try tx.insertOnce(event, unique: ["idempotencyKey"], same: ["receiptHash"])
        guard outcome == .inserted else { return outcome }
        try tx.query("INSERT INTO costDetails (event, chain, kind, session, complete, priceVersion, priceEvidence) VALUES (?, ?, ?, ?, ?, ?, ?)",
                     [.text(event.id), .text(Self.chain(event.idempotencyKey)), .text(scope.kind.rawValue), scope.session.map(SQLValue.text) ?? .null,
                      .int(receipt.complete ? 1 : 0), receipt.price?.version.map(SQLValue.text) ?? .null, receipt.price.map { .text($0.evidence) } ?? .null])
        return .inserted
    }

    /// Makes what is charged for a run what this receipt says: new parts are
    /// written, changed ones superseded, equal ones left. The difference is
    /// counted once, since what is superseded is in no total.
    /// - Returns: whether anything was written.
    @discardableResult
    func charge(_ receipt: CostReceipt, scope: Scope, prefix: String, occurredAt: Date) throws -> Bool {
        var orphans = try scope.run.map(tips(run:)) ?? []
        // What a run took is when it was first charged, whatever is known of it later.
        let when = orphans.first?.event.occurredAt ?? occurredAt
        var wrote = false
        var fresh: [(CostReceipt.Share, String)] = []
        for share in receipt.shares {
            let key = "\(prefix):\(share.model)"
            guard let index = orphans.firstIndex(where: { $0.event.model == share.model }) else { fresh.append((share, key)); continue }
            let tip = orphans.remove(at: index)
            let next = Self.event(share, of: receipt, scope: scope, key: tip.chain, supersedes: tip, occurredAt: tip.event.occurredAt, at: tx.at)
            if next.receiptHash == tip.event.receiptHash, tip.complete == receipt.complete { continue }
            try insert(next, receipt: receipt, scope: scope)
            wrote = true
        }
        for (share, key) in fresh {
            // «Unknown» or «mixed» gives way to the models it was.
            let replaced = orphans.isEmpty ? nil : orphans.removeFirst()
            let free = try replaced != nil && tx.query("SELECT 1 FROM costEvents WHERE idempotencyKey = ?", [.text(key)]).isEmpty
            let name = try replaced == nil || free ? key : unused(key)
            try insert(Self.event(share, of: receipt, scope: scope, key: name, supersedes: replaced, occurredAt: when, at: tx.at),
                       receipt: receipt, scope: scope)
            wrote = true
        }
        for tip in orphans {
            let none = CostReceipt.Share(model: tip.event.model, tokens: TaskTokens(), microUsd: 0)
            try insert(Self.event(none, of: receipt, scope: scope, key: tip.chain, supersedes: tip, occurredAt: tip.event.occurredAt, at: tx.at),
                       receipt: receipt, scope: scope)
            wrote = true
        }
        return wrote
    }

    private func unused(_ key: String) throws -> String {
        var n = 2
        while try !tx.query("SELECT 1 FROM costEvents WHERE idempotencyKey = ?", [.text("\(key)^\(n)")]).isEmpty { n += 1 }
        return "\(key)^\(n)"
    }
}
