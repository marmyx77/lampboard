// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/heartbeat/timer-policy.ts and server/src/services/heartbeat/scheduling.ts,
// the claim of a due timer, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: the runs and the tokens are the engine's. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// When a role wakes by itself (R28). In lampd's state and not in its team's
/// folder: a role cannot give itself more.
extension RoutineDesk {

    public struct Timer: Equatable, Sendable {
        public var project: String
        public var role: String
        /// nil when what is kept cannot be read: it never wakes.
        public var policy: RoleTimer?
        public var last: Date
        public var version: Int
        public var updatedBy: String
    }

    private static func timer(_ row: [String: SQLValue]) -> Timer? {
        guard let project = row["project"]?.text, let role = row["role"]?.text, let made = date(row["createdAt"]) else { return nil }
        let policy = row["policy"]?.text.flatMap { try? JSONDecoder().decode(Engine.JSON.self, from: Data($0.utf8)) }.flatMap { RoleTimer.read($0) }
        return Timer(project: project, role: role, policy: policy, last: date(row["lastAt"]) ?? made, version: row["version"]?.int ?? 0, updatedBy: row["updatedBy"]?.text ?? "")
    }

    public func timers() throws -> [Timer] { try store.read { try $0.query("SELECT * FROM routineTimers ORDER BY project, role").compactMap(Self.timer) } }

    /// The person's word alone.
    public func setTimer(_ project: String, _ role: String, _ policy: RoleTimer, asker: RoutineAsker) throws {
        guard asker.isPerson else { throw Problem("only the person says how often a role wakes") }
        guard TeamAction.isName(project), TeamAction.isName(role) else { throw Problem("a role is <project>/<role>") }
        if policy.enabled { try assignable(project, role) }
        try store.write { tx in
            _ = try tx.query("INSERT INTO routineTimers (project, role, policy, lastAt, version, updatedBy, createdAt, updatedAt) VALUES (?, ?, ?, NULL, 1, ?, ?, ?) "
                             + "ON CONFLICT (project, role) DO UPDATE SET policy = excluded.policy, updatedBy = excluded.updatedBy, updatedAt = excluded.updatedAt, version = version + 1",
                             [.text(project), .text(role), .text(Self.json(policy)), .text(asker.name), .text(EngineRowCodec.stamp(tx.at)), .text(EngineRowCodec.stamp(tx.at))])
        }
    }

    /// What a role did since its day began.
    public func today(_ project: String, _ role: String, since: Date) throws -> RoleTimer.Today {
        try store.read { tx in
            let runs = try tx.query("SELECT count(*) AS n FROM runs WHERE project = ? AND role = ? AND startedAt >= ? AND state NOT IN ('queued', 'scheduled')",
                                    [.text(project), .text(role), .text(EngineRowCodec.stamp(since))]).first?["n"]?.int ?? 0
            let tokens = try tx.query("SELECT coalesce(sum(input + cacheWrite + cacheRead + output), 0) AS n FROM costEvents WHERE project = ? AND role = ? AND occurredAt >= ? "
                                      + "AND id NOT IN (SELECT supersedes FROM costEvents WHERE supersedes IS NOT NULL)",
                                      [.text(project), .text(role), .text(EngineRowCodec.stamp(since))]).first?["n"]?.int ?? 0
            return RoleTimer.Today(runs: runs, tokens: tokens)
        }
    }

    /// When a role's timer is due, or nil.
    /// - Parameter workToDo: whether it has any; asked only when its policy says so.
    public func due(_ t: Timer, zone: TimeZone, workToDo: (String, String) -> Bool) throws -> Date? {
        guard let policy = t.policy, policy.enabled, try unassignable(t.project, t.role) == nil, !RegistroSwitches(paths: paths).stopped(project: t.project) else { return nil }
        let day = RoleTimer.day(now(), zone: zone)
        let did = policy.dailyRuns == nil && policy.dailyTokens == nil ? RoleTimer.Today() : try today(t.project, t.role, since: day.start)
        return policy.due(last: t.last, workToDo: policy.skipWhenNothingToDo ? workToDo(t.project, t.role) : nil, today: did, tomorrow: day.end)
    }

    /// The timers due now, each claimed once, whoever else looks.
    public func claimTimers(zone: TimeZone, only: Int = 50, workToDo: (String, String) -> Bool) throws -> [Timer] {
        let at = now()
        var out: [Timer] = []
        for t in try timers() where out.count < only {
            guard let due = try due(t, zone: zone, workToDo: workToDo), due <= at else { continue }
            let won = try store.write { tx in
                try !tx.query("UPDATE routineTimers SET lastAt = ?, version = version + 1, updatedAt = ? WHERE project = ? AND role = ? AND version = ? RETURNING role",
                              [.text(EngineRowCodec.stamp(at)), .text(EngineRowCodec.stamp(at)), .text(t.project), .text(t.role), .int(Int64(t.version))]).isEmpty
            }
            if won { out.append(t) }
        }
        return out
    }
}
