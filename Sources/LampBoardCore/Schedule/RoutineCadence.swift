// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/shared/src/routine-suggestions.ts, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: the offer is made with `lampd`, not over HTTP; a 24-hour clock's words are theirs.
// See Ported/PAPERCLIP.md.
import Foundation

/// How often an agent offers to repeat a task: a small form, from which the
/// schedule and its words are both made, so that what is read is what runs.
public struct RoutineCadence: Codable, Sendable, Equatable {
    public enum Frequency: String, Codable, Sendable, CaseIterable { case daily, weekdays, weekly, monthly }
    public enum Day: String, Codable, Sendable, CaseIterable { case sunday, monday, tuesday, wednesday, thursday, friday, saturday }

    public struct Problem: Error, Equatable, CustomStringConvertible {
        public var description: String
        init(_ text: String) { description = text }
    }

    public var frequency: Frequency
    public var dayOfWeek: Day?
    public var dayOfMonth: Int?
    public var time: String

    public init(_ frequency: Frequency, dayOfWeek: Day? = nil, dayOfMonth: Int? = nil, time: String) throws {
        guard time.range(of: #"^([01][0-9]|2[0-3]):[0-5][0-9]\z"#, options: .regularExpression) != nil else { throw Problem("time must be 24-hour HH:MM, for example 09:00") }
        if frequency == .weekly, dayOfWeek == nil { throw Problem("A weekly routine needs a day of the week") }
        if frequency == .monthly, dayOfMonth == nil { throw Problem("A monthly routine needs a day of the month (1-28)") }
        // Days every month has.
        if let day = dayOfMonth, !(1...28).contains(day) { throw Problem("A monthly routine needs a day of the month (1-28)") }
        self.frequency = frequency
        self.dayOfWeek = dayOfWeek
        self.dayOfMonth = dayOfMonth
        self.time = time
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(c.decode(Frequency.self, forKey: .frequency), dayOfWeek: c.decodeIfPresent(Day.self, forKey: .dayOfWeek),
                      dayOfMonth: c.decodeIfPresent(Int.self, forKey: .dayOfMonth), time: c.decode(String.self, forKey: .time))
    }

    private var clock: (hour: Int, minute: Int) {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        return (parts[0], parts[1])
    }

    // theirs: packages/shared/src/routine-suggestions.ts#routineSuggestionCronExpression at dadbc495
    public var cron: String {
        let (hour, minute) = clock
        switch frequency {
        case .daily: return "\(minute) \(hour) * * *"
        case .weekdays: return "\(minute) \(hour) * * 1-5"
        // The day is there: `init` refuses one without it, and nothing here stops on its absence.
        case .weekly: return "\(minute) \(hour) * * \(dayOfWeek.flatMap { Day.allCases.firstIndex(of: $0) } ?? 1)"
        case .monthly: return "\(minute) \(hour) \(dayOfMonth ?? 1) * *"
        }
    }

    // theirs: packages/shared/src/routine-suggestions.ts#routineSuggestionCadenceLabel at dadbc495
    public var words: String {
        let (hour, minute) = clock
        let twelve = hour % 12 == 0 ? 12 : hour % 12, suffix = hour < 12 ? "AM" : "PM"
        let at = "at \(twelve)\(minute == 0 ? "" : ":" + (minute < 10 ? "0" : "") + "\(minute)") \(suffix)"
        switch frequency {
        case .daily: return "Every day \(at)"
        case .weekdays: return "Every weekday \(at)"
        case .weekly: let day = dayOfWeek?.rawValue ?? "monday"; return "Every \(day.prefix(1).uppercased())\(day.dropFirst()) \(at)"
        case .monthly: return "On the \(Self.ordinal(dayOfMonth ?? 1)) of every month \(at)"
        }
    }

    static func ordinal(_ day: Int) -> String {
        if (11...13).contains(day % 100) { return "\(day)th" }
        return "\(day)" + (["1": "st", "2": "nd", "3": "rd"]["\(day % 10)"] ?? "th")
    }

    /// What a run by the clock may not ask: a word in braces.
    public static func problem(title: String, instructions: String) -> String? {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines), i = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t.count > 200 { return "a title is one to two hundred letters" }
        if i.isEmpty || i.count > 10_000 { return "the instructions are one to ten thousand letters" }
        if t.contains("{{") || i.contains("{{") { return "Write the text out in full; scheduled routines cannot use {{placeholders}}" }
        return nil
    }
}
