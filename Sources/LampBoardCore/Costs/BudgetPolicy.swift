// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/budgets.ts, budget-exposure.ts and budget-reservations.ts at
// dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: tokens, dollars owed,
// what a plan is worth or the share of an account's window in place of cents, so
// that a cap counts on a subscription; the person's week and month; the hold is
// read from the cap and never stored (D258). See Ported/PAPERCLIP.md.
import Foundation

/// Whose spending a cap is over.
public struct BudgetScope: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case machine, account, project, role }
    public var kind: Kind
    public var project: String
    public var role: String
    public var account: String

    public static let machine = BudgetScope(kind: .machine)
    public static func account(_ a: String) -> BudgetScope { BudgetScope(kind: .account, account: a) }
    public static func project(_ p: String) -> BudgetScope { BudgetScope(kind: .project, project: p) }
    public static func role(_ p: String, _ r: String) -> BudgetScope { BudgetScope(kind: .role, project: p, role: r) }

    public init(kind: Kind, project: String = "", role: String = "", account: String = "") {
        self.kind = kind; self.project = project; self.role = role; self.account = account
    }

    /// `machine`, `account:claude:default`, `project:shop`, `role:shop/ceo`.
    public init?(_ text: String) {
        if text == "machine" { self = .machine; return }
        guard let mark = text.firstIndex(of: ":"), let kind = Kind(rawValue: String(text[..<mark])) else { return nil }
        let name = String(text[text.index(after: mark)...])
        guard !name.isEmpty else { return nil }
        switch kind {
        case .machine: return nil
        case .account: self = .account(name)
        case .project: self = .project(name)
        case .role:
            // A project's name may have a slash; a role's has none.
            guard let slash = name.lastIndex(of: "/") else { return nil }
            let project = String(name[..<slash]), role = String(name[name.index(after: slash)...])
            guard !project.isEmpty, !role.isEmpty else { return nil }
            self = .role(project, role)
        }
    }

    public var id: String {
        switch kind {
        case .machine: return "machine"
        case .account: return "account:\(account)"
        case .project: return "project:\(project)"
        case .role: return "role:\(project)/\(role)"
        }
    }

    public var words: String {
        switch kind {
        case .machine: return "this machine"
        case .account: return "the account \(account)"
        case .project: return "the project \(project)"
        case .role: return "\(project)/\(role)"
        }
    }

    /// Whether work of this account, project and role is under it.
    public func covers(_ work: BudgetWork) -> Bool {
        switch kind {
        case .machine: return true
        case .account: return account == work.account
        case .project: return project == work.project
        case .role: return project == work.project && role == work.role
        }
    }
}

/// Whose a piece of work is, for the caps over it.
public struct BudgetWork: Codable, Sendable, Equatable {
    public var project: String?
    public var role: String?
    public var account: String
    public init(project: String?, role: String?, account: String) { self.project = project; self.role = role; self.account = account }
}

public struct BudgetPolicy: Codable, Sendable, Equatable {
    public enum Metric: String, Codable, Sendable, CaseIterable {
        /// Input, cache written and output together; the cache read apart (D423).
        case tokens
        /// Millionths of a dollar somebody is owed; what a plan includes is not in it.
        case owed
        /// Millionths of a dollar at the list price, a plan's too.
        case worth
        /// Percent of the account's window, as read from the account.
        case percent
    }

    /// What usage with no price does to a cap in dollars.
    public enum Unpriced: String, Codable, Sendable { case block, allow }

    public var id: String
    public var scope: BudgetScope
    public var metric: Metric
    public var window: CostWindow
    /// The person's, when they set it: their week begins there.
    public var zone: String
    /// In the metric's unit; zero is off.
    public var amount: Int
    public var warnPercent: Int
    public var hardStop: Bool
    public var notify: Bool
    public var unpriced: Unpriced
    /// Held for each run before it starts, when it says no budget of its own.
    public var reservation: Int
    public var isActive: Bool
    /// Moves at every change of the policy: a stop asked for an older one is not delivered.
    public var enforcement: Int
    /// The role or project it was over is gone: kept to be read, over nothing.
    public var closed: Bool

    public init(id: String, scope: BudgetScope, metric: Metric, window: CostWindow, zone: String, amount: Int, warnPercent: Int = 80, hardStop: Bool = true,
                notify: Bool = true, unpriced: Unpriced = .block, reservation: Int = 0, isActive: Bool = true, enforcement: Int = 1, closed: Bool = false) {
        self.id = id; self.scope = scope; self.metric = metric; self.window = window; self.zone = zone; self.amount = amount
        self.warnPercent = warnPercent; self.hardStop = hardStop; self.notify = notify; self.unpriced = unpriced
        self.reservation = reservation; self.isActive = isActive; self.enforcement = enforcement; self.closed = closed
    }

    public var timeZone: TimeZone { TimeZone(identifier: zone) ?? TimeZone(secondsFromGMT: 0)! }
    public var warnAt: Int { (amount * warnPercent + 99) / 100 }
    var counts: Bool { isActive && !closed && amount > 0 }

    /// Why a policy is refused, or nil.
    public var problem: String? {
        if amount < 0 { return "an amount is zero or more; zero is off" }
        if amount > 1_000_000_000_000_000 { return "an amount that large is no cap" }
        if !(1...100).contains(warnPercent) { return "the warning is at 1 to 100 percent" }
        if reservation < 0 { return "a reservation is zero or more" }
        if TimeZone(identifier: zone) == nil { return "\(zone) is no time zone" }
        if metric == .percent {
            guard scope.kind == .account, window == .fiveHours || window == .sevenDays else { return "a percent is of an account's window: 5h or 7d" }
            if amount > 100 { return "a percent is at most 100" }
        } else if window == .day {
            return "a cap is over 5h, 7d, week, month or lifetime"
        }
        return nil
    }

    public func said(_ n: Int) -> String {
        switch metric {
        case .tokens: return "\(n) tokens"
        case .owed, .worth: return CostTotals.dollars(n) + (metric == .worth ? " at the list price" : "")
        case .percent: return "\(n)%"
        }
    }

    public var words: String {
        metric == .percent ? "\(amount)% of \(scope.words)'s \(window == .fiveHours ? "five-hour window" : "week")" : "\(said(amount)) over \(window.words), for \(scope.words)"
    }
}

/// What a cap sees now.
public struct BudgetObserved: Codable, Sendable, Equatable {
    /// What the ledger has in the window.
    public var ledger: Int
    /// What the runs that go on have spent and no event says yet.
    public var live: Int
    /// For each run that goes on, the larger of what is held for it and what it spent.
    public var held: Int
    /// Events with no price, for a cap in dollars.
    public var unpriced: Int
    /// Runs nothing is known of: shown, and they gate nothing.
    public var uncounted: Int
    /// Runs that go on and whose price is not known: a cap in dollars does not see them.
    public var liveUnpriced: Int
    /// False when the account's window could not be read: no figure is made up.
    public var known: Bool
    /// A role's test runs in the window, said beside its cap and never counted under it (J6).
    public var apart: Int
    public var windowStart: Date
    public var windowEnd: Date

    public init(ledger: Int, live: Int = 0, held: Int = 0, unpriced: Int = 0, uncounted: Int = 0, liveUnpriced: Int = 0, known: Bool = true, apart: Int = 0, windowStart: Date, windowEnd: Date) {
        self.ledger = ledger; self.live = live; self.held = held; self.unpriced = unpriced; self.uncounted = uncounted; self.liveUnpriced = liveUnpriced
        self.known = known; self.apart = apart; self.windowStart = windowStart; self.windowEnd = windowEnd
    }

    public var total: Int { ledger + live }

    enum CodingKeys: String, CodingKey { case ledger, live, held, unpriced, uncounted, liveUnpriced, known, apart, windowStart, windowEnd }

    /// What is not known is null, never a zero.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(known ? ledger : nil, forKey: .ledger)
        try c.encode(known && !(live == 0 && liveUnpriced > 0) ? live : nil, forKey: .live)
        try c.encode(held, forKey: .held)
        try c.encode(unpriced, forKey: .unpriced)
        try c.encode(uncounted, forKey: .uncounted)
        try c.encode(liveUnpriced, forKey: .liveUnpriced)
        try c.encode(known, forKey: .known)
        try c.encode(apart, forKey: .apart)
        try c.encode(windowStart, forKey: .windowStart)
        try c.encode(windowEnd, forKey: .windowEnd)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func n(_ key: CodingKeys) throws -> Int { try c.decodeIfPresent(Int.self, forKey: key) ?? 0 }
        self.init(ledger: try n(.ledger), live: try n(.live), held: try n(.held), unpriced: try n(.unpriced), uncounted: try n(.uncounted),
                  liveUnpriced: try n(.liveUnpriced), known: try c.decode(Bool.self, forKey: .known), apart: try n(.apart),
                  windowStart: try c.decode(Date.self, forKey: .windowStart), windowEnd: try c.decode(Date.self, forKey: .windowEnd))
    }
}

extension BudgetPolicy {
    /// On a role's cap, what it does not count (J6): the role's test runs are the system's, held
    /// under its project's and its account's caps; with what they took, so the role's page,
    /// which counts them, and its cap say one figure, explained.
    public func apartWords(_ o: BudgetObserved) -> String? {
        guard scope.kind == .role else { return nil }
        let took = o.apart > 0 ? ", \(said(o.apart)) in this window," : ""
        return "Its test runs\(took) are not counted against this cap: they count under its project's and its account's."
    }

    // theirs: server/src/services/budgets.ts#unpricedUsageBlocks at dadbc495
    public func unpricedBlocks(_ o: BudgetObserved) -> Bool { (metric == .owed || metric == .worth) && unpriced == .block && o.unpriced > 0 }

    /// Only this opens an incident, holds a scope or stops what runs.
    // theirs: server/src/services/budgets.ts#hardStopReached at dadbc495
    public func reached(_ o: BudgetObserved) -> Bool {
        guard counts, hardStop, o.known else { return false }
        return o.total >= amount || unpricedBlocks(o)
    }

    /// In the warning: at the mark, and not yet at the cap.
    public func warns(_ o: BudgetObserved) -> Bool {
        counts && notify && o.known && o.total >= warnAt && (!hardStop || o.total < amount) && !reached(o)
    }

    /// Why new work is refused; nil when it may start.
    /// - Parameters:
    ///   - reserve: what would be held for it.
    ///   - admitted: it goes on with what was already admitted: another's hold does not refuse it.
    // theirs: server/src/services/budget-reservations.ts#reserveRunBudget at dadbc495
    public func refusal(_ o: BudgetObserved, reserve: Int = 0, admitted: Bool = false) -> String? {
        guard counts, hardStop, o.known else { return nil }
        if unpricedBlocks(o), o.total < amount { return "\(scope.words) has usage with no price, and its cap of \(said(amount)) stops at it" }
        if reached(o) { return "\(scope.words) reached its cap: \(said(o.total)) of \(said(amount)) over \(window.words)" }
        guard !admitted, metric != .percent else { return nil }
        let full = o.ledger + o.held + reserve
        guard full > amount || (reserve == 0 && full >= amount) else { return nil }
        if o.ledger + reserve > amount { return "it may spend \(said(reserve)), and \(said(amount - o.ledger)) is left of \(scope.words)'s cap of \(said(amount))" }
        return "what is left of \(scope.words)'s cap (\(said(amount))) is held by runs that go on"
    }

    /// The amount offered for a raise: half as much again, and past what was spent.
    public func suggested(_ o: BudgetObserved) -> Int {
        if metric == .percent { return min(100, max(amount, o.total) + 10) }
        let raw = max(amount + amount / 2, o.total + o.total / 4, o.total + 1)
        var step = 1
        while raw / step >= 100 { step *= 10 }
        return (raw + step - 1) / step * step
    }
}

public struct BudgetIncident: Codable, Sendable, Equatable {
    public enum Threshold: String, Codable, Sendable { case soft, hard }
    public enum State: String, Codable, Sendable { case open, resolved, dismissed }
    public var id: String
    public var policy: String
    public var threshold: Threshold
    public var state: State
    public var amountLimit: Int
    public var observed: Int
    public var windowStart: Date
    /// Of a rolling window, how long a «keep paused» holds.
    public var windowEnd: Date
    public var item: String?

    public init(id: String, policy: String, threshold: Threshold, state: State, amountLimit: Int, observed: Int, windowStart: Date, windowEnd: Date, item: String? = nil) {
        self.id = id; self.policy = policy; self.threshold = threshold; self.state = state; self.amountLimit = amountLimit
        self.observed = observed; self.windowStart = windowStart; self.windowEnd = windowEnd; self.item = item
    }

    public enum Action: Equatable, Sendable {
        case open(Threshold)
        case resolve(String)
    }

    /// What is to be done of a policy's incidents, seeing what it sees now.
    // theirs: server/src/services/budgets.ts#evaluateAffectedScopes at dadbc495
    public static func plan(_ policy: BudgetPolicy, _ o: BudgetObserved, incidents: [BudgetIncident], now: Date) -> [Action] {
        let reached = policy.reached(o), warns = policy.warns(o)
        var out: [Action] = []
        func mine(_ threshold: Threshold) -> [BudgetIncident] { incidents.filter { $0.policy == policy.id && $0.threshold == threshold } }
        func sameWindow(_ i: BudgetIncident) -> Bool { policy.window.rolls ? i.windowEnd > now : i.windowStart == o.windowStart }
        // Unknown is neither above nor below: nothing is opened and nothing is closed,
        // unless the cap is over nothing any more.
        guard o.known || !policy.counts else { return [] }
        for (threshold, wanted) in [(Threshold.soft, warns), (.hard, reached)] {
            var standing = false
            for incident in mine(threshold) {
                let here = sameWindow(incident) || policy.window.rolls
                switch incident.state {
                case .open:
                    if wanted, here, !standing { standing = true } else { out.append(.resolve(incident.id)) }
                case .dismissed:
                    if sameWindow(incident), incident.amountLimit == policy.amount { standing = true }
                case .resolved: break
                }
            }
            if threshold == .soft, wanted, !standing {
                // Once a window: one that closed by itself is not said again.
                standing = mine(.soft).contains { $0.state == .resolved && sameWindow($0) && $0.amountLimit == policy.amount }
            }
            if wanted, !standing { out.append(.open(threshold)) }
        }
        return out
    }
}
