import Foundation
import LampBoardCore

/// What the unit runs.
extension TaskExecutor {

    // MARK: exec

    /// What the unit runs: the task's run, its result kept, its items and its
    /// end written. Nil when the run is not this unit's to run.
    @discardableResult
    public func exec(id: String, run n: Int, process: TaskProcess, claude: String?, home: String,
                     now: @escaping () -> Date = Date.init) -> TaskResult? {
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

        let checkpoints = RunCheckpoints(paths: paths)
        let (spec, left) = Self.heard(record.spec, in: ledger.snapshot())
        let recorder = RunRecorder(RunName(execution: id, n: n), paths: paths, environment: ProcessInfo.processInfo.environment,
                                   plain: agents.find(spec.adapter)?.descriptor.streams != true)
        recorder.start()
        // Its own token, for what it writes; without one it is refused nothing (D267).
        let name = RunName(execution: id, n: n)
        let token = try? RunTokens(paths: paths).issue(name, project: Self.project(record), role: record.team?.role, now: startedAt)
        // Asked again where it starts: a spec, a file or a grant may have changed since (D262).
        let barred = record.team.flatMap { AgentGrants(paths: paths).refusal(spec, project: $0.project, role: $0.role) }
        var result = barred.map { TaskRunner.unrun(spec, $0, cause: "agent_not_allowed", started: startedAt, now: now()) }
            ?? TaskRunner.run(spec, process: TokenedProcess(inner: process.tapped(by: recorder), token: token), claude: claude, home: home,
                              deadline: deadline, limits: limits, checkpoint: { try checkpoints.save($0, task: id, run: n) },
                              agents: agents, run: name.text, role: record.team.map { "\($0.project)/\($0.role)" }, origins: origins, now: now)
        // Closed before anything says the run ended: its last words are in it.
        recorder.finish()
        if let left {
            var evidence = result.run ?? RunEvidence()
            evidence.replacedSession = left
            evidence.note("«\(left)» was given another system prompt: a fresh session")
            result.run = evidence
        }
        let end = now()
        keep(result, run: n)

        let store = RegistroStore(paths: paths)
        let teams = TeamsConfig.load(paths.teamsFile)
        var events = Self.items(result, record: record, run: n, teams: teams).map { RegistroEvent(at: end, .created($0)) }
        if let team = record.team, teams.projects[team.project]?.director == team.role {
            events += Self.directorNotes(result.text, project: team.project, state: store.state()).map { RegistroEvent(at: end, $0) }
        }
        if let old = record.rotatedFrom ?? result.run?.replacedSession, let new = result.session, new != old {
            events.append(RegistroEvent(at: end, .relinked(from: old, to: new)))
        }
        try? store.append(events)
        let state = store.state()
        let created: [String] = events.compactMap {
            guard case .created(let item) = $0.change else { return nil }
            if state[item.id] != nil { return item.id }
            return state.all.first { $0.isOpen && $0.item.identityKey != nil && $0.item.identityKey == item.identityKey }?.item.id
        }

        var after = record
        after.at = end
        if let why = ExecutorCaps.over(settings, usd: result.costUsd, tokens: result.tokens.total) {
            after.status = .suspended
            after.reason = why
            _ = try? writePark(.init(kind: .blocked, reason: why, resumesAt: nil), record: after, now: end)
        } else if let why = result.failure.flatMap({ hold($0, record: record, now: end) }) {
            after.status = .suspended
            after.reason = why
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
        // Before the row says it ended: killed between the two, it would be silent.
        noteFailure(result, record: record, failed: after.status == .failed, now: end)
        run.phase = .finished
        run.at = end
        run.outcome = result.outcome
        run.failure = result.failure
        run.session = result.session
        run.tokens = result.tokens
        run.costUsd = result.costUsd
        run.items = created
        run.evidence = result.run
        if (try? ledger.write(tasks: [after], runs: [run])) != nil { checkpoints.settle(id, n) }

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
}
