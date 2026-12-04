import Foundation
import LampBoardCore

/// What a run's process is told, and what its row says of its end.
extension TaskExecutor {

    /// The process told who it is and given a temporary folder of its own; one
    /// that cannot be made is gone without.
    func told(_ process: TaskProcess, record: TaskRecord, run n: Int, home: String, bundle: RunBundle, now: Date) -> (process: TaskProcess, scratch: RunScratch?) {
        let id = Engine.Run.id(record.id, n)
        var process = process
        // Nearest the spawn: whatever the wrappers above made of it, lampd's secrets are out of its sight.
        if let bwrap = mask.bwrap() {
            // The secrets folder is there to be covered.
            try? LampDPaths.makeDirectory(paths.stateDirectory + "/secrets")
            process = MaskedProcess(inner: process, bwrap: bwrap, hiding: RunMask.hidden(paths, environment: environment))
        }
        if let folder = bundle.folder { process = BundledProcess(inner: process, folder: folder) }
        if let grant = grant(record) {
            process = GrantedProcess(inner: process, grant: grant, home: home, privateFolder: paths.stateDirectory + "/run-private",
                                     lampd: .of(paths, selfPath: selfPath, home: home, environment: environment))
        }
        // A role's Codex runs in a home of its own, its skills in it (E-C7, T-S10).
        if record.spec.adapter == .codex, let team = record.team {
            let skills = bundle.folder.map { folder in bundle.skills.map { (name: $0, folder: folder + "/.claude/skills/" + $0) } } ?? []
            process = CodexHomedProcess(inner: process, homes: CodexHomes(paths: paths), project: team.project, role: team.role, home: home, skills: skills)
        }
        let woke = wakesClaimed(by: id)
        var variables = RunVariables(run: id, task: record.id, project: Self.project(record), role: record.team?.role, origin: record.origin.rawValue,
                                     reason: woke.reason, items: ([record.item].compactMap { $0 } + woke.items).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }).values
        // In lampd's folder of runs: the temporary folder lampd inherited is its caller's, and what a run
        // leaves there is nobody's to take away (J4). Only one its role's settings chose stays theirs.
        let scratch = (try? LampDPaths.makeDirectory(scratchRoot)).flatMap { try? RunScratch.prepare(instance: scratchInstance, run: id, root: scratchRoot, now: now) }
        if let scratch { variables.merge(scratch.variables(over: Self.chosen(record.spec))) { $1 } }
        return (ToldProcess(inner: process, variables: variables), scratch)
    }

    /// The wakes this run took up at its claim (E-E3): the first one's reason, a closed word, and
    /// the items they name. Told to the run by lampd, never read from its spec, never anybody's identity.
    func wakesClaimed(by run: String) -> (reason: String?, items: [String]) {
        guard let store = try? Store.open(paths) else { return (nil, []) }
        let wakes = ((try? store.read { try WakeDesk.wakes($0, of: run, [.claimed, .delivered]) }) ?? nil) ?? []
        return (wakes.first.map { WakeDesk.reason($0).rawValue }, wakes.compactMap(\.item))
    }

    /// Whose the messages are that no run took: its role's, else the task's.
    static func mailOwner(_ record: TaskRecord) -> String { record.team.map { "\($0.project)/\($0.role)" } ?? record.id }

    /// The person speaks to a run that is going. What cannot be the run's is said at
    /// once, and nothing of it is kept for later.
    public func say(_ text: String, to id: String, now urgent: Bool, at: Date) -> String {
        let snapshot = ledger.snapshot()
        guard let record = snapshot.tasks[id], let run = snapshot.lastRun(id) else { return "no task \(id)" }
        guard run.phase.isLive else { return "run \(run.run) of \(id) is over: lampd task resume --id \(id)" }
        guard record.spec.steer == true else { return "\(id) was not started to be spoken to while it goes" }
        guard mask.bwrap() != nil else { return "\(id) cannot be spoken to here: lampd's secrets cannot be hidden from its run" }
        switch RunMailbox(paths: paths, task: id, run: run.run).say(RunMail(text: text, at: at, now: urgent)) {
        case .kept: return urgent ? "said to run \(run.run), now" : "said to run \(run.run), after what it does"
        case .over: return "run \(run.run) of \(id) is ending: it was not said"
        case .refused(let why): return why
        }
    }

    /// The person ends the turn a run is in (E-E33): the run goes on with what waits, or ends
    /// when nothing does. Only a run started to be spoken to has an input to hear it.
    public func cancelTurn(of id: String, at: Date) -> String {
        let snapshot = ledger.snapshot()
        guard let record = snapshot.tasks[id], let run = snapshot.lastRun(id) else { return "no task \(id)" }
        guard run.phase.isLive else { return "run \(run.run) of \(id) is over" }
        guard record.spec.steer == true else { return "\(id) was not started to be spoken to while it goes: lampd task stop --id \(id) stops it" }
        guard mask.bwrap() != nil else { return "\(id) cannot be spoken to here: lampd's secrets cannot be hidden from its run" }
        switch RunMailbox(paths: paths, task: id, run: run.run).say(.cancelTurn(at: at)) {
        case .kept: return "asked run \(run.run) of \(id) to end the turn it is in"
        case .over: return "run \(run.run) of \(id) is ending: nothing was asked"
        case .refused(let why): return why
        }
    }

    /// What its role was granted: in `lampd`'s own state and nowhere else. Never dropped: where
    /// it cannot be kept the run is not started (`exec`, `ungranted`).
    func grant(_ record: TaskRecord) -> RunGrant? {
        record.team.flatMap { RunGrants(paths: paths).of(project: $0.project, role: $0.role) }
    }

    /// Why a run whose role was granted something cannot start here, or nil (fail closed): a grant
    /// is kept by bubblewrap, around the run and around lampd's secrets; with none that can be
    /// used, the run would start with its grant dropped, wider than the person said.
    func ungranted(_ record: TaskRecord) -> String? {
        guard grant(record) != nil, mask.bwrap() == nil else { return nil }
        return "its role's grant is kept by bubblewrap, and bubblewrap cannot be used on this machine: it is not started. "
            + "Install bubblewrap (/usr/bin/bwrap), or take the grant away: lampd grant revoke --project \(record.team?.project ?? "") --role \(record.team?.role ?? "")"
    }

    /// Whose temporary folders these are: another `lampd`'s are another's.
    var scratchInstance: String { (paths.stateDirectory as NSString).standardizingPath }
    /// Where they are made.
    var scratchRoot: String { RunScratch.root(paths) }

    /// The variables its role's settings give its run (`env`): what somebody chose for it.
    static func chosen(_ spec: TaskSpec) -> [String: String] {
        guard case .object(let env)? = spec.settings?["env"] else { return [:] }
        return env.compactMapValues { if case .string(let text) = $0 { return text } else { return nil } }
    }

    /// The folders that runs killed outright left behind. `from` goes round by the
    /// minute: a sweep is bounded, and a full folder of kept ones hides nothing.
    func sweepScratch(now: Date) {
        let runs = ledger.snapshot().runs
        let from = Int(now.timeIntervalSince1970 / 60) % 10_000 * RunScratch.maxScan
        // Its own folder of runs, and the one earlier runs were given before they had it.
        for root in [scratchRoot, RunScratch.root] {
            var start = from
            _ = RunScratch.sweep(instance: scratchInstance, root: root, from: &start) { id in
                guard let at = id.lastIndex(of: "#"), let n = Int(id[id.index(after: at)...]), let run = runs[String(id[..<at])]?.first(where: { $0.run == n }) else { return .unknown }
                return run.phase.isLive ? .active : .ended
            }
        }
    }

    /// The evidence of a run that ended: why, in one word, and what it moved.
    /// - Parameter stopBy: who a Stop written on its row was asked by, when one was.
    /// - Parameter made: the products it put on its items (A-W15).
    func ended(_ result: TaskResult, record: TaskRecord, waits: Bool, items: Int, made: Int = 0, stopBy asked: String? = nil) -> RunEvidence {
        var evidence = result.run ?? RunEvidence()
        let code = result.failure?.code
        evidence.timeout = RunTimeoutPolicy.of(record.spec, else: deadline, fired: code == .timeout)
        let left = evidence.cleanup.map { !$0.afterResult && !$0.stopped.isEmpty } ?? false
        // A stop the runner made itself leaves nothing «in the background».
        let stopped = asked != nil || evidence.stoppedBy != nil || evidence.askedBy != nil || code == .timeout || code == .inactivity
        evidence.stopReason = RunStopReason.infer(outcome: result.outcome, code: code, stopBy: asked ?? evidence.stoppedBy, asked: evidence.askedBy != nil, background: left && !stopped)
        let how: RunLiveness.Ended = result.outcome == .pass ? .succeeded : evidence.askedBy != nil ? .interrupted(code?.rawValue) : .failed(code?.rawValue)
        evidence.liveness = RunLiveness.classify(ended: how, work: waits ? .blocked : .open, text: result.text, background: left && !stopped,
                                                 evidence: .init(items: items, files: result.products.count, tools: evidence.actions ?? 0, products: made, latestAt: result.endedAt))
        return evidence
    }
}
