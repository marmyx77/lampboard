import Foundation
import LampBoardCore

/// What the Hub's team pages read of this machine: the roles as they stand, one
/// role's page, from the store, the Registro and the runs' own word. Nothing is
/// changed here, and what cannot be read is said (D290).
public struct CrewRead {
    public let paths: LampDPaths
    let now: Date
    public init(paths: LampDPaths, now: Date = Date()) {
        self.paths = paths
        self.now = now
    }

    /// lampd's engine runs this project: it looks at the Registro, runs, and names it.
    static func engineOn(_ paths: LampDPaths, _ project: String) -> Bool {
        let config = LampDConfig.load(paths.configFile).config
        return config.registro && config.executor && config.teams.contains(project)
    }

    /// Its roles start by themselves (D404): the person's switch on, and the engine that runs them (J3).
    public static func startsByItself(_ paths: LampDPaths, _ project: String) -> Bool {
        engineOn(paths, project) && TeamWaker.runsRoles(paths, project: project)
    }

    static let pastRuns = 8
    static let skipsShown = 8

    func known(_ project: String) -> (team: TeamsConfig.Team, roles: [TeamRole])? {
        guard let team = TeamsConfig.load(paths.teamsFile).projects[project] else { return nil }
        return (team, team.folder.flatMap { TeamFolder.check(folder: $0).team?.roles } ?? [])
    }

    /// The project's roles; nil when it has no team here.
    public func team(_ project: String) -> CrewTeam? {
        guard let found = known(project) else { return nil }
        let files = RegistroSwitches(paths: paths)
        let gate = RoleGate(paths: paths)
        let switches = gate.switches(project)
        let slugs = found.roles.isEmpty ? (found.team.roles ?? []) : found.roles.map(\.slug)
        do {
            let kept = Store.exists(paths) ? try EngineRoleStore(Store.open(paths)).all().filter { $0.project == project } : []
            let live = liveRuns(project)
            let over = Set(kept.filter(\.state.isEnding).map(\.role))
            // Kept still by the person or its cap: a switch is over everybody, and is nobody's boss.
            let paused = Set(kept.filter { [.paused, .pausing].contains($0.state) && !$0.holds.isEmpty }.map(\.role))
            let caps = try self.caps(project)
            // Those that left are still somebody's to read until their work is gone.
            let all = slugs + kept.map(\.role).filter { !slugs.contains($0) && $0 != "" }
            let roles = try all.map { slug -> CrewRole in
                let standing = kept.first { $0.role == slug } ?? .legacy("\(project)/\(slug)", at: now)
                let health = found.roles.contains { $0.slug == slug } ? RoleChain.health(of: slug, in: found.roles, over: over, paused: paused) : nil
                return try role(standing, switches: switches, run: live[slug], health: health, cap: caps[slug], team: found.team)
            }
            let drafts = try RoleDrafts(paths: paths).all(project).filter { $0.state == .open }
                .map { CrewDraft(id: $0.id, revision: $0.revision, fields: $0.draft, savedAt: $0.updatedAt) }
            var out = CrewTeam(project: project, at: now, roles: roles, stopped: files.stopped, projectStopped: files.projectStopped(project), drafts: drafts)
            out.engineOn = Self.engineOn(paths, project)
            out.rolesRun = TeamWaker.runsRoles(paths, project: project)
            return out
        } catch {
            return CrewTeam(project: project, at: now, roles: [], stopped: files.stopped, projectStopped: files.projectStopped(project),
                            problem: "the roles' life cannot be read: \(error)")
        }
    }

    private func role(_ s: RoleStanding, switches: Set<RoleHold>, run: CrewRun?, health: RoleChain.Health?, cap: CrewCap?, team: TeamsConfig.Team) throws -> CrewRole {
        let scope = WakeDesk.Scope(project: s.project, role: s.role)
        var out = CrewRole(slug: s.role, state: RoleState(rawValue: s.state.rawValue) ?? .ready, holds: s.state.mayBePurged ? [] : s.holds(with: switches),
                           version: s.version, error: s.error, parked: s.operation?.retryRequired ?? false, retryAt: s.operation?.retryAt,
                           pendingReason: s.operation?.pendingReason, run: run)
        out.busy = (s.operation?.leaseUntil ?? .distantPast) > now
        out.chain = health?.repair
        out.pausedBosses = health?.paused ?? []
        out.cap = cap
        out.runsHere = TeamCommand.executorRuns(paths, scope)
        if Store.exists(paths) {
            try Store.open(paths).read { tx in
                out.inLine = try WakeDesk.wakes(tx, scope, WakeDesk.waiting).count
                    + tx.openRuns(project: s.project, role: s.role).filter { $0.state == .queued || $0.state == .scheduled }.count
                out.tested = try tx.get(RoleProof.self, s.id)?.at
                // Its account at its quota holds every run of it, though nothing of its own does (J3).
                if let held = try LimitDesk.held(tx, account: TaskExecutor.accountKey(team: team), model: nil, now: now), held.until > now {
                    out.quota = held.words
                    out.quotaUntil = held.until
                }
            }
        }
        return out
    }

    // MARK: the caps

    private func caps(_ project: String) throws -> [String: CrewCap] {
        guard Store.exists(paths) else { return [:] }
        let overview = try Store.open(paths).read { try BudgetCommand.overview(BudgetBook($0, windows: BudgetWindows.cached(paths, now: { now }))) }
        var out: [String: CrewCap] = [:]
        // The one that bites first: reached, then the fullest.
        for card in overview.cards.sorted(by: { ($0.state == "reached" ? 1 : 0, $0.percent ?? -1) < ($1.state == "reached" ? 1 : 0, $1.percent ?? -1) })
        where card.policy.scope.kind == .role && card.policy.scope.project == project && card.state != "off" && card.state != "closed" {
            let end = card.observed.windowEnd
            out[card.policy.scope.role] = CrewCap(policy: card.policy, spent: card.left == nil ? nil : card.observed.total, state: card.state,
                                                  back: card.policy.window.rolls || end >= CostWindow.never ? nil : end,
                                                  incident: overview.incidents.first { $0.policy == card.policy.id && $0.threshold == .hard }?.id, suggested: card.suggested)
        }
        return out
    }

    // MARK: the runs

    private func liveRuns(_ project: String) -> [String: CrewRun] {
        guard Store.exists(paths), case .success(let payload) = RunBoard(paths: paths).payload(RunsQuery(), now: now),
              let store = try? Store.open(paths) else { return [:] }
        var out: [String: CrewRun] = [:]
        for row in payload.runs where row.project == project {
            guard let role = row.role, let run = try? store.read({ try $0.get(Engine.Run.self, row.run) }) else { continue }
            out[role] = (try? store.read { try crewRun(run, row, $0) }) ?? nil
        }
        return out
    }

    private func crewRun(_ run: Engine.Run, _ row: RunRow?, _ tx: StoreTransaction) throws -> CrewRun {
        let execution = try tx.get(Engine.Execution.self, run.execution)
        let wakes = try tx.all(Engine.Wake.self, where: "run = ?", [.text(run.id)], order: "requestedAt, rowid")
        let first = wakes.first
        let title = title(execution, wakes)
        var out = CrewRun(run: run.id, task: run.execution, title: title, state: run.state, status: execution?.status, startedAt: run.startedAt,
                          endedAt: run.endedAt, attempt: row?.attempt ?? run.attempt, tries: row?.tries ?? run.attempt)
        if let first {
            let by = CrewCauses.actor(kind: first.actorKind, name: first.actor)
            out.wokenBy = by == "you" || by == "LampBoard" ? "\(by), \(CrewCauses.reason(WakeDesk.reason(first)))" : "\(by), by task"
            out.wokenAt = first.requestedAt
        }
        out.live = row?.live
        out.quiet = row?.quiet
        out.stopAskedAt = run.stopRequestedAt
        out.stopBy = run.stopBy
        out.cause = run.errorCode ?? run.cause
        out.detail = run.detail ?? run.failure?.detail
        out.asked = (wakes.compactMap(WakeDesk.words).first ?? execution?.spec.instructions).map { Self.firstLine($0) }
        out.finalText = row?.finalText.map { String($0.prefix(600)) }
        // What the engine takes up again when the person asks.
        out.canGoOn = run.state.isEnded && ["deferred", "suspended", "unknown", "failed", "done"].contains(execution?.status ?? "")
        return out
    }

    private func title(_ execution: Engine.Execution?, _ wakes: [Engine.Wake]) -> String {
        if let item = execution?.item ?? wakes.compactMap(\.item).first, let entry = RegistroStore(paths: paths).state()[item] { return entry.item.title }
        if let words = wakes.compactMap(WakeDesk.words).first { return Self.firstLine(words) }
        if let wake = wakes.first { return CrewCauses.reason(WakeDesk.reason(wake)).capitalizedFirstLetter }
        return execution.map { Self.firstLine($0.spec.instructions) } ?? "A run"
    }

    static func firstLine(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmed ?? ""
        return line.count > 120 ? String(line.prefix(119)) + "…" : line
    }

    // MARK: one role's page

    public func page(_ project: String, _ slug: String) -> CrewRolePage? {
        guard let team = team(project), let role = team.role(slug), let found = known(project) else { return nil }
        var page = CrewRolePage(project: project, at: now, role: role)
        let names = found.roles
        page.reports = names.filter { $0.reportsTo == slug }.map(\.slug)
        page.heir = found.team.mode == .org ? found.team.director.flatMap { $0 == slug ? nil : $0 } ?? "you" : "you"
        page.openItems = RegistroStore(paths: paths).state().all.filter { $0.isOpen && $0.item.owner.project == project && $0.item.owner.role == slug }.count
        if let state = try? RoleSwitches.state(paths: paths, project: project, role: slug) {
            page.may = state.effective.merging(["propose": state.proposes, "assign": state.effective[RoleInteraction.assignRoles.rawValue] ?? true]) { _, new in new }
        }
        // Its engine, as lampd keeps it; whether its agent is Claude Code the page reads from the team it has (E-E33).
        page.engine = RoleEngines.selection(paths: paths, project: project, role: slug)
        page.model = RoleModels.selection(paths: paths, project: project, role: slug)
        page.effort = RoleEffortKept.selection(paths: paths, project: project, role: slug)
        // The adapter its runs start on, as teams.json names it; none named, its file's agent, which the Mac has (D262, T-L29).
        page.adapter = found.team.adapter?.rawValue
        guard Store.exists(paths), let store = try? Store.open(paths) else { return page }
        try? store.read { tx in
            try line(&page, WakeDesk.Scope(project: project, role: slug), tx)
            try past(&page, project, slug, tx)
            try skips(&page, project, slug, tx)
            let registro = RegistroStore(paths: paths).state()
            page.watches = try WatchdogDesk.all(tx).filter { $0.project == project && $0.role == slug }.map { watch in
                // Its work closed, the watch has nothing left to look at: the Mac folds it (A-M15).
                CrewWatch(item: watch.item, title: registro[watch.item]?.item.title ?? watch.item, instructions: watch.instructions,
                          lastStop: watch.reviewed?.fingerprint, resolved: registro[watch.item].map { !$0.isOpen } ?? false)
            }
            page.hasCosts = try tx.query("SELECT 1 AS one FROM costEvents WHERE project = ? AND role = ? LIMIT 1", [.text(project), .text(slug)]).first != nil
            try clock(&page, WakeDesk.Scope(project: project, role: slug), team: found.team, tx)
        }
        return page
    }

    /// Its clock as it rings, its last wake, and whether lampd starts it by itself (E-W21, D404).
    private func clock(_ page: inout CrewRolePage, _ scope: WakeDesk.Scope, team: TeamsConfig.Team, _ tx: StoreTransaction) throws {
        let config = LampDConfig.load(paths.configFile).config
        let director = team.mode == .org && team.director == scope.role
        let byItself = try director || tx.runsRoles(scope.project)
        if !(config.registro && config.executor && config.teams.contains(scope.project)) {
            page.startsBy = "lampd's engine does not run this team: turn on «Roles start by themselves» on the team's page"
        } else if !byItself {
            page.startsBy = "Only the director starts by itself: turn on «Roles start by themselves» on the team's page"
        }
        if let last = try tx.all(Engine.Wake.self, where: "project = ? AND role = ?", [.text(scope.project), .text(scope.role)], order: "requestedAt DESC, rowid DESC LIMIT 1").first {
            page.lastWakeAt = last.requestedAt
            page.lastWakeWhy = "\(CrewCauses.reason(WakeDesk.reason(last))), by \(CrewCauses.actor(kind: last.actorKind, name: last.actor))"
        }
        guard let timer = try tx.roleTimer(scope) else { return }
        var out = CrewClock(setting: timer.policy.setting, last: timer.last.flatMap(EngineRowCodec.date))
        let day = TimerPolicy.day(now)
        let window: [SQLValue] = [.text(scope.project), .text(scope.role), .text(EngineRowCodec.stamp(day.start)), .text(EngineRowCodec.stamp(day.end))]
        out.runsToday = try tx.query("SELECT count(*) AS n FROM runs WHERE project = ? AND role = ? AND startedAt >= ? AND startedAt < ?", window).first?["n"]?.int ?? 0
        out.centsToday = (try tx.query("""
            SELECT coalesce(sum(microUsd), 0) AS n FROM costEvents WHERE project = ? AND role = ? AND occurredAt >= ? AND occurredAt < ?
            AND id NOT IN (SELECT supersedes FROM costEvents WHERE supersedes IS NOT NULL)
            """, window).first?["n"]?.int ?? 0) / 10_000
        if let facts = try tx.clockFacts(scope, now: now), let until = facts.capUntil { out.cappedUntil = until }
        if !timer.policy.enabled || timer.policy.every <= 0 { out.quiet = "No clock: it is woken by its work, a comment or an answer" }
        else if let why = page.startsBy { out.quiet = why }
        else if timer.policy.dailyRuns == 0 || timer.policy.dailyMicroUsd == 0 { out.quiet = "Its cap of a day is zero: it never starts" }
        else {
            out.next = try tx.due(timer, now: now, ignoringWork: !tx.idleSaid(scope))
            if out.cappedUntil != nil { out.quiet = "Its cap of the day is reached: it rings again after midnight UTC" }
            else if out.next == nil, timer.policy.onlyWithWork { out.quiet = "It has no work of its own: its clock rings again when it has some" }
        }
        page.clock = out
    }

    private func line(_ page: inout CrewRolePage, _ scope: WakeDesk.Scope, _ tx: StoreTransaction) throws {
        for run in try tx.openRuns(project: scope.project, role: scope.role) where run.state == .queued || run.state == .scheduled {
            let wakes = try WakeDesk.wakes(tx, of: run.id, [.queued])
            let why: String
            if let held = page.role.holds.first { why = Self.waits(held, scope.role) }
            else if !page.role.state.isReady { why = "Waits: \(scope.role) is not ready" }
            else if page.role.run != nil { why = "After the run in progress: one run at a time" }
            else if let at = run.notBefore, at > now { why = run.state == .scheduled ? CrewWords.retry(lane: run.lane?.rawValue, attempt: run.attempt, at: at) : "Waits until \(CrewWords.Clock().hm(at))" }
            else { why = "Starts at the next look" }
            page.line.append(CrewLine(title: title(try tx.get(Engine.Execution.self, run.execution), wakes), why: why, task: run.execution,
                                      retryAt: run.state == .scheduled ? run.notBefore : nil))
            for wake in wakes { if let text = WakeDesk.words(wake) { page.messages.append(message(wake, text, taken: true)) } }
        }
        for wake in try WakeDesk.wakes(tx, scope, WakeDesk.waiting) {
            if let text = WakeDesk.words(wake) { page.messages.append(message(wake, text, taken: false)); continue }
            var why = CrewCauses.hold(WakeDesk.hold(wake), role: scope.role)
            if WakeDesk.hold(wake) == nil, let held = page.role.holds.first { why = Self.waits(held, scope.role) }
            else if !page.role.state.isReady, !page.role.state.isEnding { why = "Waits: \(scope.role) has not passed its test" }
            page.line.append(CrewLine(title: title(nil, [wake]), why: why, wake: wake.id))
        }
    }

    static func waits(_ hold: RoleHold, _ role: String) -> String {
        switch hold {
        case .manual: return CrewCauses.hold(.paused, role: role)
        case .budget: return CrewCauses.hold(.budget, role: role)
        case .stop, .projectStop: return CrewCauses.hold(.stopped, role: role)
        case .setup: return "Waits: \(role) is not finished"
        }
    }

    private func message(_ wake: Engine.Wake, _ text: String, taken: Bool) -> CrewMessage {
        CrewMessage(wake: wake.id, text: String(text.prefix(2000)), by: CrewCauses.actor(kind: wake.actorKind, name: wake.actor), at: wake.requestedAt, taken: taken)
    }

    private func past(_ page: inout CrewRolePage, _ project: String, _ slug: String, _ tx: StoreTransaction) throws {
        let board = RunBoard(paths: paths)
        let rows = try tx.all(Engine.Run.self, where: "project = ? AND role = ? AND state IN ('succeeded','failed','timed_out','cancelled','interrupted','unknown') AND (startedAt IS NOT NULL OR state = 'unknown')",
                              [.text(project), .text(slug)], order: "createdAt DESC, n DESC LIMIT \(Self.pastRuns)")
        for run in rows {
            var row: RunRow?
            if case .success(let found) = board.payload(RunsQuery(run: run.id), now: now) { row = found.runs.first }
            let crew = try crewRun(run, row, tx)
            if run.state == .unknown, page.unsure == nil { page.unsure = crew }
            page.runs.append(crew)
        }
    }

    private func skips(_ page: inout CrewRolePage, _ project: String, _ slug: String, _ tx: StoreTransaction) throws {
        let rows = try tx.all(Engine.Wake.self, where: "project = ? AND role = ? AND state IN ('skipped', 'coalesced')", [.text(project), .text(slug)],
                              order: "updatedAt DESC LIMIT \(Self.skipsShown)")
        page.skips = rows.map { wake in
            CrewSkip(title: title(nil, [wake]), at: wake.updatedAt, why: wake.state == .coalesced ? "Joined another that brought the same" : CrewCauses.skip(raw: wake.error))
        }
    }
}

extension RoleState {
    var isReady: Bool { self == .ready }
}

extension String {
    var capitalizedFirstLetter: String { prefix(1).uppercased() + dropFirst() }
}
