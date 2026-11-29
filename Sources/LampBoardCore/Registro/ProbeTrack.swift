import Foundation

/// A problem's probe runs, enough to say its phase at any moment.
public struct ProbeTrack: Sendable, Hashable {
    /// Silent checking before a failure shows (§3.3).
    public static let grace: TimeInterval = 15 * 60
    /// Probe runs that must pass in a row before Back becomes History.
    public static let watchRuns = 2
    /// Down more than this share of a window is Broken even when no episode
    /// outlasts the grace (I2).
    public static let flapShare = 0.2
    public static let flapWindow: TimeInterval = 2 * 3600

    public var downSince: Date?
    public var confirmedBroken = false
    public var okStreak = 0
    public var lastRun: Date?
    public var lastError: Date?
    /// Past down episodes, for the flapping rule and «intermittent».
    public var episodes: [Episode] = []

    public struct Episode: Sendable, Hashable {
        public var start: Date
        public var end: Date
    }

    public init() {}

    /// The same problem again: a new episode starts, the past ones stay, so
    /// that drops shorter than the grace still add up (I2).
    func reopened(at: Date) -> ProbeTrack {
        var next = ProbeTrack()
        next.episodes = episodes
        next.downSince = at
        return next
    }

    mutating func record(ok: Bool?, at: Date) {
        lastRun = at
        guard let ok else { lastError = at; return }
        lastError = nil
        if ok {
            if let since = downSince {
                episodes.append(Episode(start: since, end: at))
                if at.timeIntervalSince(since) >= Self.grace { confirmedBroken = true }
                downSince = nil
            }
            okStreak += 1
        } else {
            okStreak = 0
            if downSince == nil { downSince = at }
            if let since = downSince, at.timeIntervalSince(since) >= Self.grace { confirmedBroken = true }
            if flapping(now: at) { confirmedBroken = true }
        }
    }

    /// A probe passed and the item may leave: either it never showed (still
    /// inside the grace, not flapping) or it passed `watchRuns` in a row after
    /// showing.
    func recovered(grace: TimeInterval) -> Bool {
        guard downSince == nil else { return false }
        if !confirmedBroken && !flapping(now: lastRun ?? .distantPast) { return true }
        return okStreak >= Self.watchRuns
    }

    /// Down time in the last window, as a share of it.
    public func downShare(now: Date) -> Double {
        let from = now.addingTimeInterval(-Self.flapWindow)
        var down: TimeInterval = 0
        for episode in episodes where episode.end > from {
            down += episode.end.timeIntervalSince(max(episode.start, from))
        }
        if let since = downSince { down += now.timeIntervalSince(max(since, from)) }
        return down / Self.flapWindow
    }

    public func flapping(now: Date) -> Bool { downShare(now: now) > Self.flapShare }

    /// The phase at `now`, given how often the probe should run.
    public func phase(now: Date, every: TimeInterval?, closed: Bool) -> ProblemPhase {
        if closed { return .history }
        if lastError != nil { return .cantTell }
        if let every, let last = lastRun ?? downSince, now.timeIntervalSince(last) > every + max(60, every * 0.5) {
            return .cantTell
        }
        if let since = downSince {
            if confirmedBroken || now.timeIntervalSince(since) >= Self.grace || flapping(now: now) { return .broken }
            return .checking
        }
        return confirmedBroken || flapping(now: now) ? .back : .checking
    }
}
