import Foundation
import LampBoardCore

/// What the unit runs.
extension TaskExecutor {

    // MARK: exec

    /// What the unit runs: the run claimed, the task run, its result kept, and its
    /// end written as one. Nil when the run is not this unit's to run.
    /// - Parameter interrupted: the unit was told to stop from outside.
    @discardableResult
    public func exec(id: String, run n: Int, process: TaskProcess, claude: String?, home: String,
                     interrupted: () -> Bool = { false }, now: @escaping () -> Date = Date.init) -> TaskResult? {
        // Taken before the claim: a run that says «running» and whose lock is free is dead.
        let lock: RunLock?
        switch RunLock.take(paths, id, n) {
        case .held(let held): lock = held
        case .busy: return nil
        case .none: lock = nil
        }
        // Claimed by compare-and-set: a second `exec` of the same run finds it running.
        guard let (run, record) = claim(id: id, run: n, now: now()) else {
            lock?.letGo()
            return nil
        }
        WorkFault.reach(.claimed)
        // Read again now, with the run its own: what was said between the row and here holds (E-Q17).
        if let held = lastGate(run, record) {
            endUnread(run, record, held, now: now())
            lock?.release(paths, id, n)
            return nil
        }
        let checkpoints = RunCheckpoints(paths: paths)
        let bundle = RunBundle.prepare(instructions: record.spec.appendSystemPrompt, skills: record.spec.adapter == .claude ? skills(record) : [],
                                       in: paths.stateDirectory + "/run-bundles")
        let (heard, left) = Self.heard(record.spec, bundle: bundle.skills.isEmpty ? nil : bundle.key, in: ledger.snapshot())
        var spec = placed(heard, run)
        // Not to be spoken to where its words could be forged: lampd's secrets in its sight (E-X5).
        let steered = spec.steer == true
        if steered, mask.bwrap() == nil { spec.steer = nil }
        // What the person said to its last run and nobody took: the next of the same owner has it.
        let carried = RunMailbox.takeLeft(paths, owner: Self.mailOwner(record))
        if !carried.isEmpty { spec.instructions += "\n\n" + RunMailbox.section(carried) }
        let recorder = RunRecorder(RunName(execution: id, n: n), paths: paths, environment: ProcessInfo.processInfo.environment,
                                   plain: spec.adapter == .command)
        recorder.start()
        let unplanned = planBegan(record, run: n)
        let startedAt = run.startedAt ?? now()
        let (told, scratch) = told(placed(watched(process.tapped(by: recorder), run: Engine.Run.id(id, n)), run), record: record, run: n, home: home, bundle: bundle, now: startedAt)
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
        if mask.bwrap() == nil {
            if record.team.flatMap({ RunGrants(paths: paths).of(project: $0.project, role: $0.role) }) != nil { evidence.note("lampd's secrets cannot be hidden from its run here: its grant was not given") }
            if steered { evidence.note("lampd's secrets cannot be hidden from its run here: it could not be spoken to") }
        }
        if let left {
            evidence.replacedSession = left
            evidence.note("«\(left)» was given another system prompt, or other skills: a fresh session")
        }
        if !carried.isEmpty {
            // Kept until a run did work with them: one that failed before a word of its own (a 529, a start that never was) gives them back.
            if result.outcome != .pass && result.tokens.output == 0 { carried.forEach { RunMailbox.keep(paths, owner: Self.mailOwner(record), $0) } }
            else { evidence.note(carried.count == 1 ? "it was given one message its last run had not taken" : "it was given \(carried.count) messages its last run had not taken") }
        }
        let unheard = RunMailbox(paths: paths, task: id, run: n).settle(paths, owner: Self.mailOwner(record))
        if !unheard.isEmpty {
            evidence.unheard = unheard.count
            evidence.note(unheard.count == 1 ? "one message to it was not taken: it is kept for its next run" : "\(unheard.count) messages to it were not taken: they are kept for its next run")
        }
        result.run = evidence.isEmpty ? nil : evidence
        WorkFault.reach(.answered)
        let end = now()
        keep(result, run: n)
        WorkFault.reach(.kept)
        let ended = finish(run, record, result, interrupted: interrupted(), now: end)
        // Its result says it whole: the checkpoint is a receipt only of a run that left none.
        if ended {
            checkpoints.settle(id, n)
            lock?.release(paths, id, n)
        } else { lock?.letGo() }
        settleCosts(run: Engine.Run.id(id, n))
        // Its lock is let go: the first that waits for its folder goes.
        nextInFolder(run, now: now())
        return result
    }

    /// The whole result, where `task list --json` and a person find it, and where
    /// the sweep reads it when the process that had it was killed.
    func keep(_ result: TaskResult, run: Int) {
        let folder = paths.stateDirectory + "/task-results"
        try? LampDPaths.makeDirectory(folder)
        try? AtomicFile.write(Data(TaskContract.json(result).utf8), to: Self.resultFile(paths, result.id, run))
    }

    static func resultFile(_ paths: LampDPaths, _ execution: String, _ run: Int) -> String {
        "\(paths.stateDirectory)/task-results/\(execution)-\(run).json"
    }

    /// The result kept of a run whose process is gone.
    func kept(_ run: Engine.Run) -> TaskResult? {
        guard let data = FileManager.default.contents(atPath: Self.resultFile(paths, run.execution, run.n)) else { return nil }
        return try? TaskContract.decoder.decode(TaskResult.self, from: data)
    }
}
