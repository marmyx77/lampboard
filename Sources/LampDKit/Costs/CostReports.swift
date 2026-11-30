import Foundation
import LampBoardCore

/// The figures, summed from the events each time they are asked.
public struct CostReports {
    let tx: StoreTransaction
    init(_ tx: StoreTransaction) { self.tx = tx }

    /// What a report counts, beside its dates.
    public struct Filter: Equatable, Sendable {
        public var project: String?
        public var role: String?
        public var account: String?
        public var run: String?
        /// The system's own cost is apart: asked by itself or left out, never mixed in.
        public var system: Bool?
        public init(project: String? = nil, role: String? = nil, account: String? = nil, run: String? = nil, system: Bool? = nil) {
            self.project = project; self.role = role; self.account = account; self.run = run; self.system = system
        }
    }

    private static let owed = Engine.BillingType.allCases.filter(\.isOwed).map { "'\($0.rawValue)'" }.joined(separator: ", ")
    private static let systemKinds = CostKind.allCases.filter(\.isSystem).map { "'\($0.rawValue)'" }.joined(separator: ", ")

    private static let sums = """
    count(*) AS events, coalesce(sum(input), 0) AS input, coalesce(sum(cacheWrite), 0) AS cacheWrite, coalesce(sum(cacheRead), 0) AS cacheRead,
    coalesce(sum(output), 0) AS output,
    coalesce(sum(CASE WHEN billing IN (\(owed)) THEN microUsd END), 0) AS owed,
    coalesce(sum(CASE WHEN billing = 'subscription_included' THEN microUsd END), 0) AS included,
    coalesce(sum(CASE WHEN billing IN (\(owed)) AND microUsd IS NULL THEN 1 ELSE 0 END), 0) AS unpriced,
    coalesce(sum(CASE WHEN billing NOT IN (\(owed)) AND microUsd IS NULL THEN 1 ELSE 0 END), 0) AS unvalued,
    coalesce(sum(CASE WHEN state = 'estimated' THEN 1 ELSE 0 END), 0) AS estimated,
    coalesce(sum(CASE WHEN billing = 'unknown' THEN 1 ELSE 0 END), 0) AS unknownBilling,
    coalesce(sum(CASE WHEN d.complete = 0 THEN 1 ELSE 0 END), 0) AS partial
    """

    static func condition(_ range: CostRange, _ filter: Filter, extra: String? = nil) -> (String, [SQLValue]) {
        var parts = [CostLedger.current], values: [SQLValue] = []
        func add(_ sql: String, _ value: String) { parts.append(sql); values.append(.text(value)) }
        if !range.allTime {
            if let from = range.from { add("occurredAt >= ?", EngineRowCodec.stamp(from)) }
            if let to = range.to { add("occurredAt <= ?", EngineRowCodec.stamp(to)) }
        }
        if let project = filter.project { add("project = ?", project) }
        if let role = filter.role { add("role = ?", role) }
        if let account = filter.account { add("account = ?", account) }
        if let run = filter.run { add("run = ?", run) }
        if let system = filter.system { parts.append("coalesce(d.kind, 'work') \(system ? "IN" : "NOT IN") (\(systemKinds))") }
        if let extra { parts.append(extra) }
        return (parts.joined(separator: " AND "), values)
    }

    static func totals(_ row: [String: SQLValue]) -> CostTotals {
        var t = CostTotals()
        func n(_ key: String) -> Int { row[key]?.int ?? 0 }
        t.events = n("events"); t.input = n("input"); t.cacheWrite = n("cacheWrite"); t.cacheRead = n("cacheRead"); t.output = n("output")
        t.owedMicroUsd = n("owed"); t.includedMicroUsd = n("included"); t.unpriced = n("unpriced"); t.unvalued = n("unvalued")
        t.estimated = n("estimated"); t.unknownBilling = n("unknownBilling"); t.partial = n("partial")
        return t
    }

    // theirs: server/src/services/costs.ts#summary at dadbc495
    public func total(_ range: CostRange, _ filter: Filter = .init()) throws -> CostTotals {
        let (condition, values) = Self.condition(range, filter)
        return try tx.query("SELECT \(Self.sums) FROM costEvents LEFT JOIN costDetails d ON d.event = costEvents.id WHERE \(condition)", values).first.map(Self.totals) ?? CostTotals()
    }

    private static func key(_ by: CostGrouping) -> String {
        switch by {
        case .role, .roleModel: return "CASE WHEN role IS NULL THEN coalesce(project, '') ELSE coalesce(project, '') || '/' || role END"
        case .project: return "coalesce(project, '')"
        case .item: return "coalesce(item, '')"
        case .kind: return "coalesce(d.kind, 'work')"
        case .model, .account, .provider, .biller: return by.rawValue
        }
    }

    public func report(_ range: CostRange, by: CostGrouping?, _ filter: Filter = .init(), zone: TimeZone) throws -> CostReport {
        var total = try total(range, filter)
        // The system's own cost has no runs of lampd's.
        let open = filter.system == true ? (waiting: 0, debts: 0) : try openRuns(range, filter)
        total.unseen = try open.waiting + openHellos(range, filter)
        var rows: [CostReport.Row] = []
        if let by {
            let (condition, values) = Self.condition(range, filter)
            let model = by == .roleModel ? "model" : "NULL"
            rows = try tx.query("""
            SELECT \(Self.key(by)) AS k, \(model) AS m, \(Self.sums) FROM costEvents LEFT JOIN costDetails d ON d.event = costEvents.id
            WHERE \(condition) GROUP BY 1, 2 ORDER BY owed DESC, (sum(input) + sum(cacheWrite) + sum(cacheRead) + sum(output)) DESC, 1, 2
            """, values).map { .init(key: $0["k"]?.text ?? "", model: $0["m"]?.text, totals: Self.totals($0)) }
            try addUnseen(&rows, by, range, filter)
        }
        return CostReport(range: range, zone: zone.identifier, by: by, total: total, rows: rows, waitingRuns: open.waiting, debts: open.debts)
    }

    /// The runs nothing is known of, on the line of whose they are: a role that
    /// spent nobody knows what is not a role that spent nothing.
    private func addUnseen(_ rows: inout [CostReport.Row], _ by: CostGrouping, _ range: CostRange, _ filter: Filter) throws {
        let key: String
        switch by {
        case .role: key = "CASE WHEN coalesce(r.role, x.role) IS NULL THEN coalesce(r.project, x.project, '') ELSE coalesce(r.project, x.project, '') || '/' || coalesce(r.role, x.role) END"
        case .project: key = "coalesce(r.project, x.project, '')"
        case .account: key = "r.account"
        case .item: key = "coalesce(x.item, '')"
        case .kind: key = "'work'"
        case .model, .provider, .biller, .roleModel: return
        }
        let (condition, values) = Self.runCondition(range, filter)
        for row in try tx.query("""
        SELECT \(key) AS k, count(*) AS n FROM costRuns c JOIN runs r ON r.id = c.run JOIN executions x ON x.id = r.execution
        WHERE c.state = 'waiting' AND \(condition) GROUP BY 1 ORDER BY 1
        """, values) {
            Self.add(&rows, row["k"]?.text ?? "", row["n"]?.int ?? 0)
        }
        guard let (hellos, asked) = helloCondition(range, filter) else { return }
        let whose: String
        switch by {
        case .role: whose = "CASE WHEN role IS NULL THEN project ELSE project || '/' || role END"
        case .project: whose = "project"
        case .account: whose = "account"
        case .item: whose = "''"
        default: whose = "'hello'"
        }
        for row in try tx.query("SELECT \(whose) AS k, count(*) AS n FROM costHellos WHERE \(hellos) GROUP BY 1 ORDER BY 1", asked) {
            Self.add(&rows, row["k"]?.text ?? "", row["n"]?.int ?? 0)
        }
    }

    private static func add(_ rows: inout [CostReport.Row], _ name: String, _ unseen: Int) {
        if let at = rows.firstIndex(where: { $0.key == name }) { return rows[at].totals.unseen += unseen }
        var none = CostTotals()
        none.unseen = unseen
        rows.append(.init(key: name, model: nil, totals: none))
    }

    static func runCondition(_ range: CostRange, _ filter: Filter, ended: String = "c.endedAt") -> (String, [SQLValue]) {
        var parts: [String] = [], values: [SQLValue] = []
        func add(_ sql: String, _ value: String) { parts.append(sql); values.append(.text(value)) }
        if !range.allTime {
            if let from = range.from { add("\(ended) >= ?", EngineRowCodec.stamp(from)) }
            if let to = range.to { add("\(ended) <= ?", EngineRowCodec.stamp(to)) }
        }
        if let project = filter.project { add("r.project = ?", project) }
        if let role = filter.role { add("r.role = ?", role) }
        if let account = filter.account { add("r.account = ?", account) }
        if let run = filter.run { add("r.id = ?", run) }
        return (parts.isEmpty ? "1" : parts.joined(separator: " AND "), values)
    }

    private func openRuns(_ range: CostRange, _ filter: Filter) throws -> (waiting: Int, debts: Int) {
        let (condition, values) = Self.runCondition(range, filter)
        let row = try tx.query("""
        SELECT coalesce(sum(c.state = 'waiting'), 0) AS waiting, coalesce(sum(c.state = 'debt'), 0) AS debts
        FROM costRuns c JOIN runs r ON r.id = c.run WHERE c.state IN ('waiting', 'debt') AND \(condition)
        """, values).first
        return (row?["waiting"]?.int ?? 0, row?["debts"]?.int ?? 0)
    }

    /// The hellos that began and left no figure, by whose they are.
    private func helloCondition(_ range: CostRange, _ filter: Filter) -> (String, [SQLValue])? {
        // Of a run, or of the projects' own work alone: none of them.
        guard filter.run == nil, filter.system != false else { return nil }
        // Begun and not over, or over with no figure: what it took is not known either way.
        var parts = ["state IN ('waiting', 'unseen')"], values: [SQLValue] = []
        func add(_ sql: String, _ value: String) { parts.append(sql); values.append(.text(value)) }
        if !range.allTime {
            if let from = range.from { add("at >= ?", EngineRowCodec.stamp(from)) }
            if let to = range.to { add("at <= ?", EngineRowCodec.stamp(to)) }
        }
        if let project = filter.project { add("project = ?", project) }
        if let role = filter.role { add("role = ?", role) }
        if let account = filter.account { add("account = ?", account) }
        return (parts.joined(separator: " AND "), values)
    }

    private func openHellos(_ range: CostRange, _ filter: Filter) throws -> Int {
        guard let (condition, values) = helloCondition(range, filter) else { return 0 }
        return try tx.query("SELECT count(*) AS n FROM costHellos WHERE \(condition)", values).first?["n"]?.int ?? 0
    }

    // MARK: quality

    // theirs: server/src/services/cost-data-quality.ts#costDataQualityReport at dadbc495
    public func quality(_ range: CostRange, _ filter: Filter = .init(), now: Date) throws -> CostQuality {
        let (condition, values) = Self.condition(range, filter, extra: "(billing = 'unknown' OR (costEvents.state = 'unpriced' AND billing NOT IN ('subscription_included', 'fixed')))")
        let events = try tx.query("""
        SELECT costEvents.* FROM costEvents LEFT JOIN costDetails d ON d.event = costEvents.id WHERE \(condition)
        ORDER BY occurredAt DESC, id LIMIT \(CostQuality.page + 1)
        """, values).compactMap { row -> CostQuality.Gap? in
            let event = try EngineRowCodec.row(Engine.CostEvent.self, row)
            guard let reason = CostQuality.reason(billing: event.billing, state: event.state, model: event.model) else { return nil }
            return .init(id: event.id, run: event.run, project: event.project, role: event.role, at: event.occurredAt, provider: event.provider,
                         model: event.model, reason: reason)
        }
        let (open, asked) = Self.runCondition(range, filter)
        let waiting = try tx.query("""
        SELECT r.id AS id, r.project AS project, r.role AS role, c.state AS state, c.endedAt AS endedAt FROM costRuns c JOIN runs r ON r.id = c.run
        WHERE c.state IN ('waiting', 'debt') AND \(open) ORDER BY c.endedAt DESC, r.id LIMIT \(CostQuality.page + 1)
        """, asked).compactMap { row -> CostQuality.Gap? in
            guard let id = row["id"]?.text, let at = row["endedAt"]?.text.flatMap(EngineRowCodec.date) else { return nil }
            let reason: CostQuality.Reason = row["state"]?.text == "debt" ? .retryable
                : now.timeIntervalSince(at) >= CostQuality.receiptWait ? .receiptUnavailable : .waitingForReceipt
            return .init(id: id, run: id, project: row["project"]?.text, role: row["role"]?.text, at: at, provider: nil, model: nil, reason: reason)
        }
        var silent: [CostQuality.Gap] = []
        if let (condition, values) = helloCondition(range, filter) {
            silent = try tx.query("SELECT * FROM costHellos WHERE \(condition) ORDER BY at DESC, id LIMIT \(CostQuality.page + 1)", values).compactMap { row in
                guard let id = row["id"]?.text, let at = row["at"]?.text.flatMap(EngineRowCodec.date) else { return nil }
                return .init(id: id, run: nil, project: row["project"]?.text, role: row["role"]?.text, at: at, provider: nil, model: nil, reason: .receiptUnavailable)
            }
        }
        let runs = (waiting + silent).sorted { $0.at > $1.at }
        return CostQuality(events: Array(events.prefix(CostQuality.page)), runs: Array(runs.prefix(CostQuality.page)),
                           moreEvents: events.count > CostQuality.page, moreRuns: runs.count > CostQuality.page)
    }

    // MARK: an item and what is under it

    /// - Parameter parents: an item's, by the item.
    // theirs: server/src/services/costs.ts#issueTreeSummary at dadbc495
    public func item(_ root: String, parents: [String: String], now: Date) throws -> ItemCost {
        let items = ItemCost.subtree(root, parents: parents)
        let list = Engine.JSON.array(items.sorted().map(Engine.JSON.string))
        let json = String(decoding: try EngineRowCodec.encoder.encode(list), as: UTF8.self)
        let asked = "item IN (SELECT value FROM json_each(?))"
        let (condition, _) = Self.condition(CostRange(allTime: true), .init(), extra: asked)
        let totals = try tx.query("SELECT \(Self.sums) FROM costEvents LEFT JOIN costDetails d ON d.event = costEvents.id WHERE \(condition)", [.text(json)])
            .first.map(Self.totals) ?? CostTotals()
        let runs = try tx.query("""
        SELECT r.startedAt AS s, r.endedAt AS e FROM runs r JOIN executions x ON x.id = r.execution WHERE x.item IN (SELECT value FROM json_each(?))
        """, [.text(json)])
        var said = totals
        said.unseen = try tx.query("""
        SELECT count(*) AS n FROM costRuns c JOIN runs r ON r.id = c.run JOIN executions x ON x.id = r.execution
        WHERE c.state = 'waiting' AND x.item IN (SELECT value FROM json_each(?))
        """, [.text(json)]).first?["n"]?.int ?? 0
        let seconds = runs.reduce(0.0) { sum, row in
            guard let start = row["s"]?.text.flatMap(EngineRowCodec.date) else { return sum }
            // A clock that went back is no time, never a negative one.
            return sum + max(0, (row["e"]?.text.flatMap(EngineRowCodec.date) ?? now).timeIntervalSince(start))
        }
        return ItemCost(items: items.count, runs: runs.count, seconds: Int(seconds.rounded()), totals: said)
    }
}
