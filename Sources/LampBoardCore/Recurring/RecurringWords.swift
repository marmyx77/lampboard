import Foundation

/// How recurring work is said (the approved mock 6): its time in words, its next
/// moments, what came of it last. Pure: the clock is handed in.
public enum RecurringWords {

    public enum Tone: String, Sendable, Equatable { case plain, good, warn, bad }
    public enum Lamp: String, Sendable, Equatable { case idle, working, paused, draft, stopped }

    public static let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    static let fullMonths = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]

    // MARK: calls from outside (R08)

    /// The address to copy: whole when the machine hears calls from outside, its
    /// path alone when only the machine itself can call it.
    public static func callAddress(_ path: String, road: String?) -> String {
        guard let road else { return path }
        return "http://" + road + path
    }

    /// Who can reach the address, said under it.
    public static func callReach(road: String?, machine: String) -> String {
        guard let road else {
            return "Only \(machine) itself can call it: calls from outside are off there (routineCalls in lampd's configuration)."
        }
        // One address only: lampd refuses every network at once (`RoutineDoor`).
        return "Heard on \(road.split(separator: ":").first.map(String.init) ?? road) only."
    }

    /// The warning over a call that needs nothing.
    public static func anyoneCalls(road: String?) -> String {
        road == nil ? "Anything on its machine that has the address can start it" : "Anyone who can reach its machine and has the address can start it"
    }

    /// A schedule in words; one the words do not reach has its own times.
    public static func schedule(_ cron: String) -> String {
        let p = cron.split(separator: " ").map(String.init)
        guard p.count == 5 else { return "" }
        if let minute = plain(p[0]), let hour = plain(p[1]) {
            let at = clock(hour, minute)
            if p[2] == "*", p[3] == "*" {
                if p[4] == "*" { return "Every day at \(at)" }
                if p[4] == "1-5" { return "Every weekday at \(at)" }
                if let day = plain(p[4]), day <= 7 { return "Every \(days[day % 7]) at \(at)" }
            }
            if let day = plain(p[2]), p[3] == "*", p[4] == "*" { return "Every month on day \(day) at \(at)" }
        }
        if p[0].hasPrefix("*/"), let n = plain(String(p[0].dropFirst(2))), p[1...].allSatisfy({ $0 == "*" }) { return "Every \(n) minutes" }
        if p[0] == "0", p[1].hasPrefix("*/"), let n = plain(String(p[1].dropFirst(2))), p[2...].allSatisfy({ $0 == "*" }) { return "Every \(n) hours" }
        return "At its own times"
    }

    static func plain(_ s: String) -> Int? { !s.isEmpty && s.allSatisfy { $0.isASCII && $0.isNumber } ? Int(s) : nil }
    public static func clock(_ hour: Int, _ minute: Int) -> String { String(format: "%02d:%02d", hour, minute) }

    /// `Europe/Rome` is Rome.
    public static func city(_ zone: String) -> String {
        zone.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? zone
    }

    // MARK: moments

    static func parts(_ date: Date, _ zone: TimeZone) -> DateComponents {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: date)
    }

    /// `Mon 30 Nov, 09:00`.
    public static func moment(_ date: Date, zone: TimeZone) -> String {
        let p = parts(date, zone)
        return "\(days[p.weekday! - 1].prefix(3)) \(p.day!) \(months[p.month! - 1]), \(clock(p.hour!, p.minute!))"
    }

    /// `Today 08:58`, `Yesterday 18:02`, `Fri 27, 09:00`, `Sat 31 Oct, 15:20`.
    public static func past(_ date: Date, now: Date, zone: TimeZone) -> String {
        let p = parts(date, zone), n = parts(now, zone), at = clock(p.hour!, p.minute!)
        if (p.year, p.month, p.day) == (n.year, n.month, n.day) { return "Today \(at)" }
        let y = parts(now.addingTimeInterval(-86_400), zone)
        if (p.year, p.month, p.day) == (y.year, y.month, y.day) { return "Yesterday \(at)" }
        let day = "\(days[p.weekday! - 1].prefix(3)) \(p.day!)"
        if p.year != n.year { return "\(day) \(months[p.month! - 1]) \(p.year!), \(at)" }
        return (p.month == n.month ? day : "\(day) \(months[p.month! - 1])") + ", \(at)"
    }

    /// `12 November`, and its year when it is another.
    public static func day(_ date: Date, now: Date, zone: TimeZone) -> String {
        let p = parts(date, zone), n = parts(now, zone)
        return "\(p.day!) \(fullMonths[p.month! - 1])" + (p.year == n.year ? "" : " \(p.year!)")
    }

    /// When something last called, in a sentence: `Last called today at 08:58.`
    public static func called(_ date: Date?, refused: Int, now: Date, zone: TimeZone) -> String {
        guard let date else { return "Not called yet." + (refused > 0 ? " \(refused) refused." : "") }
        let said = past(date, now: now, zone: zone)
        let when = said.hasPrefix("Today ") || said.hasPrefix("Yesterday ") ? lower(said).replacingOccurrences(of: "day ", with: "day at ") : said
        return "Last called \(when)." + (refused > 0 ? " \(refused) \(refused == 1 ? "call" : "calls") refused." : "")
    }

    /// The clock alone, as it is here: `09:24`.
    public static func time(_ date: Date, zone: TimeZone) -> String {
        let p = parts(date, zone)
        return clock(p.hour!, p.minute!)
    }

    /// The next moments of a schedule; nil when it cannot be read, empty when it never comes.
    public static func next(_ cron: String, zone: String, count: Int = 5, after: Date) -> [Date]? {
        guard let clock = try? CronClock(Cron(cron), zone: zone) else { return nil }
        return try? clock.next(count, after: after)
    }

    // MARK: a routine

    public static func when(_ r: RoutineWire) -> String {
        if r.hook != nil { return "When something calls it" }
        if r.standing { return "Each time \(r.role ?? "its role") wakes" }
        return r.schedule?.cron.map(schedule) ?? "Only when you run it"
    }

    /// The list's word on the right, in bold.
    public static func next(_ r: RoutineWire, stopped: Bool, now: Date) -> String {
        if r.live != nil { return "running now" }
        if r.isDraft { return "draft" }
        if r.state == .paused { return "paused" }
        guard let time = r.schedule, let cron = time.cron else { return "" }
        if stopped { return "project paused" }
        guard time.on else { return "paused" }
        let zone = time.zone ?? "UTC"
        guard let first = next(cron, zone: zone, count: 1, after: now)?.first else { return "never" }
        return moment(first, zone: CronClock.zone(zone) ?? .current)
    }

    public static func lamp(_ r: RoutineWire) -> Lamp {
        if r.live != nil { return .working }
        if r.isDraft { return .draft }
        if r.state == .paused { return .paused }
        return last(r).tone == .bad ? .stopped : .idle
    }

    /// What came of it last, and how it reads.
    public static func last(_ r: RoutineWire, here: TimeZone = .current) -> (text: String, tone: Tone) {
        guard let run = r.last else { return (r.isDraft ? "No role yet" : r.state == .paused ? "Paused" : "", .plain) }
        let tone = tone(run.state)
        switch run.state {
        case .finished: return (run.why ?? "Done", tone)
        case .skipped: return ("Skipped: " + lower(skip(run.why)), tone)
        case .joined: return ("Joined the one before", tone)
        case .received: return ("Received, waiting", tone)
        case .running: return ("", tone)
        case .failed where run.passed != nil: return ("Failed, then passed", tone)
        case .failed: return (run.why.map { "Failed: \(lower($0))" } ?? "Failed", tone)
        case .notStarted: return (run.why.map { "Not started: \(lower($0))" } ?? "Not started", tone)
        case .refused: return (run.why.map { "Refused: \(lower($0))" } ?? "Refused", tone)
        case .test: return ("Test received", tone)
        case .nothingNeeded: return ("Nothing needed, \(time(run.at, zone: here))", tone)
        case .acted: return (run.why ?? "Acted", tone)
        case .silent: return ("Did not report", tone)
        }
    }

    public static func tone(_ s: RoutineRunWire.State) -> Tone {
        switch s {
        case .finished, .nothingNeeded, .acted: return .good
        case .failed: return .warn
        case .silent: return .warn
        case .refused, .notStarted: return .bad
        case .received, .joined, .skipped, .running, .test: return .plain
        }
    }

    /// The tag of the history.
    public static func tag(_ s: RoutineRunWire.State) -> String {
        switch s {
        case .finished: return "Finished"
        case .skipped: return "Skipped"
        case .joined: return "Joined"
        case .failed: return "Failed"
        case .refused: return "Refused"
        case .test: return "Test"
        case .notStarted: return "Not started"
        case .nothingNeeded: return "Nothing needed"
        case .acted: return "Acted"
        case .silent: return "Did not report"
        case .received: return "Received"
        case .running: return "Running"
        }
    }

    /// Why a run was skipped, as it is said: the engine's `stopped` is the project's pause.
    static func skip(_ why: String?) -> String {
        switch why {
        case nil: return "No reason was kept"
        case "stopped"?: return "The project was paused"
        case let why?: return why
        }
    }

    /// One line of the history, and who caused it when a run did (T-R24).
    public static func line(_ run: RoutineRunWire) -> String {
        let said = what(run)
        return run.cause.map { "\(said) · \($0)" } ?? said
    }

    static func what(_ run: RoutineRunWire) -> String {
        let values = run.values.sorted { $0.key < $1.key }.map { "\($0.key) = \($0.value)" }.joined(separator: ", ")
        let by = run.by == nil ? "" : "Run by \(run.by ?? "")" + (values.isEmpty ? "" : ", with \(values)")
        let of = by.isEmpty ? values : by
        func or(_ words: String) -> String { of.isEmpty ? words : of }
        switch run.state {
        case .skipped: return skip(run.why)
        case .joined: return run.why ?? "The one before was still going"
        case .received: return or("Waits to be carried out")
        case .running: return or("Its task was created and its role woken")
        case .finished: return run.why ?? or("Done")
        case .failed, .notStarted: return run.why ?? or("No reason was kept")
        case .refused: return run.why ?? "Not trusted"
        case .test: return "Received, nothing started"
        case .nothingNeeded: return run.why ?? "Nothing needed"
        case .acted: return run.why ?? "Acted"
        case .silent: return "It woke and said nothing about it"
        }
    }

    static func lower(_ s: String) -> String {
        guard let first = s.first, s.dropFirst().first?.isUppercase != true else { return s }
        return first.lowercased() + s.dropFirst()
    }
    public static func upper(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    /// Words and the names in braces, apart, as the page draws them.
    public static func pieces(_ text: String) -> [(text: String, isName: Bool)] {
        var out: [(String, Bool)] = []
        var from = text.startIndex
        while let open = text.range(of: "{{", range: from..<text.endIndex), let close = text.range(of: "}}", range: open.upperBound..<text.endIndex) {
            let name = text[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\\_", with: "_")
            if RoutineVariables.isName(name) {
                if from < open.lowerBound { out.append((String(text[from..<open.lowerBound]), false)) }
                out.append((name, true))
            } else {
                out.append((String(text[from..<close.upperBound]), false))
            }
            from = close.upperBound
        }
        if from < text.endIndex { out.append((String(text[from...]), false)) }
        return out
    }
}
