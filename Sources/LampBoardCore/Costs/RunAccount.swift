// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/run-cost-accounting.ts, usage-receipts.ts and
// accounting-corrections.ts at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: one pure reading of every receipt a run ever had, in place of an
// order of database writes; what a checkpoint, a transcript and a result say of
// the same run are never added. See Ported/PAPERCLIP.md.
import Foundation

/// One receipt of a run, as it was kept: never changed, never thrown away.
public struct KeptReceipt: Sendable, Equatable {
    public var id: String
    /// Who said it: `result`, `checkpoint`, `transcript`, or another's own name.
    public var source: String
    /// The order its source gave it; a later one of the same source knows more.
    public var seq: Int
    public var receipt: CostReceipt
    public init(id: String, source: String, seq: Int, receipt: CostReceipt) {
        self.id = id; self.source = source; self.seq = seq; self.receipt = receipt
    }
}

/// What a run is charged, read from all its receipts at once: the same whatever
/// the order they came in after the first whole one, and whatever was done before.
public struct RunAccount: Sendable, Equatable {
    /// What is charged; nil when nothing was said.
    public var applied: KeptReceipt?
    /// Already in what is charged.
    public var covered: [String] = []
    /// Says something else: charged by nobody until the person looks. Said, never hidden.
    public var debts: [String] = []

    /// - Parameter receipts: in the order they came.
    // theirs: server/src/services/run-cost-accounting.ts#accountRunCost at dadbc495
    public static func read(_ receipts: [KeptReceipt]) -> RunAccount {
        guard let first = receipts.first(where: { $0.receipt.complete }) else { return partial(receipts) }
        var out = RunAccount()
        out.covered = receipts.filter { !$0.receipt.complete }.map(\.id)
        let whole = receipts.filter(\.receipt.complete)
        out.debts = whole.filter { $0.source != first.source || !sameKind($0.receipt, first.receipt) }.map(\.id)
        var applied = first
        for next in whole.filter({ !out.debts.contains($0.id) && $0.seq > first.seq }).sorted(by: { $0.seq < $1.seq }) {
            if grown(from: applied.receipt, to: next.receipt) { applied = next } else { out.debts.append(next.id) }
        }
        for other in whole where other.id != applied.id && !out.debts.contains(other.id) {
            if grown(from: other.receipt, to: applied.receipt) { out.covered.append(other.id) } else { out.debts.append(other.id) }
        }
        // A part that saw more than the whole says something else: said, never lost in silence.
        for part in receipts where !part.receipt.complete && strictlyMore(part.receipt, than: applied.receipt) {
            out.covered.removeAll { $0 == part.id }
            out.debts.append(part.id)
        }
        out.applied = applied
        return out
    }

    static func strictlyMore(_ a: CostReceipt, than b: CostReceipt) -> Bool {
        (a.tokens?.total ?? 0) > (b.tokens?.total ?? 0) && grown(from: b, to: a)
    }

    /// With no whole one, the one that saw the most: a lower bound, not a total.
    private static func partial(_ receipts: [KeptReceipt]) -> RunAccount {
        var out = RunAccount()
        out.applied = receipts.enumerated().max { a, b in
            let (x, y) = (a.element.receipt.tokens?.total ?? -1, b.element.receipt.tokens?.total ?? -1)
            return x != y ? x < y : a.offset < b.offset
        }?.element
        out.covered = receipts.filter { $0.id != out.applied?.id }.map(\.id)
        return out
    }

    static func sameKind(_ a: CostReceipt, _ b: CostReceipt) -> Bool {
        a.provider == b.provider && a.biller == b.biller && a.billing == b.billing && a.basis == b.basis
    }

    /// Every counter at least what it was: the same work, seen further on.
    static func grown(from a: CostReceipt, to b: CostReceipt) -> Bool {
        let (x, y) = (a.tokens ?? TaskTokens(), b.tokens ?? TaskTokens())
        return y.input >= x.input && y.cacheWrite >= x.cacheWrite && y.cacheRead >= x.cacheRead && y.output >= x.output
    }
}

/// What a run's kept result and checkpoint say, as a receipt: the files lane 1
/// writes (`task-results`, `task-usage`), read by their names.
public enum RunReceiptReading {

    /// - Parameter account: what the person registered of the account, when the run did not say how it is billed.
    public static func result(_ data: Data, account: Engine.BillingType?) -> CostReceipt? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let tokens = tokens(object["tokens"]) else { return nil }
        let evidence = object["run"] as? [String: Any]
        let cost = CostReceipt.micro((object["costUsd"] as? NSNumber)?.doubleValue)
        let failed = (object["failure"] as? [String: Any]) != nil
        // With no cost and a failure nothing says the count is whole.
        let complete = (evidence?["usageComplete"] as? Bool) ?? (cost != nil || (!failed && tokens.total > 0))
        var receipt = named(evidence, account: account, complete: complete, tokens: tokens, cost: cost)
        receipt.split = split(evidence?["receipts"])
        return receipt
    }

    public static func checkpoint(_ data: Data, account: Engine.BillingType?) -> (receipt: CostReceipt, seq: Int, session: String?)? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let tokens = tokens(object["tokens"]),
              let at = (object["at"] as? String).flatMap({ ISO8601DateFormatter().date(from: $0) }) else { return nil }
        var receipt = named(object, account: account, complete: object["complete"] as? Bool == true, tokens: tokens,
                            cost: CostReceipt.micro((object["costUsd"] as? NSNumber)?.doubleValue))
        // The clock may go back between two of them; what they counted does not.
        if !receipt.complete { receipt.microUsd = nil }
        return (receipt, Int(at.timeIntervalSince1970 * 1000), object["session"] as? String)
    }

    private static func named(_ evidence: [String: Any]?, account: Engine.BillingType?, complete: Bool, tokens: TaskTokens, cost: Int?) -> CostReceipt {
        let billing = evidence?["billing"] as? [String: Any]
        let kind: Engine.BillingType
        switch billing?["kind"] as? String {
        case "subscription": kind = .subscriptionIncluded
        case "api", "metered_api": kind = .meteredApi
        default: kind = account ?? .unknown
        }
        return CostReceipt(complete: complete, provider: text(billing?["provider"]), biller: text(billing?["biller"]), billing: kind,
                           model: text(evidence?["model"]), tokens: tokens, microUsd: cost)
    }

    private static func text(_ value: Any?) -> String {
        guard let said = value as? String, !said.isEmpty else { return CostReceipt.unknown }
        return said
    }

    static func tokens(_ value: Any?) -> TaskTokens? {
        guard let object = value as? [String: Any] else { return nil }
        func n(_ key: String) -> Int? {
            guard let raw = object[key] else { return 0 }
            guard let number = raw as? NSNumber, number.intValue >= 0 else { return nil }
            return number.intValue
        }
        guard let input = n("input"), let write = n("cacheWrite"), let read = n("cacheRead"), let output = n("output") else { return nil }
        return TaskTokens(input: input, cacheWrite: write, cacheRead: read, output: output, calls: n("calls") ?? 0)
    }

    private static func split(_ value: Any?) -> [CostReceipt.Share] {
        guard let list = value as? [[String: Any]] else { return [] }
        var out: [CostReceipt.Share] = []
        for entry in list {
            guard let model = entry["model"] as? String, !model.isEmpty, let tokens = tokens(entry["tokens"]) else { return [] }
            out.append(.init(model: model, tokens: tokens, microUsd: CostReceipt.micro((entry["costUsd"] as? NSNumber)?.doubleValue)))
        }
        return out
    }
}
