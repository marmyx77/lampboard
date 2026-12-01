import Foundation
import LampBoardCore

/// The caps in the store: what each is, what it sees, what was done about it.
/// Inside one transaction. `set`, `raise` and `keep` are the person's: the verb and
/// the desk refuse an agent before they come here (`PersonOnly`, a fence: D258).
public struct BudgetBook {
    let tx: StoreTransaction
    /// An account's window as it was read; nil when it was not.
    public typealias Windows = (_ account: String, _ window: CostWindow) -> (percent: Int, resetsAt: Date?)?
    let windows: Windows

    public init(_ tx: StoreTransaction, windows: @escaping Windows = { _, _ in nil }) {
        self.tx = tx
        self.windows = windows
    }

    var at: String { EngineRowCodec.stamp(tx.at) }

    // MARK: policies

    static func policy(_ row: [String: SQLValue]) -> BudgetPolicy? {
        guard let id = row["id"]?.text, let scope = row["scope"]?.text.flatMap(BudgetScope.init), let metric = row["metric"]?.text.flatMap(BudgetPolicy.Metric.init),
              let window = row["window"]?.text.flatMap(CostWindow.init), let zone = row["zone"]?.text, let amount = row["amount"]?.int else { return nil }
        return BudgetPolicy(id: id, scope: scope, metric: metric, window: window, zone: zone, amount: amount, warnPercent: row["warnPercent"]?.int ?? 80,
                            hardStop: row["hardStop"]?.int == 1, notify: row["notify"]?.int == 1,
                            unpriced: row["unpriced"]?.text.flatMap(BudgetPolicy.Unpriced.init) ?? .block, reservation: row["reservation"]?.int ?? 0,
                            isActive: row["isActive"]?.int == 1, enforcement: row["enforcement"]?.int ?? 1, closed: row["closed"]?.int == 1)
    }

    public func policies() throws -> [BudgetPolicy] { try tx.query("SELECT * FROM budgetPolicies ORDER BY scope, metric, window").compactMap(Self.policy) }
    public func policy(_ id: String) throws -> BudgetPolicy? { try tx.query("SELECT * FROM budgetPolicies WHERE id = ?", [.text(id)]).first.flatMap(Self.policy) }

    /// The caps over a piece of work, the widest first.
    public func policies(over work: BudgetWork) throws -> [BudgetPolicy] {
        let order = BudgetScope.Kind.allCases
        return try policies().filter { $0.scope.covers(work) && !$0.closed }
            .sorted { (order.firstIndex(of: $0.scope.kind) ?? 0, $0.id) < (order.firstIndex(of: $1.scope.kind) ?? 0, $1.id) }
    }

    /// What the person asks of a cap; nil leaves it as it is.
    public struct Change: Equatable, Sendable {
        public var amount: Int?
        public var warnPercent: Int?
        public var hardStop: Bool?
        public var notify: Bool?
        public var unpriced: BudgetPolicy.Unpriced?
        public var reservation: Int?
        public var isActive: Bool?
        /// Of a cap that is there, where its week and month begin from now on.
        public var zone: String?
        public init(amount: Int? = nil, warnPercent: Int? = nil, hardStop: Bool? = nil, notify: Bool? = nil, unpriced: BudgetPolicy.Unpriced? = nil,
                    reservation: Int? = nil, isActive: Bool? = nil, zone: String? = nil) {
            self.amount = amount; self.warnPercent = warnPercent; self.hardStop = hardStop; self.notify = notify
            self.unpriced = unpriced; self.reservation = reservation; self.isActive = isActive; self.zone = zone
        }
    }

    public struct Refusal: Error, Equatable, CustomStringConvertible {
        public var description: String
        public init(_ description: String) { self.description = description }
    }

    @discardableResult
    // theirs: server/src/services/budgets.ts#upsertPolicy at dadbc495
    public func set(_ scope: BudgetScope, _ metric: BudgetPolicy.Metric, _ window: CostWindow, zone: String, _ change: Change, by: String) throws -> BudgetPolicy {
        let known = try tx.query("SELECT * FROM budgetPolicies WHERE scope = ? AND metric = ? AND window = ?",
                                 [.text(scope.id), .text(metric.rawValue), .text(window.rawValue)]).first.flatMap(Self.policy)
        guard known != nil || change.amount != nil else { throw Refusal("a new cap needs its amount") }
        if known?.closed == true { throw Refusal("\(scope.words) is gone: its cap is kept only to be read") }
        let amount = change.amount ?? known?.amount ?? 0
        // Zero is off. An amount put on one saved as zero turns it on; one turned off by hand stays off.
        let on = amount > 0 && (change.isActive ?? (known?.amount == 0 ? true : known?.isActive) ?? true)
        var policy = known ?? BudgetPolicy(id: "\(scope.id)|\(metric.rawValue)|\(window.rawValue)", scope: scope, metric: metric, window: window, zone: zone, amount: amount)
        policy.amount = amount
        policy.warnPercent = change.warnPercent ?? policy.warnPercent
        policy.hardStop = change.hardStop ?? policy.hardStop
        policy.notify = change.notify ?? policy.notify
        policy.unpriced = change.unpriced ?? policy.unpriced
        policy.reservation = change.reservation ?? policy.reservation
        policy.zone = change.zone ?? policy.zone
        policy.isActive = on
        policy.enforcement = (known?.enforcement ?? 0) + 1
        if let problem = policy.problem { throw Refusal(problem) }
        try write(policy, by: by)
        try log("set", policy, by: by, ["amount": "\(amount)", "active": "\(on)"])
        // Put past what was spent, or off, by the person: what it stopped goes on, as after a raise.
        if !policy.reached(try observe(policy)) {
            for asked in try incidents(policy.id) where asked.threshold == .hard && asked.state != .resolved
                && (policy.amount > asked.amountLimit || !on || !policy.hardStop || (known?.unpriced == .block && policy.unpriced == .allow)) {
                try claim(asked, by: by)
                try close(asked, .resolved, by: by, note: on ? "set to \(policy.said(amount))" : "the cap is off")
            }
        }
        try evaluate([policy])
        return policy
    }

    private func write(_ p: BudgetPolicy, by: String) throws {
        func flag(_ on: Bool) -> SQLValue { .int(on ? 1 : 0) }
        try tx.query("""
        INSERT INTO budgetPolicies (id, scope, metric, window, zone, amount, warnPercent, hardStop, notify, unpriced, reservation, isActive, enforcement, closed, updatedBy, createdAt, updatedAt)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT (id) DO UPDATE SET amount = excluded.amount, zone = excluded.zone, warnPercent = excluded.warnPercent, hardStop = excluded.hardStop, notify = excluded.notify,
            unpriced = excluded.unpriced, reservation = excluded.reservation, isActive = excluded.isActive, enforcement = excluded.enforcement,
            closed = excluded.closed, updatedBy = excluded.updatedBy, updatedAt = excluded.updatedAt
        """, [.text(p.id), .text(p.scope.id), .text(p.metric.rawValue), .text(p.window.rawValue), .text(p.zone), .int(Int64(p.amount)), .int(Int64(p.warnPercent)),
              flag(p.hardStop), flag(p.notify), .text(p.unpriced.rawValue), .int(Int64(p.reservation)), flag(p.isActive), .int(Int64(p.enforcement)), flag(p.closed),
              .text(by), .text(at), .text(at)])
        // The runs that go on look again at their next line, not at their next half second.
        let paths = tx.paths
        tx.afterCommit { BudgetSignal.touch(paths) }
    }

    /// A role or a project that is gone (T-B18): its caps are over nothing, and stay to be read.
    public func close(_ scope: BudgetScope, by: String) throws {
        for var policy in try policies() where !policy.closed && (policy.scope == scope || (scope.kind == .project && policy.scope.project == scope.project)) {
            policy.closed = true
            policy.enforcement += 1
            try write(policy, by: by)
            try log("closed", policy, by: by, [:])
            for incident in try incidents(policy.id) where incident.state != .resolved { try close(incident, .resolved, by: by, note: "\(policy.scope.words) is gone") }
            try tellRole(policy.scope)
        }
        // What its caps had stopped ends with it: under the same name, hired again, it is another's.
        if scope.kind == .role || scope.kind == .project { try gone(scope) }
    }

    /// A role of the same name began its life: its caps may be set again, and are off until
    /// the person sets them. What the one before spent in the window is still counted.
    public func reopen(_ scope: BudgetScope, by: String) throws {
        for var policy in try policies() where policy.closed && policy.scope == scope {
            policy.closed = false
            policy.amount = 0
            policy.isActive = false
            policy.enforcement += 1
            try write(policy, by: by)
            try log("reopened", policy, by: by, [:])
        }
    }

    func log(_ action: String, _ policy: BudgetPolicy, by: String, _ details: [String: String]) throws {
        let text = String(decoding: try RunCosts.encoder.encode(details), as: UTF8.self)
        try tx.query("INSERT INTO budgetLog (at, by, action, policy, details) VALUES (?, ?, ?, ?, ?)", [.text(at), .text(by), .text(action), .text(policy.id), .text(text)])
    }

    // MARK: incidents

    static func incident(_ row: [String: SQLValue]) -> BudgetIncident? {
        guard let id = row["id"]?.text, let policy = row["policy"]?.text, let threshold = row["threshold"]?.text.flatMap(BudgetIncident.Threshold.init),
              let state = row["state"]?.text.flatMap(BudgetIncident.State.init), let limit = row["amountLimit"]?.int, let observed = row["observed"]?.int,
              let start = row["windowStart"]?.text.flatMap(EngineRowCodec.date), let end = row["windowEnd"]?.text.flatMap(EngineRowCodec.date) else { return nil }
        return BudgetIncident(id: id, policy: policy, threshold: threshold, state: state, amountLimit: limit, observed: observed, windowStart: start, windowEnd: end, item: row["item"]?.text)
    }

    public func incidents(_ policy: String? = nil, open: Bool = false) throws -> [BudgetIncident] {
        var parts: [String] = [], values: [SQLValue] = []
        if let policy { parts.append("policy = ?"); values.append(.text(policy)) }
        if open { parts.append("state = 'open'") }
        return try tx.query("SELECT * FROM budgetIncidents" + (parts.isEmpty ? "" : " WHERE " + parts.joined(separator: " AND ")) + " ORDER BY createdAt, rowid", values).compactMap(Self.incident)
    }

    public func incident(_ id: String) throws -> BudgetIncident? { try tx.query("SELECT * FROM budgetIncidents WHERE id = ?", [.text(id)]).first.flatMap(Self.incident) }

    static let reservePrefix = "reserve:"

    /// What the run a short card holds may spend, when it is one (G7).
    func reserved(_ incident: BudgetIncident) throws -> Int? {
        guard let note = try tx.query("SELECT note FROM budgetIncidents WHERE id = ?", [.text(incident.id)]).first?["note"]?.text, note.hasPrefix(Self.reservePrefix) else { return nil }
        return Int(note.dropFirst(Self.reservePrefix.count))
    }

    func close(_ incident: BudgetIncident, _ state: BudgetIncident.State, by: String, note: String) throws {
        try tx.query("UPDATE budgetIncidents SET state = ?, resolvedBy = ?, note = ?, resolvedAt = ? WHERE id = ? AND state != 'resolved'",
                     [.text(state.rawValue), .text(by), .text(note), .text(at), .text(incident.id)])
        // Its item goes with it: a cap that holds nothing leaves no card.
        if incident.state == .open, let item = incident.item { try tx.post(RegistroEvent(at: tx.at, .closed(item: item, reason: .recovered, by: "lampd"))) }
    }

    // MARK: evaluating

    /// Looks at these caps: opens and closes their incidents, asks for the stops.
    /// Twice is as once.
    // theirs: server/src/services/budgets.ts#evaluateAffectedScopes at dadbc495
    public func evaluate(_ policies: [BudgetPolicy]) throws {
        for policy in policies {
            let observed = try observe(policy)
            let before = try incidents(policy.id)
            for action in BudgetIncident.plan(policy, observed, incidents: before, now: tx.at) {
                switch action {
                case .resolve(let id):
                    guard let incident = before.first(where: { $0.id == id }) else { continue }
                    // A held-room card stays while the room is held; given back, what it stopped goes on.
                    if incident.threshold == .hard, incident.observed < incident.amountLimit {
                        let now = try observe(policy)
                        if now.ledger + now.held >= policy.amount { continue }
                        // One that holds a run whose share does not fit stays while it does not.
                        if let reserve = try reserved(incident), now.ledger + now.held + reserve > policy.amount { continue }
                        try claim(incident, by: "lampd")
                    }
                    try close(incident, .resolved, by: "lampd", note: "the cap holds it no more")
                    try log("\(incident.threshold.rawValue)_resolved", policy, by: "lampd", ["incident": id])
                case .open(let threshold):
                    try open(threshold, policy, observed)
                }
            }
            if policy.reached(observed), let incident = try incidents(policy.id).last(where: { $0.threshold == .hard && $0.state != .resolved }) {
                try askStops(policy, incident: incident)
            }
        }
        for scope in Set(policies.map(\.scope)) { try tellRole(scope) }
    }

    private func isSpent(_ scope: BudgetScope) throws -> Bool { try policies().contains { try $0.scope == scope && $0.reached(observe($0)) } }

    /// A role whose life begins under a cap already spent: told of that, and of nothing else.
    func tellSpent(_ scope: BudgetScope) throws { if try isSpent(scope) { try tellRole(scope) } }

    /// The role's own keeper is told (T-L02), in this transaction: it pauses and
    /// stands again by it. Only of a cap over the role itself, and only of this
    /// hold: the person's are not looked at.
    private func tellRole(_ scope: BudgetScope) throws {
        guard scope.kind == .role else { return }
        let spent = try isSpent(scope)
        try RoleGate.budget(spent, project: scope.project, role: scope.role, in: tx)
    }

    func open(_ threshold: BudgetIncident.Threshold, _ policy: BudgetPolicy, _ observed: BudgetObserved, reserve: Int = 0) throws {
        let id = "budget-\(UUID().uuidString.lowercased())"
        let item = BudgetItems.item(id: id, threshold: threshold, policy: policy, observed: observed, reserve: reserve, at: tx.at)
        // A rolling window has no end of its own: what is said of it holds for as long as it is.
        let end = policy.window.rolls && policy.metric != .percent ? tx.at.addingTimeInterval(tx.at.timeIntervalSince(observed.windowStart)) : observed.windowEnd
        try tx.query("""
        INSERT INTO budgetIncidents (id, policy, threshold, state, amountLimit, observed, windowStart, windowEnd, item, card, createdAt) VALUES (?, ?, ?, 'open', ?, ?, ?, ?, ?, ?, ?)
        """, [.text(id), .text(policy.id), .text(threshold.rawValue), .int(Int64(policy.amount)), .int(Int64(observed.total)),
              .text(EngineRowCodec.stamp(observed.windowStart)), .text(EngineRowCodec.stamp(end)), item.map { .text($0.id) } ?? .null,
              try item.map { .text(try BudgetItems.card($0)) } ?? .null, .text(at)])
        if let item { try tx.post(RegistroEvent(at: tx.at, .created(item))) }
        // What the run that it holds may spend: the card stays while that does not fit (G7).
        if reserve > 0 { try tx.query("UPDATE budgetIncidents SET note = ? WHERE id = ?", [.text("\(Self.reservePrefix)\(reserve)"), .text(id)]) }
        try log("\(threshold.rawValue)_threshold_crossed", policy, by: "lampd", ["incident": id, "observed": "\(observed.total)", "limit": "\(policy.amount)"])
    }

    /// Every cap there is: the round's own look, and the windows that ended.
    public func evaluateAll() throws { try evaluate(policies()) }

    public func evaluate(over work: BudgetWork) throws { try evaluate(policies(over: work)) }

    // MARK: the hold (T-L02's seam)

    /// Whether a cap holds a role now, and which. Read from the caps, stored
    /// nowhere: a raise lifts it by itself, and lifts nothing else.
    public func hold(_ work: BudgetWork) throws -> (policy: BudgetPolicy, reason: String)? {
        for policy in try policies(over: work) {
            let observed = try observe(policy)
            if policy.reached(observed), let why = policy.refusal(observed) { return (policy, why) }
        }
        return nil
    }

    // MARK: the person's words

    /// Whether the role a cap is over ended.
    private func isOver(_ scope: BudgetScope) throws -> Bool {
        guard scope.kind == .role, let role = try tx.get(Engine.Role.self, "\(scope.project)/\(scope.role)") else { return false }
        return role.state.isTerminal || role.state == .terminating || role.state == .cleaningUp
    }

    /// Raises a cap past what was spent and lets go on what it stopped, once.
    @discardableResult
    // theirs: server/src/services/budgets.ts#resolveIncident at dadbc495
    public func raise(_ incident: BudgetIncident, to amount: Int, by: String, note: String? = nil) throws -> BudgetPolicy {
        guard var policy = try policy(incident.policy) else { throw Refusal("the cap is not there") }
        if try policy.closed || isOver(policy.scope) { throw Refusal("\(policy.scope.words) is gone: there is nothing to go on with") }
        guard incident.threshold == .hard else { throw Refusal("a warning holds nothing: there is nothing to raise") }
        let observed = try observe(policy)
        if policy.unpricedBlocks(observed) { throw Refusal("price the usage that has none, or let the cap allow it, before it goes on") }
        guard observed.known else { throw Refusal("the account's window cannot be read now: nothing says the new cap is past it") }
        guard amount > observed.total else { throw Refusal("the new cap must be more than what was spent: \(policy.said(observed.total))") }
        policy.amount = amount
        policy.isActive = true
        policy.enforcement += 1
        if let problem = policy.problem { throw Refusal(problem) }
        try write(policy, by: by)
        for open in try incidents(policy.id, open: true) {
            try claim(open, by: by)
            try close(open, .resolved, by: by, note: note ?? "raised to \(policy.said(amount))")
        }
        // One kept stopped before, or whose window ended: raised now, it goes on too.
        if incident.state != .open { try claim(incident, by: by) }
        if incident.state == .dismissed { try close(incident, .resolved, by: by, note: note ?? "raised to \(policy.said(amount))") }
        try log("raised", policy, by: by, ["incident": incident.id, "amount": "\(amount)", "observed": "\(observed.total)"])
        try evaluate([policy])
        return policy
    }

    /// Leaves it stopped: the same cap in the same window does not ask again.
    // theirs: server/src/services/budgets.ts#resolveIncident at dadbc495
    public func keep(_ incident: BudgetIncident, by: String, note: String? = nil) throws {
        guard incident.state == .open else { throw Refusal("it was decided already") }
        guard let policy = try policy(incident.policy) else { throw Refusal("the cap is not there") }
        try close(incident, .dismissed, by: by, note: note ?? "kept paused")
        try stay(policy, incident)
        try log("kept_paused", policy, by: by, ["incident": incident.id])
    }
}
