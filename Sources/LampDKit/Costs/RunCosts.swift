#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
import LampBoardCore

/// What a run took, from everything that says so: its kept result, the last
/// checkpoint when it was killed, its session's transcript when it left neither.
/// Every receipt is kept first; what is charged is read from all of them
/// (`RunAccount`), so the same receipt twice, or an older one late, adds nothing.
public struct RunCosts {
    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    /// How a run stands (T-K10). A wait is shown, and gates nothing.
    public enum Standing: String, Sendable {
        /// Charged with everything it said.
        case settled
        /// Charged with what was seen of it: a lower bound.
        case partial
        /// Nothing says what it took.
        case waiting
        /// It reached no provider: nothing to charge.
        case none
        /// A receipt that says something else waits for the person.
        case debt
    }

    static func path(_ paths: LampDPaths, _ folder: String, _ run: Engine.Run) -> String {
        "\(paths.stateDirectory)/\(folder)/\(run.execution)-\(run.n).json"
    }

    /// Charges every run that ended and is not settled; the ones a transcript or
    /// a late result may still say more of are looked at again.
    /// - Returns: the runs something was written for.
    @discardableResult
    public func settleAll(limit: Int = 500) throws -> [String] {
        guard Store.exists(paths) else { return [] }
        let store = try Store.open(paths)
        let due = try store.read { tx in
            try tx.query("""
            SELECT runs.id AS id FROM runs LEFT JOIN costRuns ON costRuns.run = runs.id
            WHERE runs.state IN (\(Self.over)) AND (costRuns.state IS NULL OR costRuns.state IN ('partial', 'waiting', 'debt'))
            ORDER BY runs.updatedAt DESC LIMIT \(limit)
            """)
        }.compactMap { $0["id"]?.text }
        return try due.filter { try settle(run: $0, store: store) }
    }

    static let over = (RunState.ended + [.unknown]).map { "'\($0.rawValue)'" }.joined(separator: ", ")

    /// - Returns: whether anything was written.
    @discardableResult
    public func settle(run id: String, store: Store? = nil) throws -> Bool {
        let store = try store ?? Store.open(paths)
        guard let seen = try store.read({ try $0.get(Engine.Run.self, id) }) else { return false }
        // Files are read before the transaction: nothing slow inside it.
        let result = FileManager.default.contents(atPath: Self.path(paths, "task-results", seen))
        let checkpoint = FileManager.default.contents(atPath: Self.path(paths, "task-usage", seen))
        return try store.write { tx in
            guard let run = try tx.get(Engine.Run.self, id), run.state.isEnded || run.state == .unknown else { return false }
            let billing = try CostAccounts.billing(tx, account: run.account)
            var found: [(String, Int, CostReceipt)] = []
            if let checkpoint, let seen = RunReceiptReading.checkpoint(checkpoint, account: billing) { found.append(("checkpoint", seen.seq, seen.receipt)) }
            if let result, let receipt = RunReceiptReading.result(result, account: billing) { found.append(("result", 1, receipt)) }
            if let live = try BudgetBook.seen(tx, id) { found.append(("live", live.tokens?.total ?? 0, live)) }
            if result == nil, let row = Self.row(run, billing: billing) { found.append(("result", 0, row)) }
            if !found.contains(where: { $0.2.complete }), let seen = try transcript(run, tx: tx, billing: billing) { found.append(("transcript", seen.tokens?.total ?? 0, seen)) }
            var wrote = false
            for (source, seq, receipt) in found where try keep(receipt, run: id, source: source, seq: seq, tx: tx) { wrote = true }
            let charged = try account(run, tx: tx)
            // Every charge is looked at by the caps over it, in the same write.
            if charged { try BudgetBook(tx, windows: BudgetWindows.cached(paths)).evaluate(over: BudgetWork(project: run.project, role: run.role, account: run.account)) }
            return charged || wrote
        }
    }

    /// What the run's own row says, for one from before its results were kept.
    static func row(_ run: Engine.Run, billing: Engine.BillingType?) -> CostReceipt? {
        guard let tokens = run.tokens, run.state.isEnded else { return nil }
        let cost = CostReceipt.micro(run.costUsd)
        return CostReceipt(complete: cost != nil || (run.failure == nil && tokens.total > 0), billing: billing ?? .unknown, tokens: tokens, microUsd: cost)
    }

    /// What the transcript of its session says it took: a lower bound.
    private func transcript(_ run: Engine.Run, tx: StoreTransaction, billing: Engine.BillingType?) throws -> CostReceipt? {
        guard let session = run.session else { return nil }
        let mine = try TranscriptCosts.messages(of: run, session: session, tx: tx)
        guard !mine.isEmpty else { return nil }
        var byModel: [String: TaskTokens] = [:]
        for message in mine {
            var tokens = byModel[message.model] ?? TaskTokens()
            tokens.input += message.tokens.input; tokens.cacheWrite += message.tokens.cacheWrite
            tokens.cacheRead += message.tokens.cacheRead; tokens.output += message.tokens.output
            tokens.calls += 1
            byModel[message.model] = tokens
        }
        let whole = byModel.values.reduce(into: TaskTokens()) { sum, t in
            sum.input += t.input; sum.cacheWrite += t.cacheWrite; sum.cacheRead += t.cacheRead; sum.output += t.output; sum.calls += t.calls
        }
        let shares = byModel.sorted { $0.key < $1.key }.map { CostReceipt.Share(model: $0.key, tokens: $0.value) }
        return CostReceipt(complete: false, provider: "anthropic", billing: billing ?? .unknown,
                           model: shares.count == 1 ? shares[0].model : CostReceipt.mixed, tokens: whole, split: shares.count > 1 ? shares : [])
    }

    /// Keeps a receipt; another content under the same source and number is kept
    /// too, as a debt: it is never written over and never lost.
    /// - Returns: whether it is new.
    @discardableResult
    func keep(_ receipt: CostReceipt, run: String, source: String, seq: Int, tx: StoreTransaction) throws -> Bool {
        let body = String(decoding: try Self.encoder.encode(receipt), as: UTF8.self)
        let hash = SHA256.hash(data: Data(body.utf8)).map { String(format: "%02x", $0) }.joined()
        let known = try tx.query("SELECT hash FROM costReceipts WHERE run = ? AND source = ? AND seq = ?", [.text(run), .text(source), .int(Int64(seq))])
        if known.first?["hash"]?.text == hash { return false }
        var name = source
        if !known.isEmpty {
            name = "\(source)/conflict/\(hash.prefix(12))"
            if try !tx.query("SELECT 1 FROM costReceipts WHERE run = ? AND source = ? AND seq = ?", [.text(run), .text(name), .int(Int64(seq))]).isEmpty { return false }
        }
        try tx.query("INSERT INTO costReceipts (id, run, source, seq, receipt, hash, debt, at) VALUES (?, ?, ?, ?, ?, ?, 0, ?)",
                     [.text("\(run)/\(name)/\(seq)"), .text(run), .text(name), .int(Int64(seq)), .text(body), .text(hash), .text(EngineRowCodec.stamp(tx.at))])
        return true
    }

    static func receipts(_ run: String, tx: StoreTransaction) throws -> [KeptReceipt] {
        try tx.query("SELECT id, source, seq, receipt FROM costReceipts WHERE run = ? ORDER BY rowid", [.text(run)]).compactMap { row in
            guard let id = row["id"]?.text, let source = row["source"]?.text, let seq = row["seq"]?.int, let text = row["receipt"]?.text,
                  let receipt = try? decoder.decode(CostReceipt.self, from: Data(text.utf8)) else { return nil }
            return KeptReceipt(id: id, source: source, seq: seq, receipt: receipt)
        }
    }

    /// Makes the events what the receipts say.
    private func account(_ run: Engine.Run, tx: StoreTransaction) throws -> Bool {
        let kept = try Self.receipts(run.id, tx: tx)
        let read = RunAccount.read(kept)
        for receipt in kept {
            try tx.query("UPDATE costReceipts SET debt = ? WHERE id = ? AND debt != ?",
                         [.int(read.debts.contains(receipt.id) ? 1 : 0), .text(receipt.id), .int(read.debts.contains(receipt.id) ? 1 : 0)])
        }
        guard let applied = read.applied, !(applied.receipt.complete == false && (applied.receipt.tokens?.total ?? 0) == 0 && applied.receipt.knownMicroUsd == nil) else {
            // It was refused before anything ran, or nothing says.
            // Lost before its unit started: nothing ran (D260).
            let never = run.state == .unknown && run.launchedAt == nil && run.startedAt == nil
            let nothing = never || run.workStarted == false || (run.startedAt == nil && ![.unknown, .succeeded].contains(run.state))
            return try stand(run, nothing ? .none : .waiting, tx: tx)
        }
        let execution = try tx.get(Engine.Execution.self, run.execution)
        var scope = Self.scope(run, execution: execution, source: applied.source == "result" ? "run" : applied.source)
        // A project's first-task interview is the system's own cost, not the project's work (T-K16).
        if try Self.isInterview(run.execution, tx) { scope.kind = .interview }
        let wrote = try CostLedger(tx: tx).charge(Self.valued(applied.receipt), scope: scope, prefix: "run:\(run.id)", occurredAt: run.endedAt ?? run.updatedAt)
        let standing: Standing = !read.debts.isEmpty ? .debt : applied.receipt.complete ? .settled : .partial
        return try stand(run, standing, tx: tx) || wrote
    }

    /// A task an interview opened (`lampd interview start`), by its own row.
    static func isInterview(_ execution: String, _ tx: StoreTransaction) throws -> Bool {
        try !tx.query("SELECT 1 FROM interviews WHERE task = ? LIMIT 1", [.text(execution)]).isEmpty
    }

    static func scope(_ run: Engine.Run, execution: Engine.Execution?, source: String) -> CostLedger.Scope {
        .init(run: run.id, execution: run.execution, item: execution?.item, project: run.project ?? execution?.project,
              role: run.role ?? execution?.role, goal: nil, account: run.account, session: run.session, source: source)
    }

    /// With its price: its own, its card's, or, for what a plan includes, what it
    /// is worth at the list (never owed).
    static func valued(_ receipt: CostReceipt) -> CostReceipt {
        var out = RateCard.priced(receipt)
        // A run cut short: what was seen of it, at the card's price, is a lower bound in dollars
        // as its tokens are one in tokens; a cap in dollars counts it as the slices did.
        if !out.complete, out.knownMicroUsd == nil, out.basis == .perRun, let tokens = out.tokens, tokens.total > 0,
           let seen = RateCard.listValue(model: out.model, tokens: tokens) {
            out.microUsd = seen.microUsd
            out.estimated = true
            out.price = .init(source: .rateCard, version: seen.version, evidence: "what was seen of a run cut short, at the list price: a lower bound")
            return out
        }
        guard out.billing == .subscriptionIncluded, out.knownMicroUsd == nil, out.basis == .perRun else { return out }
        func value(_ model: String, _ tokens: TaskTokens) -> Int? { RateCard.listValue(model: model, tokens: tokens)?.microUsd }
        out.split = out.split.map { .init(model: $0.model, tokens: $0.tokens, microUsd: $0.microUsd ?? value($0.model, $0.tokens)) }
        if let tokens = out.tokens, let worth = RateCard.listValue(model: out.model, tokens: tokens) {
            out.microUsd = worth.microUsd
            out.estimated = true
            out.price = .init(source: .rateCard, version: worth.version, evidence: "the list price of what the plan includes; not owed")
        }
        return out
    }

    private func stand(_ run: Engine.Run, _ standing: Standing, tx: StoreTransaction) throws -> Bool {
        let known = try tx.query("SELECT state FROM costRuns WHERE run = ?", [.text(run.id)]).first?["state"]?.text
        guard known != standing.rawValue else { return false }
        let at = EngineRowCodec.stamp(tx.at), ended = EngineRowCodec.stamp(run.endedAt ?? run.updatedAt)
        try tx.query("INSERT INTO costRuns (run, state, endedAt, updatedAt) VALUES (?, ?, ?, ?) ON CONFLICT (run) DO UPDATE SET state = excluded.state, updatedAt = excluded.updatedAt",
                     [.text(run.id), .text(standing.rawValue), .text(ended), .text(at)])
        return true
    }

    // MARK: lane 2

    /// The events of a run's end, for `RunEnd.costs`: the same `settle` would write.
    public static func forEnd(run: Engine.Run, execution: Engine.Execution?, receipt: CostReceipt, endedAt: Date, now: Date) -> [Engine.CostEvent] {
        let valued = valued(receipt), scope = scope(run, execution: execution, source: "run")
        return valued.shares.map {
            CostLedger.event($0, of: valued, scope: scope, key: "run:\(run.id):\($0.model)", supersedes: nil, occurredAt: endedAt, at: now)
        }
    }

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }()
    static let decoder = JSONDecoder()
}
