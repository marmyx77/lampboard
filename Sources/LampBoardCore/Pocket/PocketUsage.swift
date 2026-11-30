import Foundation

/// What was spent, as a phone reads it. A figure that is not known is said so: not
/// free, not none.
extension Pocket {

    public enum Period: String, CaseIterable, Sendable {
        case fiveHours = "5h", day = "24h", week = "7d", month
        public var title: String {
            switch self {
            case .fiveHours: return "5 h"
            case .day: return "24 h"
            case .week: return "7 days"
            case .month: return "Month"
            }
        }
    }

    public enum Grouping: String, CaseIterable, Sendable {
        case role, project, model, task
        public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }
    }

    public struct Spent: Equatable, Sendable {
        public var name: String
        public var note: String
        /// Thousands of tokens.
        public var tokens: Int
        public init(_ name: String, _ note: String, _ tokens: Int) { self.name = name; self.note = note; self.tokens = tokens }
    }

    public struct Day: Equatable, Sendable {
        public var date: Date
        public var tokens: Int
        public init(_ date: Date, _ tokens: Int) { self.date = date; self.tokens = tokens }
    }

    public struct Limit: Equatable, Sendable {
        public var name: String
        /// Nil when it is not known.
        public var percent: Int?
        public var again: String?
        public init(_ name: String, percent: Int?, again: String? = nil) { self.name = name; self.percent = percent; self.again = again }
    }

    public struct Account: Equatable, Sendable {
        public var name: String
        public var loggedIn: Bool
        public var limits: [Limit]
        /// «90 $ a month», when the person said it.
        public var fee: String?
        public init(_ name: String, loggedIn: Bool = true, limits: [Limit] = [], fee: String? = nil) {
            self.name = name; self.loggedIn = loggedIn; self.limits = limits; self.fee = fee
        }
    }

    public struct Gap: Equatable, Sendable {
        public var name: String
        public var why: String
        public init(_ name: String, _ why: String) { self.name = name; self.why = why }
    }

    public struct Usage: Equatable, Sendable {
        public var period: Period
        public var tokens: Int
        public var runs: Int
        /// Millionths of a dollar paid by use: the known part.
        public var paid: Int
        /// Some of it has no price: the figure is at least that.
        public var paidIsPartial: Bool
        public var days: [Day]
        public var by: [Grouping: [Spent]]
        public var accounts: [Account]
        public var gaps: [Gap]

        public init(period: Period, tokens: Int, runs: Int, paid: Int, paidIsPartial: Bool = false, days: [Day] = [], by: [Grouping: [Spent]] = [:],
                    accounts: [Account] = [], gaps: [Gap] = []) {
            self.period = period; self.tokens = tokens; self.runs = runs; self.paid = paid; self.paidIsPartial = paidIsPartial
            self.days = days; self.by = by; self.accounts = accounts; self.gaps = gaps
        }

        public var isEmpty: Bool { runs == 0 && tokens == 0 && gaps.isEmpty }
    }

    /// «4.10 $»; «at least» when some of it has no price.
    public static func dollars(_ micro: Int, partial: Bool = false) -> String {
        let cents = (micro + 5_000) / 10_000
        let words = "\(cents / 100).\(String(format: "%02d", cents % 100)) $"
        return partial ? "at least " + words : words
    }

    public struct Figure: Equatable, Sendable {
        public var value: String
        public var name: String
    }

    public static func figures(_ u: Usage) -> [Figure] {
        [Figure(value: tokens(u.tokens), name: "tokens"), Figure(value: dollars(u.paid, partial: u.paidIsPartial), name: "paid by use"), Figure(value: "\(u.runs)", name: "runs")]
    }

    /// A row of the project's own card: what it spent, then the roles near their caps.
    public struct UsageRow: Equatable, Sendable {
        public var title: String
        public var text: String
        public var value: String?
        public var heat: Heat
        /// The role it opens; nil for the whole page.
        public var role: String?
    }

    public static func usageCard(_ u: Usage?, roles: [Role]) -> [UsageRow] {
        let first: UsageRow
        if let u, !u.isEmpty {
            first = UsageRow(title: "\(tokens(u.tokens)) tokens", text: "last 7 days, \(u.runs) run\(u.runs == 1 ? "" : "s"), \(dollars(u.paid, partial: u.paidIsPartial)) paid by use", heat: .plain)
        } else {
            first = UsageRow(title: u == nil ? "Not known" : "Nothing counted yet", text: u == nil ? "the count could not be read" : "last 7 days", heat: .plain)
        }
        let near = roles.compactMap { role -> UsageRow? in
            guard let cap = role.cap, let spent = cap.spent, let heat = heat(cap), heat != .plain else { return nil }
            let text = heat == .over ? "cap reached, stopped" : "\(percent(spent, of: cap.limit))% of its cap"
            return UsageRow(title: role.slug, text: text, value: "\(tokens(spent)) of \(tokens(cap.limit))", heat: heat, role: role.slug)
        }
        return [first] + near
    }

    /// Rounded, and never 100 before it is there.
    static func percent(_ spent: Int, of limit: Int) -> Int { limit <= 0 ? 0 : min(99, Int((Double(spent) * 100 / Double(limit)).rounded())) }

    /// The days' chart: how high each is, and its words when it is pressed.
    public struct Bars: Equatable, Sendable {
        public var head: String
        /// 0…1 of the scale, in the days' order.
        public var heights: [Double]
        public var names: [String]
    }

    public static func bars(_ days: [Day], pressed: Int? = nil, clock: Clock) -> Bars {
        let top = scale(days.map(\.tokens).max() ?? 0)
        let heights = days.map { min(1, max(0, Double($0.tokens) / Double(top))) }
        let names = days.map { clock.format($0.date, "d") }
        let head = pressed.flatMap { days.indices.contains($0) ? days[$0] : nil }.map { clock.format($0.date, "d MMM") + ": " + tokens($0.tokens) } ?? "up to \(tokens(top))"
        return Bars(head: head, heights: heights, names: names)
    }

    /// The round number over the highest bar: 1, 2 or 5 and noughts.
    static func scale(_ most: Int) -> Int {
        var unit = 1
        while true {
            for step in [1, 2, 5] where unit * step >= most { return unit * step }
            unit *= 10
        }
    }

    /// What has no count, as one row: unknown is not free.
    public static func gapsRow(_ gaps: [Gap]) -> (title: String, text: String)? {
        gaps.isEmpty ? nil : ("\(gaps.count) run\(gaps.count == 1 ? "" : "s") without a count", "unknown, not free")
    }

    public static func limit(_ l: Limit) -> String {
        guard let percent = l.percent else { return "not known" }
        return "\(percent)%" + (l.again.map { ", again \($0)" } ?? "")
    }
}
