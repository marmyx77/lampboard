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
    /// The roles being set up, not in the team yet.
    public var drafts: [CrewDraft]
    /// Every role starts by itself: the person's word for the team (D404); nil from a machine
    /// that does not say.
    public var rolesRun: Bool?
    /// lampd's engine runs this project: it looks at the Registro, runs, and names it.
    public var engineOn: Bool?

    public init(project: String, at: Date, roles: [CrewRole], stopped: Bool = false, projectStopped: Bool = false, problem: String? = nil, drafts: [CrewDraft] = []) {
        self.project = project; self.at = at; self.roles = roles; self.stopped = stopped; self.projectStopped = projectStopped; self.problem = problem; self.drafts = drafts
    }

    public func role(_ slug: String) -> CrewRole? { roles.first { $0.slug == slug } }
}

/// A role being set up (T-L26): what was said of it, and which writing of it.
public struct CrewDraft: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var revision: Int
    public var fields: [String: Engine.JSON]
    public var savedAt: Date
    public init(id: String, revision: Int, fields: [String: Engine.JSON], savedAt: Date) { self.id = id; self.revision = revision; self.fields = fields; self.savedAt = savedAt }

    public func text(_ key: String) -> String {
        switch fields[key] {
        case .string(let text)?: return text
        default: return ""
        }
    }
}

/// One change of a role's files, as it is kept (T-L23).
public struct CrewRevision: Codable, Equatable, Sendable, Identifiable {
    public var seq: Int
    public var at: Date
    /// `person`, `disk`, a run…
    public var by: String
    public var run: String?
    public var summary: String
    /// `- ` what was, `+ ` what is.
    public var lines: [String]
    /// The question it opened, while the person has not answered it.
    public var item: String?
    /// The team's files of this role it changed, its sidecar among them when it changed the role's settings.
    public var paths: [String]?
    public var id: Int { seq }

    public init(seq: Int, at: Date, by: String, run: String? = nil, summary: String, lines: [String] = [], item: String? = nil, paths: [String]? = nil) {
        self.seq = seq; self.at = at; self.by = by; self.run = run; self.summary = summary; self.lines = lines; self.item = item; self.paths = paths
    }

    /// The restores that take this role back to it, one file each, without touching another role's.
    public func restores(project: String, role: String) -> [CrewAsk] {
        (paths ?? []).map { CrewAsk(.restore, project: project, role: role, path: $0, seq: seq) }
    }

    /// «you, today 08:12».
    public func who(clock: CrewWords.Clock, now: Date) -> String {
        let name = by == "person" ? "you" : by == "disk" ? "on the disk" : run.map { "a run, \($0)" } ?? by
        return name + ", " + clock.day(at, now: now)
    }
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
    /// The account it runs on is at its quota, in lampd's words, and until when (J3): a wake of it
    /// waits for that, though nothing of the role's own holds it.
    public var quota: String?
    public var quotaUntil: Date?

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
    /// A retry that counts down: when it goes by itself; the person may start it now (E-T14).
    public var retryAt: Date?
    public init(title: String, why: String, task: String? = nil, wake: String? = nil, retryAt: Date? = nil) {
        self.title = title; self.why = why; self.task = task; self.wake = wake; self.retryAt = retryAt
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

/// A piece of work this role watches (A-M15).
public struct CrewWatch: Codable, Equatable, Sendable, Identifiable {
    public var item: String
    public var title: String
    public var instructions: String?
    /// The stop it was woken for last, when it was.
    public var lastStop: String?
    /// Its work is closed: the watch has nothing left to look at (A-M15); nil from a lampd before.
    public var resolved: Bool?
    public var id: String { item }
    public init(item: String, title: String, instructions: String? = nil, lastStop: String? = nil, resolved: Bool? = nil) {
        self.item = item; self.title = title; self.instructions = instructions; self.lastStop = lastStop; self.resolved = resolved
    }

    /// The watches as the role's page shows them (A-M15): those still looking first, those whose
    /// work is closed folded apart, as Paperclip folds a watchdog's source-resolved runs.
    public static func fold(_ watches: [CrewWatch]) -> (watching: [CrewWatch], resolved: [CrewWatch]) {
        (watches.filter { $0.resolved != true }, watches.filter { $0.resolved == true })
    }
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
    /// What it may do: `propose`, `assign`, and the engine's switches by name.
    public var may: [String: Bool]
    /// How Claude Code runs for it, when it runs Claude Code (E-E33); nil from a lampd before.
    public var engine: ClaudeEngine.Selection?
    /// Its model, said by the person or not, and what a picker offers (E-N6); nil from a lampd before.
    public var model: RoleModel?
    /// Its effort, said by the person or not (T-L29); nil from a lampd before.
    public var effort: RoleEffort?
    /// The adapter teams.json starts its runs on: `claude`, `command`… (T-L29); nil when it names none (the role's file says) or from a lampd before.
    public var adapter: String?
    /// Who answers to it: they lose their boss if it goes.
    public var reports: [String]
    public var openItems: Int
    public var heir: String
    public var hasCosts: Bool
    /// What it watches (A-M15); nil from a lampd that has no watchdogs.
    public var watches: [CrewWatch]?
    /// Its own clock, as lampd runs it; nil when it has none, or the machine does not say.
    public var clock: CrewClock?
    /// The last time it was woken, and by what, in a person's words.
    public var lastWakeAt: Date?
    public var lastWakeWhy: String?
    /// Whether lampd starts it by itself now, and why not when it does not.
    public var startsBy: String?

    public init(project: String, at: Date, role: CrewRole, line: [CrewLine] = [], messages: [CrewMessage] = [], runs: [CrewRun] = [], skips: [CrewSkip] = [],
                unsure: CrewRun? = nil, may: [String: Bool] = [:], reports: [String] = [], openItems: Int = 0, heir: String = "you", hasCosts: Bool = false) {
        self.project = project; self.at = at; self.role = role; self.line = line; self.messages = messages; self.runs = runs; self.skips = skips
        self.unsure = unsure; self.may = may; self.reports = reports; self.openItems = openItems; self.heir = heir; self.hasCosts = hasCosts
    }
}
