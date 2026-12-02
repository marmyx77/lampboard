import Foundation
import LampBoardCore

/// Where a run works (lane D): whose turn it is there, the worktree it has, what it is
/// told of it, and what it leaves.
extension TaskExecutor {

    // MARK: the turn, in the launch's own transaction

    /// Why a queued run waits for its folder; nil when it may go, and then the folder is
    /// its own from this write on: it waits, it is not refused (E-T13, E-T17).
    func folderHeld(_ tx: StoreTransaction, _ run: Engine.Run, _ record: TaskRecord) throws -> String? {
        let plan = try FolderPlan.of(record, teams: TeamsConfig.load(paths.teamsFile), tx: tx)
        let holders = try tx.folderHolders(but: run.id).filter { $0.0.spot.meets(plan.spot) }.map { row, live in
            FolderTurn.Holder(run: live.id, task: row.task, lastActivity: live.lastOutputAt ?? live.startedAt ?? live.launchedAt ?? live.queuedAt ?? live.createdAt,
                              alive: spawned(live) == .alive, shares: row.shares)
        }
        let since = run.queuedAt ?? run.createdAt
        let beside: [String]
        switch FolderTurn.ask(run: run.id, concurrency: plan.concurrency, holders: holders, waiters: plan.concurrency == .serialize ? try folderWaiters(tx, at: plan.spot, but: run.id) : [],
                              since: since, folder: plan.base.path, now: tx.at) {
        case .wait(_, let why): return why
        case .go(let others): beside = others
        }
        var row = FolderRun(run: run.id, task: plan.task, spot: plan.spot, shares: plan.concurrency != .serialize, at: tx.at, updatedAt: tx.at)
        row.beside = beside.isEmpty ? nil : beside
        try tx.save(row)
        try tx.query("DELETE FROM folderWaits WHERE run = ?", [.text(run.id)])
        return nil
    }

    /// Who asked for the same folder and was told to wait, with what else is in each one's way.
    private func folderWaiters(_ tx: StoreTransaction, at spot: FolderSpot, but run: String) throws -> [FolderTurn.Waiter] {
        let asking = try tx.query("SELECT run, askedAt FROM folderWaits WHERE run <> ?", [.text(run)])
        guard !asking.isEmpty else { return [] }
        let teams = TeamsConfig.load(paths.teamsFile), may = Set(try startable(tx).map(\.id))
        return try asking.compactMap { line in
            guard let id = line["run"]?.text, let asked = line["askedAt"]?.text.flatMap(EngineRowCodec.date),
                  let one = try tx.get(Engine.Run.self, id), one.state == .queued, let record = try tx.record(one.execution),
                  try FolderPlan.of(record, teams: teams, tx: tx).spot.meets(spot) else { return nil }
            let before = try tx.openRuns(of: one.execution).contains { $0.id != id && ($0.state.isLive || $0.n < one.n) }
            let role = try record.team.map { team in try tx.openRuns(project: team.project, role: team.role).contains { $0.id != id && $0.state.isLive } } ?? false
            return .init(run: id, since: one.queuedAt ?? one.createdAt, askedAt: asked, free: try may.contains(id) && !isStopped(record) && !before && !role && held(tx, record) == nil)
        }
    }

    /// The queued runs a look may start by itself, as `dispatchDue` has it.
    private func startable(_ tx: StoreTransaction) throws -> [Engine.Run] {
        let config = LampDConfig.load(paths.configFile).config
        let enabled = Set(config.executor ? config.teams : [])
        return try line(tx, now: tx.at).filter { $0.place.byPerson || $0.explicit || ($0.run.project.map(enabled.contains) ?? true) }.map(\.run)
    }

    /// Written after the launch's transaction was undone: who waits, for the order they came in.
    /// With nobody in the folder, what it waits for is another that waits: that one is started.
    func folderWaits(_ run: String, now: Date) {
        let spot = try? ledger.transact(now: now) { tx -> FolderSpot? in
            guard let one = try tx.get(Engine.Run.self, run), one.state == .queued, let record = try tx.record(one.execution) else { return nil }
            try tx.query("INSERT INTO folderWaits (run, askedAt) VALUES (?, ?) ON CONFLICT (run) DO UPDATE SET askedAt = excluded.askedAt",
                         [.text(run), .text(EngineRowCodec.stamp(tx.at))])
            let spot = try FolderPlan.of(record, teams: TeamsConfig.load(paths.teamsFile), tx: tx).spot
            return try tx.folderHolders(but: run).contains { $0.0.spot.meets(spot) } ? nil : spot
        }
        if let spot = spot ?? nil { startNext(at: spot, before: run, now: now) }
    }

    // MARK: the folder, at the launch

    /// The folder a run starts in, made ready: asked at the launch, outside every transaction.
    /// Never another folder in the place of one that is not there (E-K1).
    func place(_ run: Engine.Run, _ record: TaskRecord, now: Date) throws -> String {
        let store = try Store.open(paths)
        let plan = try store.read { try FolderPlan.of(record, teams: TeamsConfig.load(paths.teamsFile), tx: $0) }
        let (given, made) = try placing(plan, run, record, store)
        if let wrong = FolderGuard.check(given, WorktreeKeeper.see(given), home: WorktreeGit.real(paths.home)) { throw wrong }
        if plan.pullRequest, given.repository == nil || (try? WorktreeGit(given.path).hasPushRemote) != true {
            // theirs: server/src/services/heartbeat/workspaces.ts#assertPushCapabilityCheckoutValid at dadbc495
            throw FolderRefusal(.noPush, "its work ends in a pull request, and \(given.path) has no remote to push to")
        }
        let head = given.repository == nil ? nil : (try? WorktreeGit(given.path).head) ?? nil
        // What the folder holds as the run begins, tracked and untracked: none of it is the run's (red 12).
        if given.repository != nil, let start = try? WorktreeGit(given.top ?? given.path).changes() { Self.keepStart(paths, run.id, start.marks) }
        try store.write { tx in
            guard var row = try tx.get(FolderRun.self, run.id) else { throw FolderRefusal(.unknown, "\(run.id) has no folder of its own") }
            row.given = given
            row.worktree = made?.row.id
            row.prior = made?.prior
            row.head = head
            row.updatedAt = tx.at
            try tx.save(row)
            if let said = made?.freshness.said { try tx.note(run: run.id, kind: "folder.changed", by: "dispatcher", payload: .object(["said": .string(said)])) }
        }
        return given.path
    }

    private func placing(_ plan: FolderPlan, _ run: Engine.Run, _ record: TaskRecord, _ store: Store) throws -> (FolderGuard.Given, WorktreeMaker.Made?) {
        if plan.isWorktree {
            let made = try WorktreeMaker(paths: paths, store: store).prepare(plan, run: run.id)
            return (try WorktreeKeeper.given(made.path, worktree: made.row), made)
        }
        guard record.spec.folder.hasPrefix("/") else { throw FolderRefusal(.relative, "\(record.spec.folder) is no absolute path") }
        let given = try WorktreeKeeper.given(record.spec.folder)
        // The same task's earlier runs worked here: a link that points elsewhere now is another folder.
        if let before = try store.read({ try $0.lastGiven(before: run, path: given.path) }), !before.worktree {
            if let wrong = FolderGuard.check(before, WorktreeKeeper.see(before), home: WorktreeGit.real(paths.home)) { throw wrong }
        }
        return (given, nil)
    }

    /// A run whose folder is not to be worked in: no unit, no process, the person told once.
    func notPlaced(_ run: Engine.Run, _ record: TaskRecord, _ error: Error, now: Date) -> Outcome {
        let why = (error as? FolderRefusal)?.words ?? "\(error)"
        var after = record
        after.status = .suspended
        after.reason = why
        after.at = now
        end(run, seen: .launching, event: .launchRefused, by: "dispatcher", record: after, result: nil, registro: folderItems(record, why, now: now), now: now) {
            $0.errorCode = FolderRefusal.code
            $0.detail = why
            $0.workStarted = false
        }
        return .launchFailed(why)
    }

    /// What the person is told of a run its folder held at the last look.
    func folderItems(_ record: TaskRecord, _ held: LastGate, now: Date) -> [RegistroEvent] {
        guard case .folder(let why) = held else { return [] }
        return folderItems(record, why, now: now)
    }

    /// One item a task, or a role: told again it is the same one.
    private func folderItems(_ record: TaskRecord, _ why: String, now: Date) -> [RegistroEvent] {
        let project = Self.project(record)
        let who = record.team.map { "\($0.role)" } ?? record.id
        return [RegistroEvent(at: now, .created(RegistroItem(
            id: "folder-\(record.id)-\(Int(now.timeIntervalSince1970))", kind: .blocked, title: "\(who) has no folder to work in",
            detail: "\(why). Nothing was run and nothing there was touched. Put it right, then lampd task resume --id \(record.id).",
            owner: ItemOwner(project: project, role: record.team?.role), account: TaskRunner.account(record.spec), author: record.team?.role ?? "lampd",
            source: ItemSource(text: why, via: ItemSource.executor), createdAt: now, identityKey: "\(project):folder:\(who)", waiting: .dependency, gesture: record.team == nil)))]
    }

    /// Whether a run's launch was refused for its folder: nothing to try again until the
    /// person puts it right (part A asks, before its plan).
    func folderRefused(_ run: Engine.Run) -> Bool { run.errorCode == FolderRefusal.code || (folderRow(run).map { $0.given == nil } ?? false) }

    // MARK: the run

    /// The last look before anything is spawned (E-K2): the folder, its repository and its
    /// branch are what was written down; nil when they are.
    func folderGate(_ run: Engine.Run, _ record: TaskRecord) -> String? {
        guard let store = try? Store.open(paths), let row = (try? store.read { try $0.get(FolderRun.self, run.id) }) ?? nil else { return nil }
        guard let given = row.given else { return "no folder was made ready for it" }
        if let wrong = FolderGuard.check(given, WorktreeKeeper.see(given), home: WorktreeGit.real(paths.home)) { return wrong.words }
        // Opened, and asked of, once, in exec (openFolder): not here by its path a second time.
        return nil
    }

    /// The spec as the agent is given it: its folder, and what it is told of it.
    func placed(_ spec: TaskSpec, _ run: Engine.Run) -> TaskSpec {
        guard let row = folderRow(run), let given = row.given else { return spec }
        FolderMemory.ran(run.id)
        var out = spec
        out.folder = given.path
        guard given.worktree else {
            if let words = FolderHints.besideWords(row.beside ?? []) { out.instructions = words + "\n\n" + spec.instructions }
            return out
        }
        let words = [FolderHints.besideWords(row.beside ?? []), FolderHints.branchWords(given.branch, resumed: spec.session != nil && row.prior == nil), row.prior?.words,
                     WorktreeGit.exists((given.top ?? given.real) + "/.gitmodules") && spec.session == nil ? "The repository's submodules are not filled in here." : nil].compactMap { $0 }
        if !words.isEmpty { out.instructions = words.joined(separator: "\n") + "\n\n" + spec.instructions }
        return out
    }

    /// Its variables (E-K5), over the ones it inherits.
    func placed(_ process: TaskProcess, _ run: Engine.Run) -> TaskProcess {
        guard let row = folderRow(run), let given = row.given else { return process }
        let worktree = row.worktree.flatMap { id in (try? Store.open(paths).read { try $0.get(Worktree.self, id) }) ?? nil }
        let git = WorktreeGit(given.path)
        let url = given.repository == nil ? nil : ((try? git.line(["config", "--get", "remote.origin.url"])) ?? nil)
        let hints = FolderHints(cwd: given.path, source: row.task, strategy: (worktree == nil ? FolderStrategy.Kind.primary : .worktree).rawValue, id: worktree?.id,
                                repository: url, ref: worktree.map { $0.baseRef ?? $0.base }, branch: worktree?.branch, worktree: worktree?.path)
        return PlacedProcess(process: process, variables: hints.variables)
    }

    func folderRow(_ run: Engine.Run) -> FolderRun? { (try? Store.open(paths).read { try $0.get(FolderRun.self, run.id) }) ?? nil }

    // MARK: the end

    /// What the run left in its folder (E-K8), read before its end is written: after it
    /// somebody else may be there. Read again by whoever ends it, until it has ended.
    func folderLeft(_ run: Engine.Run, now: Date) {
        guard let store = try? Store.open(paths, now: { now }), let row = folderRow(run), let given = row.given, given.repository != nil else { return }
        let wrong = FolderGuard.check(given, WorktreeKeeper.see(given), home: WorktreeGit.real(paths.home))
        // Not what it was given any more: what is there is not what it left. On another branch, that is said.
        guard wrong == nil || wrong?.reason == .otherBranch else { return }
        let left = WorktreeKeeper.report(given.top ?? given.path, from: row.head)
        _ = try? store.write { tx in
            guard var row = try tx.get(FolderRun.self, run.id), try tx.get(Engine.Run.self, run.id)?.state.isEnded == false else { return }
            row.report = left.report
            if wrong == nil, left.report.failed == nil {
                row.leftHead = left.head
                row.leftChanges = left.changes
                row.leftBy = FolderMemory.has(run.id) ? FolderRun.byExec : FolderRun.bySweep
            }
            row.updatedAt = tx.at
            try tx.save(row)
        }
        if wrong == nil, left.report.failed == nil, !sharedWindow(run.id, spot: row.spot, now: now) {
            let changed = Self.changedSinceStart(paths, run.id, folder: given.top ?? given.path, said: left.report.changed)
            leftProducts(run, commits: left.report.commits.map { ($0.id, $0.title) }, changed: changed, folder: given.top ?? given.path, now: now)
        }
        FolderFault.reach(.left)
        // Those that wait for it may be asked again at once.
        for one in (try? store.read { try $0.query("SELECT run FROM folderWaits") }) ?? [] { if let id = one["run"]?.text { Self.backoff.forget(id) } }
    }

    /// The first that waits for this run's folder, started: the holder's end is its cue.
    /// The same gates as any look's, and the same rule of who may start by itself.
    func nextInFolder(_ run: Engine.Run, now: Date) {
        guard let mine = folderRow(run) else { return }
        startNext(at: mine.spot, now: now)
    }

    /// - Parameter before: only those that came before it, so that each asks of an earlier one and it ends.
    private func startNext(at spot: FolderSpot, before: String? = nil, now: Date) {
        guard let store = try? Store.open(paths, now: { now }) else { return }
        let teams = TeamsConfig.load(paths.teamsFile)
        func order(_ run: Engine.Run) -> (Date, String) { (run.queuedAt ?? run.createdAt, run.id) }
        let waiting: [Engine.Run] = (try? store.read { tx -> [Engine.Run] in
            let asked = Set(try tx.query("SELECT run FROM folderWaits").compactMap { $0["run"]?.text })
            guard !asked.isEmpty else { return [] }
            let limit = try before.flatMap { try tx.get(Engine.Run.self, $0) }.map(order)
            return try startable(tx).filter { one in
                guard asked.contains(one.id), limit.map({ order(one) < $0 }) ?? true, let record = try tx.record(one.execution) else { return false }
                return try FolderPlan.of(record, teams: teams, tx: tx).spot.meets(spot)
            }.sorted { order($0) < order($1) }
        }) ?? []
        // One has it, or they share it.
        for one in waiting {
            if case .launched = dispatch(one.id, now: now), folderRow(one)?.shares != true { return }
        }
    }
}

/// The runs this process has run: their end was seen here, not found.
enum FolderMemory {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var runs: Set<String> = []
    static func ran(_ run: String) { lock.withLock { _ = runs.insert(run) } }
    static func has(_ run: String) -> Bool { lock.withLock { runs.contains(run) } }
}

/// The run's process, with the variables of where it works.
struct PlacedProcess: TaskProcess {
    let process: TaskProcess
    let variables: [String: String]

    func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
        var placed = invocation
        for (name, value) in variables { placed.environment[name] = .some(value) }
        return try process.run(placed, deadline: deadline, line: line)
    }
}

extension StoreTransaction {
    /// What the folder of this name was the last time a run of the same execution, or of the same
    /// role (a director's wake is a new execution each time), was given it.
    func lastGiven(before run: Engine.Run, path: String) throws -> FolderGuard.Given? {
        let earlier: [Engine.Run]
        if let project = run.project, let role = run.role {
            earlier = try all(Engine.Run.self, where: "project = ? AND role = ? AND id <> ?", [.text(project), .text(role), .text(run.id)], order: "createdAt DESC, n DESC")
        } else {
            earlier = try all(Engine.Run.self, where: "execution = ? AND n < ?", [.text(run.execution), .int(Int64(run.n))], order: "n DESC")
        }
        for one in earlier {
            if let given = try get(FolderRun.self, one.id)?.given, FolderPath.same(given.path, path) { return given }
        }
        return nil
    }
}
