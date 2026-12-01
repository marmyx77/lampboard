import Foundation
import LampBoardCore

/// The wakes a terminal, the Mac or something else that runs a role asks for.
extension TeamCommand {

    /// Who is woken: `--role`, or the project's director.
    enum Wakee { case role(String), refused(String) }

    static func wakee(project: String, role: String?, teams: TeamsConfig) -> Wakee {
        if let role { return .role(role) }
        guard let team = teams.projects[project] else { return .refused("\(project) has no team in teams.json: say --role") }
        guard team.mode == .org, let director = team.director else {
            return .refused("\(project) is a flat team: it has no director to wake (say --role)")
        }
        return .role(director)
    }

    /// Whether lampd's own executor runs this role: the directors of its `teams`, and the
    /// other roles of a team whose roles the person let run (D404).
    static func executorRuns(_ paths: LampDPaths, _ scope: WakeDesk.Scope) -> Bool {
        let config = LampDConfig.load(paths.configFile).config
        return config.executor && config.teams.contains(scope.project) && (WakeDesk.isDirector(paths, scope) || TeamWaker.runsRoles(paths, project: scope.project))
    }

    /// `lampd team wake`: a wake written, and whether it goes now. For a role that
    /// something else runs, `run` hands it what to read and the run is theirs until
    /// `team done`; for a director lampd runs, the wake waits for lampd itself.
    public static func wake(paths: LampDPaths, project: String, role: String?, trigger: WakeBrake.Trigger?, by asker: WakeAsker = .person, now: Date) -> Output {
        let teams = TeamsConfig.load(paths.teamsFile)
        let who: String
        switch wakee(project: project, role: role, teams: teams) {
        case .role(let w): who = w
        case .refused(let why): return Output(text: why, code: 2)
        }
        // One that only checks wakes by the person's word, or a wake asked of it (D382): nothing else.
        if trigger != .message, RoleAssignDesk(paths: paths).checks("\(project)/\(who)") {
            return Output(text: "\(who) only checks: it is woken by the person (Run now), or by a wake asked of it, never by \(trigger?.rawValue ?? "a wake of its own")", code: 3)
        }
        if let why = asker.refusal(project: project, role: who) { return Output(text: "skip not_invokable: \(why); nothing was started", code: 3) }
        // One that is over, or a store that does not open, starts nobody.
        if case .no(let why) = RoleGate(paths: paths).ask(project, who), !RoleGate(paths: paths).mayWait(project, who) {
            return Output(text: "skip not_invokable: \(why); nothing was started", code: 3)
        }
        let scope = WakeDesk.Scope(project: project, role: who)
        let team = teams.projects[project] ?? .init(mode: .flat, director: nil)
        let ours = executorRuns(paths, scope)
        var known = TeamWaker.role(paths, scope, team: team, now: now)
        // A role of a team lampd runs, whose roles do not start yet: the wake is kept, held, and
        // goes when the person says so (G1: it was thrown away as a skip).
        let config = LampDConfig.load(paths.configFile).config
        if !ours, config.executor, config.teams.contains(project), !TeamWaker.runsRoles(paths, project: project), !WakeDesk.isDirector(paths, scope) {
            guard let trigger else { return Output(text: "hold roles_off: \(RecoveryDesk.notRun)", code: 3) }
            do {
                try TaskLedger(paths: paths).transact(now: now) { tx in
                    let (wake, _) = try WakeDesk.request(tx, WakeDesk.make(scope, asker.reason(trigger), source: trigger == .timer ? .timer : .onDemand, by: asker.actor(trigger), asker.name, at: now))
                    if wake.state == .requested { try WakeDesk.hold(tx, wake, .rolesOff) }
                }
            } catch { return Output(text: "\(error)", code: 1) }
            return Output(text: "hold roles_off: kept; \(RecoveryDesk.notRun(project))", code: 3)
        }
        // Whose it is says who asks, never what it is called (D232).
        let asked = trigger.map { trigger in
            WakeDesk.make(scope, asker.reason(trigger), source: trigger == .timer ? .timer : .onDemand, by: asker.actor(trigger), asker.name, at: now)
        }
        let external = known.record
        if !ours { known.record = { tx in Self.external(try external(tx)) } }
        do {
            let pass = try WakeDesk(paths: paths).pass(known, asked: asked.map { [$0] } ?? [], now: now)
            if known.facts.notInvokable != nil, asked != nil { return Output(text: "skip not_invokable: \(known.facts.notInvokable!); nothing was started", code: 3) }
            guard let run = pass.run else { return Output(text: pass.line, code: 3) }
            guard !ours else { return Output(text: "\(pass.line.replacingOccurrences(of: "run ", with: "queued ")): lampd runs \(who) itself, as \(run)", code: 3) }
            guard let lines = try take(paths, run, now: now) else { return Output(text: "hold running", code: 3) }
            return Output(text: ([pass.line] + lines).joined(separator: "\n"), code: 0)
        } catch {
            return Output(text: "\(error)", code: 1)
        }
    }

    /// The task of a run that something else runs.
    static func external(_ record: TaskRecord) -> TaskRecord {
        var out = record
        out.spec.instructions = "Run by what asked lampd team wake."
        return out
    }

    /// A queued run given to who asked: theirs from now, its wakes read by it.
    private static func take(_ paths: LampDPaths, _ run: String, now: Date) throws -> [String]? {
        let state = RegistroStore(paths: paths).state()
        guard let scope = try Store.open(paths).read({ tx in try tx.get(Engine.Run.self, run).flatMap { row in
            row.project.flatMap { p in row.role.map { WakeDesk.Scope(project: p, role: $0) } } } }) else { return nil }
        let entries = WakeDesk(paths: paths).entries(state, scope, since: try Store.open(paths).read { try WakeDesk.lastRead($0, scope) }, now: now)
        return try TaskLedger(paths: paths).transact(now: now) { tx in
            guard let row = try tx.move(Engine.Run.self, run, seen: .queued, event: .dispatch, by: "team wake", change: { $0.unit = TaskExecutor.externalUnit }).won,
                  let taken = try tx.move(Engine.Run.self, run, seen: row.state, event: .claim, by: "team wake", change: {
                      $0.startedAt = tx.at
                      $0.launchedAt = tx.at
                  }).won, var record = try tx.record(taken.execution) else { return nil }
            try WakeDesk(paths: paths).readExternal(tx, taken)
            record.status = .ready
            try tx.write(record)
            return RegistroDigest.lines(entries)
        }
    }

    /// `lampd team done`: the run `team wake` handed over has ended.
    public static func done(paths: LampDPaths, project: String, role: String?, failed: Bool, progress: Bool?, now: Date) -> Output {
        let who: String
        switch wakee(project: project, role: role, teams: TeamsConfig.load(paths.teamsFile)) {
        case .role(let w): who = w
        case .refused(let why): return Output(text: why, code: 2)
        }
        let nobody = Output(text: "no run of \(who) in \(project) is going", code: 1)
        guard Store.exists(paths) else { return nobody }
        do {
            let store = try Store.open(paths, now: { now })
            guard let run = try store.read({ try $0.openRuns(project: project, role: who) }).first(where: { $0.unit == TaskExecutor.externalUnit && $0.state == .running }),
                  var record = try store.read({ try $0.record(run.execution) }) else { return nobody }
            let executor = TaskExecutor(paths: paths, launcher: NoLauncher(), selfPath: "", windows: { _ in .unknown })
            guard let settling = executor.exited(run, now: now) else { return nobody }
            record.status = failed ? .failed : .done
            record.at = now
            let moved = try progress ?? store.read { tx in
                let mine = try WakeDesk.wakes(tx, of: run.id, [.claimed]).compactMap(\.idempotencyKey)
                let left = Set(RegistroDigest.entries(RegistroStore(paths: paths).state(), project: project, since: nil, now: now, director: who).map(\.key))
                return mine.contains { !left.contains($0) }
            }
            if moved { _ = try store.write { try $0.note(run: run.id, kind: StoreTransaction.progressKind, sourceEvent: "progress", by: "team done") } }
            let end = executor.end(settling, seen: .settling, event: failed ? .fail : .succeed, by: "team done", record: record, result: nil, now: now)
            guard end?.won != nil else { return nobody }
            return Output(text: moved ? "ended, it moved something" : "ended, it moved nothing", code: 0)
        } catch {
            return Output(text: "\(error)", code: 1)
        }
    }

    public static func log(paths: LampDPaths, project: String, role: String?) -> Output {
        let who: String
        switch wakee(project: project, role: role, teams: TeamsConfig.load(paths.teamsFile)) {
        case .role(let w): who = w
        case .refused(let why): return Output(text: why, code: 2)
        }
        let ledger = WakeDesk(paths: paths).ledgers()["\(project)/\(who)"] ?? WakeBrake.Ledger()
        let iso = ISO8601DateFormatter()
        var lines = ledger.skips.map { "\(iso.string(from: $0.at))  \($0.reason)  (\($0.wakes) wake\($0.wakes == 1 ? "" : "s"))" }
        if let run = ledger.running { lines.insert("running since \(iso.string(from: run.startedAt))", at: 0) }
        if lines.isEmpty { lines = ["nothing skipped"] }
        return Output(text: lines.joined(separator: "\n"), code: 0)
    }

    /// «Run now» from the Mac: the person's own wake, written; the round gives it to
    /// the executor, within the caps. Never a run marked here with no process behind
    /// it. Under STOP it waits, and goes once when STOP is taken away (E-W5).
    public static func queueWake(paths: LampDPaths, project: String, role: String?, text: String? = nil, now: Date) -> Output {
        let who: String
        switch wakee(project: project, role: role, teams: TeamsConfig.load(paths.teamsFile)) {
        case .role(let w): who = w
        case .refused(let why): return Output(text: why, code: 2)
        }
        let scope = WakeDesk.Scope(project: project, role: who)
        let stopped = RegistroSwitches(paths: paths).stopped(project: project)
        // A role kept still keeps its wake for when it goes on; one that is over takes none (D230).
        let gate = RoleGate(paths: paths)
        let answer = gate.ask(project, who)
        if case .no(let why) = answer, !gate.mayWait(project, who) { return Output(text: why, code: 3) }
        let payload = text?.trimmed.nilIfEmpty.map { Engine.JSON.object(["text": .string($0)]) }
        do {
            try TaskLedger(paths: paths).transact(now: now) { tx in
                // Asked twice with nothing to say, it is one wake.
                let same = try WakeDesk.wakes(tx, scope, WakeDesk.waiting).first { WakeDesk.reason($0) == .personMessage && WakeDesk.words($0) == nil }
                if payload == nil, same != nil { return }
                let wake = WakeDesk.make(scope, .personMessage, source: .onDemand, payload: payload, by: .person, "you", at: now)
                try WakeDesk.request(tx, wake)
                if stopped, let known = try tx.get(Engine.Wake.self, wake.id) { try WakeDesk.hold(tx, known, .stopped) }
            }
            return stopped ? Output(text: "\(project) is stopped: the wake of \(who) is kept, and goes when it is resumed", code: 3)
                : Output(text: answer.goes ? "a wake of \(who) waits for the next round" : "a wake of \(who) waits until it goes on (\(answer.words))", code: 0)
        } catch {
            return Output(text: "\(error)", code: 1)
        }
    }
}

/// Launches nothing.
struct NoLauncher: UnitLauncher {
    func launch(_ unit: TransientUnit) -> LaunchOutcome { .failed("nothing is launched from here") }
}
