import Foundation
import LampBoardCore

/// A director's wakes (§9).
extension TeamWaker {

    // MARK: the director

    /// - Parameter only: the wakes this look is for, and no other (J4: what comes of the person's yes).
    public func wake(project: String, team: TeamsConfig.Team, director: String, asked: [Engine.Wake] = [], only: ((Engine.Wake) -> Bool)? = nil, now: Date) -> Wake {
        guard team.folder != nil else { return .none("\(project) names no folder in teams.json") }
        let scope = WakeDesk.Scope(project: project, role: director)
        if (try? Store.open(paths).read { try $0.unproven(scope) }) ?? false {
            return .none("the director's last start or run was cut short: only the person starts it again")
        }
        // Which agent runs it, and whether the person let it (D262): asked before anything is queued.
        let agent: AgentDescriptor
        switch TeamSpec.agent(team, role: director, registry: executor.agents.registry) {
        case .success(let found): agent = found
        case .failure(let error):
            Self.notAllowed(paths: paths, project: project, role: director, why: error.message, now: now)
            return .none(error.message)
        }
        if let why = AgentGrants(paths: paths).refusal(Self.spec("x", team: team, agent: agent), project: project, role: director) {
            Self.notAllowed(paths: paths, project: project, role: director, why: why, now: now)
            return .none(why)
        }
        do {
            var role = Self.role(paths, scope, team: team, agent: agent, now: now)
            if let only { (role.only, role.entries) = (only, []) }
            let pass = try WakeDesk(paths: paths).pass(role, asked: asked, now: now)
            guard let run = pass.run else { return pass.line == "skip no_work" ? .none("no digest") : .verdict(pass.line) }
            return .started(executor.dispatch(run, now: now))
        } catch {
            return .verdict("\(error)")
        }
    }

    /// What is known of a director now, for the gates and for what it would read.
    static func role(_ paths: LampDPaths, _ scope: WakeDesk.Scope, team: TeamsConfig.Team, agent: AgentDescriptor? = nil, asked: [Engine.Wake] = [], now: Date) -> WakeDesk.Role {
        let agent = agent ?? (try? TeamSpec.agent(team, role: scope.role, registry: AgentRegistry()).get())
        let desk = WakeDesk(paths: paths)
        // What the engine has told the Registro and a killed process did not write.
        if let store = try? Store.open(paths) { _ = try? store.flush([.registro]) }
        let state = RegistroStore(paths: paths).state()
        let stopped = RegistroSwitches(paths: paths).stopped(project: scope.project)
        var facts = WakeAdmission.Facts()
        facts.stopped = stopped
        facts.paused = (try? Store.open(paths).read { try $0.pause(of: scope) }) ?? nil
        // It stands and answers to nobody who does: its wakes wait until it is mended (T-C03).
        let gate = RoleGate(paths: paths)
        if facts.paused == nil, case .no(let why) = gate.ask(scope.project, scope.role), gate.mayWait(scope.project, scope.role) { facts.paused = why }
        facts.limitUntil = LimitDesk(paths: paths).until(spec("-", team: team, agent: agent), scope: scope, asked: asked, now: now)
        facts.budget = TaskExecutor.budgetBlocks(paths, project: scope.project, role: scope.role, account: TaskExecutor.accountKey(spec("-", team: team, agent: agent)))
        facts.notInvokable = (try? Store.open(paths).read { try $0.notInvokable(scope) }) ?? nil
        // The role's own clock and caps (E-W4, E-W21): what it says of the wakes that are not it.
        if let clock = (try? Store.open(paths).read { try $0.clockFacts(scope, now: now) }) ?? nil {
            facts.timerOff = clock.timerOff
            facts.onDemandOff = clock.onDemandOff
            facts.dailyCapUntil = clock.capUntil
        }
        let last = ((try? Store.open(paths).read { try $0.lastEnd(scope) }) ?? nil)
        let seen = (try? Store.open(paths).read { try WakeDesk.lastRead($0, scope) }) ?? nil
        let entries = desk.entries(state, scope, since: seen, now: now)
        // What woke it, for an agent that reads it as data and not in its prompt (E-P6).
        let line = Escalations(paths: paths)
        let wake = WakePayload.of(state, project: scope.project, role: scope.role, since: last, digest: RegistroDigest.lines(entries),
                                  addressed: { line.isFor(scope.role, $0, now: now) })
        return WakeDesk.Role(scope: scope, entries: entries, facts: facts,
                             newInput: WakeBrake.newInput(state, project: scope.project, since: last, wakee: scope.role),
                             record: { tx in
                                 let id = try tx.freeId(taskId(project: scope.project, role: scope.role, now: now))
                                 return TaskRecord(id: id, spec: spec(id, team: team, agent: agent, wake: wake), origin: .auto,
                                                   team: .init(project: scope.project, role: scope.role), status: .ready, at: now)
                             })
    }

    /// What it runs as; what it reads is made when it starts. With no agent known, the
    /// adapter `teams.json` names, as before agents were (D262: the exec asks again).
    static func spec(_ id: String, team: TeamsConfig.Team, agent: AgentDescriptor? = nil, wake: WakePayload? = nil) -> TaskSpec {
        let instructions = "Written when the run starts, from what woke it."
        if let agent { return TeamSpec.make(team, agent: agent, id: id, folder: team.folder ?? "/", instructions: instructions, session: nil, wake: wake) }
        let adapter = team.adapter ?? .claude
        return TaskSpec(id: id, adapter: adapter, folder: team.folder ?? "/", instructions: instructions,
                        maxTurns: team.maxTurns, tokenBudget: team.tokens, configDir: team.configDir,
                        command: adapter == .command ? team.command : nil, timeoutSeconds: team.timeoutSeconds, inactivitySeconds: team.inactivitySeconds,
                        model: adapter == .claude ? team.model : nil, effort: adapter == .claude ? team.effort : nil)
    }

    static func taskId(project: String, role: String, now: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd-HHmmss"
        func clean(_ s: String) -> String { String(s.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }) }
        return String("\(clean(project))-\(clean(role))-\(f.string(from: now))".prefix(80))
    }
}

extension StoreTransaction {

    struct ClockFacts: Equatable { var timerOff: Bool; var onDemandOff: Bool; var capUntil: Date? }

    /// What a role's clock says of its wakes now: off, deaf to anything but its clock, or at
    /// its cap of the day until the next UTC midnight (theirs: the daily cap is checked before
    /// any run of the agent is queued, whatever woke it).
    // theirs: server/src/services/heartbeat/queue.ts#enqueueWakeup (getHeartbeatDailyCapBlock) at dadbc495
    func clockFacts(_ scope: WakeDesk.Scope, now: Date) throws -> ClockFacts? {
        guard scope.task == nil, let timer = try roleTimer(scope) else { return nil }
        let cap = try cap(timer, now: now)
        // theirs: server/src/services/heartbeat/timer-policy.ts zero cap = never at dadbc495
        let never = timer.policy.dailyRuns == 0 || timer.policy.dailyMicroUsd == 0
        return ClockFacts(timerOff: !timer.policy.enabled || timer.policy.every <= 0, onDemandOff: !timer.policy.onDemand,
                          capUntil: cap != nil || never ? (never ? Date.distantFuture : TimerPolicy.day(now).end) : nil)
    }

    /// A role with a run that can be neither proven dead nor finished: the person is asked.
    func unproven(_ scope: WakeDesk.Scope) throws -> Bool {
        let last = try query("SELECT state FROM runs WHERE project = ? AND role = ? ORDER BY createdAt DESC, n DESC LIMIT 1", [.text(scope.project), .text(scope.role)])
        return [RunState.unknown.rawValue, RunState.launchUnsure.rawValue].contains(last.first?["state"]?.text ?? "")
    }

    /// When a role's last run ended.
    func lastEnd(_ scope: WakeDesk.Scope) throws -> Date? {
        try query("SELECT max(endedAt) AS at FROM runs WHERE project = ? AND role = ?", [.text(scope.project), .text(scope.role)])
            .first?["at"]?.text.flatMap(EngineRowCodec.date)
    }

    /// What holds a role that is still one: the person's pause, a cap, a life not yet standing.
    func pause(of scope: WakeDesk.Scope) throws -> String? {
        guard scope.task == nil, let standing = try EngineRoleStore.read(self, "\(scope.project)/\(scope.role)") else { return nil }
        switch RoleGate.answer(standing) {
        case .go: return nil
        case .held(let holds): return RoleHold.sentence(holds) ?? "Paused"
        case .no(let why): return standing.state.isEnding ? nil : why
        }
    }

    /// Why nothing can run a role that is no more.
    func notInvokable(_ scope: WakeDesk.Scope) throws -> String? {
        guard scope.task == nil, let standing = try EngineRoleStore.read(self, "\(scope.project)/\(scope.role)"), standing.state.isEnding else { return nil }
        return RoleGate.answer(standing).words
    }

    /// An execution's id nobody has: two in one second are two.
    func freeId(_ id: String) throws -> String {
        var out = id, n = 2
        while try get(Engine.Execution.self, out) != nil { out = String(id.prefix(76)) + "-\(n)"; n += 1 }
        return out
    }
}
