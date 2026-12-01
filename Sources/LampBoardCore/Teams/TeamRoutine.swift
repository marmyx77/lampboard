// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/company-portability.ts, `resolvePortableRoutineDefinition` and
// `buildLegacyRoutineTriggerFromRecurrence`, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a task's header says its schedule; a webhook is not made from a file.
// See Ported/PAPERCLIP.md.
import Foundation

/// A team's recurring task as the routine it becomes (F20).
public struct TeamRoutine: Codable, Sendable, Equatable {
    public var slug: String
    public var title: String
    public var text: String?
    public var role: String?
    /// The project of the team's it belongs to.
    public var project: String?
    public var schedules: [Schedule]
    public var concurrency: Engine.Routine.Concurrency
    public var catchUp: Schedule.CatchUp
    public var variables: [RoutineVariable]
    public var priority: String
    /// Off until the person turns it on: its file says so, or nobody does it.
    public var paused: Bool

    public init(slug: String, title: String, text: String?, role: String?, project: String?, schedules: [Schedule], concurrency: Engine.Routine.Concurrency, catchUp: Schedule.CatchUp,
                variables: [RoutineVariable], priority: String, paused: Bool) {
        (self.slug, self.title, self.text, self.role, self.project, self.schedules) = (slug, title, text, role, project, schedules)
        (self.concurrency, self.catchUp, self.variables, self.priority, self.paused) = (concurrency, catchUp, variables, priority, paused)
    }

    public static func isRecurring(_ fields: [String: Frontmatter.Value]) -> Bool { fields["recurring"]?.bool == true || fields["schedule"]?.map?["recurrence"] != nil }

    /// What a team's tasks become: each recurring one a routine.
    public static func read(_ files: [String: String]) -> (routines: [TeamRoutine], warnings: [String], errors: [String]) {
        var out: [TeamRoutine] = [], warnings: [String] = [], errors: [String] = []
        for path in files.keys.sorted() where path.hasSuffix("/TASK.md") || path == "TASK.md" {
            let doc = Frontmatter.parse(files[path]!), fields = doc.fields
            guard isRecurring(fields) else { continue }
            let slug = fields["slug"]?.text ?? TeamFormat.slugOf(path)
            func bad(_ why: String) { errors.append("Recurring task \(slug) \(why).") }
            let said = fields["routine"]?.map ?? [:]
            var r = TeamRoutine(slug: slug, title: fields["name"]?.text ?? slug, text: doc.body.isEmpty ? nil : doc.body, role: fields["assignee"]?.text, project: fields["project"]?.text,
                                schedules: [], concurrency: .coalesceIfActive, catchUp: .skip, variables: [], priority: said["priority"]?.text ?? "medium", paused: said["status"]?.text == "paused")
            if let raw = said["concurrencyPolicy"]?.text {
                if let v = Engine.Routine.Concurrency(rawValue: raw) { r.concurrency = v } else { bad("uses unsupported routine concurrencyPolicy \"\(raw)\"") }
            }
            if let raw = said["catchUpPolicy"]?.text {
                if let v = Engine.Routine.CatchUp(rawValue: raw) { r.catchUp = v == .enqueueMissedWithCap ? .each : .skip } else { bad("uses unsupported routine catchUpPolicy \"\(raw)\"") }
            }
            if case .list(let list)? = said["variables"] { r.variables = list.compactMap { variable($0) } }
            let (schedules, why, notes) = schedules(slug, said["triggers"], fields["schedule"]?.map)
            r.schedules = schedules
            errors += why
            warnings += notes
            let needed = RoutineVariables.synced([r.title, r.text], existing: r.variables)
            if !r.schedules.isEmpty { do { try RoutineVariables.checkForSchedule(needed) } catch { bad("cannot run by the clock: \(error)") } }
            if r.role == nil {
                r.paused = true
                warnings.append("Recurring task \(slug) has no assignee; the routine will stay paused until one is set.")
            }
            if r.schedules.isEmpty { warnings.append("Recurring task \(slug) has no time of its own: it runs when it is asked.") }
            out.append(r)
        }
        return (out, warnings, errors)
    }

    public static func slug(_ title: String) -> String { TeamFormat.slugify(title) }

    /// A routine as the task of a team it travels as: no run, no key, no address.
    // theirs: server/src/services/company-portability.ts#buildRoutineManifestFromLiveRoutine at dadbc495
    public static func task(_ r: Engine.Routine, schedules: [Schedule], project: String) -> String {
        var fields: [String: Frontmatter.Value] = ["name": .string(r.title), "recurring": .bool(true), "project": .string(project)]
        if let role = r.role { fields["assignee"] = .string(role) }
        let triggers = schedules.map { s -> Frontmatter.Value in
            .map(["kind": .string("schedule"), "cronExpression": .string(s.cron), "timezone": .string(s.zone)].merging(s.label.map { ["label": .string($0)] } ?? [:]) { $1 })
        }
        let variables = RoutineInputs(r.variables).declared.map { v -> Frontmatter.Value in
            .map(["name": .string(v.name), "type": .string(v.type.rawValue), "required": .bool(v.required)]
                .merging(v.defaultValue.map { ["defaultValue": .string($0.words)] } ?? [:]) { $1 }.merging(v.options.isEmpty ? [:] : ["options": .list(v.options.map(Frontmatter.Value.string))]) { $1 })
        }
        var routine: [String: Frontmatter.Value] = ["concurrencyPolicy": .string(r.concurrency.rawValue), "catchUpPolicy": .string(r.catchUp.rawValue), "priority": .string(r.priority)]
        if r.state == .paused { routine["status"] = .string("paused") }
        if !triggers.isEmpty { routine["triggers"] = .list(triggers) }
        if !variables.isEmpty { routine["variables"] = .list(variables) }
        fields["routine"] = .map(routine)
        return YamlWriter.header(fields, first: ["name", "assignee", "project", "recurring", "routine"]) + "\n\n" + (r.description ?? r.title) + "\n"
    }

    private static func variable(_ value: Frontmatter.Value) -> RoutineVariable? {
        guard let o = value.map, let name = o["name"]?.text, let type = RoutineVariable.Kind(rawValue: o["type"]?.text ?? "text") else { return nil }
        var usual: RoutineValue?
        switch o["defaultValue"] {
        case .string(let s)?: usual = .text(s)
        case .number(let n)?: usual = .number(n)
        case .bool(let b)?: usual = .bool(b)
        default: break
        }
        return RoutineVariable(name: name, label: o["label"]?.text, type: type, defaultValue: usual, required: o["required"]?.bool ?? true, options: o["options"]?.texts ?? [])
    }

    private static func schedules(_ slug: String, _ triggers: Frontmatter.Value?, _ schedule: [String: Frontmatter.Value]?) -> (schedules: [Schedule], errors: [String], warnings: [String]) {
        var out: [Schedule] = [], errors: [String] = [], warnings: [String] = []
        func take(_ cron: String?, _ zone: String?, _ label: String?) {
            guard let cron, let zone else { return errors.append("Recurring task \(slug) has a schedule trigger missing cronExpression/timezone.") }
            do {
                _ = try CronClock(Cron(cron), zone: zone)
                out.append(Schedule(cron: cron, zone: zone, label: label))
            } catch { errors.append("Recurring task \(slug) has an invalid schedule trigger: \(error)") }
        }
        if case .list(let list)? = triggers {
            for t in list.compactMap(\.map) {
                switch t["kind"]?.text {
                case "schedule": take(t["cronExpression"]?.text, t["timezone"]?.text, t["label"]?.text)
                case "webhook", "api", "manual": warnings.append("Recurring task \(slug) has a \(t["kind"]?.text ?? "") trigger: it is made by the person, not by a file.")
                case let odd: errors.append("Recurring task \(slug) uses unsupported trigger kind \"\(odd ?? "")\".")
                }
            }
        }
        if let schedule, out.isEmpty, errors.isEmpty {
            if let cron = schedule["cron"]?.text { take(cron, schedule["timezone"]?.text ?? "UTC", schedule["label"]?.text) } else if let recurrence = schedule["recurrence"]?.map {
                let made = LegacyRecurrence.cron(slug, recurrence, schedule)
                errors += made.errors
                warnings += made.warnings
                if let cron = made.cron { take(cron, schedule["timezone"]?.text ?? "UTC", "Migrated legacy recurrence") }
            }
        }
        return (out, errors, warnings)
    }
}

/// `schedule.recurrence` of an older package, as a cron.
enum LegacyRecurrence {

    private static let days = ["sunday": "0", "monday": "1", "tuesday": "2", "wednesday": "3", "thursday": "4", "friday": "5", "saturday": "6"]

    private struct Start {
        var weekday: String, month: Int, day: Int, hour: Int, minute: Int
        init?(_ text: String, _ zone: String) {
            guard let zone = CronClock.zone(zone), let at = LegacyRecurrence.instant(text) else { return nil }
            let local = Int(at.timeIntervalSince1970.rounded(.down)) + zone.secondsFromGMT(for: at)
            let number = (local >= 0 ? local : local - 86_399) / 86_400, rest = local - number * 86_400
            let civil = CivilDay(number: number)
            (weekday, month, day, hour, minute) = ("\(civil.weekday)", civil.month, civil.day, rest / 3600, rest / 60 % 60)
        }
    }

    static func instant(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    static func cron(_ slug: String, _ r: [String: Frontmatter.Value], _ schedule: [String: Frontmatter.Value]) -> (cron: String?, warnings: [String], errors: [String]) {
        func no(_ why: String) -> (cron: String?, warnings: [String], errors: [String]) { (nil, [], ["Recurring task \(slug) uses \(why); say its cron in schedule."]) }
        guard let frequency = r["frequency"]?.text else { return no("legacy recurrence without frequency") }
        let interval = r["interval"]?.int ?? 1
        guard interval >= 1 else { return no("legacy recurrence with an invalid interval") }
        var start: Start?
        if let text = schedule["startsAt"]?.text {
            start = Start(text, schedule["timezone"]?.text ?? "UTC")
            if start == nil { return no("an invalid legacy startsAt/timezone combination") }
        }
        let time = r["time"]?.map
        let hour = time?["hour"]?.int ?? start?.hour ?? 0, minute = time?["minute"]?.int ?? start?.minute ?? 0
        guard (0...23).contains(hour), (0...59).contains(minute) else { return no("legacy recurrence with an invalid time") }
        var warnings: [String] = []
        if [r["until"], r["count"]].contains(where: { $0.map { !$0.isNull } ?? false }) { warnings.append("Recurring task \(slug) has an end: its routine has none.") }
        func list(_ values: [Int]) -> String { Set(values).sorted().map(String.init).joined(separator: ",") }
        func numbers(_ key: String, _ range: ClosedRange<Int>) -> [Int] {
            guard case .list(let items)? = r[key] else { return [] }
            return items.compactMap(\.int).filter(range.contains)
        }
        let monthDays = numbers("monthDays", 1...31), months = numbers("months", 1...12)
        switch frequency {
        case "hourly":
            let field = interval == 1 ? "*" : start.map { "\($0.hour)-23/\(interval)" } ?? "*/\(interval)"
            return ("\(minute) \(field) * * *", warnings, [])
        case "daily":
            for key in ["weekdays", "monthDays", "months"] { if case .list? = r[key] { return no("unsupported legacy daily recurrence constraints") } }
            return ("\(minute) \(hour) \(interval == 1 ? "*" : "*/\(interval)") * *", warnings, [])
        case "weekly":
            guard interval == 1 else { return no("legacy weekly recurrence with interval > 1") }
            let said = (r["weekdays"]?.texts ?? []).compactMap { days[$0.lowercased()] }.compactMap(Int.init)
            let on = said.isEmpty ? [start?.weekday].compactMap { $0 }.compactMap(Int.init) : said
            guard !on.isEmpty else { return no("legacy weekly recurrence without weekdays") }
            return ("\(minute) \(hour) * * \(list(on))", warnings, [])
        case "monthly":
            guard interval == 1 else { return no("legacy monthly recurrence with interval > 1") }
            if case .list(let odd)? = r["ordinalWeekdays"], !odd.isEmpty { return no("legacy ordinal monthly recurrence") }
            let on = monthDays.isEmpty ? [start?.day].compactMap { $0 } : monthDays
            guard !on.isEmpty else { return no("legacy monthly recurrence without monthDays") }
            return ("\(minute) \(hour) \(list(on)) \(months.isEmpty ? "*" : list(months)) *", warnings, [])
        case "yearly":
            guard interval == 1 else { return no("legacy yearly recurrence with interval > 1") }
            let inMonths = months.isEmpty ? [start?.month].compactMap { $0 } : months, on = monthDays.isEmpty ? [start?.day].compactMap { $0 } : monthDays
            guard !inMonths.isEmpty, !on.isEmpty else { return no("legacy yearly recurrence without month/monthDay anchors") }
            return ("\(minute) \(hour) \(list(on)) \(list(inMonths)) *", warnings, [])
        default: return no("unsupported legacy recurrence frequency \"\(frequency)\"")
        }
    }
}
