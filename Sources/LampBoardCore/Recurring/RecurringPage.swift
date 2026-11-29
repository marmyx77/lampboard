import Foundation

/// One routine's page (mock 6): what its heading says, what is in the way, what
/// can be pressed and why not. The history and the changes are asked apart.
public struct RecurringPage: Sendable, Equatable {

    public enum Tab: String, Sendable, CaseIterable {
        case now, edit, history, changes
        public var title: String {
            switch self {
            case .now: return "Now"
            case .edit: return "Edit"
            case .history: return "History"
            case .changes: return "Changes"
            }
        }
    }

    public struct Button: Sendable, Equatable {
        public enum Act: Sendable, Equatable { case run, verb(RoutineAction.Verb), edit }
        public var title: String
        public var act: Act
        /// Why it cannot be pressed, said under the pointer.
        public var why: String?
        public init(_ title: String, _ act: Act, why: String? = nil) {
            self.title = title; self.act = act; self.why = why
        }
        public var enabled: Bool { why == nil }
    }

    public struct Note: Sendable, Equatable {
        public var note: RecurringList.Note
        public var button: Button?
    }

    public var title: String
    public var lamp: RecurringWords.Lamp
    public var meta: [String]
    public var gone: Bool
    public var run: Button
    public var toggle: Button
    public var put: Button
    public var copy: Button
    public var notes: [Note]
    /// The run that goes now.
    public var live: (since: String, words: String)?
    /// The next times, or why there are none.
    public var times: [String]
    public var noTimes: String?
    public var never: Bool
    public var gate: String?

    public static func == (a: RecurringPage, b: RecurringPage) -> Bool {
        a.title == b.title && a.lamp == b.lamp && a.meta == b.meta && a.gone == b.gone && a.run == b.run && a.toggle == b.toggle && a.put == b.put
            && a.copy == b.copy && a.notes == b.notes && a.live?.since == b.live?.since && a.live?.words == b.live?.words && a.times == b.times
            && a.noTimes == b.noTimes && a.never == b.never && a.gate == b.gate
    }

    public static func why(_ m: RecurringMachine, _ verb: RoutineAction.Verb, now: Date) -> String? {
        if m.far(now) { return "\(m.host) does not answer now" }
        return m.wire?.does(verb) == true ? nil : "lampd on \(m.host) does not do this yet"
    }

    /// - Parameter denied: the last run was not started, and why.
    public static func make(_ m: RecurringMachine, _ r: RoutineWire, now: Date, here: TimeZone) -> RecurringPage {
        let wire = m.wire, stopped = wire?.stopped.contains(r.project) == true
        let zone = r.schedule?.zone ?? "UTC", place = CronClock.zone(zone) ?? here
        var out = RecurringPage(
            title: r.title, lamp: RecurringWords.lamp(r),
            meta: [RecurringWords.when(r) + (r.schedule != nil ? ", \(RecurringWords.city(zone)) time" : ""), "\(r.role ?? "no role") in \(r.project)"]
                + (r.state == .paused && !r.isDraft ? ["paused"] : []),
            gone: r.state == .archived,
            run: Button("Run now", .run, why: r.isDraft ? "No role does it" : why(m, .run, now: now)),
            toggle: r.isDraft ? Button("Turn it on", .edit) : r.state == .paused ? Button("Resume", .verb(.resume), why: why(m, .resume, now: now))
                : Button("Pause", .verb(.pause), why: why(m, .pause, now: now)),
            put: Button("Put it away", .verb(.archive), why: why(m, .archive, now: now)),
            copy: Button("Duplicate", .edit, why: why(m, .create, now: now)),
            notes: [], live: nil, times: [], noTimes: nil, never: false, gate: nil)
        if out.gone {
            out.notes = [Note(note: .init(tone: .plain, icon: .box, title: "Put away", text: "It does not run. Its history is kept."),
                              button: Button("Bring it back", .verb(.restore), why: why(m, .restore, now: now)))]
            return out
        }
        if m.far(now), let at = wire?.at {
            out.notes.append(Note(note: .init(tone: .warn, icon: .off, title: "As of \(RecurringWords.time(at, zone: here))",
                                              text: "\(m.host) does not answer." + (wire?.timer == true ? " It still runs there by itself." : "")), button: nil))
        }
        if r.isDraft {
            out.notes.append(Note(note: .init(tone: .warn, icon: .know, title: "No role does it", text: "Choose who does it before it can run."), button: Button("Choose", .edit)))
        } else if let run = r.last, run.state == .notStarted, let why = run.why {
            out.notes.append(Note(note: .init(tone: .bad, icon: .know, title: "Cannot be given to \(r.role ?? "its role")", text: RecurringWords.upper(why) + (why.hasSuffix(".") ? "" : ".")),
                                  button: Button("Choose another", .edit)))
        }
        if stopped {
            out.notes.append(Note(note: .init(tone: .warn, icon: .pause, title: "Project paused",
                                              text: "Its times pass and are written down as skipped. They are not made up later."), button: nil))
        }
        if let live = r.live {
            out.live = ("since \(RecurringWords.time(live.at, zone: here))", "Its task was created and given to \(r.role ?? "its role") before this said running.")
        }
        guard let time = r.schedule, let cron = time.cron else { return out }
        if r.isDraft { out.noTimes = "Not on yet." }
        else if r.state == .paused || !time.on { out.noTimes = "Paused. Nothing comes until you resume." }
        else {
            let next = RecurringWords.next(cron, zone: zone, after: now) ?? []
            out.times = next.map { RecurringWords.moment($0, zone: place) }
            out.never = next.isEmpty
        }
        switch r.gate {
        case .always: break
        case .project: out.gate = "Only if something changed in \(r.project) since last time. Its own work does not count."
        case .anywhere: out.gate = "Only if something changed anywhere since last time. Its own work does not count."
        }
        return out
    }

    // MARK: run now

    /// One field of «For this run only».
    public struct Field: Sendable, Equatable, Identifiable {
        public var name: String
        public var label: String
        public var options: [String]
        public var usual: String
        public var number: Bool
        public var yesNo: Bool
        public var date: Bool
        public var id: String { name }
    }

    public static func fields(_ r: RoutineWire) -> [Field] {
        r.variables.map { v in
            let usual = v.defaultValue?.words ?? ""
            return Field(name: v.name, label: v.name + (usual.isEmpty && v.required ? " (needed)" : ""), options: v.type == .boolean ? ["yes", "no"] : v.options,
                         usual: usual, number: v.type == .number, yesNo: v.type == .boolean, date: v.type == .date)
        }
    }

    /// What is wrong with a value, as it is typed.
    public static func wrong(_ f: Field, _ said: String) -> String? {
        guard !said.isEmpty else { return nil }
        if f.number, PlainNumber.lenient(said) == nil { return "A number." }
        if f.date, !RoutineVariables.isDate(said) { return "A date, like 2026-12-01." }
        return nil
    }

    /// Whether it can run with what was said.
    public static func ready(_ r: RoutineWire, _ said: [String: String]) -> Bool {
        fields(r).allSatisfy { f in
            let value = said[f.name] ?? f.usual
            return wrong(f, value) == nil && (!value.isEmpty || r.variables.first { $0.name == f.name }?.required == false)
        }
    }

    // MARK: history

    public struct Line: Sendable, Equatable, Identifiable {
        public var id: String
        public var when: String
        public var text: String
        public var tag: String
        public var tone: RecurringWords.Tone
    }

    /// The tags the history is filtered by.
    public static let filters = ["Finished", "Skipped", "Joined", "Failed", "Refused"]

    public static func lines(_ runs: [RoutineRunWire], only: String?, now: Date, here: TimeZone) -> [Line] {
        runs.filter { only == nil || RecurringWords.tag($0.state) == only }.map {
            Line(id: $0.id, when: RecurringWords.past($0.at, now: now, zone: here), text: RecurringWords.line($0),
                 tag: RecurringWords.tag($0.state), tone: RecurringWords.tone($0.state))
        }
    }
}

extension RecurringList {
    /// The offer to repeat finished work, as the project says it (T-R19).
    public static func offer(_ o: RoutineOffer) -> Note {
        Note(tone: .plain, icon: .loop, title: "\(o.role) offers to repeat \"\(o.title)\"",
             text: "It is done. It can come back \(RecurringWords.lower(RecurringWords.schedule(o.cron))). Offered once.")
    }

    /// A project's own, on its page: the ones not put away.
    public static func rows(_ machines: [RecurringMachine], project: String, now: Date) -> [Row] {
        machines.flatMap { m in (m.wire?.routines ?? []).filter { $0.project == project && $0.state != .archived }.map { row(m, $0, now: now) } }
    }
}
