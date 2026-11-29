import Foundation

/// What the Usage page says (approved mock 5): the caps' cards, what a raise and an
/// edit take, the periods, the lines of what was spent.
public enum SpendPage {

    public enum Tab: String, CaseIterable, Sendable {
        case overview, caps, accounts, gaps
        public var label: String {
            switch self {
            case .overview: return "Overview"
            case .caps: return "Caps"
            case .accounts: return "Accounts"
            case .gaps: return "Not counted"
            }
        }
    }

    public enum Period: String, CaseIterable, Sendable {
        case hours5 = "5h", day = "24h", days7 = "7d", month, all, custom
        public var label: String {
            switch self {
            case .hours5: return "5 h"
            case .day: return "24 h"
            case .days7: return "7 days"
            case .month: return "This month"
            case .all: return "All"
            case .custom: return "Custom"
            }
        }
    }

    public static let splits: [(by: CostGrouping, label: String)] = [(.role, "Role"), (.project, "Project"), (.model, "Model"), (.account, "Account"), (.item, "Task"), (.kind, "Kind")]

    // MARK: amounts

    /// «19 $», «4.10 $».
    public static func money(_ micro: Int) -> String {
        micro % 1_000_000 == 0 ? "\(micro / 1_000_000) $" : String(format: "%.2f $", Double(micro) / 1_000_000)
    }

    public static func amount(_ n: Int, _ metric: BudgetPolicy.Metric) -> String {
        switch metric {
        case .tokens: return TeamChange.tokens(n)
        case .owed, .worth: return money(n)
        case .percent: return "\(n)%"
        }
    }

    public static func unit(_ p: BudgetPolicy) -> String {
        switch p.metric {
        case .tokens: return " tokens"
        case .percent: return p.window == .fiveHours ? " of the 5 h limit" : " of the week's limit"
        case .worth: return " at the list price"
        case .owed: return ""
        }
    }

    public static func window(_ w: CostWindow) -> String {
        switch w {
        case .fiveHours: return "in 5 h"
        case .day: return "in 24 h"
        case .sevenDays: return "in 7 days"
        case .week: return "a week"
        case .month: return "a month"
        case .lifetime: return "for its whole life"
        }
    }

    /// What a person types for a cap: thousands of tokens, dollars, a percent. The engine's
    /// own words for it; nil for what is no amount.
    public static func typed(_ text: String, _ metric: BudgetPolicy.Metric) -> (value: Int, words: String)? {
        let t = text.trimmed.lowercased().replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: " ", with: "")
        switch metric {
        case .tokens:
            let scale: Double = t.hasSuffix("m") ? 1_000_000 : 1000
            let digits = t.hasSuffix("m") || t.hasSuffix("k") ? String(t.dropLast()) : t
            guard let n = Double(digits), n >= 0, n.isFinite, n * scale < 1e15 else { return nil }
            let whole = Int((n * scale).rounded())
            return (whole, String(whole))
        case .percent:
            guard let n = Int(t.hasSuffix("%") ? String(t.dropLast()) : t), (0...100).contains(n) else { return nil }
            return (n, String(n))
        case .owed, .worth:
            guard let n = Double(t.hasSuffix("$") ? String(t.dropLast()) : t), n >= 0, n.isFinite, n < 1e9 else { return nil }
            let cents = Int((n * 100).rounded())
            return (cents * 10_000, String(format: "%d.%02d", cents / 100, cents % 100))
        }
    }

    /// The same, the other way: what stands in the field.
    public static func field(_ n: Int, _ metric: BudgetPolicy.Metric) -> String {
        switch metric {
        case .tokens: return n % 1000 == 0 ? "\(n / 1000)" : String(format: "%.3f", Double(n) / 1000)
        case .percent: return "\(n)"
        case .owed, .worth: return n % 1_000_000 == 0 ? "\(n / 1_000_000)" : String(format: "%.2f", Double(n) / 1_000_000)
        }
    }

    // MARK: a cap's card

    public enum Look: String, Sendable { case plain, near, over, off }

    public struct Card: Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var kind: String
        public var look: Look
        public var tag: String
        public var tagLook: String
        public var spent: String
        public var of: String
        public var live: String?
        public var held: String?
        public var ends: String
        public var onlyTells: Bool
        /// Of the bar: what is spent, what is held or going, where it tells.
        public var fill: Double
        public var reserve: Double
        public var mark: Double
        public var isOff: Bool
        public var isGone: Bool
        public var asks: Bool
        public var isKept: Bool
        public var keptWords: String?
        /// What cannot be counted of it.
        public var blind: String?
    }

    public static func name(_ scope: BudgetScope) -> (name: String, kind: String) {
        switch scope.kind {
        case .machine: return ("this machine", "machine")
        case .account: return (account(scope.account), "account")
        case .project: return (scope.project, "project")
        case .role: return (scope.role, "role, \(scope.project)")
        }
    }

    /// «claude:default» is the account «default» of Claude.
    public static func account(_ raw: String) -> String { raw.hasPrefix("claude:") ? String(raw.dropFirst(7)) : raw }

    public static func card(_ c: SpendCaps.Card, now: Date, clock: CrewWords.Clock = .init()) -> Card {
        let p = c.policy, o = c.observed
        let (name, kind) = name(p.scope)
        let gone = c.state == "closed", off = c.state == "off"
        let over = c.state == "reached", near = c.state == "warning"
        let total = o.known ? o.total : 0
        let fill = p.amount > 0 ? min(1, Double(o.ledger) / Double(p.amount)) : 0
        let more = max(o.held, o.live)
        let reserve = p.amount > 0 ? min(1 - fill, Double(more) / Double(p.amount)) : 0
        var ends: String
        if gone { ends = "never starts again" }
        else if p.window.rolls { ends = "counts \(p.window.words)" }
        else if p.window == .lifetime || o.windowEnd >= CostWindow.never { ends = "never starts again" }
        else { ends = "starts again \(clock.again(o.windowEnd, window: p.window, now: now))" }
        if p.metric == .percent, o.known, !p.window.rolls || o.windowEnd < CostWindow.never { ends = "starts again \(clock.again(o.windowEnd, window: p.window, now: now))" }
        let tag: (String, String) = gone ? ("Left the team", "") : off ? ("Off", "") : c.kept ? ("Kept paused", "bad") : over ? ("Reached, stopped", "bad")
            : near ? ("Near", "warn") : c.state == "unknown" ? ("Not known", "warn") : ("Within", "good")
        return Card(id: c.id, name: name, kind: gone ? "\(kind), left the team" : kind, look: gone || off ? .off : over ? .over : near ? .near : .plain, tag: tag.0, tagLook: tag.1,
                    spent: o.known ? amount(total, p.metric) : "not known", of: "of \(amount(p.amount, p.metric))\(unit(p)) \(window(p.window))",
                    live: o.live > 0 ? "\(amount(o.live, p.metric))" : nil, held: o.held > o.live ? amount(o.held - o.live, p.metric) : nil, ends: ends,
                    onlyTells: !p.hardStop, fill: fill, reserve: max(0, reserve), mark: Double(p.warnPercent) / 100, isOff: off, isGone: gone,
                    asks: over && !c.kept && c.incident != nil, isKept: c.kept,
                    keptWords: c.kept ? "Not asked again for this cap" + (c.keptUntil.map { $0 >= CostWindow.never ? "." : " until \(clock.again($0, window: p.window, now: now))." } ?? ".") : nil,
                    blind: blind(o))
    }

    static func blind(_ o: BudgetObserved) -> String? {
        var out: [String] = []
        if o.uncounted > 0 { out.append("\(o.uncounted) run\(o.uncounted == 1 ? "" : "s") not counted") }
        if o.unpriced > 0 { out.append("\(o.unpriced) with no price") }
        if o.liveUnpriced > 0 { out.append("\(o.liveUnpriced) going on at a price nobody knows") }
        return out.isEmpty ? nil : out.joined(separator: ", ")
    }

    /// The stopped first, then the near, the others, those off, those gone.
    public static func ordered(_ cards: [SpendCaps.Card]) -> [SpendCaps.Card] {
        func rank(_ c: SpendCaps.Card) -> Int {
            switch c.state {
            case "reached": return 0
            case "warning": return 1
            case "closed": return 4
            case "off": return 3
            default: return 2
            }
        }
        return cards.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    public static func counts(_ cards: [SpendCaps.Card]) -> String {
        let stopped = cards.filter { $0.state == "reached" }.count, near = cards.filter { $0.state == "warning" }.count
        return "\(stopped) stopped, \(near) near. Order when several apply: account, project, role. The first one reached stops."
    }

    /// The link at the column's foot, and whether it is red (choice 2).
    public static func link(_ cards: [SpendCaps.Card]) -> (text: String, red: Bool) {
        let asking = cards.filter { $0.state == "reached" && !$0.kept && $0.policy.hardStop }.count
        return asking == 0 ? ("Usage", false) : ("Usage · \(asking) stopped", true)
    }

    // MARK: raise

    /// Nil when it may be sent: else what is wrong with it.
    public static func raiseProblem(_ text: String, _ c: SpendCaps.Card) -> String? {
        let spent = c.observed.total
        guard let typed = typed(text, c.policy.metric) else { return "A number." }
        return typed.value > spent ? nil : "It must be more than what is spent, \(amount(spent, c.policy.metric))."
    }

    /// What goes on when it is raised.
    public static func resumes(_ c: SpendCaps.Card) -> String {
        var out: String
        switch c.stopped.count {
        case 0: out = "What it stopped goes on, once."
        case 1: out = "\u{201C}\(c.stopped[0])\u{201D} goes on, once."
        default: out = "\u{201C}\(c.stopped[0])\u{201D} and \(c.stopped.count - 1) more go on, once."
        }
        if c.pausedByYou { out += " \(c.policy.scope.role) stays paused by you until you resume it." }
        return out
    }

    // MARK: change

    public struct Form: Equatable, Sendable {
        public var amount: String
        public var metric: BudgetPolicy.Metric
        public var window: CostWindow
        public var warn: Int
        public var stops: Bool
        public var blocksUnpriced: Bool

        public init(_ p: BudgetPolicy) {
            amount = field(p.amount, p.metric); metric = p.metric; window = p.window; warn = p.warnPercent; stops = p.hardStop
            blocksUnpriced = p.unpriced == .block
        }

        /// A new one, over what it is over.
        public init(scope: BudgetScope) {
            metric = scope.kind == .account ? .percent : .tokens
            window = scope.kind == .account ? .fiveHours : .week
            amount = scope.kind == .account ? "85" : "1000"
            warn = 80; stops = true; blocksUnpriced = true
        }

        /// What is wrong with it, or nil.
        public func problem(_ scope: BudgetScope) -> String? {
            guard let typed = typed(amount, metric) else { return metric == .percent ? "A percent, zero to one hundred." : "A number, zero or more." }
            return BudgetPolicy(id: "x", scope: scope, metric: metric, window: window, zone: "UTC", amount: typed.value, warnPercent: warn).problem.map { $0.prefix(1).uppercased() + $0.dropFirst() + "." }
        }

        /// What saving it does, when it is worth saying.
        public func says(_ c: SpendCaps.Card?) -> (text: String, amber: Bool)? {
            guard let typed = typed(amount, metric) else { return nil }
            if typed.value == 0 { return ("Zero turns the cap off. Its numbers stay.", false) }
            guard let c, c.policy.metric == metric, c.policy.window == window, c.observed.known, stops, typed.value <= c.observed.total else { return nil }
            return ("\(SpendPage.amount(c.observed.total, metric)) is already spent: with this cap it stops now and asks you.", true)
        }

        /// As `lampd budget set` takes it.
        public func words(_ scope: BudgetScope) -> [String: String] {
            ["scope": scope.id, "metric": metric.rawValue, "window": window.rawValue, "amount": typed(amount, metric)?.words ?? "", "warn": String(warn),
             "hard": stops ? "on" : "off", "unpriced": blocksUnpriced ? "block" : "allow", "active": typed(amount, metric)?.value == 0 ? "off" : "on"]
        }
    }

    public static let metrics: [(value: BudgetPolicy.Metric, label: String)] = [(.tokens, "Thousands of tokens"), (.percent, "Percent of the limit"), (.owed, "Dollars"), (.worth, "Dollars at the list price")]

    public static func windows(_ metric: BudgetPolicy.Metric) -> [(value: CostWindow, label: String)] {
        metric == .percent ? [(.fiveHours, "5 h"), (.sevenDays, "a week")]
            : [(.fiveHours, "5 h"), (.sevenDays, "7 days"), (.week, "a week"), (.month, "a month"), (.lifetime, "for its whole life")]
    }

    // MARK: the lines of what was spent

    public struct Line: Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var small: String
        public var tokens: String
        public var money: String?
        public var runs: String
        public var fraction: Double
        public var parts: [Part]
        public struct Part: Equatable, Sendable {
            public var name: String
            public var tokens: String
            public var fraction: Double
        }
    }

    public static func kind(_ raw: String) -> (String, String) {
        switch CostKind(rawValue: raw) {
        case .work?: return ("Agents' work", "")
        case .conversation?: return ("Conversations", "yours, with a role")
        case .headless?: return ("Runs of no task", "")
        case .lampmaster?: return ("LampMaster", "reading and sorting for you")
        case .hello?: return ("Tests of roles", "says hello")
        case .interview?: return ("Interviews", "")
        case nil: return (raw.isEmpty ? "No kind" : raw, "")
        }
    }

    public static func lines(_ u: SpendUsage, by: CostGrouping) -> [Line] {
        if by == .item {
            let most = max(1, u.tasks.map(\.cost.totals.tokens).max() ?? 1)
            return u.tasks.map { task in
                let parts = task.parts.map { Line.Part(name: $0.title, tokens: TeamChange.tokens($0.tokens), fraction: Double($0.tokens) / Double(most)) }
                let under = task.cost.items > 1 ? "\(task.cost.items - 1) sub-task\(task.cost.items == 2 ? "" : "s"), " : ""
                return Line(id: "task:" + task.item, name: task.title, small: task.item.isEmpty ? "conversations, and what names no task" : under + time(task.cost.seconds),
                            tokens: tokens(task.cost.totals), money: owed(task.cost.totals), runs: task.item.isEmpty ? "" : "\(task.cost.runs)",
                            fraction: Double(task.cost.totals.tokens) / Double(most), parts: parts)
            }
        }
        let most = max(1, u.report.rows.map(\.totals.tokens).max() ?? 1)
        return u.report.rows.map { row in
            let (name, small): (String, String)
            switch by {
            case .role:
                let cut = row.key.lastIndex(of: "/")
                name = row.key.isEmpty ? "No role" : cut.map { String(row.key[row.key.index(after: $0)...]) } ?? row.key
                small = cut.map { String(row.key[..<$0]) } ?? (row.key.isEmpty ? "" : "conversations")
            case .kind: (name, small) = kind(row.key)
            case .account: (name, small) = (row.key.isEmpty ? "No account" : account(row.key), row.totals.unknownBilling > 0 ? "nobody said how it is billed" : "")
            default: (name, small) = (row.key.isEmpty ? "No name" : row.key, "")
            }
            return Line(id: "\(by.rawValue):\(row.key)", name: name, small: small, tokens: tokens(row.totals), money: owed(row.totals),
                        runs: u.runsBy[row.key].map(String.init) ?? "", fraction: Double(row.totals.tokens) / Double(most), parts: counters(row.totals, most))
        }
    }

    /// Read, written and cached, apart.
    static func counters(_ t: CostTotals, _ most: Int) -> [Line.Part] {
        [("Read", t.input), ("Cached, read", t.cacheRead), ("Cached, written", t.cacheWrite), ("Written", t.output)].filter { $0.1 > 0 }
            .map { .init(name: $0.0, tokens: TeamChange.tokens($0.1), fraction: Double($0.1) / Double(most)) }
    }

    public static func parts(_ rows: [CostReport.Row], of most: Int) -> [Line.Part] {
        rows.map { .init(name: $0.key.isEmpty ? "not known" : $0.key, tokens: tokens($0.totals), fraction: Double($0.totals.tokens) / Double(max(1, most))) }
    }

    /// Never a bare zero for what nobody knows.
    public static func tokens(_ t: CostTotals) -> String {
        if t.unseen > 0, t.tokens == 0 { return "not known" }
        return (t.unseen > 0 ? "at least " : "") + TeamChange.tokens(t.tokens)
    }

    static func owed(_ t: CostTotals) -> String? { t.owedMicroUsd > 0 ? money(t.owedMicroUsd) : t.unpriced > 0 ? "no price" : nil }

    /// «1 h 52 min», «41 min», «20 s».
    public static func time(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) s" }
        let m = seconds / 60
        return m < 60 ? "\(m) min" : m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
    }

    public static func kpis(_ u: SpendUsage) -> [(value: String, word: String)] {
        [(tokens(u.report.total), "tokens"), (String(format: "%.2f $", Double(u.report.total.owedMicroUsd) / 1_000_000), "paid by use"), ("\(u.runs)", "runs"),
         (u.seconds < 3600 ? time(u.seconds) : "\(u.seconds / 3600) h", "of work")]
    }

    /// What is missing of the whole, or nil when nothing is.
    public static func missing(_ u: SpendUsage) -> String? {
        let t = u.report.total
        var out: [String] = []
        if u.report.waitingRuns > 0 { out.append("\(u.report.waitingRuns) run\(u.report.waitingRuns == 1 ? "" : "s") with nothing counted") }
        if t.partial > 0 { out.append("\(t.partial) a lower bound") }
        if t.unpriced > 0 { out.append("\(t.unpriced) with no price") }
        if t.unknownBilling > 0 { out.append("\(t.unknownBilling) with no word of how they are billed") }
        return out.isEmpty ? nil : "Not the whole: " + out.joined(separator: "; ") + "."
    }

    // MARK: the days

    public struct Bar: Equatable, Sendable, Identifiable {
        public var day: String
        /// «29», «29 November».
        public var short: String
        public var long: String
        public var tokens: String
        public var fraction: Double
        public var id: String { day }
    }

    /// «12 November», of `2026-11-12`.
    public static func day(_ iso: String) -> String { bars([.init(day: iso, tokens: 0)]).bars.first?.long ?? iso }

    /// The axis' top, a round number over the busiest day, and its bars.
    public static func bars(_ days: [SpendUsage.Day]) -> (top: Int, bars: [Bar]) {
        let most = days.map(\.tokens).max() ?? 0
        var top = 1000
        while top < most { top = [2, 5, 10].map { $0 * scale(top) }.first { $0 > top } ?? top * 10 }
        let months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
        return (top, days.map { day in
            let parts = day.day.split(separator: "-").compactMap { Int($0) }
            let d = parts.count == 3 ? parts[2] : 0, m = parts.count == 3 && (1...12).contains(parts[1]) ? months[parts[1] - 1] : ""
            return Bar(day: day.day, short: "\(d)", long: "\(d) \(m)", tokens: TeamChange.tokens(day.tokens), fraction: Double(day.tokens) / Double(top))
        })
    }

    private static func scale(_ n: Int) -> Int {
        var s = 1
        while s * 10 <= n { s *= 10 }
        return s
    }

    public static func daysHint(_ days: [SpendUsage.Day], chosen: String? = nil) -> String {
        if let chosen, let bar = bars(days).bars.first(where: { $0.day == chosen }) { return "\(bar.long): \(bar.tokens)" }
        guard let busiest = days.max(by: { $0.tokens < $1.tokens }), busiest.tokens > 0 else { return "last \(days.count) days" }
        let n = Int(busiest.day.suffix(2)) ?? 0
        let ordinal = (11...13).contains(n) ? "th" : n % 10 == 1 ? "st" : n % 10 == 2 ? "nd" : n % 10 == 3 ? "rd" : "th"
        return "last \(days.count) days, busiest the \(n)\(ordinal)"
    }

    // MARK: what is not counted

    public struct GapLine: Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var why: String
        public var waiting: Bool
    }

    public static func gaps(_ q: CostQuality, now: Date, clock: CrewWords.Clock = .init()) -> [GapLine] {
        (q.runs + q.events).sorted { $0.at > $1.at }.map { gap in
            let who = gap.role ?? gap.project ?? "A run"
            let why: String
            switch gap.reason {
            case .unknownBilling: why = "Nobody said how its account is billed."
            case .missingModel: why = "Nothing says which model it used."
            case .missingPrice: why = "The price list has no price for \(gap.model ?? "its model")."
            case .waitingForReceipt: why = "Its last count arrives within 15 min."
            case .receiptUnavailable: why = "It ended without a receipt."
            case .retryable: why = "Its receipt says something else than what was counted."
            }
            return GapLine(id: gap.id, title: "\(who), \(clock.day(gap.at, now: now))", why: why, waiting: gap.reason == .waitingForReceipt)
        }
    }

    public static func gapCount(_ q: CostQuality) -> Int { q.runs.count + q.events.count }
}
