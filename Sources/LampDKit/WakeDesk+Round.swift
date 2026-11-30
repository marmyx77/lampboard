import Foundation
import LampBoardCore

/// The look at what is not in a director's digest (lane C): the work that follows the
/// Registro, what waited and waits no more, the roles' clocks, and the wakes of the roles
/// that are not directors.
extension TeamWaker {

    /// Whether lampd runs the roles of a team, and not its director alone. Off, as it has
    /// always been: no verb, no socket and no configuration writes the word (D333).
    static func runsRoles(_ paths: LampDPaths) -> Bool {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return false }
        return (try? store.read { try $0.runsRoles() }) ?? false
    }

    func roles(now: Date, enabled: Set<String>, teams: TeamsConfig, stopped: Bool, projectStopped: (String) -> Bool) -> [String: Wake] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [:] }
        let automatic = executor.retriesOn(store)
        let state = RegistroStore(paths: paths).state()
        // Nothing of it is asked of a store with no work and no clock.
        let gifts = WakeRound.gifts(paths, state, enabled: enabled)
        let due = (try? store.read { try !gifts.isEmpty || WakeRound.isNeeded($0, state, automatic: automatic, now: now) }) ?? false
        if due {
            _ = try? TaskLedger(paths: paths).transact(now: now) { tx in
                try WakeRound.given(tx, gifts, state, automatic: automatic)
                try WakeRound.causes(tx, state, teams: teams, enabled: enabled, automatic: automatic)
            }
        }
        let scopes = (try? store.read { try WakeRound.waiting($0) }) ?? []
        let others = Set(scopes.filter { !WakeDesk.isDirector(paths, $0) && enabled.contains($0.project) })
        guard Self.runsRoles(paths) else {
            if !others.isEmpty { _ = try? TaskLedger(paths: paths).transact(now: now) { tx in for scope in others { try WakeRound.keep(tx, scope) } } }
            return [:]
        }
        // What is a role's own to hear — the answer to its question, to its proposal — is found by its look.
        let all = Set(teams.projects.filter { enabled.contains($0.key) }.flatMap { project, team in (team.roles ?? []).filter { $0 != team.director }.map { WakeDesk.Scope(project: project, role: $0) } })
        var out: [String: Wake] = [:]
        for scope in others.union(all) {
            guard let team = teams.projects[scope.project], team.roles?.contains(scope.role) == true else { continue }
            out["\(scope.project)/\(scope.role)"] = wake(project: scope.project, team: team, director: scope.role, now: now)
        }
        return out
    }
}

extension StoreTransaction {
    func runsRoles() throws -> Bool { try RoleSwitch.isOn(word: setting(RoleSwitch.name)) }
}

/// The causes of a look, each written once.
enum WakeRound {

    /// Something stands that a look may have to write about.
    static func isNeeded(_ tx: StoreTransaction, _ state: RegistroState, automatic: Bool, now: Date) throws -> Bool {
        if try !tx.query("SELECT 1 FROM work LIMIT 1").isEmpty { return true }
        if automatic, try !tx.query("SELECT 1 FROM roleTimers LIMIT 1").isEmpty { return true }
        return try automatic && !(tx.query("SELECT 1 FROM wakes WHERE state = 'held' AND holdReason = ? LIMIT 1", [.text(WakeAdmission.Hold.automaticOff.rawValue)]).isEmpty)
    }

    struct Gift { var entry: RegistroState.Entry; var role: String; var key: String }

    /// The items given to roles that may go on now (T-C12): the director's are in its digest.
    static func gifts(_ paths: LampDPaths, _ state: RegistroState, enabled: Set<String>) -> [Gift] {
        let desk = RoleAssignDesk(paths: paths)
        return state.all.compactMap { entry in
            let project = entry.item.owner.project
            guard enabled.contains(project), entry.isOpen, let to = entry.givenTo, to != "you", !entry.gift.delivered, case .wake(let key, _)? = desk.given(entry),
                  case .role(let named)? = GiveSuggestion(to, project: project), let role = named.components(separatedBy: "/").last,
                  !WakeDesk.isDirector(paths, .init(project: project, role: role)) else { return nil }
            return Gift(entry: entry, role: role, key: key)
        }
    }

    /// Each gift once, whatever becomes of it after: assigned, and its role woken. Who gave it
    /// is not told by the item, so it starts nobody by itself (D335).
    static func given(_ tx: StoreTransaction, _ gifts: [Gift], _ state: RegistroState, automatic: Bool) throws {
        for gift in gifts {
            guard try tx.query("SELECT 1 FROM wakes WHERE idempotencyKey = ? LIMIT 1", [.text(gift.key)]).isEmpty else { continue }
            guard let row = try? CheckoutDesk.assign(tx, gift.entry.item.id, to: gift.role, by: .agent("given"), state: state).row else { continue }
            try CheckoutDesk.wake(tx, row, by: .agent("given"), key: gift.key, automatic: automatic)
        }
    }

    static func causes(_ tx: StoreTransaction, _ state: RegistroState, teams: TeamsConfig, enabled: Set<String>, automatic: Bool) throws {
        try CheckoutDesk.follow(tx, state)
        if automatic { try letGo(tx) }
        try dependencies(tx, enabled: enabled, automatic: automatic)
        try parents(tx, enabled: enabled, automatic: automatic)
        try stalls(tx, enabled: enabled, automatic: automatic)
        if automatic { try timers(tx, teams: teams, enabled: enabled) }
    }

    /// The roles with a wake that waits.
    static func waiting(_ tx: StoreTransaction) throws -> [WakeDesk.Scope] {
        try tx.query("SELECT DISTINCT project, role FROM wakes WHERE state IN ('requested', 'held', 'returned') AND role NOT LIKE 'task:%' ORDER BY project, role").compactMap { row in
            row["project"]?.text.flatMap { p in row["role"]?.text.map { WakeDesk.Scope(project: p, role: $0) } }
        }
    }

    /// Kept while lampd runs no role.
    static func keep(_ tx: StoreTransaction, _ scope: WakeDesk.Scope) throws {
        try WakeDesk.release(tx, scope)
        for wake in try WakeDesk.wakes(tx, scope, [.requested]) { try WakeDesk.hold(tx, wake, .rolesOff) }
    }

    /// The wakes lampd makes by itself are born kept while nothing starts by itself (D242):
    /// what stands ready stays written, and goes when the word is on.
    static func ask(_ tx: StoreTransaction, _ wake: Engine.Wake, automatic: Bool) throws -> Bool {
        let (known, made) = try WakeDesk.request(tx, wake)
        if made, !automatic, known.state == .requested { try WakeDesk.hold(tx, known, .automaticOff) }
        return made
    }

    private static func letGo(_ tx: StoreTransaction) throws {
        for wake in try tx.all(Engine.Wake.self, where: "state = 'held' AND holdReason = ?", [.text(WakeAdmission.Hold.automaticOff.rawValue)], order: "requestedAt") {
            try WakeDesk.hold(tx, wake, .gathering)
        }
    }

    static func make(_ row: Engine.Work, _ reason: WakeReason, key: String, text: String? = nil, at: Date) -> Engine.Wake {
        WakeDesk.make(.init(project: row.project, role: row.role ?? ""), reason, source: .automation, item: row.item,
                      payload: text.map { .object(["why": .string($0)]) }, by: .lampd, "work", key: key, at: at)
    }

    // MARK: E-W16, E-W19

    /// What waited for others, all of them ended: woken once for that state, whoever ended
    /// the last and however; later and later when its runs always fail.
    static func dependencies(_ tx: StoreTransaction, enabled: Set<String>, automatic: Bool) throws {
        let rows = try tx.all(Engine.Work.self, where: """
            role IS NOT NULL AND run IS NULL AND state IN ('blocked', 'todo', 'in_progress')
            AND EXISTS (SELECT 1 FROM workLinks l WHERE l.item = work.item AND l.kind = 'blocked_by')
            AND NOT EXISTS (SELECT 1 FROM workLinks l LEFT JOIN work w ON w.item = l.other WHERE l.item = work.item AND l.kind = 'blocked_by' AND coalesce(w.state, '') <> 'done')
            """, order: "updatedAt, item LIMIT \(DependencyWake.candidates)")
        for row in rows where enabled.contains(row.project) {
            let blockers = try tx.blockers(of: row.item)
            let blockedAt = row.state == .blocked ? try tx.factDate(row.item, "blockedAt") : nil
            let changed = try tx.blockersChanged(row.item)
            if row.state == .blocked {
                guard DependencyWake.heals(owner: "\(row.project)/\(row.role ?? "")", blockedBy: try tx.fact(row.item)["blockedBy"]?.text, blockedAt: blockedAt, changedAt: changed) else { continue }
            } else {
                // Not said to wait: only what ended while it waited is news.
                guard let changed, let linked = try tx.linkedAt(row.item), changed > linked, try !tx.workedSince(row.item, changed) else { continue }
            }
            let verdict = DependencyBreaker.decide(try tx.lastRuns(of: row.item, role: row.role ?? ""), changed: changed, now: tx.at)
            if case .backoff = verdict { continue }
            let key = DependencyWake.key(row.item, blockers: blockers, blockedAt: blockedAt ?? changed)
            let failed = verdict.failures >= DependencyBreaker.reported ? " Its last \(verdict.failures) runs failed." : ""
            _ = try ask(tx, make(row, .blockersResolved, key: key, text: "What it waited for has ended: \(blockers.joined(separator: ", ")).\(failed)", at: tx.at), automatic: automatic)
        }
    }

    // MARK: E-W17

    static func parents(_ tx: StoreTransaction, enabled: Set<String>, automatic: Bool) throws {
        let rows = try tx.all(Engine.Work.self, where: """
            role IS NOT NULL AND state NOT IN ('done', 'cancelled', 'backlog') AND EXISTS (SELECT 1 FROM workLinks l WHERE l.other = work.item AND l.kind = 'child_of')
            AND NOT EXISTS (SELECT 1 FROM workLinks l JOIN work w ON w.item = l.item WHERE l.other = work.item AND l.kind = 'child_of' AND w.state NOT IN ('done', 'cancelled'))
            """, order: "item LIMIT \(DependencyWake.candidates)")
        for row in rows where enabled.contains(row.project) {
            guard try tx.unresolvedBlockers(of: row.item).isEmpty else { continue }
            let parts = try tx.query("SELECT w.item AS item, w.state AS state, f.doneAt AS at FROM workLinks l JOIN work w ON w.item = l.item LEFT JOIN workFacts f ON f.item = w.item WHERE l.other = ? AND l.kind = 'child_of'",
                                     [.text(row.item)]).compactMap { r -> (item: String, state: WorkState, at: Date?)? in
                guard let item = r["item"]?.text, let state = r["state"]?.text.flatMap(WorkState.init(rawValue:)) else { return nil }
                return (item, state, r["at"]?.text.flatMap(EngineRowCodec.date))
            }
            guard !parts.isEmpty else { continue }
            _ = try ask(tx, make(row, .childrenCompleted, key: DependencyWake.key(parent: row.item, parts: parts),
                                 text: "All its parts have ended: \(parts.map(\.item).sorted().joined(separator: ", ")).", at: tx.at), automatic: automatic)
        }
    }

    // MARK: E-W18

    /// A piece of work stuck on the person: blocked, and waiting for no other.
    static func stalls(_ tx: StoreTransaction, enabled: Set<String>, automatic: Bool) throws {
        let stuck = try tx.all(Engine.Work.self, where: """
            state = 'blocked' AND EXISTS (SELECT 1 FROM workLinks l WHERE l.other = work.item AND l.kind = 'blocked_by')
            AND NOT EXISTS (SELECT 1 FROM workLinks l LEFT JOIN work w ON w.item = l.other WHERE l.item = work.item AND l.kind = 'blocked_by' AND coalesce(w.state, '') <> 'done')
            """, order: "updatedAt, item LIMIT \(StallWake.stalls)")
        for row in stuck where enabled.contains(row.project) {
            let since = try tx.factDate(row.item, "blockedAt")
            let waiters = try tx.all(Engine.Work.self, where: "role IS NOT NULL AND state IN ('todo', 'in_progress', 'in_review', 'blocked') AND item IN (SELECT item FROM workLinks WHERE other = ? AND kind = 'blocked_by')",
                                     [.text(row.item)], order: "item LIMIT \(StallWake.waiters)")
            for waiter in waiters where waiter.project == row.project && waiter.role != row.role {
                let base = StallWake.key(row.item, since: since, waiter: waiter.item)
                let tried = try tx.all(Engine.Wake.self, where: "idempotencyKey = ? OR idempotencyKey LIKE ?", [.text(base), .text(base + "#%")], order: "requestedAt")
                // Delivered, or on its way; refused, it is asked again after a while, and no more than three times.
                if tried.contains(where: { $0.state != .skipped && $0.state != .cancelled && WakeDesk.hold($0) != .retryOff }) { continue }
                guard tried.count < StallWake.failures, tried.last.map({ tx.at.timeIntervalSince($0.updatedAt) >= StallWake.again }) ?? true else { continue }
                for old in tried where !old.state.isOver { try WakeDesk.cancel(tx, old, "tried again") }
                _ = try ask(tx, make(waiter, .blockerStalled, key: StallWake.key(row.item, since: since, waiter: waiter.item, attempt: tried.count),
                                     text: "\(row.item), which it waits for, is stuck until the person moves it: do without it, or give it to another.", at: tx.at), automatic: automatic)
            }
        }
    }

    // MARK: E-W21

    /// The roles whose time came: claimed and asked for in one write, so that two looks, or
    /// one that is undone, never lose or double an interval.
    static func timers(_ tx: StoreTransaction, teams: TeamsConfig, enabled: Set<String>) throws {
        for timer in try tx.roleTimers() where enabled.contains(timer.scope.project) {
            guard let due = try tx.due(timer, now: tx.at), due <= tx.at else { continue }
            guard teams.projects[timer.scope.project].map({ $0.director == timer.scope.role || $0.roles?.contains(timer.scope.role) == true }) == true else { continue }
            if try tx.pause(of: timer.scope) != nil { continue }
            if try tx.notInvokable(timer.scope) != nil { continue }
            guard try tx.claim(timer, at: tx.at) else { continue }
            let key = WakeKey.monitor("timer:\(timer.scope.project)/\(timer.scope.role)", due: due)
            let item = try tx.query("SELECT item FROM work WHERE project = ? AND role = ? AND run IS NULL AND state IN ('in_progress', 'todo') ORDER BY state, createdAt, item LIMIT 1",
                                    [.text(timer.scope.project), .text(timer.scope.role)]).first?["item"]?.text
            _ = try ask(tx, WakeDesk.make(timer.scope, .timer, source: .timer, item: item, by: .lampd, "timer", key: key, at: tx.at), automatic: true)
        }
    }
}

extension WakeState {
    var isOver: Bool { !Self.open.contains(self) }
}

extension StoreTransaction {

    /// The last moment anything it waits for changed: one ended, or what it waits for was edited.
    func blockersChanged(_ item: String) throws -> Date? {
        let ended = try query("SELECT max(f.doneAt) AS at FROM workLinks l JOIN workFacts f ON f.item = l.other WHERE l.item = ? AND l.kind = 'blocked_by'", [.text(item)])
            .first?["at"]?.text.flatMap(EngineRowCodec.date)
        let edited = try factDate(item, "blockersEditedAt")
        return [ended, edited].compactMap { $0 }.max()
    }

    func linkedAt(_ item: String) throws -> Date? {
        try query("SELECT min(at) AS at FROM workLinks WHERE item = ? AND kind = 'blocked_by'", [.text(item)]).first?["at"]?.text.flatMap(EngineRowCodec.date)
    }

    /// A run about it has begun since.
    func workedSince(_ item: String, _ date: Date) throws -> Bool {
        try !query("SELECT 1 FROM runs r JOIN executions e ON e.id = r.execution WHERE e.item = ? AND r.startedAt > ? LIMIT 1", [.text(item), .text(EngineRowCodec.stamp(date))]).isEmpty
    }

    /// The last runs of a role about a piece of work, for the breaker.
    func lastRuns(of item: String, role: String) throws -> [DependencyBreaker.Run] {
        try all(Engine.Run.self, where: "role = ? AND execution IN (SELECT id FROM executions WHERE item = ?)", [.text(role), .text(item)],
                order: "createdAt DESC, n DESC LIMIT \(DependencyBreaker.sample)").map { .init(id: $0.id, state: $0.state, endedAt: $0.state.isEnded ? $0.endedAt : nil) }
    }

    // MARK: the roles' clocks

    struct RoleTimer { var scope: WakeDesk.Scope; var policy: TimerPolicy; var last: String?; var createdAt: Date }

    func roleTimers() throws -> [RoleTimer] {
        try query("SELECT * FROM roleTimers ORDER BY role").compactMap { row in
            guard let role = row["role"]?.text, let slash = role.firstIndex(of: "/"), let text = row["policy"]?.text, let made = row["createdAt"]?.text.flatMap(EngineRowCodec.date),
                  let policy = try? JSONDecoder().decode(TimerPolicy.self, from: Data(text.utf8)) else { return nil }
            return RoleTimer(scope: .init(project: String(role[..<slash]), role: String(role[role.index(after: slash)...])), policy: policy, last: row["lastAt"]?.text, createdAt: made)
        }
    }

    /// When a role's clock is next due; nil for never as things stand.
    func due(_ timer: RoleTimer, now: Date) throws -> Date? {
        guard !timer.policy.isQuiet else { return nil }
        let scope: [SQLValue] = [.text(timer.scope.project), .text(timer.scope.role)]
        let ended = try lastEnd(timer.scope)
        let last = [timer.last.flatMap(EngineRowCodec.date), ended, timer.createdAt].compactMap { $0 }.max() ?? now
        let work = try timer.policy.onlyWithWork ? !query("SELECT 1 FROM work WHERE project = ? AND role = ? AND state IN ('todo', 'in_progress') LIMIT 1", scope).isEmpty : true
        return timer.policy.due(last: last, hasWork: work, cap: try cap(timer, now: now), now: now)
    }

    func cap(_ timer: RoleTimer, now: Date) throws -> TimerPolicy.Cap? {
        let day = TimerPolicy.day(now)
        let window: [SQLValue] = [.text(timer.scope.project), .text(timer.scope.role), .text(EngineRowCodec.stamp(day.start)), .text(EngineRowCodec.stamp(day.end))]
        let runs = timer.policy.dailyRuns == nil ? 0 : try query("SELECT count(*) AS n FROM runs WHERE project = ? AND role = ? AND startedAt >= ? AND startedAt < ?", window).first?["n"]?.int ?? 0
        let cost = timer.policy.dailyMicroUsd == nil ? 0 : try query("""
            SELECT coalesce(sum(microUsd), 0) AS n FROM costEvents WHERE project = ? AND role = ? AND occurredAt >= ? AND occurredAt < ?
            AND id NOT IN (SELECT supersedes FROM costEvents WHERE supersedes IS NOT NULL)
            """, window).first?["n"]?.int ?? 0
        return timer.policy.cap(runs: runs, microUsd: cost)
    }

    /// The interval taken, by whoever sees it as it was read.
    func claim(_ timer: RoleTimer, at: Date) throws -> Bool {
        try query("UPDATE roleTimers SET lastAt = ?, updatedAt = ? WHERE role = ? AND lastAt IS ?",
                  [.text(EngineRowCodec.stamp(at)), .text(EngineRowCodec.stamp(at)), .text("\(timer.scope.project)/\(timer.scope.role)"), timer.last.map { .text($0) } ?? .null])
        return connection.changes == 1
    }
}

extension WakeDesk {
    /// The next moment a timer of a role is due (E-W21).
    static func nextTimer(_ tx: StoreTransaction, after: Date) throws -> Date? {
        // Off, a role's clock is nobody's deadline (D242).
        guard RetrySwitch.isOn(word: try tx.setting(RetrySwitch.name)) else { return nil }
        return try tx.roleTimers().compactMap { try tx.due($0, now: after) }.filter { $0 > after }.min()
    }
}
