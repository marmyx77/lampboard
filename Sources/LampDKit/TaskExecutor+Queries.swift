import Foundation
import LampBoardCore

/// What the executor knows of a role, and the list a person reads.
extension TaskExecutor {

    /// Role → its run going now, for the project's teams (`AssignedWork`).
    public func liveRuns(project: String) -> [String: String] {
        let snapshot = ledger.snapshot()
        var out: [String: String] = [:]
        for record in snapshot.all where record.team?.project == project {
            guard let run = snapshot.lastRun(record.id), run.phase.isLive, let role = record.team?.role else { continue }
            out[role] = "\(record.id)#\(run.run)"
        }
        return out
    }

    /// A role's latest task.
    public func latest(project: String, role: String) -> TaskRecord? {
        ledger.snapshot().all.last { $0.team == TaskRecord.TeamRef(project: project, role: role) }
    }

    /// The session a role's next wake goes on from, or the one it left behind,
    /// and the instructions' fingerprint when it began.
    /// - Parameter prompt: the text the wake's system prompt will have: another
    ///   than the session's leaves it behind, with its handoff.
    public func lastSession(project: String, role: String, prompt: String? = nil) -> (session: String?, dropped: String?, instructionsAtStart: String?)? {
        let snapshot = ledger.snapshot()
        for record in snapshot.all.reversed() where record.team == TaskRecord.TeamRef(project: project, role: role) {
            if let next = Self.continuity(snapshot.runs[record.id] ?? [], prompt: prompt) { return (next.resume, next.dropped, record.instructionsAtStart) }
        }
        return nil
    }

    /// When a role's last run ended.
    public func lastFinished(project: String, role: String) -> Date? {
        let snapshot = ledger.snapshot()
        return snapshot.all.filter { $0.team == TaskRecord.TeamRef(project: project, role: role) }
            .compactMap { snapshot.runs[$0.id]?.last(where: { $0.phase == .finished })?.at }.max()
    }

    /// `lampd task list`: one line per task, its last run beside it.
    public func listLines() -> [String] {
        let snapshot = ledger.snapshot()
        let iso = ISO8601DateFormatter()
        let lines = snapshot.all.map { record -> String in
            var line = "\(record.id)  \(record.status.rawValue)"
            if let team = record.team { line += "  [\(team.project)/\(team.role)]" }
            if let run = snapshot.lastRun(record.id) {
                line += "  run \(run.run) \(run.phase.rawValue) \(iso.string(from: run.at))"
                if let outcome = run.outcome { line += " \(outcome.rawValue)" }
                if let code = run.failure?.code { line += " (\(code.rawValue))" }
                if let why = run.evidence?.stopReason?.words { line += ", \(why)" }
                if run.outcome == .pass, let liveness = run.evidence?.liveness, liveness.state == .planOnly || liveness.state == .needsFollowup {
                    line += ", \(liveness.state == .planOnly ? "it planned and did nothing" : "it left nothing done")"
                    if let next = liveness.nextAction { line += " (next: \(next))" }
                }
                if let session = run.evidence?.replacedSession { line += ", session replaced (\(session))" }
                if let cleanup = run.evidence?.cleanup, !cleanup.stopped.isEmpty { line += ", stopped \(cleanup.stopped.joined(separator: " "))" }
                if let tokens = run.tokens { line += ", \(tokens.total) tokens" }
                if run.evidence?.usageComplete == false { line += " so far" }
                if let cost = run.costUsd {
                    line += String(format: ", %.4f $", cost)
                    if run.evidence?.billing?.kind == .subscription { line += " of the plan" }
                }
                if !run.items.isEmpty { line += ", items \(run.items.joined(separator: " "))" }
            }
            if let reason = record.reason { line += "  — \(reason)" }
            return line
        }
        return lines.isEmpty ? ["no task"] : lines
    }
}
