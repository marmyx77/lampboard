import Foundation
import LampBoardCore

/// The runs of the projects' first conversations, started by lampd's service whether its
/// executor is on or not (J2). The person's word in the conversation (an answer, a word, a
/// choice, a change, «Try again») starts the chief's next run as the start did: nothing else
/// turns on, neither the executor nor the team's roles. Every brake of a start still holds:
/// STOP, the project's stop, its caps, its account's quota.
public enum InterviewRound {

    /// Each open first conversation: its queued run started, or, with no run going, the
    /// person's word that came after its last run started again on its own task. Once per word:
    /// the run takes the word's wake with it.
    @discardableResult
    public static func run(_ paths: LampDPaths, executor: TaskExecutor, now: Date) -> [String: TaskExecutor.Outcome] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [:] }
        causes(paths, store, executor: executor, now: now)
        let open = (try? store.read { tx in
            try tx.query("SELECT task FROM interviews WHERE closedAt IS NULL ORDER BY createdAt").compactMap { $0["task"]?.text }
        }) ?? []
        var out: [String: TaskExecutor.Outcome] = [:]
        for task in open {
            guard let look = (try? store.read { tx in try look(tx, paths, task) }) ?? nil else { continue }
            switch look {
            case .dispatch(let run):
                guard TaskExecutor.backoff.allows(run, mark: "interview", person: true, now: now) else { continue }
                let outcome = executor.dispatch(run, now: now)
                if case .refused(let why) = outcome {
                    TaskExecutor.backoff.note(run, mark: "interview", at: now)
                    executor.keepWait(run, why, now: now)
                } else { TaskExecutor.backoff.forget(run) }
                out[run] = outcome
            case .resume:
                out[task] = executor.resume(id: task, now: now)
            }
        }
        for (scope, outcome) in yes(paths, executor: executor, now: now) { out["\(scope.project)/\(scope.role)"] = outcome }
        return out
    }

    /// What the person's own work asks of a role lampd does not run by itself, written as the
    /// waker writes it for a team it runs (J2, J4): the person's words on it (E-W2), all its parts
    /// ended (E-W17), what it waited for ended (E-W16); and their words in the project's chat (J4).
    /// Their own work is a project's first task and what comes of their yes, read from lampd's
    /// records; nothing else is looked at here. Retries off, a role whose last run on it failed is
    /// not woken by itself, as everywhere.
    static func causes(_ paths: LampDPaths, _ store: Store, executor: TaskExecutor, now: Date) {
        let teams = TeamsConfig.load(paths.teamsFile)
        let enabled = Set(teams.projects.keys)
        guard !enabled.isEmpty else { return }
        // The person's words in a project's chat with its top role (J4): written as the waker writes
        // them for a team it runs, once each by their key, whoever looks first.
        let state = RegistroStore(paths: paths).state()
        // The pictures sent with the words, by where they are kept here: the role opens them (row 47).
        let pictures = WakeRound.kept(paths)
        if !WakeRound.chatWords(state, teams: teams, enabled: enabled, now: now, pictures: pictures).isEmpty {
            _ = try? TaskLedger(paths: paths).transact(now: now) { tx in try WakeRound.chats(tx, state, teams: teams, enabled: enabled, pictures: pictures) }
        }
        guard (try? store.read { try !$0.query("SELECT 1 FROM work WHERE role IS NOT NULL LIMIT 1").isEmpty }) == true else { return }
        let automatic = executor.retriesOn(store)
        var served: [WakeDesk.Scope: Bool] = [:]
        func theirs(_ tx: StoreTransaction, _ row: Engine.Work) -> Bool {
            guard let role = row.role else { return false }
            let scope = WakeDesk.Scope(project: row.project, role: role)
            // A role lampd runs by itself has these from its own round.
            if served[scope] == nil { served[scope] = TeamCommand.executorRuns(paths, scope) || WakeDesk.isDirector(paths, scope) }
            return served[scope] == false && PersonsYes.isPersons(tx, row.item, state: state)
        }
        _ = try? TaskLedger(paths: paths).transact(now: now) { tx in
            try WakeRound.dependencies(tx, enabled: enabled, automatic: automatic) { theirs(tx, $0) }
            try WakeRound.parents(tx, enabled: enabled, automatic: automatic) { theirs(tx, $0) }
            try WakeRound.comments(tx, state, enabled: enabled, pictures: pictures) { theirs(tx, $0) }
        }
    }

    /// The work that comes of the person's yes (J4), given to a role lampd does not run by itself:
    /// its wake was admitted as theirs, and its role is woken for it here, as lampd wakes a role
    /// whose team runs, through the same pass, caps and brakes, for those wakes alone. Nothing
    /// else of the role goes: what is not of their yes stays held.
    static func yes(_ paths: LampDPaths, executor: TaskExecutor, now: Date) -> [(WakeDesk.Scope, TaskExecutor.Outcome)] {
        guard let store = try? Store.open(paths) else { return [] }
        let teams = TeamsConfig.load(paths.teamsFile)
        let found = (try? store.read { tx -> [(WakeDesk.Scope, Set<String>)] in
            let asked = try tx.query("SELECT DISTINCT project, role FROM wakes WHERE state IN ('requested', 'held', 'returned') AND item IS NOT NULL AND role NOT LIKE 'task:%' ORDER BY project, role")
            let candidates = asked.compactMap { row in row["project"]?.text.flatMap { p in row["role"]?.text.map { WakeDesk.Scope(project: p, role: $0) } } }
                .filter { !TeamCommand.executorRuns(paths, $0) }
            guard !candidates.isEmpty else { return [] }
            let state = RegistroStore(paths: paths).state()
            return try candidates.compactMap { scope in
                guard try tx.openRuns(of: scope).isEmpty else { return nil }
                // A director lampd does not run hears the person's chat here, and only that.
                let director = WakeDesk.isDirector(paths, scope)
                let ids = Set(try WakeDesk.wakes(tx, scope, WakeDesk.waiting).filter { (!director || PersonsYes.chat($0)) && serves(tx, $0, state: state) }.map(\.id))
                return ids.isEmpty ? nil : (scope, ids)
            }
        }) ?? []
        let waker = TeamWaker(paths: paths, executor: executor)
        return found.compactMap { scope, ids in
            guard let team = teams.projects[scope.project], team.roles?.contains(scope.role) == true || team.director == scope.role,
                  case .started(let outcome) = waker.wake(project: scope.project, team: team, director: scope.role, only: { ids.contains($0.id) }, now: now) else { return nil }
            return (scope, outcome)
        }
    }

    /// The wakes served here: what comes of the person's yes, and the first task's and the project
    /// chat's that no run carried yet. One a run carried and gave back is that run's: the person's
    /// «Try again» is its road.
    static func serves(_ tx: StoreTransaction, _ wake: Engine.Wake, state: RegistroState) -> Bool {
        guard let item = wake.item else { return false }
        return PersonsYes.origin(tx, item, state: state) != nil || (wake.run == nil && (PersonsYes.chat(wake) || PersonsYes.firstTask(tx, item)))
    }

    enum Look: Equatable { case dispatch(String), resume }

    /// What its first task needs now; nil for nothing.
    static func look(_ tx: StoreTransaction, _ paths: LampDPaths, _ task: String) throws -> Look? {
        guard let record = try tx.record(task), let team = record.team else { return nil }
        let open = try tx.openRuns(of: task)
        if let queued = open.first(where: { $0.state == .queued }) { return .dispatch(queued.id) }
        guard open.isEmpty else { return nil }
        // Held (a cap, a quota, its answer awaited) or dropped: its own road, not this one.
        guard [.done, .failed, .ready].contains(record.status) else { return nil }
        // A team whose roles lampd runs hears the word on its own round.
        let scope = WakeDesk.Scope(project: team.project, role: team.role)
        if TeamCommand.executorRuns(paths, scope) { return nil }
        // A word no run took yet: said while none went, or while one went that had already read its wakes.
        // One a run took and gave back is that run's; the person's «Try again» is its road.
        let word = try WakeDesk.wakes(tx, scope, [.requested]).contains { $0.item == task && $0.actorKind == RewakeThrottle.Actor.person.rawValue }
        return word ? .resume : nil
    }
}
