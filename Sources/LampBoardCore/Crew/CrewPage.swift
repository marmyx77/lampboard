import Foundation

/// A role's page, worked out once: the view draws it and the cases read it.
public enum CrewPage {

    public enum Tab: String, CaseIterable, Sendable {
        case now, log, settings, history
        public var label: String {
            switch self {
            case .now: return "Now"
            case .log: return "Log"
            case .settings: return "Settings"
            case .history: return "History"
            }
        }
        /// 1…4.
        public var key: String { String((Self.allCases.firstIndex(of: self) ?? 0) + 1) }
    }

    // MARK: the run

    public enum Look: String, Sendable { case plain, warn, bad }

    /// The card of the run that goes, or of the one that has just ended.
    public struct Card: Equatable, Sendable {
        public var look: Look
        public var title: String
        /// «8 min, second try».
        public var hint: String?
        /// Its last words.
        public var live: String?
        public var lines: [String]
        public var lamp: CrewWords.Lamp?
        public var isStopping = false
        public var isStuck = false
        /// Wait, Not a problem, Stop it.
        public var isQuiet = false
        public var again = false
        public var canStop = false
        public var hasLog = true
    }

    /// How long a Stop is waited for before it is said that it did not end.
    public static let stuckAfter: TimeInterval = 30

    public static func tries(_ run: CrewRun) -> String? {
        guard run.tries > 1 else { return nil }
        let words = ["first", "second", "third", "fourth", "fifth"]
        return run.attempt <= words.count ? words[run.attempt - 1] + " try" : "try \(run.attempt)"
    }

    public static func minutes(_ from: Date?, _ to: Date) -> Int { from.map { max(0, Int(to.timeIntervalSince($0) / 60)) } ?? 0 }

    public static func card(_ run: CrewRun, now: Date, machine: String, reachable: Bool, askedTwice: Bool = false, clock: CrewWords.Clock = .init()) -> Card {
        guard run.state.isLive else { return ended(run, clock: clock) }
        if let asked = run.stopAskedAt {
            let stuck = now.timeIntervalSince(asked) > stuckAfter
            let who = run.stopBy.map { $0 == "lampboard" || $0 == "you" ? "you" : $0 } ?? "you"
            var card = Card(look: stuck ? .bad : .plain, title: stuck ? "It did not end" : "Stopping…", lines: [])
            card.isStopping = true
            card.isStuck = stuck
            card.canStop = reachable
            card.hasLog = false
            card.lines = stuck
                ? ["Asked at \(clock.hm(asked)) by \(who). The process is still there, so it is not called stopped and nothing else takes its place."]
                : ["Asked at \(clock.hm(asked)) by \(who). It is called stopped only when the process has really ended." + (askedTwice ? " You asked twice: it is the same stop." : "")]
            return card
        }
        let quiet = CrewWords.quiet(run)
        var card = Card(look: quiet.map { $0.red ? .bad : .warn } ?? .plain, title: run.title, lines: [])
        card.lamp = quiet?.red == true ? .stopped : .working
        card.hint = ["\(minutes(run.startedAt, now)) min", tries(run)].compactMap { $0 }.joined(separator: ", ")
        card.live = run.live.flatMap { $0.words ?? $0.tool ?? $0.message }
        card.canStop = reachable
        if let quiet {
            card.isQuiet = true
            var line = quiet.red ? "Nothing written for \(quiet.minutes) min. It may be stuck." : "Nothing written for \(quiet.minutes) min."
            if let until = run.quiet?.snoozedUntil { line += " Looks again at \(clock.hm(until))." }
            card.lines = [line]
        } else {
            if let who = run.wokenBy {
                // «director, by task» with the moment after the name.
                let parts = who.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                card.lines.append("Woken by \(parts[0])" + (run.wokenAt.map { " at \(clock.hm($0))" } ?? "") + (parts.count > 1 ? ", \(parts[1])" : "") + ". Working on it alone: nobody else can take it.")
            }
            if let until = run.quiet?.snoozedUntil, until > now { card.lines.append("You said wait. It is looked at again at \(clock.hm(until)).") }
        }
        if !reachable { card.lines.append("\(machine) does not answer: you cannot stop it from here. If you must, do it on \(machine).") }
        return card
    }

    /// One that the person stopped, under its card: what it became.
    public static func ended(_ run: CrewRun, clock: CrewWords.Clock = .init()) -> Card {
        let minutes = run.startedAt.flatMap { s in run.endedAt.map { max(0, Int($0.timeIntervalSince(s) / 60)) } }
        var card = Card(look: .plain, title: "", lines: [])
        let at = run.endedAt.map { " at \(clock.hm($0))" } ?? ""
        if run.stopBy == CrewStop.pause {
            card.title = "Stopped by your pause" + at
            card.lines = ["What is in line is kept. It starts again when you resume."]
        } else {
            card.title = "Stopped by \(stopper(run))" + at
            card.lines = ["It ran \(minutes ?? 0) min. Not started again by itself."]
            card.again = run.canGoOn
        }
        card.hasLog = true
        return card
    }

    static func stopper(_ run: CrewRun) -> String {
        switch run.stopBy {
        case nil, "lampboard"?, "lampd task stop"?, "mac"?, "person"?: return "you"
        case CrewStop.pause?: return "your pause"
        case CrewStop.cap?: return "its cap"
        case let other?: return other
        }
    }

    /// The last run, when it is one a person stopped and nothing has run since.
    public static func justStopped(_ page: CrewRolePage) -> CrewRun? {
        guard page.role.run == nil, let last = page.runs.first, last.state == .cancelled, last.stopAskedAt != nil else { return nil }
        return last
    }

    // MARK: the last runs

    public struct Past: Equatable, Sendable {
        public var run: String
        public var title: String
        public var when: String
        public var tag: String
        public var look: String
        /// What was asked, and its last words.
        public var summary: [String]
        public var goOn: Bool
        public var task: String
    }

    /// Why it ended, in a few words.
    public static func end(_ run: CrewRun) -> (words: String, look: String) {
        let minutes = run.startedAt.flatMap { s in run.endedAt.map { max(0, Int($0.timeIntervalSince(s) / 60)) } }
        switch run.state {
        case .succeeded: return ("finished" + (minutes.map { ", \($0) min" } ?? ""), "good")
        case .cancelled:
            if run.stopBy == CrewStop.cap { return ("cap reached", "warn") }
            return ("stopped by \(stopper(run))", "")
        case .timedOut: return (run.cause == "inactivity" ? "did not answer for 30 min" : "took too long", "bad")
        case .interrupted: return ("the machine restarted", "warn")
        case .unknown: return ("not known how it ended", "warn")
        case .failed:
            switch run.cause.flatMap(RunErrorClass.init(rawValue:)) {
            case .inactivity?: return ("did not answer for 30 min", "bad")
            case .loginRequired?: return ("not logged in", "bad")
            case .quota?, .quotaAction?, .modelQuota?: return ("the account's limit", "warn")
            case .overBudget?, .maxBudget?: return ("its token budget", "warn")
            case .maxTurns?: return ("too many turns", "warn")
            case .couldNotStart?: return ("could not start", "bad")
            case .killed?: return ("its process was ended", "bad")
            case .busy?, .connection?: return ("the service did not answer", "bad")
            default: return ("ended badly", "bad")
            }
        default: return (run.state.rawValue.replacingOccurrences(of: "_", with: " "), "")
        }
    }

    public static func past(_ page: CrewRolePage, clock: CrewWords.Clock = .init()) -> [Past] {
        page.runs.map { run in
            let end = end(run)
            var summary: [String] = []
            if let asked = run.asked { summary.append("Asked: \(asked)") }
            if let text = run.finalText { summary.append("Last words: \(text)") }
            if let detail = run.detail, run.state != .succeeded { summary.append(detail) }
            if summary.isEmpty { summary = ["It left no words."] }
            return Past(run: run.run, title: run.title, when: (run.endedAt ?? run.startedAt).map { clock.day($0, now: page.at) } ?? "", tag: end.words, look: end.look,
                        summary: summary, goOn: run.canGoOn, task: run.task)
        }
    }

    // MARK: leaving

    /// What the person is told before a role is taken out.
    public static func leaving(_ page: CrewRolePage, name: String, names: (String) -> String = { $0 }) -> [(line: String, small: String)] {
        let run = page.role.run.flatMap { $0.state.isLive ? $0 : nil }
        return [
            ("Stops \(run == nil ? "no run" : "1 run now")", run?.title ?? "none is running"),
            ((page.reports.isEmpty ? "Nobody" : page.reports.map(names).joined(separator: ", ")) + (page.reports.count > 1 ? " report to it" : " reports to it"),
             page.reports.isEmpty ? "Nobody is left without a boss" : "They will report to \(names(page.heir))"),
            ("Its open items go to \(names(page.heir))", (page.openItems == 0 ? "It has none now. " : "\(page.openItems) now. ") + "Its history and costs are kept"),
        ]
    }
}

/// Who the engine says stopped a run, when it was not asked by hand.
public enum CrewStop {
    public static let pause = "role"
    public static let cap = "budget"
}
