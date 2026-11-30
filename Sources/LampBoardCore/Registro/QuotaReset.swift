// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/provider-quota-reset.ts at dadbc495,
// `parseProviderQuotaClockReset`. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: Foundation's calendar and time zones in place of Intl, a zone's name in any case, line by line, a clock with no zone in the caller's. See Ported/PAPERCLIP.md.
import Foundation

/// When an exhausted account comes back, read from the provider's own words:
/// «try again at 4:30 PM (America/Chicago)», «resets 2am (UTC)», «resets Nov 12,
/// 6pm (UTC)». The Registro's `quota_exhausted` item says «resumes at HH:MM» from
/// it instead of a bare «out of quota» (§9).
public enum QuotaReset {

    static let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
    static let monthNames = "jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?"
    static let maxDatedAhead: TimeInterval = 45 * 24 * 3600

    static let pattern: NSRegularExpression? = try? NSRegularExpression(
        pattern: "(?:try again at|resets?(?:\\s+(?:at|on))?)\\s+"
            + "(?:(\(monthNames))\\b\\.?\\s+(\\d{1,2})(?:st|nd|rd|th)?(?:,?\\s+(\\d{4}))?,?\\s+(?:at\\s+)?)?"
            + "(\\d{1,2})(?::(\\d{2}))?\\s*(?:([ap])\\.?\\s*m\\.?)?(?![\\d:])(?:\\s*\\(([^)]+)\\)|\\s+([A-Z]{2,5}))?",
        options: [.caseInsensitive])

    /// A zone by its name, in any case: «europe/paris» is one on the Mac and not
    /// on Linux, where names are files.
    static func zone(_ name: String) -> TimeZone? {
        if ["utc", "gmt", "z"].contains(name.lowercased()) { return TimeZone(secondsFromGMT: 0) }
        if let exact = TimeZone(identifier: name) ?? TimeZone(abbreviation: name.uppercased()) { return exact }
        let folded = name.lowercased()
        if let known = TimeZone.knownTimeZoneIdentifiers.first(where: { $0.lowercased() == folded }) { return TimeZone(identifier: known) }
        // Where no list is known, the names' own spelling: America/New_York.
        let spelled = folded.split(separator: "/", omittingEmptySubsequences: false)
            .map { $0.split(separator: "_").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: "_") }.joined(separator: "/")
        return TimeZone(identifier: spelled)
    }

    /// A clock alone is the next such wall-clock instant after `now`; a calendar
    /// date is its occurrence nearest `now` (in the past when it already went by).
    /// - Parameter local: the zone of a clock with none beside it. Paperclip's
    ///   server reads UTC, its Claude adapter the machine's own: a run's words are
    ///   this machine's, so whoever reads those passes it.
    // theirs: server/src/services/provider-quota-reset.ts#parseProviderQuotaClockReset at dadbc495
    public static func parse(_ message: String, now: Date, local: TimeZone = TimeZone(secondsFromGMT: 0)!) -> Date? {
        // Line by line: the word that begins the next is no zone.
        let lines = message.split(whereSeparator: \.isNewline)
        return lines.lazy.compactMap { parse(line: String($0), now: now, local: local) }.first
            // Its clock may be on the line after.
            ?? (lines.count > 1 ? parse(line: lines.joined(separator: " "), now: now, local: local) : nil)
    }

    /// The next instant after `now` whose wall clock in the zone reads hour:minute, by the zone's
    /// own rules: an hour the clocks go back over happens twice, and the one still ahead is the
    /// answer; an hour they skip comes as the moment after the gap.
    static func next(hour: Int, minute: Int, after now: Date, calendar: Calendar) -> Date? {
        let zone = calendar.timeZone
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let today = calendar.date(from: calendar.dateComponents([.year, .month, .day], from: now)) else { return nil }
        for offset in 0..<3 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { continue }
            let d = calendar.dateComponents([.year, .month, .day], from: day)
            guard let wall = utc.date(from: DateComponents(year: d.year, month: d.month, day: d.day, hour: hour, minute: minute)) else { continue }
            let offsets = Set([-86_400.0, 0, 86_400].map { zone.secondsFromGMT(for: wall.addingTimeInterval($0)) })
            var found: [Date] = []
            var exists = false
            for seconds in offsets {
                let instant = wall.addingTimeInterval(-Double(seconds))
                let read = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: instant)
                guard read.year == d.year, read.month == d.month, read.day == d.day, read.hour == hour, read.minute == minute else { continue }
                exists = true
                if instant > now { found.append(instant) }
            }
            // Skipped by the clocks: the moment they jump to.
            if !exists, let gap = calendar.date(from: DateComponents(year: d.year, month: d.month, day: d.day, hour: hour, minute: minute)), gap > now { found.append(gap) }
            if let first = found.min() { return first }
        }
        return nil
    }

    private static func parse(line message: String, now: Date, local: TimeZone) -> Date? {
        guard let pattern, let match = pattern.firstMatch(in: message, range: NSRange(message.startIndex..., in: message)) else { return nil }
        func group(_ i: Int) -> String? {
            guard let range = Range(match.range(at: i), in: message) else { return nil }
            return String(message[range])
        }
        let monthIndex = group(1).flatMap { months.firstIndex(of: String($0.prefix(3)).lowercased()) }
        if group(1) != nil, monthIndex == nil { return nil }
        let day = group(2).flatMap(Int.init)
        if monthIndex != nil, (day ?? 0) < 1 || (day ?? 0) > 31 { return nil }
        let statedYear = group(3).flatMap(Int.init)
        guard let hourValue = group(4).flatMap(Int.init) else { return nil }
        let minute = group(5).flatMap(Int.init) ?? 0
        let meridiem = group(6)?.lowercased() ?? ""
        if meridiem.isEmpty ? !(0...23).contains(hourValue) : !(1...12).contains(hourValue) { return nil }
        guard (0...59).contains(minute) else { return nil }
        var hour = meridiem.isEmpty ? hourValue : hourValue % 12
        if meridiem == "p" { hour += 12 }
        // In brackets it is a zone, and one nobody knows is no date. Bare, it is a
        // zone only written as one («UTC», «EST»): «9pm or sooner» has none.
        let zone: TimeZone
        if let named = group(7)?.trimmingCharacters(in: .whitespaces) {
            guard let known = Self.zone(named) else { return nil }
            zone = known
        } else if let bare = group(8), bare == bare.uppercased(), let known = Self.zone(bare) {
            zone = known
        } else {
            zone = local
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        func instant(_ year: Int, _ month: Int, _ day: Int) -> Date? {
            let parts = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute)
            guard let date = calendar.date(from: parts) else { return nil }
            // A date that overflows, such as Nov 31, is not one.
            return calendar.component(.day, from: date) == day ? date : nil
        }
        let today = calendar.dateComponents([.year, .month, .day], from: now)
        guard let year = today.year, let month = today.month, let dayNow = today.day else { return nil }
        if let monthIndex, let day {
            let years = statedYear.map { [$0] } ?? [year - 1, year, year + 1]
            let nearest = years.compactMap { instant($0, monthIndex + 1, day) }
                .min { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now)) }
            guard let nearest, nearest.timeIntervalSince(now) <= maxDatedAhead else { return nil }
            return nearest
        }
        _ = (year, month, dayNow)
        return next(hour: hour, minute: minute, after: now, calendar: calendar)
    }
}
