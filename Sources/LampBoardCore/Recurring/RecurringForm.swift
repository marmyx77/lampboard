import Foundation

/// The sheet that makes a routine, or changes one (mock 6, Edit). What is
/// written in it, what of it is wrong, and what would be asked of the machine.
public struct RecurringForm: Sendable, Equatable {

    public enum Repeat: String, Sendable, CaseIterable {
        case day, weekdays, week, month, own
        public var title: String {
            switch self {
            case .day: return "Every day"
            case .weekdays: return "Every weekday"
            case .week: return "Every week"
            case .month: return "Every month"
            case .own: return "Own times"
            }
        }
    }

    public struct Variable: Sendable, Equatable, Identifiable {
        public var name: String
        public var kind: RoutineVariable.Kind
        /// What it is when nobody says; for a choice, its options, with commas.
        public var usual: String
        public var id: String { name }

        public init(_ v: RoutineVariable) {
            name = v.name
            kind = v.type
            usual = v.type == .select ? v.options.joined(separator: ", ") : v.defaultValue?.words ?? ""
        }

        var options: [String] {
            kind == .select ? usual.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } : []
        }

        public var declared: RoutineVariable {
            let said = kind == .select ? options.first : usual.isEmpty ? nil : usual
            return RoutineVariable(name: name, type: kind, defaultValue: said.map { .text($0) }, options: options)
        }
    }

    /// A line of the variables: its words, and its control.
    public struct VariableLine: Sendable, Equatable, Identifiable {
        public var name: String
        public var said: String
        public var builtin: Bool
        public var wrong: String?
        public var id: String { name }
    }

    public static func title(_ kind: RoutineVariable.Kind) -> String {
        switch kind {
        case .text: return "text"
        case .textarea: return "long text"
        case .number: return "number"
        case .boolean: return "yes or no"
        case .select: return "choose"
        case .date: return "date"
        }
    }

    /// The routine it changes; nil makes one.
    public let of: RoutineWire?
    public var project: String
    public var name: String
    public var role: String?
    public var text: String
    public var variables: [Variable]
    /// It has a time of its own.
    public var timed: Bool
    public var repeats: Repeat
    public var weekday: Int
    public var monthDay: String
    public var at: String
    public var own: String
    public var zone: String
    public var catchUp: Schedule.CatchUp
    public var busy: RoutineWire.Busy
    public var gate: RoutineWire.Gate
    public var env: String

    /// A new one: Monday at nine, here.
    public init(project: String, zone: String) {
        of = nil
        self.project = project
        name = "New recurring work"
        text = ""
        variables = []
        timed = true
        repeats = .week
        weekday = 1
        monthDay = "1"
        at = "09:00"
        own = "0 9 * * 1"
        self.zone = zone
        catchUp = .skip
        busy = .join
        gate = .always
        env = ""
    }

    public init(_ r: RoutineWire, zone here: String) {
        of = r
        project = r.project
        name = r.title
        role = r.role
        text = r.text ?? ""
        variables = r.variables.map(Variable.init)
        timed = r.hook == nil && !r.standing && (r.schedule != nil || r.isDraft)
        let cron = r.schedule?.cron ?? "0 9 * * 1"
        own = cron
        (repeats, weekday, monthDay, at) = Self.read(cron)
        zone = r.schedule?.zone ?? here
        catchUp = r.catchUp
        busy = r.busy
        gate = r.gate
        env = r.env.joined(separator: ", ")
    }

    /// The same, to be made again: another name, and nothing of the old one's past.
    public init(copyOf r: RoutineWire, zone: String) {
        let like = RecurringForm(r, zone: zone)
        self.init(project: r.project, zone: like.zone)
        name = r.title + ", copy"
        role = like.role; text = like.text; variables = like.variables; timed = like.timed; repeats = like.repeats
        weekday = like.weekday; monthDay = like.monthDay; at = like.at; own = like.own; catchUp = like.catchUp; env = like.env
    }

    /// An expression as the sheet's own controls; the rest is of its own times.
    static func read(_ cron: String) -> (Repeat, Int, String, String) {
        let p = cron.split(separator: " ").map(String.init)
        guard p.count == 5, let minute = RecurringWords.plain(p[0]), let hour = RecurringWords.plain(p[1]), minute < 60, hour < 24 else {
            return (.own, 1, "1", "09:00")
        }
        let at = RecurringWords.clock(hour, minute)
        if p[3] == "*", p[2] == "*" {
            if p[4] == "*" { return (.day, 1, "1", at) }
            if p[4] == "1-5" { return (.weekdays, 1, "1", at) }
            if let day = RecurringWords.plain(p[4]), day <= 7 { return (.week, day % 7, "1", at) }
        }
        if let day = RecurringWords.plain(p[2]), p[3] == "*", p[4] == "*" { return (.month, 1, "\(day)", at) }
        return (.own, 1, "1", at)
    }

    // MARK: the time

    /// `09:00` as hour and minute.
    var clock: (hour: Int, minute: Int)? {
        let p = at.split(separator: ":").map(String.init)
        guard p.count == 2, let h = RecurringWords.plain(p[0]), let m = RecurringWords.plain(p[1]), h < 24, m < 60 else { return nil }
        return (h, m)
    }

    public var cron: String {
        if repeats == .own { return own.split(whereSeparator: { $0 == " " || $0 == "\t" }).joined(separator: " ") }
        guard let clock else { return "" }
        let head = "\(clock.minute) \(clock.hour)"
        switch repeats {
        case .day: return head + " * * *"
        case .weekdays: return head + " * * 1-5"
        case .week: return head + " * * \(weekday)"
        case .month: return head + " \(monthDay.trimmingCharacters(in: .whitespaces)) * *"
        case .own: return own
        }
    }

    /// What is wrong with the time, in the sheet's words.
    public func timeProblem(now: Date) -> String? {
        guard timed else { return nil }
        guard let next = RecurringWords.next(cron, zone: zone, count: 1, after: now) else {
            return repeats == .own ? "Five parts, like 0 9 * * 1. The last one is the weekday, 0 to 6."
                : repeats == .month ? "A day of the month, 1 to 31." : "A time, like 09:00."
        }
        return next.isEmpty ? "That date does not exist in the next 5 years." : nil
    }

    /// The next five, as chips.
    public func moments(now: Date) -> [String] {
        guard timed, let next = RecurringWords.next(cron, zone: zone, after: now) else { return [] }
        let place = CronClock.zone(zone) ?? .current
        return next.map { RecurringWords.moment($0, zone: place) }
    }

    /// A time the clocks jump over, in the next year: which day, and when it runs instead.
    public func jump(now: Date) -> String? {
        guard timed, repeats != .own, let clock, let place = CronClock.zone(zone) else { return nil }
        var spring: Date?, autumn: Date?, from = now
        for _ in 0..<3 {
            guard let change = place.nextDaylightSavingTimeTransition(after: from), change.timeIntervalSince(now) < 366 * 86_400 else { break }
            if place.secondsFromGMT(for: change) > place.secondsFromGMT(for: change.addingTimeInterval(-1)) { spring = spring ?? change } else { autumn = autumn ?? change }
            from = change.addingTimeInterval(1)
        }
        guard let spring else { return nil }
        let before = RecurringWords.parts(spring.addingTimeInterval(-1), place), after = RecurringWords.parts(spring, place)
        // The minutes the wall skips: from the one after `before`, up to `after`.
        let start = (before.hour ?? 0) * 60 + (before.minute ?? 0) + 1, end = (after.hour ?? 0) * 60 + (after.minute ?? 0)
        let wall = clock.hour * 60 + clock.minute
        guard wall >= start, wall < end, let day = after.day, let month = after.month,
              let runs = RecurringWords.next("\(clock.minute) \(clock.hour) \(day) \(month) *", zone: zone, count: 1, after: spring.addingTimeInterval(-7200))?.first
        else { return nil }
        let city = RecurringWords.city(zone)
        return "On \(day) \(RecurringWords.fullMonths[month - 1]) \(at) does not exist in \(city): it runs at \(RecurringWords.time(runs, zone: place))."
            + (autumn.flatMap { RecurringWords.parts($0, place).month }.map { " In \(RecurringWords.fullMonths[$0 - 1]) it runs once." } ?? "")
    }

    /// The zones offered: the mock's four, here, and its own.
    public static func zones(here: String, own: String) -> [String] {
        var out: [String] = []
        for zone in [own, here, "Europe/Rome", "Europe/London", "America/New_York", "UTC"] where !zone.isEmpty && !out.contains(zone) { out.append(zone) }
        return out
    }

    // MARK: the words

    /// The names in the words, each with its control: what was said of one stays.
    public var lines: [VariableLine] {
        RoutineVariables.names(in: [name, text]).map { name in
            let v = variable(name)
            let builtin = RoutineVariables.builtins.contains(name) && !variables.contains { $0.name == name }
            let usual = v.kind == .select ? v.options.first ?? "" : v.usual
            let said = builtin ? "filled in by itself" : !usual.isEmpty ? "when nobody says: \(usual)"
                : timed ? "needed, and at that time nobody is there to say it" : "needed"
            return VariableLine(name: name, said: said, builtin: builtin,
                                wrong: builtin || !usual.isEmpty || !timed ? nil : "Give it a usual value, or it cannot run by the clock.")
        }
    }

    public func variable(_ name: String) -> Variable {
        variables.first { $0.name == name } ?? Variable(RoutineVariable(name: name, type: RoutineVariables.isDateName(name) ? .date : .text))
    }

    public mutating func set(_ v: Variable) {
        variables = variables.filter { $0.name != v.name } + [v]
    }

    public var declared: [RoutineVariable] { lines.filter { !$0.builtin }.map { variable($0.name).declared } }
    public var secrets: [String] {
        env.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init).filter { !$0.isEmpty }
    }

    // MARK: saving

    /// What stops Save; empty, it can be.
    public func problems(now: Date) -> [String] {
        var out: [String] = []
        if name.trimmingCharacters(in: .whitespaces).isEmpty { out.append("It needs a name.") }
        if let time = timeProblem(now: now) { out.append(time) }
        out += lines.compactMap(\.wrong).prefix(1)
        do { try RoutineVariables.check(declared) } catch { out.append("\(error)") }
        out += secrets.filter { !DotEnv.isName($0) }.map { "\($0) is not a secret's name." }
        return out
    }

    /// What changed beside the time.
    public var changesWords: Bool {
        guard let of else { return true }
        let was = RecurringForm(of, zone: zone)
        return name != was.name || role != was.role || text != was.text || declared != was.declared || catchUp != was.catchUp
            || busy != was.busy || gate != was.gate || secrets != was.secrets || (timed && zone != was.zone)
    }
    public var changesTime: Bool {
        guard let of else { return timed }
        return timed && cron != of.schedule?.cron
    }

    public var draft: RoutineDraftWire {
        RoutineDraftWire(project: project, title: name.trimmingCharacters(in: .whitespaces), text: text, role: role, catchUp: catchUp,
                         variables: declared, env: secrets, cron: timed ? cron : nil, zone: timed ? zone : nil, busy: busy, gate: gate)
    }

    /// What Save asks of the machine: nothing when nothing changed. Where it
    /// edits, words and time are one change, all of it or none.
    public func actions(edits: Bool = false) -> [RoutineAction] {
        guard let of else { return [RoutineAction(verb: .create, draft: draft)] }
        if edits { return changesWords || changesTime ? [RoutineAction(verb: .edit, routine: of.id, draft: draft, version: of.version)] : [] }
        var out: [RoutineAction] = []
        if changesWords { out.append(RoutineAction(verb: .edit, routine: of.id, draft: draft, version: of.version)) }
        if changesTime, let time = of.schedule { out.append(RoutineAction(verb: .reschedule, trigger: time.id, cron: cron, seen: time.next)) }
        return out
    }
}

extension RecurringForm {
    /// The part of a routine an action saves, as the page names it.
    public static func part(_ verb: RoutineAction.Verb) -> String { verb == .reschedule ? "time" : "text" }

    /// Somebody changed it, or it fired, since it was read.
    public static func isConflict(_ why: String) -> Bool { why.contains("changed meanwhile") || why.contains("fired meanwhile") }

    /// «One of two saved», and which.
    public static func partly(kept: [String], missing: [String], why: String) -> RecurringList.Note {
        func number(_ n: Int) -> String { ["none", "one", "two", "three", "four"].indices.contains(n) ? ["none", "one", "two", "three", "four"][n] : "\(n)" }
        return RecurringList.Note(tone: .warn, icon: .know, title: "\(RecurringWords.upper(number(kept.count))) of \(number(kept.count + missing.count)) saved",
                                  text: "\(RecurringWords.upper(kept.joined(separator: " and "))) \(kept.count == 1 ? "is" : "are") saved. "
                                      + "The \(missing.joined(separator: " and ")) \(missing.count == 1 ? "is" : "are") not: \(RecurringWords.lower(why))\(why.hasSuffix(".") ? "" : ".")")
    }

    /// The same sheet, over the routine as it is now.
    public func against(_ r: RoutineWire) -> RecurringForm {
        var out = RecurringForm(r, zone: zone)
        out.name = name; out.role = role; out.text = text; out.variables = variables; out.repeats = repeats; out.weekday = weekday
        out.monthDay = monthDay; out.at = at; out.own = own; out.zone = zone; out.catchUp = catchUp; out.busy = busy; out.gate = gate; out.env = env
        return out
    }
}
