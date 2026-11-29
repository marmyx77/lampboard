import Foundation
import LampBoardCore

/// A transient unit the executor asks systemd for: one run of one task.
public struct TransientUnit: Equatable, Sendable {
    public var name: String
    public var command: [String]
    public var directory: String
    public var environment: [String: String]
    /// systemd stops it past this, whatever the run does.
    public var maxSeconds: Int
}

public enum LaunchOutcome: Equatable, Sendable {
    case launched
    case failed(String)
    /// The launcher did not answer in time: the unit may exist.
    case timedOut
}

/// Starts a unit. Injected, so that a test never reaches systemd.
public protocol UnitLauncher {
    func launch(_ unit: TransientUnit) -> LaunchOutcome
}

/// `systemd-run --user --unit lampboard-task-<id> --collect …` (D179): lampd
/// launches nothing itself; systemd runs the task, `--collect` takes the unit
/// away when it ends, and `Restart=no` keeps a failed run from coming back.
public struct SystemdRunLauncher: UnitLauncher {
    public var tool: String
    public var deadline: TimeInterval

    public static let defaultDeadline: TimeInterval = 30

    public init(tool: String, deadline: TimeInterval = defaultDeadline) {
        self.tool = tool
        self.deadline = deadline
    }

    /// Where `systemd-run` is: `LAMPD_SYSTEMD_RUN`, then the usual places.
    public static func locate(environment: [String: String]) -> String? {
        if let named = environment["LAMPD_SYSTEMD_RUN"], !named.isEmpty { return named }
        let dirs = ["/usr/bin", "/bin"] + (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        return dirs.map { $0 + "/systemd-run" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public static func arguments(_ unit: TransientUnit) -> [String] {
        var out = ["--user", "--unit", unit.name, "--collect", "--quiet",
                   "--description", "LampBoard task \(unit.name.dropFirst(TaskExecutor.unitPrefix.count))",
                   "--property=Restart=no", "--property=RuntimeMaxSec=\(unit.maxSeconds)",
                   "--working-directory=\(unit.directory)"]
        for key in unit.environment.keys.sorted() { out.append("--setenv=\(key)=\(unit.environment[key]!)") }
        return out + ["--"] + unit.command
    }

    public func launch(_ unit: TransientUnit) -> LaunchOutcome {
        do {
            let result = try Command.run(tool, Self.arguments(unit), deadline: deadline)
            if result.succeeded { return .launched }
            let said = result.output.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
            return .failed("systemd-run exited \(result.status)\(said.isEmpty ? "" : ": " + String(said.prefix(300)))")
        } catch Command.Failure.timedOut {
            return .timedOut
        } catch let failure as Command.Failure {
            return .failed(failure.explanation)
        } catch {
            return .failed("\(error)")
        }
    }
}

/// The full executor (§10, §13 step 7): a task becomes a row, then a transient
/// unit; the unit runs `lampd task exec`, which runs the adapter, writes the
/// result, the Registro's items and the team's `done`. The row is written
/// before `systemd-run`; a start that times out, or a run that never says it
/// ended, is never started again by itself. A task that waits on the person
/// keeps no process alive (`defer`); `task resume` starts it again. Above a
/// cap it is suspended with one item (`ExecutorCaps`).
public struct TaskExecutor {

    public static let unitPrefix = "lampboard-task-"
    /// How long past its deadline a run that never said it ended is given up.
    public static let lostAfter: TimeInterval = 600

    public let paths: LampDPaths
    public var launcher: UnitLauncher
    /// The `lampd` the unit runs.
    public var selfPath: String
    public var settings: ExecutorCaps.Settings
    /// The account's windows for a task: injected, so that a test never asks the provider.
    public var windows: (TaskSpec) -> ExecutorCaps.Windows
    /// What the unit's process gets of this one's environment.
    public var environment: [String: String]
    public var deadline: TimeInterval

    public init(paths: LampDPaths, launcher: UnitLauncher, selfPath: String, settings: ExecutorCaps.Settings = .init(),
                windows: @escaping (TaskSpec) -> ExecutorCaps.Windows, environment: [String: String] = [:],
                deadline: TimeInterval = TaskRunner.defaultDeadline) {
        self.paths = paths
        self.launcher = launcher
        self.selfPath = selfPath
        self.settings = settings
        self.windows = windows
        self.environment = environment
        self.deadline = deadline
    }

    public var ledger: TaskLedger { TaskLedger(paths: paths) }

    public enum Outcome: Equatable, Sendable {
        case launched(run: Int, unit: String)
        case refused(String)
        /// Held by a cap or a quota: the item that says so.
        case parked(item: String, reason: String)
        case launchFailed(String)
        case launchTimedOut

        public var line: String {
            switch self {
            case .launched(let run, let unit): return "launched run \(run) as \(unit)"
            case .refused(let why): return why
            case .parked(let item, let reason): return "suspended: \(reason) (item \(item))"
            case .launchFailed(let why): return "the launch failed: \(why)"
            case .launchTimedOut: return "systemd-run did not answer: the run may exist, and is never started again by itself"
            }
        }

        /// `lampd task start`'s exit: 0 launched, 3 held, 1 otherwise.
        public var exitCode: Int32 {
            switch self {
            case .launched: return 0
            case .parked: return 3
            default: return 1
            }
        }
    }

    /// A task id is a unit name's tail: letters, digits, `.`, `_`, `-`.
    public static func validId(_ id: String) -> Bool {
        guard (1...80).contains(id.count), let first = id.first, first.isLetter || first.isNumber else { return false }
        return id.allSatisfy { ($0.isASCII && ($0.isLetter || $0.isNumber)) || $0 == "." || $0 == "_" || $0 == "-" }
    }

    public static func unitName(_ id: String) -> String { unitPrefix + id }

    /// Whose spending a task's runs are: the adapter and its account.
    public static func accountKey(_ spec: TaskSpec) -> String {
        switch spec.adapter {
        case .claude: return "claude:" + TaskRunner.account(spec)
        case .command:
            // The folder and the name: adapters are often each a `run` in a folder of their own.
            let parts = (spec.command ?? "").split(separator: "/").suffix(2)
            return "command:" + parts.joined(separator: "/")
        }
    }

    /// The project a task's items belong to.
    static func project(_ record: TaskRecord) -> String {
        record.team?.project ?? (record.spec.folder as NSString).lastPathComponent
    }

    // MARK: start

    public func start(_ spec: TaskSpec, origin: TaskRecord.Origin, team: TaskRecord.TeamRef? = nil,
                      rotatedFrom: String? = nil, instructionsAtStart: String? = nil, now: Date) -> Outcome {
        if let problem = spec.problem { return .refused(problem) }
        guard Self.validId(spec.id) else { return .refused("a task id is letters, digits, «.», «_» and «-», 80 at most") }
        let record = TaskRecord(id: spec.id, spec: spec, origin: origin, team: team, status: .ready,
                                rotatedFrom: rotatedFrom, instructionsAtStart: instructionsAtStart, at: now)
        return launch(record, now: now) { snapshot in
            guard let known = snapshot.tasks[spec.id] else { return nil }
            switch known.status {
            case .unknown:
                return "\(spec.id): its last start or run was cut short; it is never started again by itself: lampd task resume --id \(spec.id)"
            case .deferred: return "\(spec.id) waits on \(known.waitingOn.joined(separator: ", ")): lampd task resume --id \(spec.id)"
            case .suspended: return "\(spec.id) is suspended (\(known.reason ?? "a cap")): lampd task resume --id \(spec.id)"
            case .ready, .done, .failed: return nil
            }
        }
    }

    /// Starts a deferred, suspended, cut-short or ended task again, on its last
    /// session, told what the person answered meanwhile.
    /// - Parameter onlyIf: start it only if it still stands so when the lock
    ///   is taken: the round's own resume, which two rounds may both try.
    public func resume(id: String, now: Date, onlyIf: TaskRecord.Status? = nil) -> Outcome {
        let snapshot = ledger.snapshot()
        guard let known = snapshot.tasks[id] else { return .refused("no task \(id)") }
        var spec = known.spec
        let lastSession = snapshot.runs[id]?.reversed().compactMap(\.session).first
        if let lastSession {
            spec.session = lastSession
            spec.instructions = Self.resumedInstructions(known, state: RegistroStore(paths: paths).state())
        }
        var record = known
        record.spec = spec
        record.status = .ready
        record.reason = nil
        record.waitingOn = []
        record.rotatedFrom = nil
        record.at = now
        return launch(record, now: now) { current in
            guard let onlyIf, current.tasks[id]?.status != onlyIf else { return nil }
            return "\(id) is no longer \(onlyIf.rawValue)"
        }
    }

    /// The deferred tasks whose every item is answered, started again once, on
    /// the round (§10, `defer`): the resume is how the answer reaches a task
    /// with no live process. The answer's other road, `AnswerCourier`, carries
    /// it into a live session's box; so a task is resumed only when no answer
    /// it waits on was delivered or is being delivered, and its session has no
    /// box now. Each answer is claimed for the resume (`delivery` sending)
    /// before the launch, and settled after it, so the courier never sends it too.
    /// - Parameter enabled: the projects whose teams' tasks may resume; the
    ///   person's own tasks always may. A director's never: its next wake does it.
    @discardableResult
    public func resumeAnswered(now: Date, enabled: Set<String>, projectStopped: (String) -> Bool = { _ in false },
                               boxes: SessionBoxes? = nil) -> [String: Outcome] {
        let snapshot = ledger.snapshot()
        let store = RegistroStore(paths: paths)
        let state = store.state()
        let boxes = boxes ?? SessionBoxes(directory: paths.claudeDirectory + "/sessions")
        let teams = TeamsConfig.load(paths.teamsFile)
        var out: [String: Outcome] = [:]
        for record in snapshot.all where record.status == .deferred && !record.waitingOn.isEmpty {
            guard record.team.map({ enabled.contains($0.project) }) ?? (record.origin == .person) else { continue }
            // A director hears the answer in its next digest («The person
            // answered»), and that wake takes its session: not resumed here too.
            if let team = record.team, teams.projects[team.project]?.director == team.role { continue }
            let entries = record.waitingOn.compactMap { state[$0] }
            // A project stopped alone starts nothing again, a task of its team or one that asked in it.
            if record.team.map({ projectStopped($0.project) }) == true || entries.contains(where: { projectStopped($0.item.owner.project) }) { continue }
            guard entries.count == record.waitingOn.count, entries.allSatisfy({ $0.closed?.reason == .answered }),
                  entries.allSatisfy({ !$0.delivery.delivered && !$0.delivery.unknown }) else { continue }
            let session = snapshot.runs[record.id]?.reversed().compactMap(\.session).first
            if let session, boxes.find(session) != nil { continue }
            let road = session ?? "task:\(record.id)"
            let claims = entries.map { RegistroEvent(at: now, .delivery(item: $0.item.id, session: road, outcome: .sending,
                                                                        detail: "carried by the task's resume")) }
            guard (try? store.append(claims)) != nil else { continue }
            let outcome = resume(id: record.id, now: now, onlyIf: .deferred)
            out[record.id] = outcome
            switch outcome {
            case .launched:
                _ = try? store.append(entries.map { RegistroEvent(at: now, .delivery(item: $0.item.id, session: road, outcome: .delivered, detail: nil)) })
            case .refused:
                // Another round took it: its claim, its result.
                break
            default:
                _ = try? store.append(entries.map { RegistroEvent(at: now, .delivery(item: $0.item.id, session: road, outcome: .failed,
                                                                                     detail: "The task's resume did not start: \(outcome.line)")) })
            }
        }
        return out
    }

    static func resumedInstructions(_ record: TaskRecord, state: RegistroState) -> String {
        var lines: [String] = []
        for id in record.waitingOn {
            guard let entry = state[id] else { continue }
            if let answer = entry.answer {
                let said = entry.item.options.first { $0.id == answer }?.label ?? answer
                lines.append("- \(entry.item.title) → the person answered: \(said)")
            } else if entry.isOpen {
                lines.append("- \(entry.item.title) → not answered yet")
            } else {
                lines.append("- \(entry.item.title) → closed (\(entry.closed?.reason.rawValue ?? "?"))")
            }
        }
        let head = lines.isEmpty ? "You were stopped and are started again." : "Since you stopped:\n" + lines.joined(separator: "\n")
        return head + "\n\nGo on from where you stopped. Your task was:\n\n" + record.spec.instructions
    }

    /// The row, then the unit. `refusal` is asked under the lock, against the
    /// ledger as it is at that moment.
    func launch(_ proposed: TaskRecord, now: Date, refusal: (TaskLedger.Snapshot) -> String?) -> Outcome {
        let windows = self.windows(proposed.spec)
        let key = Self.accountKey(proposed.spec)
        enum Decision { case refuse(String), park(ExecutorCaps.Park, TaskRecord), go(TaskRecord, TaskRunRecord) }
        let decision: Decision
        do {
            decision = try ledger.update { snapshot -> (tasks: [TaskRecord], runs: [TaskRunRecord], value: Decision) in
                if let last = snapshot.lastRun(proposed.id), last.phase.isLive {
                    return ([], [], .refuse("\(proposed.id) is running (run \(last.run), \(last.phase.rawValue))"))
                }
                if let why = refusal(snapshot) { return ([], [], .refuse(why)) }
                let spent = Self.automaticSpend(snapshot, account: key)
                var record = proposed
                switch ExecutorCaps.admit(settings, windows: windows, spent: spent, automatic: proposed.origin == .auto, now: now) {
                case .park(let park):
                    record.status = .suspended
                    record.reason = park.reason
                    return ([record], [], .park(park, record))
                case .go:
                    let n = (snapshot.lastRun(proposed.id)?.run ?? 0) + 1
                    let run = TaskRunRecord(task: record.id, run: n, unit: Self.unitName(record.id), phase: .launching,
                                            at: now, account: key)
                    return ([record], [run], .go(record, run))
                }
            }
        } catch {
            return .refused("\(error)")
        }
        switch decision {
        case .refuse(let why):
            return .refused(why)
        case .park(let park, let record):
            let item = (try? writePark(park, record: record, now: now)) ?? "?"
            return .parked(item: item, reason: park.reason)
        case .go(let record, var run):
            let unit = TransientUnit(name: run.unit, command: [selfPath, "task", "exec", "--id", record.id, "--run", String(run.run)],
                                     directory: record.spec.folder, environment: environment,
                                     maxSeconds: Int(deadline.rounded()) + 300)
            let outcome = launcher.launch(unit)
            var after = record
            switch outcome {
            case .launched:
                run.phase = .launched
            case .failed(let why):
                run.phase = .launchFailed
                run.detail = why
                after.status = .failed
                after.reason = why
            case .timedOut:
                run.phase = .launchTimedOut
                run.detail = "systemd-run did not answer"
                after.status = .unknown
                after.reason = "its start timed out"
            }
            run.at = now
            after.at = now
            // Only over the row this start wrote: the unit's own `exec` may
            // have moved it on already, and a later line would undo that.
            let id = record.id, number = run.run, written = run, task = after
            try? ledger.update { snapshot -> (tasks: [TaskRecord], runs: [TaskRunRecord], value: Void) in
                guard snapshot.runs[id]?.first(where: { $0.run == number })?.phase == .launching else { return ([], [], ()) }
                return (outcome == .launched ? [] : [task], [written], ())
            }
            switch outcome {
            case .launched: return .launched(run: run.run, unit: run.unit)
            case .failed(let why): return .launchFailed(why)
            case .timedOut: return .launchTimedOut
            }
        }
    }

    /// The automatic runs of an account that have spent something.
    static func automaticSpend(_ snapshot: TaskLedger.Snapshot, account: String) -> [ExecutorCaps.Spend] {
        snapshot.runs.flatMap { task, runs -> [ExecutorCaps.Spend] in
            guard snapshot.tasks[task]?.origin == .auto else { return [] }
            return runs.filter { $0.account == account }.compactMap(\.spend)
        }
    }

    /// The one item a hold writes: per account for a quota, per task for its own cap.
    @discardableResult
    func writePark(_ park: ExecutorCaps.Park, record: TaskRecord, now: Date) throws -> String {
        let project = Self.project(record)
        let account = TaskRunner.account(record.spec)
        let resume = "lampd task resume --id \(record.id) to go on"
        let teams = TeamsConfig.load(paths.teamsFile)
        let item: RegistroItem
        switch park.kind {
        case .quotaExhausted:
            let back = park.resumesAt.map { "Resumes at \(ISO8601DateFormatter().string(from: $0))" } ?? "No reset known: the account needs looking at"
            item = RegistroItem(
                id: "quota-\(Self.slug(Self.accountKey(record.spec)))-\(Int(now.timeIntervalSince1970))", kind: .quotaExhausted,
                title: "Tasks on \(account) are held: \(park.reason)", detail: "\(back). \(resume).",
                owner: ItemOwner(project: project, role: record.team?.role), account: account, author: "lampd",
                source: ItemSource(text: park.reason, via: "executor"), createdAt: now,
                identityKey: "executor:quota:\(Self.accountKey(record.spec))")
        case .signIn:
            // The person's alone, and the account's: straight to them, one per account.
            item = RegistroItem(
                id: "signin-\(Self.slug(Self.accountKey(record.spec)))-\(Int(now.timeIntervalSince1970))", kind: .onlyYou,
                title: "Sign in to \(account) again: its tasks are held", detail: "\(park.reason). \(resume).",
                owner: ItemOwner(project: project), account: account, author: "lampd",
                source: ItemSource(text: park.reason, via: "executor"), createdAt: now,
                identityKey: "executor:signin:\(Self.accountKey(record.spec))", gesture: true)
        case .blocked:
            // To the director in an Org chart team; a director's own task, or a
            // task in no team, reaches the person.
            let director = record.team.flatMap { teams.projects[$0.project]?.director }
            let toPerson = record.team == nil || record.team?.role == director
            item = RegistroItem(
                id: "cap-\(record.id)-\(Int(now.timeIntervalSince1970))", kind: .blocked,
                title: "Task \(record.id) is suspended: past its cap", detail: "\(park.reason). \(resume).",
                owner: ItemOwner(project: project, role: record.team?.role), account: account,
                author: record.team?.role ?? "lampd", source: ItemSource(text: park.reason, via: "executor"), createdAt: now,
                identityKey: "\(project):task-cap:\(record.id)", waiting: .budget, gesture: toPerson)
        }
        let store = RegistroStore(paths: paths)
        try store.append([RegistroEvent(at: now, .created(item))])
        return RegistroCommand.storedId([RegistroEvent(at: now, .created(item))], echo: item.id, in: store.state())
    }

    static func slug(_ text: String) -> String {
        String(text.map { $0.isLetter || $0.isNumber ? $0 : "-" })
    }

    // MARK: exec

    /// What the unit runs: the task's run, its result kept, its items and its
    /// end written. Nil when the run is not this unit's to run.
    @discardableResult
    public func exec(id: String, run n: Int, process: TaskProcess, claude: String?, home: String,
                     now: () -> Date = Date.init) -> TaskResult? {
        // Claimed under the lock: a second `exec` of the same run finds it started.
        let startedAt = now()
        let claimed = try? ledger.update { snapshot -> (tasks: [TaskRecord], runs: [TaskRunRecord], value: (TaskRecord, TaskRunRecord)?) in
            guard let record = snapshot.tasks[id], var run = snapshot.runs[id]?.first(where: { $0.run == n }),
                  run.phase == .launched || run.phase == .launching else { return ([], [], nil) }
            run.phase = .started
            run.at = startedAt
            return ([], [run], (record, run))
        }
        guard let (record, claimedRun) = claimed ?? nil else { return nil }
        var run = claimedRun

        let result = TaskRunner.run(record.spec, process: process, claude: claude, home: home, deadline: deadline, now: now)
        let end = now()
        keep(result, run: n)

        let store = RegistroStore(paths: paths)
        let teams = TeamsConfig.load(paths.teamsFile)
        var events = Self.items(result, record: record, run: n, teams: teams).map { RegistroEvent(at: end, .created($0)) }
        if let team = record.team, teams.projects[team.project]?.director == team.role {
            events += Self.directorNotes(result.text, project: team.project, state: store.state()).map { RegistroEvent(at: end, $0) }
        }
        if let old = record.rotatedFrom, let new = result.session, new != old {
            events.append(RegistroEvent(at: end, .relinked(from: old, to: new)))
        }
        try? store.append(events)
        let state = store.state()
        let created: [String] = events.compactMap {
            guard case .created(let item) = $0.change else { return nil }
            if state[item.id] != nil { return item.id }
            // The net read this turn first, and the person may have answered it since.
            if let key = item.idempotencyKey, let written = state.written(under: key) { return written.entry.item.id }
            return state.all.first { $0.isOpen && $0.item.identityKey != nil && $0.item.identityKey == item.identityKey }?.item.id
        }

        var after = record
        after.at = end
        if let why = ExecutorCaps.over(settings, usd: result.costUsd, tokens: result.tokens.total) {
            after.status = .suspended
            after.reason = why
            _ = try? writePark(.init(kind: .blocked, reason: why, resumesAt: nil), record: after, now: end)
        } else if result.failure?.category == .loginRequired {
            let why = result.failure?.detail ?? "the account is not signed in"
            after.status = .suspended
            after.reason = why
            _ = try? writePark(.init(kind: .signIn, reason: why, resumesAt: nil), record: after, now: end)
        } else if result.failure?.category == .quotaExhausted {
            let why = "the provider said the quota is spent"
            after.status = .suspended
            after.reason = why
            _ = try? writePark(.init(kind: .quotaExhausted, reason: why, resumesAt: result.failure?.resetsAt), record: after, now: end)
        } else {
            let waits = created.filter { id in
                guard let kind = state[id]?.item.kind else { return false }
                return kind == .question || kind == .onlyYou || kind == .blocked
            }
            if !waits.isEmpty {
                after.status = .deferred
                after.waitingOn = waits
                after.reason = "waits on the person"
            } else {
                after.status = result.outcome == .pass ? .done : .failed
                after.reason = result.failure?.detail
            }
        }
        run.phase = .finished
        run.at = end
        run.outcome = result.outcome
        run.failure = result.failure
        run.session = result.session
        run.tokens = result.tokens
        run.costUsd = result.costUsd
        run.items = created
        try? ledger.write(tasks: [after], runs: [run])

        if let team = record.team {
            _ = TeamCommand.done(paths: paths, project: team.project, role: team.role, failed: result.outcome != .pass,
                                 progress: nil, now: end)
        }
        return result
    }

    /// The whole result, where `task list --json` and a person find it.
    func keep(_ result: TaskResult, run: Int) {
        let folder = paths.stateDirectory + "/task-results"
        try? LampDPaths.makeDirectory(folder)
        try? AtomicFile.write(Data(TaskContract.json(result).utf8), to: "\(folder)/\(result.id)-\(run).json")
    }

    /// The run's items, as a team's own write goes: owned by its role in its
    /// project, through the director in an Org chart; one id per run, so that
    /// a resumed run's question is a question of its own.
    static func items(_ result: TaskResult, record: TaskRecord, run: Int, teams: TeamsConfig) -> [RegistroItem] {
        result.items.map { original in
            var item = original
            item.id = "\(original.id)-\(record.id)-\(run)"
            // A turn with the provider's id is itself on every road; a command's
            // answer has none, and each run's is its own.
            item.idempotencyKey = original.idempotencyKey.map { $0.hasPrefix("said:") ? $0 : "\($0)#\(record.id)-\(run)" }
            guard let team = record.team else { return item }
            item.owner.project = team.project
            item.owner.role = team.role
            item.author = team.role
            let config = teams.projects[team.project]
            switch RegistroRouting.admit(item, mode: config?.mode ?? .flat, director: config?.director) {
            case .accepted(let accepted): return accepted
            case .toDirector(let blocked): return blocked
            }
        }
    }

    /// `NOTE <item>: <text>` lines in a director's answer: its word on an open
    /// blocked item of its project, which then leaves its digest.
    static func directorNotes(_ text: String, project: String, state: RegistroState) -> [RegistroEvent.Change] {
        var out: [RegistroEvent.Change] = []
        var seen = Set<String>()
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "*`>- "))
            guard line.hasPrefix("NOTE "), let colon = line.firstIndex(of: ":") else { continue }
            let id = line[line.index(line.startIndex, offsetBy: 5)..<colon].trimmingCharacters(in: .whitespaces)
                .trimmingCharacters(in: CharacterSet(charactersIn: "`*"))
            let note = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !note.isEmpty, let entry = state[id], entry.isOpen, entry.item.kind == .blocked,
                  entry.item.owner.project == project, seen.insert(id).inserted else { continue }
            out.append(.directorNote(item: id, text: String(note.prefix(600))))
        }
        return out
    }

    // MARK: what the executor knows

    /// Runs that never said they ended, long past their deadline: lost, their
    /// task unknown. Never started again by themselves.
    @discardableResult
    public func reap(now: Date) -> [String] {
        (try? ledger.update { snapshot -> (tasks: [TaskRecord], runs: [TaskRunRecord], value: [String]) in
            var tasks: [TaskRecord] = [], runs: [TaskRunRecord] = [], ids: [String] = []
            for record in snapshot.all {
                guard var run = snapshot.lastRun(record.id), run.phase.isLive else { continue }
                let limit = run.phase == .launching ? SystemdRunLauncher.defaultDeadline + 60 : deadline + Self.lostAfter
                guard now.timeIntervalSince(run.at) > limit else { continue }
                run.phase = .lost
                run.detail = "never said it ended"
                run.at = now
                var after = record
                after.status = .unknown
                after.reason = "its run never said it ended"
                after.at = now
                tasks.append(after)
                runs.append(run)
                ids.append(record.id)
            }
            return (tasks, runs, ids)
        }) ?? []
    }

    /// Role → its run going now, for the project's teams (`AssignedWork`).
    public func liveRuns(project: String) -> [String: String] {
        let snapshot = ledger.snapshot()
        var out: [String: String] = [:]
        for record in snapshot.all where record.team?.project == project {
            guard let run = snapshot.lastRun(record.id), run.phase.isLive, let role = record.team?.role else { continue }
            out[role] = "\(record.id)#\(run.run)"
        }
        return out
    }

    /// A role's deferred tasks, ended: a newer wake carries what they waited for.
    public func supersedeDeferred(project: String, role: String, by id: String, now: Date) {
        let team = TaskRecord.TeamRef(project: project, role: role)
        try? ledger.update { snapshot -> (tasks: [TaskRecord], runs: [TaskRunRecord], value: Void) in
            let ended = snapshot.all.filter { $0.team == team && $0.status == .deferred && $0.id != id }.map { record -> TaskRecord in
                var after = record
                after.status = .done
                after.reason = "carried by the wake \(id)"
                after.at = now
                return after
            }
            return (ended, [], ())
        }
    }

    /// A role's latest task.
    public func latest(project: String, role: String) -> TaskRecord? {
        ledger.snapshot().all.last { $0.team == TaskRecord.TeamRef(project: project, role: role) }
    }

    /// A role's last session, and the instructions' fingerprint when it began.
    public func lastSession(project: String, role: String) -> (session: String, instructionsAtStart: String?)? {
        let snapshot = ledger.snapshot()
        for record in snapshot.all.reversed() where record.team == TaskRecord.TeamRef(project: project, role: role) {
            if let session = snapshot.runs[record.id]?.reversed().compactMap(\.session).first {
                return (session, record.instructionsAtStart)
            }
        }
        return nil
    }

    /// When a role's last run ended.
    public func lastFinished(project: String, role: String) -> Date? {
        let snapshot = ledger.snapshot()
        return snapshot.all.filter { $0.team == TaskRecord.TeamRef(project: project, role: role) }
            .compactMap { snapshot.runs[$0.id]?.last(where: { $0.phase == .finished })?.at }.max()
    }

    /// `lampd task list`: one line per task, its last run beside it.
    public func listLines() -> [String] {
        let snapshot = ledger.snapshot()
        let iso = ISO8601DateFormatter()
        let lines = snapshot.all.map { record -> String in
            var line = "\(record.id)  \(record.status.rawValue)"
            if let team = record.team { line += "  [\(team.project)/\(team.role)]" }
            if let run = snapshot.lastRun(record.id) {
                line += "  run \(run.run) \(run.phase.rawValue) \(iso.string(from: run.at))"
                if let outcome = run.outcome { line += " \(outcome.rawValue)" }
                if let tokens = run.tokens { line += ", \(tokens.total) tokens" }
                if let cost = run.costUsd { line += String(format: ", %.4f $", cost) }
                if !run.items.isEmpty { line += ", items \(run.items.joined(separator: " "))" }
            }
            if let reason = record.reason { line += "  — \(reason)" }
            return line
        }
        return lines.isEmpty ? ["no task"] : lines
    }
}

/// The account's windows, read for the executor: the cached reading when it
/// is fresh, else one ask (`LampDUsage`); unknown when it cannot be read.
/// Only Claude Code's default account is read; a command's provider has none.
public enum ExecutorWindows {

    public static let fresh: TimeInterval = 10 * 60

    public static func reader(paths: LampDPaths, name: String) -> (TaskSpec) -> ExecutorCaps.Windows {
        { spec in
            guard spec.adapter == .claude else { return .none }
            guard spec.configDir == nil else { return .unknown }
            let file = paths.stateDirectory + "/executor-windows.json"
            if let kept = load(file), Date().timeIntervalSince(kept.at) < fresh { return kept.windows }
            let reading = LampDUsage.read(paths: paths, name: name)
            guard let report = reading.reports.first else { return .unknown }
            let windows = ExecutorCaps.Windows.from(report.limits)
            save(windows, at: reading.at, to: file)
            return windows
        }
    }

    static func encode(_ w: ExecutorCaps.Window?) -> Any {
        guard let w else { return NSNull() }
        return ["percent": w.percent, "resetsAt": w.resetsAt.map { ISO8601DateFormatter().string(from: $0) } ?? NSNull()] as [String: Any]
    }

    static func decode(_ any: Any?) -> ExecutorCaps.Window? {
        guard let object = any as? [String: Any], let percent = (object["percent"] as? NSNumber)?.intValue else { return nil }
        return ExecutorCaps.Window(percent: percent, resetsAt: (object["resetsAt"] as? String).flatMap { ISO8601DateFormatter().date(from: $0) })
    }

    static func save(_ windows: ExecutorCaps.Windows, at: Date, to path: String) {
        guard case .read(let session, let week) = windows else { return }
        let object: [String: Any] = ["at": ISO8601DateFormatter().string(from: at), "session": encode(session), "week": encode(week)]
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return }
        try? AtomicFile.write(data, to: path)
    }

    static func load(_ path: String) -> (at: Date, windows: ExecutorCaps.Windows)? {
        guard let data = FileManager.default.contents(atPath: path),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let at = (object["at"] as? String).flatMap({ ISO8601DateFormatter().date(from: $0) }) else { return nil }
        return (at, .read(session: decode(object["session"]), week: decode(object["week"])))
    }
}
