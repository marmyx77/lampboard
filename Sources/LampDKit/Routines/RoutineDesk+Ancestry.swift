// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/task-creation-provenance.ts (`authenticateWebhookCreationRun`,
// `validateCreationRun`) at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: the run's token is lampd's own (`RunTokens`), looked up by its digest. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// Who caused a routine's run (T-R24): the run whose token came with a call, and the chain above it.
extension RoutineDesk {

    /// The header a run's call carries its token in: the run that it makes is that run's.
    public static let sourceRunHeader = "X-LampBoard-Source-Run-Token"

    // theirs: server/src/services/task-creation-provenance.ts#authenticateWebhookCreationRun at dadbc495
    /// The engine run a call's token names, when it is a run of the routine's project that goes on, of a
    /// role that is still one. Nil with no token; a refusal, said as 401, before any work is made.
    func creationRun(_ token: String?, routine: Engine.Routine) -> Result<String?, WebhookAuth.Refusal> {
        guard let token else { return .success(nil) }
        // theirs: validateCreationRun — the run is running, its writes not revoked, its agent not ended.
        guard case .success(let record) = RunTokens(paths: paths).verify(token.trimmingCharacters(in: .whitespaces), now: now()),
              record.project == routine.project else { return .failure(.unauthorized) }
        let run = (try? store.read { try $0.get(Engine.Run.self, record.run) }) ?? nil
        guard let run, [.launched, .running].contains(run.state) else { return .failure(.unauthorized) }
        if let role = record.role {
            let ended = (try? store.read { try $0.notInvokable(WakeDesk.Scope(project: record.project, role: role)) }) ?? nil
            guard ended == nil else { return .failure(.unauthorized) }
        }
        return .success(record.run)
    }

    // theirs: server/src/services/task-creation-provenance.ts#readTaskCreationProvenance at dadbc495
    /// The chain above one of its runs, read from the store as it is now.
    public func ancestry(_ routineRun: String) -> RoutineAncestry.Chain {
        let reads = RoutineAncestry.Reads(
            fired: { id in
                try self.store.read { tx -> RoutineAncestry.Fired? in
                    guard let run = try tx.get(Engine.RoutineRun.self, id), let routine = try tx.get(Engine.Routine.self, run.routine) else { return nil }
                    let detail = try Self.detail(tx, run: id)
                    return RoutineAncestry.Fired(routine: routine.id, title: routine.title, causedBy: detail?.causedBy,
                                                 source: (detail?.source ?? .manual).rawValue, by: detail?.by ?? "")
                }
            },
            ran: { id in
                try self.store.read { tx -> RoutineAncestry.Ran? in
                    guard let run = try tx.get(Engine.Run.self, id) else { return nil }
                    let execution = try tx.get(Engine.Execution.self, run.execution)
                    // A task with no team is its folder's, as the executor names its project.
                    let project = run.project ?? execution?.project ?? execution.map { ($0.spec.folder as NSString).lastPathComponent }
                    return RoutineAncestry.Ran(project: project, role: run.role ?? execution?.role, item: execution?.item)
                }
            },
            madeBy: { item in try self.store.read { try $0.all(Engine.RoutineRun.self, where: "item = ?", [.text(item)]).first?.id } })
        return RoutineAncestry.of(routineRun, reads)
    }
}
