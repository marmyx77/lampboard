import Foundation

/// A project's team as a phone lists it: the chart as a list, a lamp and words per
/// role, what its cap says of it.
extension Pocket {

    public enum Lamp: String, Sendable { case idle, working, awaiting, waiting, paused, stopped, ghost, off, ready }
    public enum Tone: String, Sendable { case plain, held, working, awaiting, failed }
    public enum Heat: String, Sendable { case plain, hot, over }

    public struct Said: Equatable, Sendable {
        public var lamp: Lamp
        public var text: String
        public var tone: Tone
        public init(_ lamp: Lamp, _ text: String, _ tone: Tone = .plain) { self.lamp = lamp; self.text = text; self.tone = tone }
    }

    public static func words(_ hold: Hold) -> String {
        switch hold {
        case .manual: return "Paused by you"
        case .cap: return "Weekly cap reached"
        case .stop: return "STOP is on"
        case .projectStop: return "Project paused"
        case .setup: return "Not finished"
        }
    }

    /// The holds in one order, whatever order they came in.
    public static func holds(_ role: Role) -> [Hold] { Hold.allCases.filter(role.holds.contains) }

    /// What holds it is said before what it does; that its run still goes is the run card's to say.
    public static func said(_ role: Role) -> Said {
        switch role.life {
        case .proposed: return Said(.ghost, "Waiting for your yes", .held)
        case .leaving: return Said(.off, "Leaving, waits for its last run to end")
        default: break
        }
        let held = holds(role)
        if !held.isEmpty { return Said(.paused, held.map(words).joined(separator: " + "), .held) }
        if let run = role.run {
            if run.stopAsked != nil { return Said(.waiting, "Stopping…", .held) }
            if let quiet = quietMinutes(run) { return Said(.working, "Quiet for \(quiet) min", .working) }
            return Said(.working, run.title, .working)
        }
        switch role.life {
        case .preparing: return Said(.waiting, "Getting ready", .held)
        case .testing(_, let now): return Said(.waiting, "Being tested" + (now.map { ", \($0)" } ?? ""), .held)
        case .failed(let failure): return Said(.stopped, failure.title, .failed)
        case .stopped(let runs, _, _): return Said(.stopped, "Stopped after \(runs) bad run\(runs == 1 ? "" : "s")", .failed)
        default: break
        }
        if let needs = role.needs { return Said(.awaiting, "Asked you: " + needs, .awaiting) }
        if let waits = role.waits { return Said(.waiting, waits) }
        return Said(.idle, "Resting")
    }

    public static func quietMinutes(_ run: Run) -> Int? { run.quiet.map { Int($0 / 60) }.flatMap { $0 > 0 ? $0 : nil } }

    /// How near its cap it is; nil when what it spent is not known.
    public static func heat(_ cap: Cap) -> Heat? {
        if cap.reached { return .over }
        guard let spent = cap.spent, cap.limit > 0 else { return nil }
        return spent >= cap.limit ? .over : spent * 100 >= cap.limit * 80 ? .hot : .plain
    }

    /// «180k of 400k tokens this week».
    public static func cost(_ cap: Cap) -> String {
        guard let spent = cap.spent else { return "cap \(tokens(cap.limit)) tokens a week, not counted yet" }
        return "\(tokens(spent)) of \(tokens(cap.limit)) tokens this week"
    }

    public struct TeamRow: Equatable, Sendable, Identifiable {
        public var id: String
        /// Under its boss: 0 the director, 1 and 2 further in, never more.
        public var level: Int
        public var mark: String
        public var said: Said
        public var cost: String?
        public var heat: Heat
        /// Its machine does not answer, or what is shown is old.
        public var faded: Bool
        public var ghost: Bool
    }

    /// The team's list, and what the person is told at its head.
    public struct Team: Equatable, Sendable {
        public var you: String
        public var rows: [TeamRow]
        public var more: Int
        public var pauseAll: PauseAll

        public enum PauseAll: Equatable, Sendable { case pause, resume, none }
    }

    /// How many rows a long team shows until the rest is asked for.
    public static let shown = 13

    public static func team(_ roles: [Role], machines: [Machine], all: Bool = false) -> Team {
        let ordered = chart(roles)
        let rows = ordered.map { role, level -> TeamRow in
            let machine = machines.first { $0.id == role.machine }
            return TeamRow(id: role.slug, level: min(level, 2), mark: machine?.mark ?? "", said: said(role), cost: role.cap.map(cost),
                           heat: role.cap.flatMap(heat) ?? .plain, faded: machine.map { $0.reach != .here } ?? false, ghost: role.proposal != nil)
        }
        let needing = roles.filter { $0.needs != nil || $0.proposal != nil }.count
        let cut = all || rows.count <= shown ? rows : Array(rows.prefix(shown))
        let pausable = roles.filter { mayPauseWithAll($0) }
        let pauseAll: Team.PauseAll = roles.contains(where: \.pausedWithAll) ? .resume : pausable.isEmpty ? .none : .pause
        return Team(you: needing == 0 ? "Nothing needs you here" : "\(needing) need\(needing == 1 ? "s" : "") you here", rows: cut, more: rows.count - cut.count, pauseAll: pauseAll)
    }

    /// «Pause all» leaves alone a role already held, one that does not work, one not added yet.
    public static func mayPauseWithAll(_ role: Role) -> Bool {
        guard role.holds.isEmpty else { return false }
        switch role.life {
        case .proposed, .failed, .stopped, .leaving: return false
        default: return true
        }
    }

    /// The boss first, then each under its own; nobody is lost to a boss that is not there or to a ring.
    static func chart(_ roles: [Role]) -> [(Role, Int)] {
        var out: [(Role, Int)] = []
        var seen: Set<String> = []
        let slugs = Set(roles.map(\.slug))
        func visit(_ role: Role, _ level: Int) {
            guard seen.insert(role.slug).inserted else { return }
            out.append((role, level))
            for next in roles where next.boss == role.slug { visit(next, level + 1) }
        }
        for role in roles where role.boss.map({ !slugs.contains($0) }) ?? true { visit(role, 0) }
        for role in roles { visit(role, 0) }
        return out
    }
}
