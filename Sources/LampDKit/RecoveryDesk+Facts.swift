import Foundation
import LampBoardCore

/// What is known of each piece of work outside the Registro: one reader, for the round that
/// judges and for what the person sees (E-R1).
extension RecoveryDesk {

    /// A wake that has waited longer than this behind something that is no more is nobody's (E-R1).
    static let wakePending: TimeInterval = 5 * 60

    /// How far back a run, or a wake that is over, is looked at.
    static let factsWindow: TimeInterval = 30 * 86_400

    /// A run that is over, thin.
    private struct Past {
        var id: String, role: String?, n: Int, startedAt: Date?, endedAt: Date?, updatedAt: Date, createdAt: Date, stoppedByPerson: Bool
        init?(_ row: [String: SQLValue]) {
            func date(_ name: String) -> Date? { row[name]?.text.flatMap(EngineRowCodec.date) }
            guard let id = row["id"]?.text, let updated = date("updatedAt"), let created = date("createdAt") else { return nil }
            self.id = id
            role = row["role"]?.text
            n = row["n"]?.int ?? 0
            startedAt = date("startedAt")
            endedAt = date("endedAt")
            updatedAt = updated
            createdAt = created
            stoppedByPerson = date("stopRequestedAt") != nil && row["stopSource"]?.text == RunCancellation.Source.operator.rawValue
        }
    }

    func facts(project: String, team: TeamsConfig.Team?, state: RegistroState, stopped: Bool, owner: ((Engine.Run) -> AssignedWork.Owner)? = nil, now: Date) -> AssignedWork.Facts {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return .init(now: now, stopped: stopped, director: Self.director(team)) }
        let limits = limits(project: project, team: team, state: state, now: now)
        return (try? store.read { tx in try read(tx, project: project, state: state, limits: limits, director: Self.director(team), stopped: stopped, owner: owner, now: now) }) ?? .init(now: now, stopped: stopped, director: Self.director(team))
    }

    static func director(_ team: TeamsConfig.Team?) -> String? { team?.mode == .org ? team?.director : nil }

    /// An Org chart director that lampd starts, and whose last run did not fail nor was cut
    /// short, has what is blocked (D207's words). One that has not run yet is started with it.
    static func directed(_ tx: StoreTransaction, project: String, director: String?) throws -> Bool {
        guard let director else { return false }
        let scope: [SQLValue] = [.text(project), .text(director)]
        let live = RunState.live.map { "'\($0.rawValue)'" }.joined(separator: ", ")
        if try !tx.query("SELECT 1 FROM runs WHERE project = ? AND role = ? AND state IN (\(live)) LIMIT 1", scope).isEmpty { return true }
        let ended = RunState.ended.map { "'\($0.rawValue)'" }.joined(separator: ", ")
        guard let last = try tx.query("SELECT state FROM runs WHERE project = ? AND role = ? AND state IN (\(ended)) ORDER BY createdAt DESC, n DESC LIMIT 1", scope).first?["state"]?.text else { return true }
        return last == RunState.succeeded.rawValue
    }

    /// What holds each role's account: asked outside the store.
    func limits(project: String, team: TeamsConfig.Team?, state: RegistroState, now: Date) -> [String: (until: Date?, budget: Bool)] {
        guard let team else { return [:] }
        var roles = Set(team.roles ?? [])
        if let director = team.director { roles.insert(director) }
        for entry in state.all where entry.isOpen && entry.item.owner.project == project { if let role = AssignedWork.next(entry) { roles.insert(role) } }
        let spec = TeamWaker.spec("-", team: team)
        let desk = LimitDesk(paths: paths), account = TaskExecutor.accountKey(spec)
        return Dictionary(uniqueKeysWithValues: roles.map { ($0, (desk.until(spec, scope: .init(project: project, role: $0), asked: [], now: now), TaskExecutor.budgetBlocks(paths, project: project, role: $0, account: account) != nil)) })
    }

    func read(_ tx: StoreTransaction, project: String, state: RegistroState, limits: [String: (until: Date?, budget: Bool)], director: String?, stopped: Bool,
              owner: ((Engine.Run) -> AssignedWork.Owner)?, now: Date) throws -> AssignedWork.Facts {
        var out = AssignedWork.Facts(now: now, stopped: stopped, director: director)
        out.directed = try Self.directed(tx, project: project, director: director)
        // Whose each open item is: another role's run, or wake, about it is no path of its own.
        let whose = Dictionary(try state.all.filter { $0.isOpen && $0.item.owner.project == project }.map { ($0.item.id, try Self.assignee(tx, $0.item.id, $0)) }, uniquingKeysWith: { first, _ in first })
        let wanted = Set(whose.keys)
        for role in limits.keys {
            var f = AssignedWork.ItemFacts()
            let scope = WakeDesk.Scope(project: project, role: role)
            f.paused = try tx.pause(of: scope) != nil
            f.invokable = try tx.notInvokable(scope) == nil
            f.budgetStop = limits[role]?.budget ?? false
            f.limitUntil = limits[role]?.until
            out.roles[role] = f
            // G12: the card says why nothing will start it, and the command that would.
            if role != director, try !tx.runsRoles(project) { out.notStarted[role] = RecoveryDesk.notRun(project) }
        }
        let since: SQLValue = .text(EngineRowCodec.stamp(now.addingTimeInterval(-Self.factsWindow)))
        // What is over is read thin: there is much of it, and its last is all that counts.
        var runs: [String: Past] = [:]
        for row in try tx.query("SELECT id, role, n, state, startedAt, endedAt, updatedAt, createdAt, stopRequestedAt, stopSource FROM runs WHERE project = ? AND createdAt > ?", [.text(project), since]) {
            if let run = Past(row) { runs[run.id] = run }
        }
        var open: [String: Engine.Run] = [:]
        for run in try tx.all(Engine.Run.self, where: "project = ? AND state IN ('queued', 'scheduled', \(RunState.live.map { "'\($0.rawValue)'" }.joined(separator: ", ")))", [.text(project)], order: "createdAt, n") {
            open[run.id] = run
            if let role = run.role { out.roles[role, default: .init()].runs.append(.init(run.id, Self.standing(run))) }
        }
        var ofItem: [String: Set<String>] = [:], stoppedItems: [String: Date] = [:]
        for row in try tx.query("SELECT e.item AS item, r.id AS run FROM executions e JOIN runs r ON r.execution = e.id WHERE e.project = ? AND e.item IS NOT NULL AND r.createdAt > ?", [.text(project), since]) {
            if let item = row["item"]?.text, let run = row["run"]?.text { ofItem[item, default: []].insert(run) }
        }
        for wake in try tx.all(Engine.Wake.self, where: "project = ? AND state IN ('requested', 'held', 'queued', 'claimed', 'returned')", [.text(project)], order: "requestedAt, rowid") {
            let run = wake.run.flatMap { open[$0] }
            let goes = Self.goes(wake, run: run, roleOpen: out.roles[wake.role]?.runs.isEmpty == false, now: now)
            if goes { out.roles[wake.role, default: .init()].pendingWakes += 1 }
            guard let item = wake.item, let owner = whose[item], owner == wake.role else { continue }
            if goes, run == nil { out.items[item, default: .init()].pendingWakes += 1 }
            // The person stopped what read it, and has not said otherwise.
            if wake.state == .held, WakeDesk.hold(wake) == .stoppedByPerson { stoppedItems[item] = wake.updatedAt }
            if let id = wake.run { ofItem[item, default: []].insert(id) }
            // Given back, it no longer names its run: the last of its role that ended by then.
            else if wake.state == .held, let hold = WakeDesk.hold(wake), hold.waitsForAnother,
                    let last = runs.values.filter({ $0.role == wake.role && $0.startedAt != nil && open[$0.id] == nil && ($0.endedAt ?? $0.updatedAt) <= wake.updatedAt.addingTimeInterval(1) }).max(by: { ($0.createdAt, $0.n) < ($1.createdAt, $1.n) }) {
                ofItem[item, default: []].insert(last.id)
            }
        }
        // One folded into a run that is over says nothing of what that run had in hand.
        for row in try tx.query("SELECT item, run, role, state FROM wakes WHERE project = ? AND item IS NOT NULL AND run IS NOT NULL AND state IN ('delivered', 'coalesced', 'cancelled') AND requestedAt > ?", [.text(project), since]) {
            guard let item = row["item"]?.text, let owner = whose[item], owner == row["role"]?.text, let run = row["run"]?.text, row["state"]?.text == "delivered" || open[run] != nil else { continue }
            ofItem[item, default: []].insert(run)
        }
        for (item, ids) in ofItem where wanted.contains(item) {
            var f = out.items[item] ?? .init()
            f.runs = try ids.compactMap { open[$0] }.sorted { ($0.createdAt, $0.n) < ($1.createdAt, $1.n) }.map { run in
                .init(run.id, Self.standing(run), owner: run.state.isLive ? owner?(run) ?? Self.owner(run) : .alive, stall: try Self.stall(tx, run, now: now))
            }
            // One that never started had nothing in hand.
            if let last = ids.compactMap({ open[$0] == nil ? runs[$0] : nil }).filter({ $0.startedAt != nil }).max(by: { ($0.createdAt, $0.n) < ($1.createdAt, $1.n) }) {
                f.latest = .init(id: last.id, endedAt: last.endedAt ?? last.updatedAt, stoppedByPerson: last.stoppedByPerson)
            }
            out.items[item] = f
        }
        for (item, at) in stoppedItems {
            var f = out.items[item] ?? .init()
            f.latest = .init(id: f.latest?.id ?? "-", endedAt: f.latest?.endedAt ?? at, stoppedByPerson: true)
            out.items[item] = f
        }
        for work in try tx.all(Engine.Work.self, where: "project = ?", [.text(project)]) where wanted.contains(work.item) {
            out.items[work.item, default: .init()].status = work.state
            if let run = work.run.flatMap({ open[$0] }), out.items[work.item]?.runs.contains(where: { $0.id == run.id }) != true {
                out.items[work.item, default: .init()].runs.append(.init(run.id, Self.standing(run), owner: run.state.isLive ? owner?(run) ?? Self.owner(run) : .alive))
            }
        }
        for request in try tx.all(Engine.Request.self, where: "project = ? AND state = 'pending'", [.text(project)]) where wanted.contains(request.item) {
            out.items[request.item, default: .init()].questions += 1
        }
        for action in try Self.open(tx, project: project) where wanted.contains(action.item) {
            out.items[action.item, default: .init()].action = .init(cause: action.cause, ownerIsPerson: action.owner == .person, resumeAt: action.resumeAt, offersRetry: action.offersRetry)
        }
        return out
    }

    /// What went wrong in each role's last runs (E-R23).
    func troubles(project: String) -> [String: RoleTrouble] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [:] }
        return (try? store.read { tx in
            let runs = try tx.all(Engine.Run.self, where: "project = ? AND role IS NOT NULL AND endedAt IS NOT NULL", [.text(project)], order: "endedAt DESC, id DESC")
            return Dictionary(grouping: runs, by: { $0.role ?? "" }).compactMapValues { mine in
                RoleTrouble.of(mine.prefix(40).map { .init($0.state, reason: $0.failure?.detail ?? $0.detail ?? $0.errorCode, endedAt: $0.endedAt, beforeWork: $0.startedAt == nil || $0.workStarted == false) })
            }
        }) ?? [:]
    }

    static func standing(_ run: Engine.Run) -> AssignedWork.OpenRun.Standing { run.state == .queued ? .queued : run.state == .scheduled ? .scheduled : .running }

    /// What its recorded process says, for who has no systemd to ask. Not sure is alive.
    static func owner(_ run: Engine.Run) -> AssignedWork.Owner {
        switch RunIdentity(run)?.verdict() {
        case .alive?: return .alive
        case .dead?, .unsure?, nil: return .unprovable
        }
    }

    /// Whether a wake starts a run with nobody acting.
    static func goes(_ wake: Engine.Wake, run: Engine.Run?, roleOpen: Bool, now: Date) -> Bool {
        let fresh = now.timeIntervalSince(wake.updatedAt) < wakePending
        switch wake.state {
        case .requested: return true
        case .held:
            guard let hold = WakeDesk.hold(wake) else { return fresh }
            // Kept until the person lets the team's roles start: no path of its own (G12).
            if hold.waitsForAnother || hold == .rolesOff { return false }
            // Behind a run that is no more.
            return hold == .running || hold == .behind ? roleOpen || fresh : true
        // A run that took it up and is no more, long ago, is no path.
        case .queued, .claimed: return run?.state.isOpen == true || fresh
        case .returned: return fresh
        case .delivered, .skipped, .coalesced, .cancelled: return false
        }
    }

    /// Its role's oldest queued run, past an hour, while newer ones that go ahead of it by no
    /// right of their own have started, more than the oldest's share of them (E-Q14).
    // theirs: server/src/services/recovery/stalled-queued-run-sql.ts#queuedRunStalledSql at dadbc495
    static func stall(_ tx: StoreTransaction, _ run: Engine.Run, now: Date) throws -> AssignedWork.OpenRun.Stall? {
        let since = run.queuedAt ?? run.createdAt
        guard run.state == .queued, let project = run.project, let role = run.role, now.timeIntervalSince(since) >= Redrive.stalledAfter else { return nil }
        let others = try tx.all(Engine.Run.self, where: "project = ? AND role = ? AND id <> ?", [.text(project), .text(role), .text(run.id)])
        if others.contains(where: { $0.state == .queued && ($0.queuedAt ?? $0.createdAt) < since }) { return nil }
        func persons(_ one: Engine.Run) throws -> Bool { try WakeDesk.wakes(tx, of: one.id, WakeState.allCases).contains { $0.actorKind == RewakeThrottle.Actor.person.rawValue } }
        let mine = try persons(run)
        let passed = try others.filter { other in
            guard let started = other.startedAt, started > since.addingTimeInterval(Redrive.stalledAfter) else { return false }
            return mine ? true : try !persons(other)
        }
        guard passed.count > QueueLine.oldestShare else { return nil }
        let replacement = try !tx.query("SELECT 1 FROM recoveryClaims WHERE run = ? AND violation = 'queued_run_stalled'", [.text(run.id)]).isEmpty
        return .init(personWork: mine, replacement: replacement, since: since)
    }
}
