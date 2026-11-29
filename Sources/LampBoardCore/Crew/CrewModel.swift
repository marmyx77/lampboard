import Foundation

/// A project's roles as the machine keeps them.
public struct CrewTeam: Codable, Equatable, Sendable {
    public var project: String
    public var at: Date
    public var roles: [CrewRole]
    /// The whole machine is stopped; this project is.
    public var stopped: Bool
    public var projectStopped: Bool
    /// Why the roles' life cannot be read: they are then as the team says, and no more.
    public var problem: String?

    public init(project: String, at: Date, roles: [CrewRole], stopped: Bool = false, projectStopped: Bool = false, problem: String? = nil) {
        self.project = project; self.at = at; self.roles = roles; self.stopped = stopped; self.projectStopped = projectStopped; self.problem = problem
    }

    public func role(_ slug: String) -> CrewRole? { roles.first { $0.slug == slug } }
}

/// One role as it stands: its life, what holds it, its run.
public struct CrewRole: Codable, Equatable, Sendable {
    public var slug: String
    public var state: RoleState
    public var holds: [RoleHold]
    public var version: Int
    /// Fixed words of the engine's, never a provider's.
    public var error: String?
    /// The test failed and waits for a change of the person's.
    public var parked: Bool
    /// When the next try is, when there is one by itself.
    public var retryAt: Date?
    /// What a stop, an end waits for.
    public var pendingReason: String?
    /// Somebody is working on its state now.
    public var busy: Bool
    /// Its own test may not be read off its work: whether it was ever tried here.
    public var tested: Date?
    public var run: CrewRun?
    /// Runs and wakes that wait for it.
    public var inLine: Int
    /// Who breaks its chain, in words; the managers kept still above it.
    public var chain: String?
    public var pausedBosses: [String]
    public var cap: CrewCap?
    /// Whether lampd itself runs this role when woken.
    public var runsHere: Bool

    public init(slug: String, state: RoleState = .ready, holds: [RoleHold] = [], version: Int = 1, error: String? = nil, parked: Bool = false, retryAt: Date? = nil,
                pendingReason: String? = nil, busy: Bool = false, tested: Date? = nil, run: CrewRun? = nil, inLine: Int = 0, chain: String? = nil, pausedBosses: [String] = [],
                cap: CrewCap? = nil, runsHere: Bool = false) {
        self.slug = slug; self.state = state; self.holds = holds; self.version = version; self.error = error; self.parked = parked; self.retryAt = retryAt
        self.pendingReason = pendingReason; self.busy = busy; self.tested = tested; self.run = run; self.inLine = inLine; self.chain = chain
        self.pausedBosses = pausedBosses; self.cap = cap; self.runsHere = runsHere
    }
}

/// A role's cap, as the caps' book sees it.
public struct CrewCap: Codable, Equatable, Sendable {
    public var policy: BudgetPolicy
    /// Nil when it is not known, never zero.
    public var spent: Int?
    public var state: String
    /// When its window begins again; nil for one that rolls.
    public var back: Date?
    /// The question open for it, and what a raise would offer.
    public var incident: String?
    public var suggested: Int

    public init(policy: BudgetPolicy, spent: Int?, state: String, back: Date? = nil, incident: String? = nil, suggested: Int = 0) {
        self.policy = policy; self.spent = spent; self.state = state; self.back = back; self.incident = incident; self.suggested = suggested
    }
}

/// A run of a role: going, or ended.
public struct CrewRun: Codable, Equatable, Sendable {
    /// `<task>#<n>`, and the task.
    public var run: String
    public var task: String
    public var title: String
    public var state: RunState
    /// The task, when it waits or stopped: `deferred`, `suspended`, `unknown`…
    public var status: String?
    public var startedAt: Date?
    public var endedAt: Date?
    public var attempt: Int
    public var tries: Int
    /// Who woke it and why: «director, by task».
    public var wokenBy: String?
    public var wokenAt: Date?
    public var live: RunLive?
    public var quiet: RunSilence.Summary?
    public var stopAskedAt: Date?
    public var stopBy: String?
    /// How it ended: the class of the failure, the engine's own detail.
    public var cause: String?
    public var detail: String?
    /// What was asked, its first words; its last ones, once it has ended.
    public var asked: String?
    public var finalText: String?
    /// What it goes on from, when the person wants: nothing to go on from otherwise.
    public var canGoOn: Bool

    public init(run: String, task: String, title: String, state: RunState, status: String? = nil, startedAt: Date? = nil, endedAt: Date? = nil,
                attempt: Int = 1, tries: Int = 1, wokenBy: String? = nil, wokenAt: Date? = nil, live: RunLive? = nil, quiet: RunSilence.Summary? = nil,
                stopAskedAt: Date? = nil, stopBy: String? = nil, cause: String? = nil, detail: String? = nil, asked: String? = nil,
                finalText: String? = nil, canGoOn: Bool = false) {
        self.run = run; self.task = task; self.title = title; self.state = state; self.status = status; self.startedAt = startedAt; self.endedAt = endedAt
        self.attempt = attempt; self.tries = tries; self.wokenBy = wokenBy; self.wokenAt = wokenAt; self.live = live; self.quiet = quiet
        self.stopAskedAt = stopAskedAt; self.stopBy = stopBy; self.cause = cause; self.detail = detail; self.asked = asked
        self.finalText = finalText; self.canGoOn = canGoOn
    }
}

/// One thing in line: a run that waits, or a wake that waits for one.
public struct CrewLine: Codable, Equatable, Sendable {
    public var title: String
    public var why: String
    /// A run's task, to take it out; nil for a wake.
    public var task: String?
    public var wake: String?
    public init(title: String, why: String, task: String? = nil, wake: String? = nil) {
        self.title = title; self.why = why; self.task = task; self.wake = wake
    }
}

/// A message a role reads at its next run.
public struct CrewMessage: Codable, Equatable, Sendable {
    public var wake: String
    public var text: String
    public var by: String
    public var at: Date
    /// A run has it already: it is too late to take it back.
    public var taken: Bool
    public init(wake: String, text: String, by: String, at: Date, taken: Bool = false) {
        self.wake = wake; self.text = text; self.by = by; self.at = at; self.taken = taken
    }
}

/// Why it did not run, once.
public struct CrewSkip: Codable, Equatable, Sendable {
    public var title: String
    public var at: Date
    public var why: String
    public init(title: String, at: Date, why: String) { self.title = title; self.at = at; self.why = why }
}

/// Everything a role's page shows beside its settings and its files.
public struct CrewRolePage: Codable, Equatable, Sendable {
    public var project: String
    public var at: Date
    public var role: CrewRole
    public var line: [CrewLine]
    public var messages: [CrewMessage]
    public var runs: [CrewRun]
    public var skips: [CrewSkip]
    /// The run nobody knows the end of.
    public var unsure: CrewRun?
    public var mayPropose: Bool
    /// Who answers to it: they lose their boss if it goes.
    public var reports: [String]
    public var openItems: Int
    public var heir: String
    public var hasCosts: Bool

    public init(project: String, at: Date, role: CrewRole, line: [CrewLine] = [], messages: [CrewMessage] = [], runs: [CrewRun] = [], skips: [CrewSkip] = [],
                unsure: CrewRun? = nil, mayPropose: Bool = true, reports: [String] = [], openItems: Int = 0, heir: String = "you", hasCosts: Bool = false) {
        self.project = project; self.at = at; self.role = role; self.line = line; self.messages = messages; self.runs = runs; self.skips = skips
        self.unsure = unsure; self.mayPropose = mayPropose; self.reports = reports; self.openItems = openItems; self.heir = heir; self.hasCosts = hasCosts
    }
}
