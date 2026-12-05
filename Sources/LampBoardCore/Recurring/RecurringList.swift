import Foundation

/// A machine's recurring work as the Mac holds it: the last it said, and
/// whether it can be asked now.
public struct RecurringMachine: Sendable, Equatable, Identifiable {
    public var host: String
    public var wire: RoutinesWire?
    public var reachable: Bool
    public var id: String { host }

    public init(host: String, wire: RoutinesWire?, reachable: Bool) {
        self.host = host
        self.wire = wire
        self.reachable = reachable
    }

    /// Nothing heard for this long, on a link that is up.
    public static let staleAfter: TimeInterval = 180
    public func stale(_ now: Date) -> Bool { wire.map { now.timeIntervalSince($0.at) > Self.staleAfter } ?? false }
    /// Its rows are what it last sent, drawn faded, and nothing is asked of it.
    public func far(_ now: Date) -> Bool { !reachable || stale(now) }
}

/// A routine on its machine.
public struct RecurringRef: Hashable, Sendable {
    public var host: String
    public var id: String
    public init(host: String, id: String) {
        self.host = host
        self.id = id
    }
}

/// «Routines» («Recurring work» until 5 December 2026): every routine of every
/// machine, by project (mock 6).
public struct RecurringList: Sendable, Equatable {

    /// What the page, its crumb and every way back to it are called.
    public static let heading = "Routines"

    public enum Filter: String, Sendable, CaseIterable {
        case all, on, paused, bad
        public var title: String {
            switch self {
            case .all: return "All"
            case .on: return "On"
            case .paused: return "Paused"
            case .bad: return "Not fine"
            }
        }
    }

    public struct Look: Sendable, Equatable {
        public var query = ""
        public var project: String?
        public var filter = Filter.all
        /// Every row, past the first ones.
        public var all = false
        public init(query: String = "", project: String? = nil, filter: Filter = .all, all: Bool = false) {
            self.query = query; self.project = project; self.filter = filter; self.all = all
        }
    }

    public struct Row: Sendable, Equatable, Identifiable {
        public var ref: RecurringRef
        public var lamp: RecurringWords.Lamp
        public var name: String
        public var sub: String
        public var next: String
        public var last: String
        public var tone: RecurringWords.Tone
        public var faded: Bool
        public var id: RecurringRef { ref }
    }

    public struct Section: Sendable, Equatable, Identifiable {
        public var project: String
        public var rows: [Row]
        public var id: String { project }
    }

    /// What stands over the list, or in its place.
    public struct Note: Sendable, Equatable, Identifiable {
        public enum Icon: String, Sendable { case know, off, wait, pause, loop, box, check, info }
        public var tone: RecurringWords.Tone
        public var icon: Icon
        public var title: String
        public var text: String
        public var again: Bool = false
        public var id: String { title + text }
        public init(tone: RecurringWords.Tone, icon: Icon, title: String, text: String = "", again: Bool = false) {
            self.tone = tone; self.icon = icon; self.title = title; self.text = text; self.again = again
        }
    }

    public enum Shape: String, Sendable { case loading, empty, list }

    /// How many rows are drawn before the rest is asked for.
    public static let first = 60

    public var shape: Shape
    public var notes: [Note]
    public var sections: [Section]
    public var projects: [String]
    /// How many are not drawn yet.
    public var more: Int
    /// How many are not here: a machine sent fewer than it has.
    public var left: Int

    public static func make(_ machines: [RecurringMachine], look: Look = Look(), now: Date, here: TimeZone, waited: Bool = false) -> RecurringList {
        let known = machines.filter { $0.wire != nil }
        var out = RecurringList(shape: .list, notes: [], sections: [], projects: [], more: 0, left: known.reduce(0) { $0 + ($1.wire?.left ?? 0) })
        if known.isEmpty {
            // No machine spoke of it: that is no empty list.
            out.shape = waited ? .list : .loading
            if waited {
                out.notes = [Note(tone: .warn, icon: .know, title: "No machine keeps recurring work here",
                                  text: "lampd on a machine in Settings › Other machines keeps it, from this version on.")]
            }
            return out
        }
        out.notes = known.compactMap { note($0, now: now, here: here) }
        let all = known.flatMap { m in (m.wire?.routines ?? []).filter { $0.state != .archived }.map { (m, $0) } }
        out.projects = Set(all.map(\.1.project)).sorted()
        if all.isEmpty {
            if !known.contains(where: { $0.wire?.broken != nil }) { out.shape = .empty }
            return out
        }
        if let sleeping = Self.sleeping(known) { out.notes.append(sleeping) }
        let shown = all.filter { matches($0.1, look, now: now) }
        var order: [String] = [], groups: [String: [Row]] = [:]
        for (m, r) in look.all ? shown[...] : shown.prefix(first) {
            if groups[r.project] == nil { order.append(r.project) }
            groups[r.project, default: []].append(row(m, r, now: now))
        }
        out.sections = order.map { Section(project: $0, rows: groups[$0] ?? []) }
        out.more = look.all ? 0 : max(0, shown.count - first)
        return out
    }

    public static func row(_ m: RecurringMachine, _ r: RoutineWire, now: Date) -> Row {
        let last = RecurringWords.last(r)
        return Row(ref: RecurringRef(host: m.host, id: r.id), lamp: RecurringWords.lamp(r), name: r.title,
                   sub: RecurringWords.when(r) + (r.role.map { " · \($0)" } ?? ""),
                   next: RecurringWords.next(r, stopped: m.wire?.stopped.contains(r.project) == true, now: now),
                   last: last.text, tone: last.tone, faded: m.far(now))
    }

    static func matches(_ r: RoutineWire, _ look: Look, now: Date) -> Bool {
        let q = look.query.trimmingCharacters(in: .whitespaces).lowercased()
        if !q.isEmpty, !(r.title + r.project + (r.role ?? "")).lowercased().contains(q) { return false }
        if let project = look.project, r.project != project { return false }
        switch look.filter {
        case .all: return true
        case .on: return r.state == .active && !r.isDraft
        case .paused: return r.state == .paused && !r.isDraft
        case .bad: return [.warn, .bad].contains(RecurringWords.last(r).tone)
        }
    }

    static func note(_ m: RecurringMachine, now: Date, here: TimeZone) -> Note? {
        guard let wire = m.wire else { return nil }
        if !m.reachable { return off(m, at: wire.at, here: here) }
        if wire.broken != nil {
            return Note(tone: .bad, icon: .know, title: "The list could not be read",
                        text: "\(m.host) answered with something broken at \(RecurringWords.time(wire.at, zone: here)). What is already set still runs.", again: true)
        }
        guard m.stale(now) else { return nil }
        return Note(tone: .warn, icon: .wait, title: "As of \(RecurringWords.time(wire.at, zone: here))",
                    text: "\(m.host) has sent nothing for \(Int(now.timeIntervalSince(wire.at) / 60)) min.")
    }

    static func off(_ m: RecurringMachine, at: Date?, here: TimeZone) -> Note {
        Note(tone: .warn, icon: .off, title: "\(m.host) does not answer",
             text: (m.wire?.timer == true ? "Its recurring work runs on \(m.host) by itself. " : "") + "You cannot change it from here now.")
    }

    /// The routine clock of each machine that answers: on, its times start by themselves.
    public struct Clock: Sendable, Equatable, Identifiable {
        public var host: String
        public var on: Bool
        /// Its lampd takes the switch from here.
        public var can: Bool
        public var id: String { host }
        public var words: String {
            on ? "The clock is on: due times start by themselves on \(host)."
               : "The clock is off: \(host) keeps these times and starts nothing by itself."
        }
        public var button: String { on ? "Turn the clock off" : "Turn the clock on" }
    }

    public static func clocks(_ machines: [RecurringMachine]) -> [Clock] {
        machines.compactMap { m in m.wire.map { Clock(host: m.host, on: $0.timer, can: $0.does(.clock)) } }
    }

    /// Said while it is true: nothing looks at the times, and a run asked for waits.
    static func sleeping(_ machines: [RecurringMachine]) -> Note? {
        let asleep = machines.filter { $0.wire?.timer == false }
        guard let first = asleep.first else { return nil }
        let names = asleep.map(\.host).joined(separator: " and ")
        return Note(tone: .plain, icon: .info, title: "Nothing starts by itself yet",
                    text: "\(names) \(asleep.count == 1 ? "keeps" : "keep") these times and no timer looks at them."
                        + (first.wire?.carries == false ? " Run now is kept and waits." : ""))
    }

    // MARK: pause all

    /// What «Pause all» asks: the ones on, whose machine answers.
    public static func toPause(_ machines: [RecurringMachine], now: Date) -> [RecurringRef] {
        machines.filter { !$0.far(now) }.flatMap { m in
            (m.wire?.routines ?? []).filter { $0.state == .active && !$0.isDraft }.map { RecurringRef(host: m.host, id: $0.id) }
        }
    }

    /// What «Resume all» asks: the ones «Pause all» paused and are still so. The
    /// ones paused alone stay paused.
    public static func toResume(_ machines: [RecurringMachine], paused: Set<RecurringRef>, now: Date) -> [RecurringRef] {
        machines.filter { !$0.far(now) }.flatMap { m in
            (m.wire?.routines ?? []).filter { $0.state == .paused }.map { RecurringRef(host: m.host, id: $0.id) }.filter(paused.contains)
        }
    }
}
