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
        // Taken before the claim: «started» means somebody holds it, or is dead.
        let lock: RunLock?
        switch RunLock.take(paths, id, n) {
        case .held(let held): lock = held
        case .busy: return nil
        case .none: lock = nil
        }
        // Claimed under the lock: a second `exec` of the same run finds it started.
        let startedAt = now()
        let claimed = try? ledger.update { snapshot -> (tasks: [TaskRecord], runs: [TaskRunRecord], value: (TaskRecord, TaskRunRecord)?) in
            guard let record = snapshot.tasks[id], var run = snapshot.runs[id]?.first(where: { $0.run == n }),
                  run.phase == .launched || run.phase == .launching else { return ([], [], nil) }
            run.phase = .started
            run.at = startedAt
            return ([], [run], (record, run))
        }
        guard let (record, claimedRun) = claimed ?? nil else {
            lock?.letGo()
            return nil
        }
        var run = claimedRun

        let checkpoints = RunCheckpoints(paths: paths)
        let bundle = RunBundle.prepare(instructions: record.spec.appendSystemPrompt, skills: record.spec.adapter == .claude ? skills(record) : [],
                                       in: paths.stateDirectory + "/run-bundles")
        let (spec, left) = Self.heard(record.spec, bundle: bundle.skills.isEmpty ? nil : bundle.key, in: ledger.snapshot())
        let recorder = RunRecorder(RunName(execution: id, n: n), paths: paths, environment: ProcessInfo.processInfo.environment,
                                   plain: spec.adapter == .command)
        recorder.start()
        let unplanned = planBegan(record, run: n)
        let (told, scratch) = told(process.tapped(by: recorder), record: record, run: n, home: home, bundle: bundle, now: startedAt)
        var result = TaskRunner.run(spec, process: told, claude: claude, home: home, deadline: deadline, limits: limits,
                                    checkpoint: { try checkpoints.save($0, task: id, run: n) }, poisoned: paths.stateDirectory + "/trash/sessions",
                                    mailbox: spec.steer == true ? RunMailbox(paths: paths, task: id, run: n) : nil, history: history, now: now)
        // Nothing of it lives: its supervision saw to it, or says what it left.
        scratch?.clean()
        // Closed before anything says the run ended: its last words are in it.
        recorder.finish()
        var evidence = result.run ?? RunEvidence()
        bundle.notes.forEach { evidence.note($0) }
        [unplanned, planEnded(record, run: n, session: result.session, at: now())].forEach { why in why.map { evidence.note($0) } }
        if !bundle.skills.isEmpty { (evidence.skills, evidence.bundle) = (bundle.skills, bundle.key) }
        evidence.granted = grant(record)?.line
        if let left {
            evidence.replacedSession = left
            evidence.note("«\(left)» was given another system prompt, or other skills: a fresh session")
        }
        let unheard = RunMailbox(paths: paths, task: id, run: n).settle(paths, owner: Self.mailOwner(record))
        if !unheard.isEmpty {
            evidence.unheard = unheard.count
            evidence.note(unheard.count == 1 ? "one message to it was not taken: it is kept for its next run" : "\(unheard.count) messages to it were not taken: they are kept for its next run")
        }
        result.run = evidence.isEmpty ? nil : evidence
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
        run.evidence = ended(result, record: record, waits: after.status == .deferred, items: created.count)
        if (try? ledger.write(tasks: [after], runs: [run])) != nil {
            checkpoints.settle(id, n)
            lock?.release(paths, id, n)
        }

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
