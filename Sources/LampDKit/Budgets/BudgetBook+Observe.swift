import Foundation
import LampBoardCore

/// What a cap sees: the ledger in its window, and what goes on.
extension BudgetBook {

    private static let owed = Engine.BillingType.allCases.filter(\.isOwed).map { "'\($0.rawValue)'" }.joined(separator: ", ")

    static func condition(_ scope: BudgetScope, _ table: String) -> (String, [SQLValue]) {
        switch scope.kind {
        case .machine: return ("1", [])
        case .account: return ("\(table).account = ?", [.text(scope.account)])
        case .project: return ("\(table).project = ?", [.text(scope.project)])
        case .role: return ("\(table).project = ? AND \(table).role = ?", [.text(scope.project), .text(scope.role)])
        }
    }

    // theirs: server/src/services/budget-exposure.ts#readObservedSpends at dadbc495
    public func observe(_ policy: BudgetPolicy) throws -> BudgetObserved {
        if policy.metric == .percent { return try percent(policy) }
        let span = policy.window.counted(at: tx.at, zone: policy.timeZone)
        let (scope, values) = Self.condition(policy.scope, "costEvents")
        let sum: String
        switch policy.metric {
        // The headline, the cache read apart (`TaskTokens.total`, row 37).
        case .tokens, .percent: sum = "sum(input) + sum(cacheWrite) + sum(output)"
        case .owed: sum = "sum(CASE WHEN billing IN (\(Self.owed)) THEN microUsd END)"
        case .worth: sum = "sum(microUsd)"
        }
        // A run that left no receipt, a lower bound and what took nothing never block.
        let unpriced = policy.metric == .owed ? "billing IN (\(Self.owed))" : "1"
        // A role's own cap is its work's: the hello of its test is the system's (J6), as
        // upstream's environment test charges no agent's budget.
        let own = policy.scope.kind == .role ? " AND coalesce(d.kind, '') <> '\(CostKind.hello.rawValue)'" : ""
        let row = try tx.query("""
        SELECT coalesce(\(sum), 0) AS total, coalesce(sum(CASE WHEN \(unpriced) AND microUsd IS NULL AND coalesce(d.complete, 1) = 1
            AND input + cacheWrite + cacheRead + output > 0 THEN 1 ELSE 0 END), 0) AS unpriced
        FROM costEvents LEFT JOIN costDetails d ON d.event = costEvents.id
        WHERE \(CostLedger.current) AND \(scope)\(own) AND occurredAt >= ? AND occurredAt < ?
        """, values + [.text(EngineRowCodec.stamp(span.start)), .text(EngineRowCodec.stamp(span.end))]).first
        let going = try exposure(policy)
        // What it leaves out, said beside it: the role's test runs in the same window.
        let apart = policy.scope.kind != .role ? 0 : try tx.query("""
        SELECT coalesce(\(sum), 0) AS total FROM costEvents JOIN costDetails d ON d.event = costEvents.id
        WHERE \(CostLedger.current) AND \(scope) AND d.kind = '\(CostKind.hello.rawValue)' AND occurredAt >= ? AND occurredAt < ?
        """, values + [.text(EngineRowCodec.stamp(span.start)), .text(EngineRowCodec.stamp(span.end))]).first?["total"]?.int ?? 0
        return BudgetObserved(ledger: row?["total"]?.int ?? 0, live: going.live, held: going.held + (try hellosHeld(policy)), unpriced: row?["unpriced"]?.int ?? 0,
                              uncounted: try uncounted(policy, span), liveUnpriced: going.unpriced, apart: apart, windowStart: span.start, windowEnd: span.end)
    }

    private func percent(_ policy: BudgetPolicy) throws -> BudgetObserved {
        let long = policy.window == .fiveHours ? ExecutorCaps.session : ExecutorCaps.week
        if let read = windows(policy.scope.account, policy.window), read.resetsAt.map({ $0 > tx.at }) ?? true {
            let end = read.resetsAt ?? tx.at.addingTimeInterval(long)
            return BudgetObserved(ledger: read.percent, windowStart: end.addingTimeInterval(-long), windowEnd: end)
        }
        // Not read now: what was read and reached the cap stands until its own reset.
        // Nothing else is a figure.
        let held = try incidents(policy.id).last { $0.threshold == .hard && $0.state != .resolved && $0.windowEnd > tx.at }
        if let held { return BudgetObserved(ledger: held.observed, windowStart: held.windowStart, windowEnd: held.windowEnd) }
        return BudgetObserved(ledger: 0, known: false, windowStart: tx.at, windowEnd: tx.at)
    }

    /// What the hellos that are being said hold: one past its deadline, killed, holds nothing.
    private func hellosHeld(_ policy: BudgetPolicy) throws -> Int {
        let since = EngineRowCodec.stamp(tx.at.addingTimeInterval(-(RoleProbe.helloDeadline + 120)))
        return try tx.query("""
        SELECT coalesce(sum(h.amount), 0) AS n FROM costHelloHolds h JOIN costHellos c ON c.id = h.hello WHERE c.state = 'waiting' AND h.policy = ? AND c.at >= ?
        """, [.text(policy.id), .text(since)]).first?["n"]?.int ?? 0
    }

    /// What goes on and is in no event: each run once, by the larger of what is
    /// held for it and what it was seen to spend, less what is already charged of
    /// it (a run nothing says ended may have been, and spends on).
    private func exposure(_ policy: BudgetPolicy) throws -> (live: Int, held: Int, unpriced: Int) {
        let column = policy.metric == .tokens ? "l.tokens" : policy.metric == .owed ? "l.owed" : "l.worth"
        let sum = policy.metric == .tokens ? "sum(e.input + e.cacheWrite + e.output)"
            : policy.metric == .owed ? "sum(CASE WHEN e.billing IN (\(Self.owed)) THEN e.microUsd END)" : "sum(e.microUsd)"
        let (scope, values) = Self.condition(policy.scope, "r")
        let open = (RunState.live + [.queued, .scheduled, .unknown]).map { "'\($0.rawValue)'" }.joined(separator: ", ")
        let row = try tx.query("""
        SELECT coalesce(sum(spent), 0) AS live, coalesce(sum(max(spent, hold)), 0) AS held, coalesce(sum(blind), 0) AS blind FROM (
            SELECT max(0, coalesce(seen, 0) - charged) AS spent,
                CASE WHEN state = 'unknown' AND charged > 0 THEN 0 ELSE max(0, kept - charged) END AS hold,
                CASE WHEN tokens > 0 AND seen IS NULL AND charged = 0 THEN 1 ELSE 0 END AS blind
            FROM (
                SELECT r.state AS state, \(column) AS seen, coalesce(l.tokens, 0) AS tokens, coalesce(h.amount, 0) AS kept,
                    coalesce((SELECT \(sum) FROM costEvents e WHERE e.run = r.id AND NOT EXISTS (SELECT 1 FROM costEvents later WHERE later.supersedes = e.id)), 0) AS charged
                FROM runs r LEFT JOIN budgetLive l ON l.run = r.id LEFT JOIN budgetReservations h ON h.run = r.id AND h.policy = ?
                WHERE \(scope) AND (l.run IS NOT NULL OR h.run IS NOT NULL)
                    AND NOT (r.state = 'unknown' AND r.launchedAt IS NULL AND r.startedAt IS NULL AND l.run IS NULL)
                    AND (r.state IN (\(open)) OR (NOT EXISTS (SELECT 1 FROM costRuns c WHERE c.run = r.id) AND NOT EXISTS (SELECT 1 FROM costEvents e WHERE e.run = r.id)))
            )
        )
        """, [.text(policy.id)] + values).first
        return (row?["live"]?.int ?? 0, row?["held"]?.int ?? 0, policy.metric == .tokens ? 0 : row?["blind"]?.int ?? 0)
    }

    private func uncounted(_ policy: BudgetPolicy, _ span: CostWindow.Span) throws -> Int {
        let (scope, values) = Self.condition(policy.scope, "r")
        return try tx.query("""
        SELECT count(*) AS n FROM costRuns c JOIN runs r ON r.id = c.run WHERE c.state = 'waiting' AND c.endedAt >= ? AND c.endedAt < ? AND \(scope)
        """, [.text(EngineRowCodec.stamp(span.start)), .text(EngineRowCodec.stamp(span.end))] + values).first?["n"]?.int ?? 0
    }

    // MARK: admission

    public struct Block: Equatable, Sendable {
        public var policy: BudgetPolicy
        public var reason: String
        /// The incident that says it; nil when only others' holds are in the way.
        public var incident: String?
        /// `budget.blocked role:shop/ceo`, for a wake's receipt.
        public var code: String { "budget.blocked \(policy.scope.id)" }
    }

    /// Whether work may start, the widest cap first. A cap found reached here and
    /// not yet said is said now: one incident, one item.
    /// - Parameters:
    ///   - run: the run it would be: what is held for it is held in this transaction.
    ///   - budget: the tokens it may spend, when it says so.
    // theirs: server/src/services/budgets.ts#evaluateAdmission at dadbc495
    public func admit(_ work: BudgetWork, run: String, budget: Int? = nil) throws -> Block? {
        let over = try policies(over: work)
        for policy in over where policy.isActive {
            let reserve = Self.reserve(policy, budget)
            let observed = try observe(policy)
            guard let why = policy.refusal(observed, reserve: reserve) else { continue }
            try evaluate([policy])
            // G7: refused because what it may spend does not fit in what is left, and no card says
            // so: the card of a held cap, with what it waits for, so that it does not sit queued.
            // Once a window: one the person answered already (a raise, a keep) is theirs, and its stops go as they say.
            if try openIncident(policy) == nil, !policy.reached(observed), observed.held == 0, reserve > 0, observed.ledger + reserve > policy.amount,
               try !incidents(policy.id).contains(where: { $0.threshold == .hard && $0.windowStart == observed.windowStart }) {
                try open(.hard, policy, observed, reserve: reserve)
            }
            return Block(policy: policy, reason: why, incident: try openIncident(policy))
        }
        for policy in over where policy.isActive && policy.amount > 0 && policy.metric != .percent {
            // Nothing of its own to hold: its share of what is left, before it spends (D258).
            let reserve = Self.reserve(policy, budget) > 0 ? Self.reserve(policy, budget) : policy.hardStop ? try firstSlice(policy, run: run) : 0
            guard reserve > 0 else { continue }
            try tx.query("INSERT INTO budgetReservations (run, policy, amount, at) VALUES (?, ?, ?, ?) ON CONFLICT (run, policy) DO NOTHING",
                         [.text(run), .text(policy.id), .int(Int64(reserve)), .text(at)])
        }
        return nil
    }

    /// Looked at again before the process starts: what was admitted goes on
    /// unless its cap was reached meanwhile (E-B1's final handoff).
    // theirs: server/src/services/budgets.ts#recheckAdmittedRunBudgetReadOnly at dadbc495
    /// - Parameter admitted: false for what was never admitted: what the runs that go on hold is not its to take.
    public func recheck(_ work: BudgetWork, admitted: Bool = true) throws -> Block? {
        for policy in try policies(over: work) where policy.isActive {
            guard let why = policy.refusal(try observe(policy), admitted: admitted) else { continue }
            try evaluate([policy])
            return Block(policy: policy, reason: why, incident: try openIncident(policy))
        }
        return nil
    }

    static func reserve(_ policy: BudgetPolicy, _ budget: Int?) -> Int { policy.metric == .tokens ? budget ?? policy.reservation : policy.reservation }

    func openIncident(_ policy: BudgetPolicy) throws -> String? {
        try incidents(policy.id).last { $0.threshold == .hard && $0.state != .resolved }?.id
    }

    // MARK: live

    /// What a run was seen to spend. An older word, or one that says less, takes nothing back.
    public func saw(_ run: String, _ receipt: CostReceipt, attempt: String = "default", seq: Int) throws {
        guard let row = try tx.get(Engine.Run.self, run) else { return }
        let known = try tx.query("SELECT spend, last, seq FROM budgetLive WHERE run = ?", [.text(run)]).first
        if let last = known?["seq"]?.int, seq <= last { return }
        var spend = known?["spend"]?.text.flatMap { try? RunCosts.decoder.decode([String: LiveSpend].self, from: Data($0.utf8)) } ?? [:]
        var owed = spend["owed"] ?? LiveSpend(), worth = spend["worth"] ?? LiveSpend()
        // How it is billed is not known: owed, at the list price, until somebody says otherwise (D256).
        owed.observe(attempt, receipt.billing == .unknown ? Self.atList(receipt) : receipt)
        worth.observe(attempt, Self.atList(receipt))
        spend = ["owed": owed, "worth": worth]
        // The counters themselves, for settling a run that leaves nothing more.
        var last = known?["last"]?.text.flatMap { try? RunCosts.decoder.decode([String: CostReceipt].self, from: Data($0.utf8)) } ?? [:]
        if receipt.complete || (receipt.tokens?.total ?? 0) >= (last[attempt]?.tokens?.total ?? 0) { last[attempt] = receipt }
        try tx.query("""
        INSERT INTO budgetLive (run, spend, last, seq, tokens, owed, worth, at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (run) DO UPDATE SET spend = excluded.spend, last = excluded.last, seq = excluded.seq, tokens = excluded.tokens, owed = excluded.owed, worth = excluded.worth, at = excluded.at
        """, [.text(run), .text(String(decoding: try RunCosts.encoder.encode(spend), as: UTF8.self)),
              .text(String(decoding: try RunCosts.encoder.encode(last), as: UTF8.self)), .int(Int64(seq)), .int(Int64(owed.tokens)),
              owed.microUsd.map { .int(Int64($0)) } ?? .null, worth.microUsd.map { .int(Int64($0)) } ?? .null, .text(at)])
        try evaluate(over: BudgetWork(project: row.project, role: row.role, account: row.account))
    }

    private static func atList(_ r: CostReceipt) -> CostReceipt {
        var out = r
        if out.knownMicroUsd == nil, let tokens = r.tokens { out.microUsd = RateCard.listValue(model: r.model, tokens: tokens)?.microUsd }
        if out.billing == .subscriptionIncluded || out.billing == .unknown { out.billing = .credits }
        return out
    }

    /// What was seen of a run, for settling one that left nothing more: each
    /// attempt's counters, added; with no whole word of it, a lower bound.
    static func seen(_ tx: StoreTransaction, _ run: String) throws -> CostReceipt? {
        guard let text = try tx.query("SELECT last FROM budgetLive WHERE run = ?", [.text(run)]).first?["last"]?.text,
              let attempts = try? RunCosts.decoder.decode([String: CostReceipt].self, from: Data(text.utf8)), let one = attempts.values.first else { return nil }
        var tokens = TaskTokens()
        for receipt in attempts.values {
            guard let t = receipt.tokens else { continue }
            tokens.input += t.input; tokens.cacheWrite += t.cacheWrite; tokens.cacheRead += t.cacheRead; tokens.output += t.output; tokens.calls += t.calls
        }
        let models = Set(attempts.values.map(\.model))
        return CostReceipt(complete: false, provider: one.provider, biller: one.biller, billing: one.billing,
                           model: models.count == 1 ? one.model : CostReceipt.mixed, tokens: tokens)
    }
}
