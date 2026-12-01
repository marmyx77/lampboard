import Foundation
import LampBoardCore

/// `lampd work session` and `lampd work timer`: what the person says of one role.
extension WorkCommand {

    static func scope(_ paths: LampDPaths, _ o: Options, _ caller: WorkCaller, _ what: String) throws -> WakeDesk.Scope {
        guard caller == .person else { throw CheckoutDesk.Refused("only the person may \(what)") }
        guard let project = o.value("project")?.trimmed.nilIfEmpty, let role = o.value("role")?.trimmed.nilIfEmpty else { throw CheckoutDesk.Refused("--project and --role are needed") }
        guard let team = TeamsConfig.load(paths.teamsFile).projects[project], team.director == role || team.roles?.contains(role) == true else {
            throw CheckoutDesk.Refused("\(project) has no role \(role)")
        }
        return .init(project: project, role: role)
    }

    static func count(_ o: Options, _ name: String) throws -> Int? {
        guard let text = o.value(name) else { return nil }
        guard let n = Int(text), n >= 0 else { throw CheckoutDesk.Refused("--\(name) is a number") }
        return n
    }

    /// The next run's session: that of a run chosen, or a fresh one; and how long one goes on.
    static func session(_ paths: LampDPaths, _ o: Options, _ caller: WorkCaller, now: Date) throws -> Output {
        let scope = try scope(paths, o, caller, "say which session a role goes on with")
        let key = TaskExecutor.scope(project: scope.project, role: scope.role, item: o.value("item")?.trimmed.nilIfEmpty)
        let run = o.value("from-run")?.trimmed.nilIfEmpty
        let over = SessionRules.Override(enabled: o.flag("no-limits") ? false : nil, maxRuns: try count(o, "max-runs"), maxInput: try count(o, "max-input"), maxHours: try count(o, "max-hours"))
        guard o.flag("fresh") || run != nil || over != .init() else { throw CheckoutDesk.Refused("work session takes --fresh, --from-run, or --max-runs, --max-input, --max-hours, --no-limits") }
        guard !(o.flag("fresh") && run != nil) else { throw CheckoutDesk.Refused("--fresh or --from-run") }
        return try TaskLedger(paths: paths).transact(now: now) { tx in
            var said: [String] = []
            if over != .init() {
                let text = String(decoding: try JSONEncoder().encode(over), as: UTF8.self)
                try tx.query("INSERT INTO sessionPolicies (role, policy, by, at) VALUES (?, ?, ?, ?) ON CONFLICT (role) DO UPDATE SET policy = excluded.policy, by = excluded.by, at = excluded.at",
                             [.text("\(scope.project)/\(scope.role)"), .text(text), .text(caller.name), .text(EngineRowCodec.stamp(tx.at))])
                said.append("\(scope.role)'s sessions follow what you said")
            }
            if let run {
                guard let row = try tx.get(Engine.Run.self, run), let execution = try tx.get(Engine.Execution.self, row.execution) else { throw CheckoutDesk.Refused("no run \(run)") }
                guard TaskExecutor.scope(execution) == key else { throw CheckoutDesk.Refused("\(run) is a run of \(TaskExecutor.scope(execution)), not of \(key)") }
                guard row.session != nil || row.sessionBefore != nil else { throw CheckoutDesk.Refused("\(run) left no session") }
            }
            if run != nil || o.flag("fresh") {
                try tx.query("INSERT INTO sessionAsks (scope, run, by, at) VALUES (?, ?, ?, ?) ON CONFLICT (scope) DO UPDATE SET run = excluded.run, by = excluded.by, at = excluded.at",
                             [.text(key), run.map { .text($0) } ?? .null, .text(caller.name), .text(EngineRowCodec.stamp(tx.at))])
                said.append(run.map { "the next run goes on from \($0)'s session" } ?? "the next run begins a fresh session")
            }
            return Output(text: said.joined(separator: "; "), code: 0)
        }
    }

    /// How often a role looks by itself.
    static func timer(_ paths: LampDPaths, _ o: Options, _ caller: WorkCaller, now: Date) throws -> Output {
        let scope = try scope(paths, o, caller, "say when a role looks by itself")
        if o.flag("off") { return Output(text: try setClock(paths, scope, nil, by: caller.name, now: now), code: 0) }
        guard let minutes = try count(o, "every"), minutes > 0 else { throw CheckoutDesk.Refused("work timer needs --every <minutes> or --off") }
        let policy = TimerPolicy(enabled: true, every: minutes * 60, onDemand: !o.flag("no-on-demand"), onlyWithWork: o.flag("only-with-work"), dailyRuns: try count(o, "daily-runs"),
                                 dailyMicroUsd: try count(o, "daily-cents").map { $0 * 10_000 })
        return Output(text: try setClock(paths, scope, policy, by: caller.name, now: now), code: 0)
    }

    /// A role's clock as the person says it, from a terminal or a page: kept in lampd's store and
    /// not in the team's folder, so that no role gives itself more (T-R28). Nil takes it away.
    /// The interval it is in stays claimed: a change does not ring it at once.
    static func setClock(_ paths: LampDPaths, _ scope: WakeDesk.Scope, _ policy: TimerPolicy?, by: String, now: Date) throws -> String {
        let key = "\(scope.project)/\(scope.role)"
        // One that only checks is woken by the person, or by a wake asked of it (D382): never by a clock.
        if policy?.enabled == true, RoleAssignDesk(paths: paths).checks(key) {
            throw CheckoutDesk.Refused("\(scope.role) only checks: it is woken by the person, or by a wake asked of it, never by a clock")
        }
        return try TaskLedger(paths: paths).transact(now: now) { tx in
            guard let policy else {
                try tx.query("DELETE FROM roleTimers WHERE role = ?", [.text(key)])
                return "\(key) looks at nothing by itself"
            }
            let stamp = SQLValue.text(EngineRowCodec.stamp(tx.at))
            try tx.query("INSERT INTO roleTimers (role, policy, lastAt, by, createdAt, updatedAt) VALUES (?, ?, NULL, ?, ?, ?) ON CONFLICT (role) DO UPDATE SET policy = excluded.policy, by = excluded.by, updatedAt = excluded.updatedAt",
                         [.text(key), .text(String(decoding: try JSONEncoder().encode(policy), as: UTF8.self)), .text(by), stamp, stamp])
            let caps = [policy.dailyRuns.map { "\($0) runs" }, policy.dailyMicroUsd.map { "\($0 / 10_000) cents" }].compactMap { $0 }
            var said = policy.enabled ? "\(key) looks every \(max(1, policy.every / 60)) minutes" : "\(key) has no clock"
            if policy.onlyWithWork { said += ", only with work of its own" }
            if !policy.onDemand { said += ", and is woken by nothing else" }
            if !caps.isEmpty { said += "; at most \(caps.joined(separator: " and ")) a UTC day, whatever wakes it" }
            // A role lampd does not run by itself has a clock that does not ring: said, so that it is no surprise.
            if try !tx.runsByItself(paths, scope) {
                said += ", once its team's roles start by themselves (lampd team roles on --project \(scope.project)): they do not yet"
            }
            return said
        }
    }
}
