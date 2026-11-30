import Foundation

/// What a phone knows of a project before it draws it (approved mock 8, D310–D314).
/// Plain values: the machine's own answers (roles, caps, routines, costs) are turned
/// into these in one place, and every page is made from these alone. What a machine
/// did not say is nil, and is drawn as not known, never as none.
public enum Pocket {

    public enum Hold: String, Sendable, CaseIterable {
        case manual, cap, stop, projectStop, setup
    }

    /// How long ago a machine was heard, and whether it answers now.
    public struct Machine: Equatable, Sendable {
        public enum Reach: Equatable, Sendable {
            case here
            /// It sends nothing, and the link is up: what is shown is of `at`.
            case stale(at: Date)
            /// It does not answer: nothing may be asked of it.
            case away(at: Date)
        }
        public var id: String
        public var name: String
        public var mark: String
        public var reach: Reach

        public init(id: String, name: String, mark: String, reach: Reach = .here) {
            self.id = id; self.name = name; self.mark = mark; self.reach = reach
        }

        public var isAway: Bool { if case .away = reach { return true }; return false }
        public var lastHeard: Date? {
            switch reach {
            case .here: return nil
            case .stale(let at), .away(let at): return at
            }
        }
    }

    public struct Run: Equatable, Sendable {
        public var id: String
        public var task: String
        public var title: String
        public var started: Date?
        /// The last thing it said it does.
        public var live: String?
        /// Nothing written for this long, when the machine says it is worth saying.
        public var quiet: TimeInterval?
        public var critical: Bool
        public var stopAsked: Date?
        /// Stop was asked and the process is still there.
        public var didNotEnd: Bool

        public init(id: String, task: String, title: String, started: Date? = nil, live: String? = nil, quiet: TimeInterval? = nil, critical: Bool = false,
                    stopAsked: Date? = nil, didNotEnd: Bool = false) {
            self.id = id; self.task = task; self.title = title; self.started = started; self.live = live; self.quiet = quiet; self.critical = critical
            self.stopAsked = stopAsked; self.didNotEnd = didNotEnd
        }
    }

    /// Its last run, when it did not end by itself.
    public struct Ended: Equatable, Sendable {
        public var title: String
        /// The run it was, whose log can still be read.
        public var run: String?
        public init(_ title: String, run: String? = nil) { self.title = title; self.run = run }
    }

    public struct Cap: Equatable, Sendable {
        public var policy: String
        /// Thousands of tokens, as the sheet asks for them.
        public var limit: Int
        /// Nil when it is not known.
        public var spent: Int?
        public var reached: Bool
        /// The question the cap has open, answered by «Keep paused».
        public var incident: String?
        public var back: Date?

        public init(policy: String = "", limit: Int, spent: Int?, reached: Bool = false, incident: String? = nil, back: Date? = nil) {
            self.policy = policy; self.limit = limit; self.spent = spent; self.reached = reached; self.incident = incident; self.back = back
        }
    }

    public struct Line: Equatable, Sendable {
        public var title: String
        public var why: String
        /// What takes it out of line; nil when it cannot be.
        public var task: String?
        public init(_ title: String, _ why: String, task: String? = nil) { self.title = title; self.why = why; self.task = task }
    }

    /// Why its test failed: what is wrong, and whether a sign-in page mends it.
    public struct Failure: Equatable, Sendable {
        public var title: String
        public var signIn: Bool
        public init(_ title: String, signIn: Bool = false) { self.title = title; self.signIn = signIn }
    }

    /// A role asked for and not added yet.
    public struct Proposal: Equatable, Sendable {
        public var item: String
        public var why: String
        public var does: String
        public var reportsTo: String?
        public var agent: String
        public var wakes: String
        public var cap: Int?
        public var by: String

        public init(item: String, why: String, does: String, reportsTo: String? = nil, agent: String, wakes: String, cap: Int? = nil, by: String) {
            self.item = item; self.why = why; self.does = does; self.reportsTo = reportsTo; self.agent = agent; self.wakes = wakes; self.cap = cap; self.by = by
        }
    }

    public enum Life: Equatable, Sendable {
        case proposed(Proposal)
        case preparing
        case testing(passed: [String], now: String?)
        case failed(Failure)
        /// Stopped after bad runs, and when it tries again by itself.
        case stopped(runs: Int, why: String, again: Date?)
        case ready
        case leaving
    }

    public struct Role: Equatable, Sendable {
        public var slug: String
        public var boss: String?
        public var machine: String
        public var life: Life
        public var holds: [Hold]
        public var run: Run?
        public var ended: Ended?
        /// What it asked the person.
        public var needs: String?
        public var waits: String?
        public var cap: Cap?
        public var line: [Line]
        public var session: String?
        public var files: Int?
        public var changed: Date?
        /// «Pause all» paused it: «Resume all» takes away that one alone.
        public var pausedWithAll: Bool

        public init(_ slug: String, boss: String? = nil, machine: String, life: Life = .ready, holds: [Hold] = [], run: Run? = nil, ended: Ended? = nil,
                    needs: String? = nil, waits: String? = nil, cap: Cap? = nil, line: [Line] = [], session: String? = nil, files: Int? = nil,
                    changed: Date? = nil, pausedWithAll: Bool = false) {
            self.slug = slug; self.boss = boss; self.machine = machine; self.life = life; self.holds = holds; self.run = run; self.ended = ended
            self.needs = needs; self.waits = waits; self.cap = cap; self.line = line; self.session = session; self.files = files; self.changed = changed
            self.pausedWithAll = pausedWithAll
        }

        public var proposal: Proposal? { if case .proposed(let p) = life { return p }; return nil }
    }

    public struct Goal: Equatable, Sendable {
        public enum State: String, Sendable, CaseIterable { case planned, active, achieved, cancelled }
        public struct Reading: Equatable, Sendable {
            public var value: Double
            public var said: String
            public init(_ value: Double, _ said: String) { self.value = value; self.said = said }
        }
        public var text: String
        public var measure: String?
        public var current: Double?
        public var target: Double?
        /// `yyyy-MM-dd`.
        public var by: String?
        public var state: State
        public var owner: String?
        public var revision: Int
        public var readings: [Reading]
        public var work: [Line]

        public init(text: String, measure: String? = nil, current: Double? = nil, target: Double? = nil, by: String? = nil, state: State = .active,
                    owner: String? = nil, revision: Int = 1, readings: [Reading] = [], work: [Line] = []) {
            self.text = text; self.measure = measure; self.current = current; self.target = target; self.by = by; self.state = state; self.owner = owner
            self.revision = revision; self.readings = readings; self.work = work
        }
    }
}

extension Pocket {

    /// How dates and numbers are written: English, in the person's own clock.
    public struct Clock: Sendable {
        public var zone: TimeZone
        public init(zone: TimeZone = .current) { self.zone = zone }

        public func format(_ date: Date, _ pattern: String) -> String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = zone
            f.dateFormat = pattern
            return f.string(from: date)
        }

        public func hm(_ date: Date) -> String { format(date, "HH:mm") }

        func days(from date: Date, to now: Date) -> Int {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            return calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day ?? 0
        }

        /// «today 08:12», «Yesterday 17:40», «Friday 18:02», «12 November».
        public func past(_ date: Date, now: Date) -> String {
            switch days(from: date, to: now) {
            case 0: return "today " + hm(date)
            case 1: return "Yesterday " + hm(date)
            case 2..<7: return format(date, "EEEE HH:mm")
            default: return format(date, "d MMMM")
            }
        }

        /// «31 March», from `yyyy-MM-dd`; the text itself when it is no day.
        public static func day(_ text: String) -> String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.timeZone = TimeZone(secondsFromGMT: 0)
            f.dateFormat = "yyyy-MM-dd"
            f.isLenient = false
            guard let date = f.date(from: text) else { return text }
            f.dateFormat = "d MMMM"
            return f.string(from: date)
        }
    }

    /// Thousands of tokens as the mock writes them: 180 is «180k», 1210 is «1.2 M».
    public static func tokens(_ thousands: Int) -> String {
        guard thousands >= 1000 else { return "\(thousands)k" }
        let tenths = (thousands + 50) / 100
        return (tenths % 10 == 0 ? "\(tenths / 10)" : "\(tenths / 10).\(tenths % 10)") + " M"
    }

    /// «143», «3.5».
    public static func number(_ value: Double) -> String {
        guard value.isFinite else { return "–" }
        return value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
    }
}
