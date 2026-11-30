import Foundation
import LampBoardCore

/// What each role of a team spent in the last seven days: `lampd costs --period 7d --by role`,
/// read by the same words from the same events. Nothing is counted here, so the team's page and
/// the report cannot say two figures. A role with no event and no run has no measure: never a
/// zero, never its cap.
public enum TeamSpend {
    static let window = CostWindow.sevenDays

    public static func range(now: Date) -> CostRange {
        let counted = window.counted(at: now, zone: .current)
        return CostRange(from: counted.start, to: counted.end)
    }

    /// By role; empty where nothing was counted yet.
    public static func measures(paths: LampDPaths, project: String, now: Date) -> [String: TeamLive.Measure] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [:] }
        return (try? store.read { try measures($0, project: project, range: range(now: now)) }) ?? [:]
    }

    static func measures(_ tx: StoreTransaction, project: String, range: CostRange) throws -> [String: TeamLive.Measure] {
        let filter = CostReports.Filter(project: project)
        let report = try CostReports(tx).report(range, by: .role, filter, zone: .current)
        let counts = try CostReports(tx).calls(range, filter), runs = try CostReports(tx).runs(range, filter)
        var out: [String: TeamLive.Measure] = [:]
        for row in report.rows where row.key.hasPrefix(project + "/") {
            let role = String(row.key.dropFirst(project.count + 1)), t = row.totals
            let ended = runs[role] ?? (0, 0)
            guard t.events > 0 || ended.0 > 0 else { continue }
            out[role] = .init(tokens: t.tokens, reRead: t.cacheRead, input: t.input + t.cacheWrite + t.cacheRead, calls: counts[role] ?? 0,
                              runs: ended.0, uncounted: ended.1)
        }
        // Ended, and not looked at yet: it ran, and no figure is its.
        for (role, ended) in runs where out[role] == nil { out[role] = .init(runs: ended.0, uncounted: ended.1) }
        return out
    }

    /// The last session lampd ran each role of `project` in.
    public static func sessions(_ snapshot: TaskLedger.Snapshot, project: String) -> [String: String] {
        var last: [String: (at: Date, session: String)] = [:]
        for (id, runs) in snapshot.runs {
            guard let team = snapshot.tasks[id]?.team, team.project == project else { continue }
            for run in runs { if let session = run.session, last[team.role].map({ $0.at <= run.at }) ?? true { last[team.role] = (run.at, session) } }
        }
        return last.mapValues(\.session)
    }
}

extension CostReports {
    /// The model calls behind a report's figures, by role: a message is one, a run says its own.
    func calls(_ range: CostRange, _ filter: Filter) throws -> [String: Int] {
        let (condition, values) = Self.condition(range, filter, extra: "role IS NOT NULL AND input + cacheWrite + cacheRead + output > 0")
        let from = "FROM costEvents LEFT JOIN costDetails d ON d.event = costEvents.id WHERE \(condition)"
        var out: [String: Int] = [:]
        for row in try tx.query("SELECT role, count(*) AS n \(from) AND run IS NULL GROUP BY role", values) { out[row["role"]?.text ?? "", default: 0] += row["n"]?.int ?? 0 }
        for row in try tx.query("""
        SELECT e.role AS role, sum(coalesce(json_extract(r.tokens, '$.calls'), 0)) AS n FROM (SELECT DISTINCT run, role \(from) AND run IS NOT NULL) e
        JOIN runs r ON r.id = e.run GROUP BY e.role
        """, values) { out[row["role"]?.text ?? "", default: 0] += row["n"]?.int ?? 0 }
        return out
    }

    /// The runs that ended in the range, by role, and of those how many no figure has.
    func runs(_ range: CostRange, _ filter: Filter) throws -> [String: (Int, Int)] {
        let (condition, values) = Self.runCondition(range, filter, ended: "r.endedAt")
        var out: [String: (Int, Int)] = [:]
        for row in try tx.query("""
        SELECT r.role AS role, count(*) AS n, sum(c.state IS NULL OR c.state = 'waiting') AS silent
        FROM runs r LEFT JOIN costRuns c ON c.run = r.id WHERE r.role IS NOT NULL AND r.endedAt IS NOT NULL AND \(condition) GROUP BY r.role
        """, values) { out[row["role"]?.text ?? ""] = (row["n"]?.int ?? 0, row["silent"]?.int ?? 0) }
        return out
    }
}
