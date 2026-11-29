import Foundation

/// A run as a person sees it while it goes, or just after: what it is doing,
/// and how long it has written nothing.
public struct RunRow: Codable, Equatable, Sendable {
    /// `<execution>#<n>`.
    public var run: String
    public var project: String?
    public var role: String?
    public var item: String?
    public var account: String
    /// `RunState`, in its words.
    public var state: String
    /// Which try of its work it is, from 1; how many there are.
    public var attempt: Int
    public var tries: Int
    public var startedAt: Date?
    public var endedAt: Date?
    /// Nil when nothing fresh says what it does, and for a run that is over.
    public var live: RunLive?
    public var quiet: RunSilence.Summary
    /// The run's last words, once it has ended: never of one that goes.
    public var finalText: String?

    public init(run: String, project: String? = nil, role: String? = nil, item: String? = nil, account: String, state: String, attempt: Int, tries: Int,
                startedAt: Date? = nil, endedAt: Date? = nil, live: RunLive? = nil, quiet: RunSilence.Summary, finalText: String? = nil) {
        self.run = run
        self.project = project
        self.role = role
        self.item = item
        self.account = account
        self.state = state
        self.attempt = attempt
        self.tries = tries
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.live = live
        self.quiet = quiet
        self.finalText = finalText
    }
}

/// The runs going on a machine, or the one asked for.
public struct RunsPayload: Codable, Equatable, Sendable {
    /// The machine's own clock when it answered: every age is counted to it.
    public var asOf: Date
    public var runs: [RunRow]
    /// Why the runs cannot be known, when they cannot: `runs` is then empty and says nothing.
    public var problem: String?

    public init(asOf: Date, runs: [RunRow], problem: String? = nil) {
        self.asOf = asOf
        self.runs = runs
        self.problem = problem
    }
}

/// Which runs: all that go, or one, whatever became of it.
public struct RunsQuery: Codable, Equatable, Sendable {
    public var run: String?
    public init(run: String? = nil) { self.run = run }
    public var problem: String? { run.map { RunName($0) == nil } == true ? "not a run" : nil }
}

/// What the person says of a run that is quiet: of that run and of no other.
public struct RunQuiet: Codable, Equatable, Sendable {
    public var run: String
    public var decision: RunSilence.Decision
    /// `snooze`: until when.
    public var until: Date?

    public init(run: String, decision: RunSilence.Decision, until: Date? = nil) {
        self.run = run
        self.decision = decision
        self.until = until
    }

    public var problem: String? {
        if RunName(run) == nil { return "not a run" }
        if decision == .snooze, until == nil { return "until when" }
        return nil
    }
}
