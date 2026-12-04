import Foundation
import LampBoardCore

/// The look at what is not in a director's digest (lane C): the work that follows the
/// Registro, what waited and waits no more, the roles' clocks, and the wakes of the roles
/// that are not directors.
extension TeamWaker {

    /// Whether lampd runs the roles of a team, and not its director alone: the person's word
    /// for that team (`lampd team roles on`, the team page's switch), or the old word for all
    /// (D333, D404). No configuration and no agent writes it.
    static func runsRoles(_ paths: LampDPaths, project: String) -> Bool {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return false }
        return (try? store.read { try $0.runsRoles(project) }) ?? false
    }

    func roles(now: Date, enabled: Set<String>, teams: TeamsConfig, stopped: Bool, projectStopped: (String) -> Bool) -> [String: Wake] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [:] }
        let automatic = executor.retriesOn(store)
        let state = RegistroStore(paths: paths).state()
        // Nothing of it is asked of a store with no work and no clock.
        let gifts = WakeRound.gifts(paths, state, enabled: enabled)
        let pictures = WakeRound.kept(paths)
        let chats = WakeRound.chatWords(state, teams: teams, enabled: enabled, now: now, pictures: pictures)
        let due = (try? store.read { try !gifts.isEmpty || !chats.isEmpty || WakeRound.isNeeded($0, state, automatic: automatic, now: now) }) ?? false
        if due {
            // What a role's clock carries in: its standing checks (T-R18), read before the write.
            let standing = WakeRound.standing(paths, store)
            _ = try? TaskLedger(paths: paths).transact(now: now) { tx in
                try WakeRound.given(tx, gifts, state, automatic: automatic)
                try WakeRound.causes(tx, state, teams: teams, enabled: enabled, automatic: automatic, standing: standing, pictures: pictures)
            }
        }
        let scopes = (try? store.read { try WakeRound.waiting($0) }) ?? []
        let others = Set(scopes.filter { !WakeDesk.isDirector(paths, $0) && enabled.contains($0.project) })
        let running = Set(enabled.filter { Self.runsRoles(paths, project: $0) })
        let kept = others.filter { !running.contains($0.project) }
        if !kept.isEmpty { _ = try? TaskLedger(paths: paths).transact(now: now) { tx in for scope in kept { try WakeRound.keep(tx, scope) } } }
        // What is a role's own to hear — the answer to its question, to its proposal — is found by its look.
        let all = Set(teams.projects.filter { running.contains($0.key) }.flatMap { project, team in (team.roles ?? []).filter { $0 != team.director }.map { WakeDesk.Scope(project: project, role: $0) } })
        var out: [String: Wake] = [:]
        for scope in others.filter({ running.contains($0.project) }).union(all) {
            guard let team = teams.projects[scope.project], team.roles?.contains(scope.role) == true else { continue }
            out["\(scope.project)/\(scope.role)"] = wake(project: scope.project, team: team, director: scope.role, now: now)
        }
        return out
    }
}

extension StoreTransaction {
    /// The person's word for the team, or the old one for all (D404).
    func runsRoles(_ project: String) throws -> Bool {
        try RoleSwitch.isOn(all: setting(RoleSwitch.name), team: setting(RoleSwitch.name(project: project)))
    }

    /// The teams whose roles lampd runs.
    func teamsRunning() throws -> Set<String> {
        if try RoleSwitch.isOn(word: setting(RoleSwitch.name)) { return ["*"] }
        let rows = try query("SELECT name FROM engineSettings WHERE name LIKE ? AND value = ?", [.text(RoleSwitch.name + ":%"), .text(RoleSwitch.on)])
        return Set(rows.compactMap { $0["name"]?.text.map { String($0.dropFirst(RoleSwitch.name.count + 1)) } })
    }

    /// Whether lampd runs this role by itself: a director, or a role of a team whose roles run.
    func runsByItself(_ paths: LampDPaths, _ scope: WakeDesk.Scope) throws -> Bool {
        try WakeDesk.isDirector(paths, scope) || runsRoles(scope.project)
    }
}

/// The causes of a look, each written once.
enum WakeRound {

    /// Something stands that a look may have to write about.
    static func isNeeded(_ tx: StoreTransaction, _ state: RegistroState, automatic: Bool, now: Date) throws -> Bool {
        if try !tx.query("SELECT 1 FROM work LIMIT 1").isEmpty { return true }
        if try !tx.query("SELECT 1 FROM roleTimers LIMIT 1").isEmpty { return true }
        let going = try automatic || !tx.teamsRunning().isEmpty
        if try going && !(tx.query("SELECT 1 FROM wakes WHERE state = 'held' AND holdReason = ? LIMIT 1", [.text(WakeAdmission.Hold.automaticOff.rawValue)]).isEmpty) { return true }
        return try automatic && !tx.heldForRetries().isEmpty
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

    static func causes(_ tx: StoreTransaction, _ state: RegistroState, teams: TeamsConfig, enabled: Set<String>, automatic: Bool,
                       standing: [String: String] = [:], pictures: (String, ItemMessage) -> [String] = { _, _ in [] }) throws {
        try CheckoutDesk.follow(tx, state)
        try letGo(tx, all: automatic)
        try dependencies(tx, enabled: enabled, automatic: automatic)
        try parents(tx, enabled: enabled, automatic: automatic)
        try stalls(tx, enabled: enabled, automatic: automatic)
        try comments(tx, state, enabled: enabled, pictures: pictures)
        try chats(tx, state, teams: teams, enabled: enabled, pictures: pictures)
        try timers(tx, teams: teams, enabled: enabled, standing: standing)
    }

    /// The standing checks of each role with a clock, as its timer wake carries them (T-R18).
    static func standing(_ paths: LampDPaths, _ store: Store) -> [String: String] {
        guard let timers = try? store.read({ try $0.roleTimers() }), !timers.isEmpty, let desk = try? RoutineDesk(paths: paths) else { return [:] }
        var out: [String: String] = [:]
        for timer in timers {
            let checks = (try? desk.standing(project: timer.scope.project, role: timer.scope.role)) ?? []
            if let words = StandingCheck.guidance(checks, stamp: EngineRowCodec.stamp) { out["\(timer.scope.project)/\(timer.scope.role)"] = words }
        }
        return out
    }

    /// The roles with a wake that waits.
    static func waiting(_ tx: StoreTransaction) throws -> [WakeDesk.Scope] {
        try tx.query("SELECT DISTINCT project, role FROM wakes WHERE state IN ('requested', 'held', 'returned') AND role NOT LIKE 'task:%' ORDER BY project, role").compactMap { row in
            row["project"]?.text.flatMap { p in row["role"]?.text.map { WakeDesk.Scope(project: p, role: $0) } }
        }
    }

    /// Kept while lampd runs no role; what comes of the person's yes is theirs, and goes (J4).
    static func keep(_ tx: StoreTransaction, _ scope: WakeDesk.Scope) throws {
        try WakeDesk.release(tx, scope)
        let state = RegistroStore(paths: tx.paths).state()
        for wake in try WakeDesk.wakes(tx, scope, [.requested]) where !PersonsYes.wakes(tx, wake, state: state) { try WakeDesk.hold(tx, wake, .rolesOff) }
    }

    /// The wakes lampd makes by itself are born kept while nothing starts by itself (D242):
    /// what stands ready stays written, and goes when the word is on.
    /// - Parameter automatic: retries are on. A team whose roles the person let run lets its
    ///   own go too (D404): what follows from its work is not a retry. What comes of the person's
    ///   yes goes too (J4): they started it, and every other brake still holds it.
    static func ask(_ tx: StoreTransaction, _ wake: Engine.Wake, automatic: Bool) throws -> Bool {
        let (known, made) = try WakeDesk.request(tx, wake)
        let goes = try automatic || tx.runsRoles(wake.project) || PersonsYes.wakes(tx, wake)
        if made, !goes, known.state == .requested { try WakeDesk.hold(tx, known, .automaticOff) }
        return made
    }

    /// What was kept for the word goes once it is said: every team's with retries on, else
    /// those of the teams whose roles run.
    private static func letGo(_ tx: StoreTransaction, all: Bool) throws {
        // What a failed run left while retries were off, once the person says on: taken up at this
        // look, once. What fails after the word waits for its own retry lane, as theirs (D410).
        if all { for wake in try tx.heldForRetries() { try WakeDesk.hold(tx, wake, .gathering) } }
        let teams = try tx.teamsRunning()
        guard all || !teams.isEmpty else { return }
        for wake in try tx.all(Engine.Wake.self, where: "state = 'held' AND holdReason = ?", [.text(WakeAdmission.Hold.automaticOff.rawValue)], order: "requestedAt")
        where all || teams.contains("*") || teams.contains(wake.project) {
            try WakeDesk.hold(tx, wake, .gathering)
        }
    }

    // MARK: E-W2 issue_commented

    /// The person's words on a piece of work a role has: its role woken for them, once each,
    /// with them (theirs: an issue comment wakes its assignee).
    // theirs: server/src/services/issue-assignment-wakeup.ts at dadbc495
    static func comments(_ tx: StoreTransaction, _ state: RegistroState, enabled: Set<String>,
                         pictures: (String, ItemMessage) -> [String] = { _, _ in [] }, only: (Engine.Work) -> Bool = { _ in true }) throws {
        let rows = try tx.all(Engine.Work.self, where: "role IS NOT NULL AND state NOT IN ('done', 'cancelled', 'backlog')", order: "item")
        for row in rows where enabled.contains(row.project) && only(row) {
            guard let role = row.role, let entry = state[row.item] else { continue }
            for word in entry.thread where word.message.by == "you" && word.message.what == nil && !word.way.delivered && !word.way.unknown {
                // A message's moment is kept to the second, the row's to the millisecond: one written in the
                // second it was given is after it (the rehearsal's comment a second after the assignment).
                let given = Date(timeIntervalSince1970: (row.createdAt.timeIntervalSince1970).rounded(.down))
                guard tx.at.timeIntervalSince(word.message.at) <= RegistroState.answerWindow, word.message.at >= given else { continue }
                let text = word.message.text.trimmed
                let shown = pictures(row.item, word.message)
                guard !text.isEmpty || !shown.isEmpty else { continue }
                let wake = WakeDesk.make(.init(project: row.project, role: role), .commented, source: .onDemand, item: row.item,
                                         payload: payload(text, message: word.message.id, pictures: shown),
                                         by: .person, "you", key: "commented:\(row.item):\(word.message.id)", at: tx.at)
                _ = try WakeDesk.request(tx, wake)
            }
        }
    }

    /// The person's words in a project's chat with its chief (J4): the chief woken for them, once
    /// each, with them, as for a comment on its work, and within the same brakes. The chat is talk
    /// and never work, so no work row brings them (theirs: the chat is an issue of its own, and a
    /// comment on it wakes its assignee).
    // theirs: server/src/services/issue-assignment-wakeup.ts at dadbc495
    static func chats(_ tx: StoreTransaction, _ state: RegistroState, teams: TeamsConfig, enabled: Set<String>,
                      pictures: (String, ItemMessage) -> [String] = { _, _ in [] }) throws {
        for word in chatWords(state, teams: teams, enabled: enabled, now: tx.at, pictures: pictures) {
            let wake = WakeDesk.make(.init(project: word.project, role: word.role), .commented, source: .onDemand, item: word.item,
                                     payload: payload(word.text, message: word.message, pictures: word.pictures),
                                     by: .person, "you", key: "commented:\(word.item):\(word.message)", at: tx.at)
            _ = try WakeDesk.request(tx, wake)
        }
    }

    struct ChatWord: Equatable {
        var project, role, item, message, text: String
        var pictures: [String] = []
    }

    /// The pictures sent with a message, by where they are kept on this machine (row 47).
    static func kept(_ paths: LampDPaths) -> (String, ItemMessage) -> [String] {
        let files = ItemFiles(paths: paths)
        return { item, message in (message.files ?? []).compactMap { files.path(item: item, file: $0.id) } }
    }

    /// A comment's wake payload: the words, the message, and the paths of the pictures sent with it (row 47).
    static func payload(_ text: String, message: String, pictures: [String]) -> Engine.JSON {
        var fields: [String: Engine.JSON] = ["text": .string(text), "message": .string(message)]
        if !pictures.isEmpty { fields["pictures"] = .array(pictures.map(Engine.JSON.string)) }
        return .object(fields)
    }

    /// The person's words in the chats of the teams on the round that nothing has carried yet, each
    /// to the role the chat's item answers to now: the one its page names.
    static func chatWords(_ state: RegistroState, teams: TeamsConfig, enabled: Set<String>, now: Date,
                          pictures: (String, ItemMessage) -> [String] = { _, _ in [] }) -> [ChatWord] {
        enabled.sorted().flatMap { project -> [ChatWord] in
            let item = ChatDesk.item(project)
            guard let entry = state[item], entry.item.owner.project == project, let team = teams.projects[project],
                  let role = entry.ownerGoneTo ?? entry.item.owner.role ?? team.primaryRole, role != "you", team.roles?.contains(role) ?? (team.director == role) else { return [] }
            return entry.thread.compactMap { word in
                guard word.message.by == "you", word.message.what == nil, !word.way.delivered, !word.way.unknown,
                      now.timeIntervalSince(word.message.at) <= RegistroState.answerWindow else { return nil }
                let text = word.message.text.trimmed
                let shown = pictures(item, word.message)
                return text.isEmpty && shown.isEmpty ? nil
                    : ChatWord(project: project, role: role, item: item, message: word.message.id, text: text, pictures: shown)
            }
        }
    }

    static func make(_ row: Engine.Work, _ reason: WakeReason, key: String, text: String? = nil, at: Date) -> Engine.Wake {
        WakeDesk.make(.init(project: row.project, role: row.role ?? ""), reason, source: .automation, item: row.item,
                      payload: text.map { .object(["why": .string($0)]) }, by: .lampd, "work", key: key, at: at)
    }

    // MARK: E-W16, E-W19

    /// What waited for others, all of them ended: woken once for that state, whoever ended
    /// the last and however; later and later when its runs always fail.
    static func dependencies(_ tx: StoreTransaction, enabled: Set<String>, automatic: Bool, only: (Engine.Work) -> Bool = { _ in true }) throws {
        let rows = try tx.all(Engine.Work.self, where: """
            role IS NOT NULL AND run IS NULL AND state IN ('blocked', 'todo', 'in_progress')
            AND EXISTS (SELECT 1 FROM workLinks l WHERE l.item = work.item AND l.kind = 'blocked_by')
            AND NOT EXISTS (SELECT 1 FROM workLinks l LEFT JOIN work w ON w.item = l.other WHERE l.item = work.item AND l.kind = 'blocked_by' AND coalesce(w.state, '') <> 'done')
            """, order: "updatedAt, item LIMIT \(DependencyWake.candidates)")
        for row in rows where enabled.contains(row.project) && only(row) {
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
            // Retries off, a run of its role that failed since what it waits for last changed is not
            // followed by another by itself: that is a retry, and the person's word (E-W19, D410).
            if !automatic, verdict.failures > 0 { continue }
            let key = DependencyWake.key(row.item, blockers: blockers, blockedAt: blockedAt ?? changed)
            let failed = verdict.failures >= DependencyBreaker.reported ? " Its last \(verdict.failures) runs failed." : ""
            _ = try ask(tx, make(row, .blockersResolved, key: key, text: "What it waited for has ended: \(blockers.joined(separator: ", ")).\(failed)", at: tx.at), automatic: automatic)
        }
    }

    // MARK: E-W17

    static func parents(_ tx: StoreTransaction, enabled: Set<String>, automatic: Bool, only: (Engine.Work) -> Bool = { _ in true }) throws {
        let rows = try tx.all(Engine.Work.self, where: """
            role IS NOT NULL AND state NOT IN ('done', 'cancelled', 'backlog') AND EXISTS (SELECT 1 FROM workLinks l WHERE l.other = work.item AND l.kind = 'child_of')
            AND NOT EXISTS (SELECT 1 FROM workLinks l JOIN work w ON w.item = l.item WHERE l.other = work.item AND l.kind = 'child_of' AND w.state NOT IN ('done', 'cancelled'))
            """, order: "item LIMIT \(DependencyWake.candidates)")
        for row in rows where enabled.contains(row.project) && only(row) {
            guard try tx.unresolvedBlockers(of: row.item).isEmpty else { continue }
            let parts = try tx.query("SELECT w.item AS item, w.state AS state, f.doneAt AS at FROM workLinks l JOIN work w ON w.item = l.item LEFT JOIN workFacts f ON f.item = w.item WHERE l.other = ? AND l.kind = 'child_of'",
                                     [.text(row.item)]).compactMap { r -> (item: String, state: WorkState, at: Date?)? in
                guard let item = r["item"]?.text, let state = r["state"]?.text.flatMap(WorkState.init(rawValue:)) else { return nil }
                return (item, state, r["at"]?.text.flatMap(EngineRowCodec.date))
            }
            guard !parts.isEmpty else { continue }
            // Retries off, its role's last run on it failed: woken by itself it is a retry (red 6, D410).
            if !automatic, try tx.lastFailed(row.item, role: row.role ?? "") { continue }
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
        let stalled = try stuck.map { ($0, try tx.factDate($0.item, "blockedAt")) } + tx.failedForGood()
        for (row, since) in stalled where enabled.contains(row.project) {
            let waiters = try tx.all(Engine.Work.self, where: "role IS NOT NULL AND state IN ('todo', 'in_progress', 'in_review', 'blocked') AND item IN (SELECT item FROM workLinks WHERE other = ? AND kind = 'blocked_by')",
                                     [.text(row.item)], order: "item LIMIT \(StallWake.waiters)")
            for waiter in waiters where waiter.project == row.project && waiter.role != row.role {
                // Retries off, the waiter's last run on it failed: woken by itself it is a retry (red 6, D410).
                if !automatic, try tx.lastFailed(waiter.item, role: waiter.role ?? "") { continue }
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
    /// one that is undone, never lose or double an interval. A role lampd does not run by
    /// itself has its clock left where it is. One whose clock rings only with work, and has
    /// none, writes why once and is then disarmed, its baseline left, until it has some (D404;
    /// theirs writes nothing and disarms at once: the one receipt is ours, so that the role's
    /// page says why it did not run).
    static func timers(_ tx: StoreTransaction, teams: TeamsConfig, enabled: Set<String>, standing: [String: String] = [:]) throws {
        for timer in try tx.roleTimers() where enabled.contains(timer.scope.project) {
            guard let team = teams.projects[timer.scope.project], team.director == timer.scope.role || team.roles?.contains(timer.scope.role) == true else { continue }
            let director = team.mode == .org && team.director == timer.scope.role
            guard try director || tx.runsRoles(timer.scope.project) else { continue }
            guard let due = try tx.due(timer, now: tx.at, ignoringWork: !tx.idleSaid(timer.scope)), due <= tx.at else { continue }
            if try tx.pause(of: timer.scope) != nil { continue }
            if try tx.notInvokable(timer.scope) != nil { continue }
            guard try tx.claim(timer, at: tx.at) else { continue }
            let name = "\(timer.scope.project)/\(timer.scope.role)"
            let key = WakeKey.monitor("timer:\(name)", due: due)
            let item = try tx.query("SELECT item FROM work WHERE project = ? AND role = ? AND run IS NULL AND state IN ('in_progress', 'todo') ORDER BY state, createdAt, item LIMIT 1",
                                    [.text(timer.scope.project), .text(timer.scope.role)]).first?["item"]?.text
            let payload: Engine.JSON? = standing[name].map { .object(["why": .string($0), "standing": .bool(true)]) }
            let (wake, made) = try WakeDesk.request(tx, WakeDesk.make(timer.scope, .timer, source: .timer, item: item, payload: payload, by: .lampd, Self.clock, key: key, at: tx.at))
            // theirs: server/src/services/heartbeat/queue.ts#enqueueWakeup heartbeat.timer.no_actionable_work at dadbc495
            if made, timer.policy.onlyWithWork, try !tx.hasWork(timer.scope) { try WakeDesk.skip(tx, wake, .noWork) }
        }
    }

    /// Who rings a role's clock.
    static let clock = "timer"
}

extension WakeState {
    var isOver: Bool { !Self.open.contains(self) }
}

extension StoreTransaction {

    /// The wakes a failed run left held while retries were off, before the person's word on (D410).
    func heldForRetries() throws -> [Engine.Wake] {
        guard let said = try query("SELECT at FROM engineSettings WHERE name = ? AND value = ?", [.text(RetrySwitch.name), .text(RetrySwitch.on)])
            .first?["at"]?.text else { return [] }
        return try all(Engine.Wake.self, where: "state = 'held' AND holdReason = ? AND updatedAt <= ?",
                       [.text(WakeAdmission.Hold.retryOff.rawValue), .text(said)], order: "requestedAt")
    }

    /// Waited for, and its run failed with nothing to try it again: what it carried held for a retry
    /// that will not come (retries off, or its lane spent), nothing else asked of it, nothing going.
    /// Stuck until the person moves it, since that run's end (E-W18; theirs: a recovery action that
    /// needs the board, as «a run whose retries are exhausted»).
    // theirs: server/src/services/recovery/blocker-stall-wakeups.ts#readStalls at dadbc495
    func failedForGood() throws -> [(Engine.Work, Date?)] {
        let going = RunState.allCases.filter { !$0.isEnded }.map { "'\($0.rawValue)'" }.joined(separator: ", ")
        let rows = try all(Engine.Work.self, where: """
            role IS NOT NULL AND state NOT IN ('done', 'cancelled', 'backlog', 'blocked') AND EXISTS (SELECT 1 FROM workLinks l WHERE l.other = work.item AND l.kind = 'blocked_by')
            AND EXISTS (SELECT 1 FROM wakes k WHERE k.item = work.item AND k.state = 'held' AND k.holdReason = ?)
            AND NOT EXISTS (SELECT 1 FROM wakes k WHERE k.item = work.item AND k.state IN ('requested', 'queued', 'claimed', 'returned'))
            AND NOT EXISTS (SELECT 1 FROM runs r JOIN executions e ON e.id = r.execution WHERE e.item = work.item AND r.state IN (\(going)))
            """, [.text(WakeAdmission.Hold.retryOff.rawValue)], order: "updatedAt, item LIMIT \(StallWake.stalls)")
        return try rows.map { row in
            let ended = try query("SELECT max(r.endedAt) AS at FROM runs r JOIN executions e ON e.id = r.execution WHERE e.item = ?", [.text(row.item)])
                .first?["at"]?.text.flatMap(EngineRowCodec.date)
            return (row, ended)
        }
    }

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

    /// The role's last run on this piece of work failed: one more by itself is a retry (E-W19, D410, red 6).
    func lastFailed(_ item: String, role: String) throws -> Bool {
        try lastRuns(of: item, role: role).first.map { $0.state == .failed || $0.state == .timedOut } ?? false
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
    /// - Parameter ignoringWork: when it rings, whatever there is to do: a clock that rings with
    ///   nothing to do writes why it did not run.
    func due(_ timer: RoleTimer, now: Date, ignoringWork: Bool = false) throws -> Date? {
        guard !timer.policy.isQuiet else { return nil }
        let ended = try lastEnd(timer.scope)
        let last = [timer.last.flatMap(EngineRowCodec.date), ended, timer.createdAt].compactMap { $0 }.max() ?? now
        let work = try ignoringWork || !timer.policy.onlyWithWork || hasWork(timer.scope)
        return timer.policy.due(last: last, hasWork: work, cap: try cap(timer, now: now), now: now)
    }

    /// Work of its own to be done or in progress (theirs: an assigned todo or in_progress issue).
    func hasWork(_ scope: WakeDesk.Scope) throws -> Bool {
        try !query("SELECT 1 FROM work WHERE project = ? AND role = ? AND state IN ('todo', 'in_progress') LIMIT 1", [.text(scope.project), .text(scope.role)]).isEmpty
    }

    /// Its clock rang with no work, and said so, and it has had no work since: disarmed.
    func idleSaid(_ scope: WakeDesk.Scope) throws -> Bool {
        let last = try all(Engine.Wake.self, where: "project = ? AND role = ? AND reason = ? AND actor = ?",
                           [.text(scope.project), .text(scope.role), .text(WakeReason.timer.rawValue), .text(WakeRound.clock)], order: "requestedAt DESC, rowid DESC LIMIT 1").first
        return last?.state == .skipped && last?.error == WakeAdmission.Skip.noWork.rawValue
    }

    /// A role's clock, when it has one.
    func roleTimer(_ scope: WakeDesk.Scope) throws -> RoleTimer? { try roleTimers().first { $0.scope == scope } }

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
    /// Armed, not polled; a role lampd does not run by itself is nobody's deadline (D404).
    static func nextTimer(_ tx: StoreTransaction, after: Date, paths: LampDPaths? = nil) throws -> Date? {
        try tx.roleTimers().filter { timer in
            try tx.runsRoles(timer.scope.project) || paths.map { isDirector($0, timer.scope) } ?? false
        }.compactMap { try tx.due($0, now: after, ignoringWork: !tx.idleSaid($0.scope)) }.filter { $0 > after }.min()
    }
}
