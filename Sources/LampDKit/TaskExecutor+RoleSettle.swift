import Foundation
import LampBoardCore

/// A role's run, ended, settles the role (T-L20, `RoleRunSettle`): in error when it failed or
/// ran out of time, idle again otherwise; the person clears an error with `lampd role clear`.
extension TaskExecutor {

    // theirs: server/src/services/heartbeat/agent-status.ts#finalizeAgentStatus at dadbc495
    func settleRole(_ team: TaskRecord.TeamRef, _ result: TaskResult, event: RunState.Event, now: Date) {
        let outcome = RoleRunSettle.outcome(passed: event == .succeed, cancelled: event == .cancel, interrupted: event == .interrupt, code: result.failure?.code)
        let id = "\(team.project)/\(team.role)"
        // A role the team names and lampd has kept no life of yet stands as it always did: ready.
        let listed = TeamsConfig.load(paths.teamsFile).projects[team.project]?.roles?.contains(team.role) ?? true
        do {
            try EngineRoleStore(Store.open(paths, now: { now })).update(id) { standing in
                guard let standing = standing ?? (listed ? .legacy(id, at: now) : nil) else { return nil }
                return RoleRunSettle.settled(standing, outcome, code: result.failure?.code, now: now)
            }
        } catch {
            FileHandle.standardError.write(Data("lampd: \(id) was not settled after its run: \(error)\n".utf8))
        }
    }
}
