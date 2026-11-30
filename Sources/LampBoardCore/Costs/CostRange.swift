// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/cost-date-range.ts and routes/costs.ts
// (`parseCostDateRange`) at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: the month so far is the person's month, not the UTC one.
// See Ported/PAPERCLIP.md.
import Foundation

/// Which events a report counts, both ends included; all of them only when asked.
public struct CostRange: Codable, Sendable, Equatable {
    public var from: Date?
    public var to: Date?
    public var allTime: Bool

    public init(from: Date? = nil, to: Date? = nil, allTime: Bool = false) {
        self.from = from
        self.to = to
        self.allTime = allTime
    }

    public struct Refusal: Error, Equatable, CustomStringConvertible {
        public var description: String
        public init(description: String) { self.description = description }
    }

    /// - Parameter period: `all`, or one of `CostWindow`'s words.
    /// - Returns: nil when nothing was asked.
    // theirs: server/src/routes/costs.ts#parseCostDateRange at dadbc495
    public static func parse(from: String? = nil, to: String? = nil, period: String? = nil, zone: TimeZone, now: Date) throws -> CostRange? {
        if let period {
            guard from == nil, to == nil else { throw Refusal(description: "a period and a date are two ranges: give one") }
            if period == "all" { return CostRange(allTime: true) }
            guard let kind = CostWindow(rawValue: period), kind != .lifetime else {
                throw Refusal(description: "«\(period)» is no period: 5h, 24h, 7d, week, month or all")
            }
            let counted = kind.counted(at: now, zone: zone)
            // What a cap over the window counts: one figure (D256).
            return CostRange(from: counted.start, to: kind.rolls ? counted.end : now)
        }
        let start = try from.map { try date($0, "from", zone, last: false) }, end = try to.map { try date($0, "to", zone, last: true) }
        if let start, let end, start > end { throw Refusal(description: "the range ends before it begins") }
        return start == nil && end == nil ? nil : CostRange(from: start, to: end)
    }

    /// What is counted when nothing was asked: the person's month so far.
    // theirs: server/src/services/cost-date-range.ts#resolveCostDateRange at dadbc495
    public static func resolved(_ range: CostRange?, zone: TimeZone, now: Date) -> CostRange {
        if let range, range.allTime || range.from != nil || range.to != nil { return range }
        return CostRange(from: CostWindow.month.span(at: now, zone: zone).start, to: now)
    }

    /// `2026-11-29` (the person's day) or `2026-11-29T10:00:00Z`, with a fraction
    /// or not. A day that is not in its month is refused, never the next one.
    static func date(_ text: String, _ name: String, _ zone: TimeZone, last: Bool) throws -> Date {
        let refusal = Refusal(description: "invalid '\(name)' date: \(text.isEmpty ? "empty" : text)")
        let iso = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime, .withFractionalSeconds], [.withInternetDateTime]] {
            iso.formatOptions = options
            if let found = iso.date(from: text), realDay(text) { return found }
        }
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[0].count == 4, parts[1].count == 2, parts[2].count == 2, realDay(text),
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { throw refusal }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        guard let midnight = calendar.date(from: DateComponents(year: y, month: m, day: d)),
              let day = calendar.dateInterval(of: .day, for: midnight) else { throw refusal }
        // The last day is counted whole: its last millisecond, what the store keeps.
        return last ? day.end.addingTimeInterval(-0.001) : day.start
    }

    private static func realDay(_ text: String) -> Bool {
        let parts = text.prefix(10).split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]), (1...12).contains(m), d >= 1 else { return false }
        let leap = (y % 4 == 0 && y % 100 != 0) || y % 400 == 0
        return d <= [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][m - 1]
    }
}

/// A span a cap or a report is over.
public enum CostWindow: String, Codable, Sendable, CaseIterable {
    /// The last five hours, the last day, the last seven: rolling. What is dated after
    /// now is in them: a clock that went back frees nothing that was spent.
    case fiveHours = "5h", day = "24h", sevenDays = "7d"
    /// The person's week, from Monday at midnight in their zone; their month.
    case week, month
    case lifetime

    public struct Span: Sendable, Equatable {
        public var start: Date
        /// Not in it: the first moment of the next.
        public var end: Date
        public init(start: Date, end: Date) { self.start = start; self.end = end }
    }

    public var rolls: Bool { self == .fiveHours || self == .day || self == .sevenDays }

    public static let never = Date(timeIntervalSince1970: 253_370_764_800)

    public func span(at now: Date, zone: TimeZone) -> Span {
        switch self {
        case .fiveHours: return Span(start: now.addingTimeInterval(-5 * 3600), end: Self.never)
        case .day: return Span(start: now.addingTimeInterval(-24 * 3600), end: Self.never)
        case .sevenDays: return Span(start: now.addingTimeInterval(-7 * 24 * 3600), end: Self.never)
        case .week, .month:
            var calendar = Calendar(identifier: .iso8601)
            calendar.timeZone = zone
            guard let interval = calendar.dateInterval(of: self == .week ? .weekOfYear : .month, for: now) else { return Span(start: now, end: now) }
            return Span(start: interval.start, end: interval.end)
        case .lifetime: return Span(start: Date(timeIntervalSince1970: 0), end: Self.never)
        }
    }

    /// What a cap counts, and a report of the window: its span, and what is dated up to one
    /// window after now. A clock that went back frees nothing; one that was ahead for a month
    /// holds a five-hour cap five hours, not a month.
    public func counted(at now: Date, zone: TimeZone) -> Span {
        let span = span(at: now, zone: zone)
        switch self {
        case .lifetime: return span
        case .fiveHours, .day, .sevenDays: return Span(start: span.start, end: now.addingTimeInterval(now.timeIntervalSince(span.start)))
        case .week, .month: return Span(start: span.start, end: max(span.end, now.addingTimeInterval(span.end.timeIntervalSince(span.start))))
        }
    }

    public var words: String {
        switch self {
        case .fiveHours: return "the last five hours"
        case .day: return "the last 24 hours"
        case .sevenDays: return "the last seven days"
        case .week: return "this week"
        case .month: return "this month"
        case .lifetime: return "all its life"
        }
    }
}
