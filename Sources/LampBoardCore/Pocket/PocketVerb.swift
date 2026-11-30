import Foundation

/// What a phone may do to a team (choice c4: read, stop, pause, run, raise, answer),
/// what is asked before (c5, c7), and why one cannot be pressed now.
extension Pocket {

    public enum Verb: Equatable, Sendable {
        case pause(String), resume(String)
        case pauseAll, resumeAll
        case runNow(String)
        case stop(task: String)
        case log(run: String)
        /// A quiet run: left alone for half an hour, or not a problem.
        case wait(run: String), notAProblem(run: String)
        case signIn(String), testAgain(String), clearError(String)
        case raise(String, thousands: Int), keepPaused(String)
        case add(String, item: String), askForChanges(item: String), notAdded(item: String), undoNotAdded(item: String)
        case takeOut(task: String), putBack(task: String)
        case goal, reading(Double)
        case runRoutine(String), pauseRoutine(String), resumeRoutine(String)
        case conversation(String)

        /// Yours alone: the face is asked each time, and refused nothing leaves the phone.
        /// A cap, a role (c7), and the goal, which is the person's as its command says.
        public var asksFace: Bool {
            switch self {
            case .raise, .add, .goal, .reading: return true
            default: return false
            }
        }

        /// It asks the machine to do something: one that does not answer cannot.
        public var leaves: Bool {
            switch self {
            case .log, .conversation, .askForChanges, .goal: return false
            default: return true
            }
        }
    }

    /// Asked before: a role that works loses its run (c5). Stop is one press.
    public static func confirmation(_ verb: Verb, role: Role?) -> String? {
        guard case .pause = verb, let role, let run = role.run, run.stopAsked == nil else { return nil }
        return "Pausing \(role.slug) stops «\(run.title)»."
    }

    public struct Button: Equatable, Sendable, Identifiable {
        public enum Look: String, Sendable { case primary, plain, ghost, danger }
        public var id: String { title }
        public var title: String
        public var look: Look
        public var verb: Verb
        /// Why it cannot be pressed; nil when it can.
        public var off: String?

        public init(_ title: String, _ verb: Verb, _ look: Look = .plain, off: String? = nil) {
            self.title = title; self.verb = verb; self.look = look; self.off = off
        }
    }

    /// The machine a verb goes to does not answer: the verb is not offered as if it would.
    public static func off(_ verb: Verb, _ machine: Machine?) -> String? {
        guard verb.leaves, let machine, machine.isAway else { return nil }
        return "\(machine.name) does not answer"
    }

    /// Why «Run now» is not for a role as it is.
    public static func noRun(_ role: Role) -> String? {
        if role.run != nil { return "It runs now" }
        if let hold = holds(role).first { return words(hold) }
        switch role.life {
        case .failed: return "Its test failed"
        case .stopped: return "Stopped after bad runs"
        case .testing, .preparing: return "Being tested"
        case .proposed: return "Not added yet"
        case .leaving: return "It is leaving"
        case .ready: return nil
        }
    }

    /// Over a page whose machine is silent.
    public struct Banner: Equatable, Sendable {
        public var title: String
        public var text: String
    }

    /// One banner for the page: the machine that does not answer before the one that is late.
    public static func banner(_ machines: [Machine], now: Date, clock: Clock) -> Banner? {
        for machine in machines {
            if case .away(let at) = machine.reach {
                return Banner(title: "\(machine.name) does not answer", text: "What you see is from \(clock.hm(at)). Stop, pause and raise wait until it answers.")
            }
        }
        for machine in machines {
            if case .stale(let at) = machine.reach {
                return Banner(title: "As of \(clock.hm(at))", text: "\(machine.name) has sent nothing for \(max(1, Int(now.timeIntervalSince(at) / 60))) min.")
            }
        }
        return nil
    }
}
