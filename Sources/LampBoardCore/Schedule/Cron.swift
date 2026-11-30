// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/cron.ts, `parseCron`, and ui/src/lib/cron-fires.ts, `matches`,
// at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: one reading for the tick and for its preview (theirs joins a day of the month
// and a weekday with «and» in the server and with «or» in the preview: cron's is «or»);
// a number is digits only (theirs reads `5x` as 5); the next tick walks days, not minutes,
// and says what happens when the clocks change. See Ported/PAPERCLIP.md.
import Foundation

/// A schedule in five fields — minute, hour, day of the month, month, weekday
/// (0 is Sunday) — read once, strictly: what it cannot read it refuses, with
/// the field and the reason.
public struct Cron: Sendable, Equatable {
    public let expression: String
    public let minutes: [Int]
    public let hours: [Int]
    public let daysOfMonth: [Int]
    public let months: [Int]
    public let daysOfWeek: [Int]

    public enum Problem: Error, Equatable, CustomStringConvertible {
        case cron(String)
        case zone(String)
        case date

        public var description: String {
            switch self {
            case .cron(let why): return why
            case .zone(let name): return "Invalid timezone: \(name)"
            case .date: return "Invalid date"
            }
        }
    }

    struct Field {
        let name: String
        let range: ClosedRange<Int>
    }

    static let fields = [
        Field(name: "minute", range: 0...59), Field(name: "hour", range: 0...23),
        Field(name: "day of month", range: 1...31), Field(name: "month", range: 1...12),
        Field(name: "day of week", range: 0...6),
    ]

    public init(_ raw: String) throws {
        // Only what is white space: Foundation's set takes an invisible space away too.
        let trimmed = String(raw.drop { $0.isWhitespace }.reversed().drop { $0.isWhitespace }.reversed())
        guard !trimmed.isEmpty else { throw Problem.cron("Cron expression must not be empty") }
        let tokens = trimmed.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard tokens.count == 5 else {
            throw Problem.cron("Cron expression must have exactly 5 fields, got \(tokens.count): \"\(trimmed)\"")
        }
        expression = trimmed
        minutes = try Self.values(tokens[0], Self.fields[0])
        hours = try Self.values(tokens[1], Self.fields[1])
        daysOfMonth = try Self.values(tokens[2], Self.fields[2])
        months = try Self.values(tokens[3], Self.fields[3])
        daysOfWeek = try Self.values(tokens[4], Self.fields[4])
    }

    /// What is wrong with an expression, or nil.
    public static func problem(_ raw: String) -> String? {
        do {
            _ = try Cron(raw)
            return nil
        } catch {
            return "\(error)"
        }
    }

    static func values(_ token: String, _ field: Field) throws -> [Int] {
        var out: Set<Int> = []
        for part in token.components(separatedBy: ",") {
            guard !part.isEmpty else { throw Problem.cron("Empty element in cron \(field.name) field") }
            if let slash = part.firstIndex(of: "/") {
                let step = String(part[part.index(after: slash)...])
                guard let by = digits(step), by > 0 else { throw Problem.cron("Invalid step \"\(step)\" in cron \(field.name) field") }
                let base = String(part[..<slash])
                var range = field.range
                if base.contains("-") {
                    range = try span(base, field)
                } else if base != "*" {
                    guard let start = digits(base) else { throw Problem.cron("Invalid start \"\(base)\" in cron \(field.name) field") }
                    try bound(start, field)
                    range = start...field.range.upperBound
                }
                out.formUnion(stride(from: range.lowerBound, through: range.upperBound, by: by))
            } else if part.contains("-") {
                out.formUnion(try span(part, field))
            } else if part == "*" || part == "?" {
                out.formUnion(field.range)
            } else {
                guard let value = digits(part) else { throw Problem.cron("Invalid value \"\(part)\" in cron \(field.name) field") }
                try bound(value, field)
                out.insert(value)
            }
        }
        return out.sorted()
    }

    private static func span(_ text: String, _ field: Field) throws -> ClosedRange<Int> {
        let ends = text.components(separatedBy: "-")
        guard ends.count == 2, let a = digits(ends[0]), let b = digits(ends[1]) else {
            throw Problem.cron("Invalid range \"\(text)\" in cron \(field.name) field")
        }
        try bound(a, field)
        try bound(b, field)
        guard a <= b else { throw Problem.cron("Invalid range \(a)-\(b) in cron \(field.name) field (start > end)") }
        return a...b
    }

    private static func digits(_ text: String) -> Int? {
        guard !text.isEmpty, text.count <= 4, text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(text)
    }

    private static func bound(_ value: Int, _ field: Field) throws {
        guard field.range.contains(value) else {
            throw Problem.cron("Value \(value) out of range [\(field.range.lowerBound)–\(field.range.upperBound)] for cron \(field.name) field")
        }
    }

    /// Any hour: the schedule runs on elapsed time, so an hour that comes twice
    /// runs twice. With an hour of its own it runs by the clock on the wall.
    var everyHour: Bool { hours.count == 24 }

    /// The day matches: both, unless both are restricted, when either does.
    func matches(_ day: CivilDay) -> Bool {
        let byDate = daysOfMonth.contains(day.day)
        let byWeekday = daysOfWeek.contains(day.weekday)
        let eitherOne = daysOfMonth.count < 31 && daysOfWeek.count < 7
        return eitherOne ? byDate || byWeekday : byDate && byWeekday
    }
}
