import Foundation

/// What the Usage page asks a machine (D293): its caps, what was spent and on what,
/// its accounts, what could not be counted; and the person's words on a cap, a fee, a
/// count. On the Mac link as `MacToNode.spend`, answered with the same id.
public struct SpendAsk: Codable, Equatable, Sendable {

    public enum Verb: String, Codable, Sendable, CaseIterable {
        case caps, usage, split, accounts, gaps
        /// A cap set, changed, turned off with zero; raised and gone on; kept.
        case set, raise, keep
        case fee
        case countAgain = "count_again"
        /// A LampMaster round's cost, from the Mac where it ran (T-K16).
        case lampmaster

        public var isRead: Bool { [.caps, .usage, .split, .accounts, .gaps].contains(self) }
    }

    public var id: String
    public var verb: Verb
    /// `5h`, `24h`, `7d`, `week`, `month`, `all`; or two days.
    public var period: String?
    public var from: String?
    public var to: String?
    public var by: CostGrouping?
    public var project: String?
    public var role: String?
    public var account: String?
    /// The person's zone: their days, their week.
    public var zone: String?
    /// The words of `lampd budget set`, by name.
    public var cap: [String: String]?
    public var incident: String?
    public var amount: String?
    public var revision: Int?
    /// What a LampMaster round on the Mac took (`lampmaster`).
    public var receipt: LampMasterReceipt?

    public init(id: String = UUID().uuidString, _ verb: Verb, period: String? = nil, from: String? = nil, to: String? = nil, by: CostGrouping? = nil,
                project: String? = nil, role: String? = nil, account: String? = nil, zone: String? = nil, cap: [String: String]? = nil,
                incident: String? = nil, amount: String? = nil, revision: Int? = nil, receipt: LampMasterReceipt? = nil) {
        self.id = id; self.verb = verb; self.period = period; self.from = from; self.to = to; self.by = by; self.project = project; self.role = role
        self.account = account; self.zone = zone; self.cap = cap; self.incident = incident; self.amount = amount; self.revision = revision; self.receipt = receipt
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id, verb, period, from, to, by, project, role, account, zone, cap, incident, amount, revision, receipt
    }

    public init(from decoder: Decoder) throws {
        try StrictKeys.check(decoder, Set(CodingKeys.allCases.map(\.rawValue)), "a usage page's ask")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func text(_ key: CodingKeys) throws -> String? { try c.decodeIfPresent(String.self, forKey: key) }
        self.init(id: try c.decode(String.self, forKey: .id), try c.decode(Verb.self, forKey: .verb), period: try text(.period), from: try text(.from), to: try text(.to),
                  by: try c.decodeIfPresent(CostGrouping.self, forKey: .by), project: try text(.project), role: try text(.role), account: try text(.account),
                  zone: try text(.zone), cap: try c.decodeIfPresent([String: String].self, forKey: .cap), incident: try text(.incident), amount: try text(.amount),
                  revision: try c.decodeIfPresent(Int.self, forKey: .revision), receipt: try c.decodeIfPresent(LampMasterReceipt.self, forKey: .receipt))
    }

    /// What of a cap may be said.
    public static let capFields: Set<String> = ["scope", "metric", "window", "amount", "warn", "hard", "notify", "unpriced", "active"]

    public var problem: String? {
        if id.isEmpty || id.count > 64 { return "an ask has an id" }
        if let zone, TimeZone(identifier: zone) == nil { return "\(zone) is no time zone" }
        switch verb {
        case .set:
            guard let cap, cap["scope"].flatMap(BudgetScope.init) != nil else { return "a cap is over a role, a project, an account or the machine" }
            if let odd = cap.keys.sorted().first(where: { !Self.capFields.contains($0) }) { return "a cap does not know \(odd)" }
        case .lampmaster:
            guard let receipt, receipt.problem == nil else { return receipt?.problem ?? "a LampMaster round says what it took" }
        case .raise:
            if (incident ?? "").isEmpty { return "which cap" }
            if (amount ?? "").isEmpty { return "how much" }
        case .keep: if (incident ?? "").isEmpty { return "which cap" }
        case .fee: if (account ?? "").isEmpty || (amount ?? "").isEmpty { return "which account, and how much" }
        case .caps, .usage, .split, .accounts, .gaps, .countAgain: break
        }
        return nil
    }
}

public struct SpendAnswer: Codable, Equatable, Sendable {
    public var id: String
    public var ok: Bool
    public var words: String?
    public var caps: SpendCaps?
    public var usage: SpendUsage?
    public var split: [CostReport.Row]?
    public var accounts: [SpendAccount]?
    public var gaps: CostQuality?

    public init(id: String, ok: Bool, words: String? = nil) {
        self.id = id; self.ok = ok; self.words = words
    }
}

/// A machine's caps as they stand.
public struct SpendCaps: Codable, Equatable, Sendable {
    public struct Card: Codable, Equatable, Sendable, Identifiable {
        public var policy: BudgetPolicy
        public var observed: BudgetObserved
        /// `ok`, `warning`, `reached`, `off`, `closed`, `unknown`.
        public var state: String
        public var suggested: Int
        /// The question open for it, and whether the person said to keep it stopped.
        public var incident: String?
        public var kept: Bool
        public var keptUntil: Date?
        /// When its window was last told of, at the mark.
        public var warned: Bool
        /// What it stopped, by its title.
        public var stopped: [String]
        /// The role is paused by the person too: a raise leaves that.
        public var pausedByYou: Bool
        public var id: String { policy.id }

        public init(policy: BudgetPolicy, observed: BudgetObserved, state: String, suggested: Int, incident: String? = nil, kept: Bool = false, keptUntil: Date? = nil,
                    warned: Bool = false, stopped: [String] = [], pausedByYou: Bool = false) {
            self.policy = policy; self.observed = observed; self.state = state; self.suggested = suggested; self.incident = incident; self.kept = kept
            self.keptUntil = keptUntil; self.warned = warned; self.stopped = stopped; self.pausedByYou = pausedByYou
        }
    }

    public var at: Date
    public var cards: [Card]
    /// What a cap may be set over here: the projects and their roles, the accounts.
    public var scopes: [String]

    public init(at: Date, cards: [Card], scopes: [String] = []) { self.at = at; self.cards = cards; self.scopes = scopes }
}

/// What was spent in a span, split one way.
public struct SpendUsage: Codable, Equatable, Sendable {
    public struct Day: Codable, Equatable, Sendable {
        /// `2026-11-29`, the person's.
        public var day: String
        public var tokens: Int
        public init(day: String, tokens: Int) { self.day = day; self.tokens = tokens }
    }

    /// A task and everything under it, each once.
    public struct Task: Codable, Equatable, Sendable {
        public var item: String
        public var title: String
        public var cost: ItemCost
        public var parts: [Part]
        public struct Part: Codable, Equatable, Sendable {
            public var title: String
            public var tokens: Int
            public init(title: String, tokens: Int) { self.title = title; self.tokens = tokens }
        }
        public init(item: String, title: String, cost: ItemCost, parts: [Part] = []) { self.item = item; self.title = title; self.cost = cost; self.parts = parts }
    }

    public var at: Date
    public var report: CostReport
    public var runs: Int
    public var seconds: Int
    /// Runs on each line, by its key.
    public var runsBy: [String: Int]
    public var days: [Day]
    public var tasks: [Task]
    public var projects: [String]
    /// From which day the list of prices is.
    public var ratesOf: String?

    public init(at: Date, report: CostReport, runs: Int = 0, seconds: Int = 0, runsBy: [String: Int] = [:], days: [Day] = [], tasks: [Task] = [], projects: [String] = [], ratesOf: String? = nil) {
        self.at = at; self.report = report; self.runs = runs; self.seconds = seconds; self.runsBy = runsBy; self.days = days; self.tasks = tasks
        self.projects = projects; self.ratesOf = ratesOf
    }
}

/// An account as the person registered it, and what went through it this month.
public struct SpendAccount: Codable, Equatable, Sendable, Identifiable {
    public var account: String
    public var billing: Engine.BillingType?
    public var plan: String?
    public var currency: String
    public var monthlyMicro: Int?
    public var revision: Int
    public var closed: Bool
    public var totals: CostTotals
    public var id: String { account }

    public init(account: String, billing: Engine.BillingType? = nil, plan: String? = nil, currency: String = "USD", monthlyMicro: Int? = nil, revision: Int = 0, closed: Bool = false, totals: CostTotals = .init()) {
        self.account = account; self.billing = billing; self.plan = plan; self.currency = currency; self.monthlyMicro = monthlyMicro
        self.revision = revision; self.closed = closed; self.totals = totals
    }
}

/// What one LampMaster round on the Mac took (T-K16): the system's own cost, kept by lampd beside
/// every other, as Paperclip keeps its own calls apart (cost_events.usageKind).
public struct LampMasterReceipt: Codable, Equatable, Sendable {
    /// The round's own name: the same round said twice is counted once.
    public var round: String
    public var model: String
    public var input: Int
    public var output: Int
    /// What Claude Code said it cost, when it said.
    public var costUSD: Double?
    public var at: Date
    public init(round: String, model: String, input: Int, output: Int, costUSD: Double?, at: Date) {
        self.round = round; self.model = model; self.input = input; self.output = output; self.costUSD = costUSD; self.at = at
    }

    public var problem: String? {
        if round.isEmpty || round.count > 80 || model.isEmpty || model.count > 100 { return "a round has a name and a model" }
        if input < 0 || output < 0 || input + output > 50_000_000 { return "a round's tokens are not believable" }
        if let costUSD, !(0...10_000).contains(costUSD) { return "a round's cost is not believable" }
        return nil
    }
}
