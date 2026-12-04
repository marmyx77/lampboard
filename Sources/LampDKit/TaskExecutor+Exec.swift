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
        let (bundle, unbundled) = bundled(record)
        let (heard, left) = Self.heard(record.spec, bundle: bundle.skills.isEmpty ? nil : bundle.key, in: ledger.snapshot())
        var spec = placed(heard, run)
        // The folder, opened once (E-C1, E-K1): asked of as it is open, started in by its descriptor.
        switch openFolder(run, record, spec.folder) {
        case .refused(let why):
            endUnread(run, record, .folder(why), now: now())
            lock?.release(paths, id, n)
            return nil
        case .opened(let fd, let name):
            spec.folder = name
            RunFolder.hold(fd, at: name)
        case .nothing: break
        }
        let openedAt = spec.folder
        defer { RunFolder.drop(openedAt) }
        // A Codex retry after a passing failure goes down its ladder (E-T10).
        let fallback = CodexFallback.of(adapter: spec.adapter, lane: run.lane, attempt: run.attempt)
        spec = fallback?.applied(spec) ?? spec
        // Not to be spoken to where its words could be forged: lampd's secrets in its sight (E-X5).
        let steered = spec.steer == true
        if steered, mask.bwrap() == nil { spec.steer = nil }
        // What the person said to its last run and nobody took: the next of the same owner has it.
        let carried = RunMailbox.takeLeft(paths, owner: Self.mailOwner(record))
        if !carried.isEmpty { spec.instructions += "\n\n" + RunMailbox.section(carried) }
        let recorder = RunRecorder(RunName(execution: id, n: n), paths: paths, environment: ProcessInfo.processInfo.environment,
                                   plain: agents.find(spec.adapter)?.descriptor.streams != true)
        recorder.start()
        unmounted(bundle.missing + unbundled, recorder: recorder, run: Engine.Run.id(id, n))
        let unplanned = planBegan(record, run: n)
        // Its own token, for what it writes; without one it is refused nothing (D267).
        let name = RunName(execution: id, n: n), startedAt = run.startedAt ?? now()
        let token = try? RunTokens(paths: paths).issue(name, project: Self.project(record), role: record.team?.role, now: startedAt)
        // Asked again where it starts: a spec, a file or a grant may have changed since (D262).
        var barred: String?
        if let team = record.team {
            switch AgentGrants(paths: paths).pinned(spec, project: team.project, role: team.role) {
            case .run(let pinned): spec = pinned
            case .refused(let why): barred = why
            }
        }
        if barred == nil { barred = ungranted(record) }
        // Its role's engine, the person's word kept by lampd (E-E33): after the grant is asked, being theirs.
        spec = RoleEngines.placed(spec, paths: paths, team: record.team.map { ($0.project, $0.role) })
        // Its model, the person's word kept by lampd (E-N6): over its team's.
        spec = RoleModels.placed(spec, paths: paths, team: record.team.map { ($0.project, $0.role) })
        spec = RoleEffortKept.placed(spec, paths: paths, team: record.team.map { ($0.project, $0.role) })
        // Its program, the person's word kept by lampd: their own wrapper of Claude Code, which gives the run
        // the environment their sessions of it have, then starts it with lampd's words.
        let program = RolePrograms.program(claude, adapter: spec.adapter, paths: paths, team: record.team.map { ($0.project, $0.role) })
        // Its project's setup, the person's word (E-K7, D411): made ready before it, under its grant.
        var barredCause = Self.notAllowed
        let surround = barred == nil ? surroundings(record, spec: spec, run: n, home: home, bundle: bundle, now: now) : Surroundings()
        if let held = surround.barred { (barred, barredCause) = (held.why, held.cause) }
        if !surround.words.isEmpty { spec.instructions += "\n\n" + surround.words.joined(separator: "\n\n") }
        let (told, scratch) = told(SurroundedProcess(inner: TokenedProcess(inner: placed(watched(process.tapped(by: recorder), run: Engine.Run.id(id, n)), run), token: token),
                                                     variables: surround.environment),
                                   record: record, run: n, home: home, bundle: bundle, now: startedAt)
        var result = barred.map { TaskRunner.unrun(spec, $0, cause: barredCause, started: startedAt, now: now()) }
            ?? TaskRunner.run(spec, process: told, claude: program, home: home, deadline: deadline, limits: limits,
                              checkpoint: { try checkpoints.save($0, task: id, run: n) }, poisoned: paths.stateDirectory + "/trash/sessions",
                              mailbox: spec.steer == true ? RunMailbox(paths: paths, task: id, run: n) : nil, history: history,
                              agents: agents, run: name.text, role: record.team.map { "\($0.project)/\($0.role)" }, origins: origins, now: now)
        // Nothing of it lives: its supervision saw to it, or says what it left.
        scratch?.clean(root: scratchRoot)
        // Its services stopped and its ports given back, proven, before its end is written (D411).
        let (red, homeSaid) = undo(surround, folder: spec.folder, now: now)
        // Closed before anything says the run ended: its last words are in it.
        recorder.finish()
        var evidence = result.run ?? RunEvidence()
        bundle.notes.forEach { evidence.note($0) }
        [unplanned, planEnded(record, run: n, session: result.session, at: now())].forEach { why in why.map { evidence.note($0) } }
        if !bundle.skills.isEmpty { (evidence.skills, evidence.bundle) = (bundle.skills, bundle.key) }
        if !(bundle.missing + unbundled).isEmpty { evidence.skillsMissing = bundle.missing + unbundled }
        evidence.granted = grant(record)?.line
        if let workspace = surround.workspace { evidence.note("its project's setup ran around it: \(workspace.setup.provision.count) provision, \(workspace.setup.services.count) service(s), \(workspace.setup.teardown.count) teardown") }
        red.forEach { evidence.note("✗ setup: " + $0) }
        homeSaid.forEach { evidence.note($0) }
        fallback.map { evidence.note($0.note) }
        if mask.bwrap() == nil {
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

    /// What a run is given of its role's skills (T-S10): Claude Code, on either engine, has them in
    /// its bundle, a role's Codex in its own home (E-C7); an agent that cannot be given skills is
    /// said to lack each, never silently.
    func bundled(_ record: TaskRecord) -> (bundle: RunBundle, unbundled: [String]) {
        let all = skills(record), root = paths.stateDirectory + "/run-bundles"
        guard record.spec.adapter != .claude, record.spec.adapter != .codex || record.team == nil else { return (RunBundle.prepare(instructions: record.spec.appendSystemPrompt, skills: all, in: root), []) }
        var bundle = RunBundle.prepare(instructions: record.spec.appendSystemPrompt, skills: [], in: root)
        let names = all.map(\.name).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        bundle.notes += names.isEmpty ? [] : ["\(record.spec.adapter.rawValue) is given no skills: its role's \(names.joined(separator: ", ")) are not in this run"]
        return (bundle, names.map { "\($0): \(record.spec.adapter.rawValue) is given no skills" })
    }

    /// A skill its role is given and this run is not (E-E10): said in its log and in its events,
    /// where whoever reads the run looks, as Paperclip's run log says it; the run goes on.
    func unmounted(_ missing: [String], recorder: RunRecorder, run: String) {
        let said = missing.map { line -> (name: String, why: String) in
            guard let cut = line.range(of: ": ") else { return (line, "unavailable") }
            return (String(line[..<cut.lowerBound]), String(line[cut.upperBound...]))
        }
        guard !said.isEmpty else { return }
        said.forEach { recorder.note(SkillStore.runWarning($0.name, $0.why)) }
        guard Store.exists(paths), let store = try? Store.open(paths) else { return }
        _ = try? store.write { tx in
            for one in said {
                _ = try tx.note(run: run, kind: Self.skillMissingKind, sourceEvent: "\(Self.skillMissingKind):\(one.name)", by: "exec",
                                payload: .object(["skill": .string(one.name), "why": .string(one.why)]))
            }
        }
    }

    static let skillMissingKind = "skill.missing"

    /// The engine setting that says an agent handed a task in, and whose it is.
    static func agentKey(_ execution: String) -> String { "agent-started:\(execution)" }

    /// A task an agent handed in, as lampd marked it when it was started (D370): whatever team
    /// it was given since (TaskRoads), never by what its own spec says.
    func isAgents(_ record: TaskRecord) -> Bool {
        guard let store = try? Store.open(paths) else { return record.origin == .auto }
        return ((try? store.read { try $0.setting(Self.agentKey(record.id)) }) ?? nil) != nil
    }

    /// Why a task, anybody's, is not run in its folder now: it leads into a protected place (E-C1,
    /// verify3 c5.py, c5b.py: a person's task and a director's folder swapped for a link to ~/.ssh).
    /// A folder that is not there is left to the run to say. Lane D's FolderGuard is to ask the same.
    func protectedFolder(_ record: TaskRecord) -> String? {
        guard SpecGate.real(record.spec.folder) != nil, let why = SpecGate.protectedRefusal(record.spec.folder, paths: paths) else { return nil }
        return "\(why) (asked again where it starts)"
    }

    /// Why an agent's task is not run in its folder now (E-C1, D370), at every launch: start,
    /// resume, retry, recovery.
    func agentFolder(_ record: TaskRecord) -> String? {
        guard isAgents(record), case .failure(let why) = SpecGate.folder(record.spec.folder, paths: paths) else { return nil }
        return "\(why) (asked again where it starts)"
    }

    /// The cause of a run its grant did not let start.
    static let notAllowed = "agent_not_allowed"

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
