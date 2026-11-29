import Foundation
import LampBoardCore

/// The teams on the Registro's round (§9, §13 step 8), when the executor is on
/// and only for the projects the configuration names in `teams`:
///
/// - each Org chart director is offered a wake when its digest changed of
///   class; `WakeBrake` decides (`team wake`), and a wake it lets go is started
///   as a task with the digest as its instructions (`task start`); the task's
///   end says `team done`;
/// - a director's session is rotated between wakes, from the handoff note,
///   when `SessionRotation` says so (Claude Code only: it reads the transcript);
/// - the assigned-work invariant runs against the live runs the executor
///   knows: a project's absences are one problem, closed by a passing probe.
///
/// A director whose last start or run was cut short is not woken again by
/// itself: the person resumes it, or «Director not responding» tells them.
public struct TeamWaker {

    public let paths: LampDPaths
    public var executor: TaskExecutor

    public init(paths: LampDPaths, executor: TaskExecutor) {
        self.paths = paths
        self.executor = executor
    }

    /// The live waker, or nil when this machine has no `systemd-run`.
    public static func live(paths: LampDPaths, config: LampDConfig,
                            environment: [String: String] = ProcessInfo.processInfo.environment) -> TeamWaker? {
        guard let executor = TaskExecutor.live(paths: paths, config: config, environment: environment) else { return nil }
        return TeamWaker(paths: paths, executor: executor)
    }

    public enum Wake: Equatable, Sendable {
        /// Nothing asked: no new digest, nothing waiting, or a director that cannot be run.
        case none(String)
        /// The brake said skip or hold.
        case verdict(String)
        case started(TaskExecutor.Outcome)
    }

    /// One round for the teams; the Registro's events it makes (the absences).
    public func round(now: Date, enabled: Set<String>, teams: TeamsConfig, stopped: Bool,
                      projectStopped: (String) -> Bool = { _ in false }) -> (wakes: [String: Wake], events: [RegistroEvent]) {
        executor.reap(now: now)
        // The deferred tasks whose answers are all in, before any new wake.
        if !stopped { executor.resumeAnswered(now: now, enabled: enabled, projectStopped: projectStopped) }
        var wakes: [String: Wake] = [:]
        var events: [RegistroEvent] = []
        for (project, team) in teams.projects.sorted(by: { $0.key < $1.key }) where enabled.contains(project) {
            // A project stopped alone wakes nobody; the others go on.
            let halted = stopped || projectStopped(project)
            if team.mode == .org, let director = team.director {
                wakes[project] = halted && !stopped ? .none("\(project) is stopped") : wake(project: project, team: team, director: director, now: now)
            }
            events += absences(project: project, team: team, now: now, stopped: halted)
        }
        return (wakes, events)
    }

    // MARK: the director

    public func wake(project: String, team: TeamsConfig.Team, director: String, now: Date) -> Wake {
        guard let folder = team.folder else { return .none("\(project) names no folder in teams.json") }
        if executor.latest(project: project, role: director)?.status == .unknown {
            return .none("the director's last start or run was cut short: lampd task resume")
        }
        let key = "\(project)/\(director)"
        let ledger = TeamCommand.Ledgers(paths: paths).load()[key] ?? WakeBrake.Ledger()
        let digest = TeamCommand.digest(RegistroStore(paths: paths).state(), project: project, ledger: ledger, now: now, role: director)
        let trigger: WakeBrake.Trigger?
        if !ledger.pending.isEmpty {
            // Wakes already waiting: looked at again, none added.
            trigger = nil
        } else if digest.isEmpty {
            return .none("no digest")
        } else if digest.fingerprint != ledger.lastFingerprint || Self.endedSinceLastLook(ledger) {
            // A new digest; or the one a run just ended on, asked once, which
            // the brake skips when it is the digest the run already read.
            trigger = .digest
        } else {
            return .none("the same digest, already looked at")
        }
        let verdict = TeamCommand.wake(paths: paths, project: project, role: director, trigger: trigger, now: now)
        guard verdict.code == 0 else { return .verdict(verdict.text) }
        let digestLines = verdict.text.split(separator: "\n", omittingEmptySubsequences: false).dropFirst(2).map(String.init)

        let adapter = team.adapter ?? .claude
        var session: String?
        var instructionsAtStart: String?
        var rotatedFrom: String?
        var note: String?
        if let last = executor.lastSession(project: project, role: director) {
            session = last.session
            instructionsAtStart = last.instructionsAtStart
        }
        // Rotation between turns, from the handoff (§9): Claude Code's transcript says when.
        if adapter == .claude, let old = session {
            let collect = RegistroCollect(paths: paths)
            let current = RegistroCollect.instructionsFingerprint(folder) ?? "none"
            if let tokens = collect.tokens(session: old, since: nil),
               SessionRotation.decide(tokens, now: now, instructionsAtStart: instructionsAtStart, instructionsNow: current) != nil,
               let handoff = collect.handoff(session: old), SessionHandoff.hasHistory(handoff) {
                note = handoff
                rotatedFrom = old
                session = nil
            }
        }
        if session == nil { instructionsAtStart = RegistroCollect.instructionsFingerprint(folder) ?? "none" }

        let spec = TaskSpec(id: Self.taskId(project: project, role: director, now: now), adapter: adapter, folder: folder,
                            instructions: Self.instructions(project: project, director: director, digest: digestLines, handoff: note),
                            session: session, maxTurns: team.maxTurns, tokenBudget: team.tokens, configDir: team.configDir,
                            command: adapter == .command ? team.command : nil)
        let outcome = executor.start(spec, origin: .auto, team: .init(project: project, role: director),
                                     rotatedFrom: rotatedFrom, instructionsAtStart: instructionsAtStart, now: now)
        if case .launched = outcome {
            executor.supersedeDeferred(project: project, role: director, by: spec.id, now: now)
            // What the person gave the director went with this wake's digest:
            // it has it, and nothing carries it a second time.
            let store = RegistroStore(paths: paths)
            let carried = store.state().all.filter { RegistroDigest.givenToDirector($0, director: director) && $0.item.owner.project == project }
            try? store.append(carried.map { RegistroEvent(at: now, .handed(item: $0.item.id, session: "wake", outcome: .delivered, detail: nil)) })
            // And the answers its digest says, that nothing had carried to it.
            let reach = ItemReach(paths: paths, state: store.state())
            let told = RegistroDigest.answered(store.state(), project: project, since: ledger.running?.startedAt ?? ledger.runs.first?.startedAt)
                .filter { !$0.delivery.delivered && reach.answers(director, for: $0) }
            try? store.append(told.map { RegistroEvent(at: now, .delivery(item: $0.item.id, session: "wake", outcome: .delivered, detail: nil)) })
        }
        switch outcome {
        case .launched, .launchTimedOut:
            // A timed-out start may be running: the brake keeps it as running.
            break
        case .refused, .parked, .launchFailed:
            _ = TeamCommand.done(paths: paths, project: project, role: director, failed: true, progress: false, now: now)
        }
        return .started(outcome)
    }

    /// A run ended after the brake last wrote anything down.
    static func endedSinceLastLook(_ ledger: WakeBrake.Ledger) -> Bool {
        guard ledger.running == nil, let ended = ledger.runs.first?.finishedAt else { return false }
        return ended > (ledger.skips.first?.at ?? .distantPast)
    }

    static func taskId(project: String, role: String, now: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd-HHmmss"
        func clean(_ s: String) -> String { String(s.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }) }
        return String("\(clean(project))-\(clean(role))-\(f.string(from: now))".prefix(80))
    }

    /// The director's wake: the digest, and how to answer it.
    static func instructions(project: String, director: String, digest: [String], handoff: String?) -> String {
        var parts: [String] = []
        if let handoff { parts.append("Your previous session's handoff note:\n\n" + handoff) }
        parts.append("""
        You are \(director), the director of \(project). You are woken because something changed of class since your last wake:

        \(digest.joined(separator: "\n"))

        Settle what you can yourself, under the project's directives. In your final answer:
        - for a blocked item you settle or have an opinion on, one line: NOTE <item-id>: <your decision or opinion>
        - only for a step the person alone can take, these lines: QUESTION FOR YOU: <the question>, then PROPOSAL: <what you recommend>, then DEADLINE: <yyyy-MM-dd HH:mm>
        Then one or two sentences on what you did. Nothing else is needed.
        """)
        return parts.joined(separator: "\n\n")
    }

    // MARK: the invariant

    /// The assigned-work invariant for one project: its absences are one problem,
    /// failing while there is any, passing when there is none (D207).
    public func absences(project: String, team: TeamsConfig.Team, now: Date, stopped: Bool) -> [RegistroEvent] {
        let state = RegistroStore(paths: paths).state()
        var intents: [String: AssignedWork.Intent] = [:]
        for (key, ledger) in TeamCommand.Ledgers(paths: paths).load() where key.hasPrefix(project + "/") && !ledger.pending.isEmpty {
            intents[String(key.dropFirst(project.count + 1))] = .queuedWake
        }
        let facts = AssignedWork.Facts(now: now, liveRuns: executor.liveRuns(project: project), intents: intents, stopped: stopped,
                                       directed: directed(project: project, team: team))
        let violations = AssignedWork.violations(state, project: project, facts: facts)
        let key = AssignedWork.key(project)
        var out: [RegistroEvent] = []
        for entry in state.all where entry.isOpen && entry.item.kind == .problem {
            guard let known = entry.item.identityKey else { continue }
            if known == key { out.append(RegistroEvent(at: now, .probe(identityKey: key, ok: violations.isEmpty))) }
            // One for each item, as it was until 2.6.1: the project's signal says it now.
            if known.hasPrefix(key + ":") { out.append(RegistroEvent(at: now, .probe(identityKey: known, ok: true))) }
        }
        if !violations.isEmpty, state.current(identity: key)?.isOpen != true {
            out.append(RegistroEvent(at: now, .created(AssignedWork.problem(violations, project: project, account: team.account ?? "default", now: now))))
        }
        return out
    }

    /// Whether what is blocked here goes to a director that is started for it, and
    /// whose last run did not fail: a run cut short or failed is not tried again by itself.
    func directed(project: String, team: TeamsConfig.Team) -> Bool {
        guard team.mode == .org, let director = team.director, team.folder != nil else { return false }
        switch executor.latest(project: project, role: director)?.status {
        case .failed, .unknown: return false
        default: return true
        }
    }
}

extension TaskExecutor {
    /// The executor of this machine: `systemd-run`, this binary, the caps of the
    /// configuration, the account's windows read as `lampd usage` reads them.
    /// Nil without `systemd-run`.
    public static func live(paths: LampDPaths, config: LampDConfig, environment: [String: String]) -> TaskExecutor? {
        guard let tool = SystemdRunLauncher.locate(environment: environment) else { return nil }
        let me = (try? FileManager.default.destinationOfSymbolicLink(atPath: "/proc/self/exe"))
            ?? URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path
        var passed: [String: String] = [:]
        for key in ["HOME", "PATH", "LANG", AppConfig.homeOverrideVariable] {
            if let value = environment[key], !value.isEmpty { passed[key] = value }
        }
        return TaskExecutor(paths: paths, launcher: SystemdRunLauncher(tool: tool), selfPath: me, settings: config.caps,
                            windows: ExecutorWindows.reader(paths: paths, name: config.name), environment: passed)
    }
}
