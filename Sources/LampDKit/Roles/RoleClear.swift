// Follows Paperclip (github.com/paperclipai/paperclip), server/src/routes/agents.ts
// (`POST /agents/:id/clear-error`) and server/src/modules/agent-lifecycle/adapters/records.ts
// (`clearError`) at dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: a role's error
// here is the fixed words its life keeps, or a last run nobody can prove ended; the person's
// word ends that run as theirs, never one whose process is seen. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// `lampd role clear` (T-L20): a role in error put back to idle by the person. Its history
/// stays: its runs, their logs, its conversation. Nothing is started by it, but a task of the
/// role held because its run could not start: that one goes on, as `lampd task resume`.
///
/// - A role that ended, or is proposed and not answered, has no error to clear (exit 3).
/// - One whose chain of managers is broken is told to mend it first (exit 3).
/// - One in no error is said so (exit 3).
/// - A last run cut short whose process is still seen here is not ended by a word (exit 3).
public enum RoleClear {

    /// What stands in the way, in a role of a project.
    enum Error: Equatable {
        case lifecycle(String)
        case unproven(Engine.Run)
    }

    public static func run(paths: LampDPaths, project: String, role: String, caller: Caller, now: Date = Date(),
                           alive: (Engine.Run) -> Bool = { RunIdentity($0)?.verdict() == .alive }, executor: ItemDesk.Executor? = nil) -> TeamCommand.Output {
        if case .agent(let why) = caller { return .init(text: "clearing a role's error is the person's to do (\(why))", code: 2) }
        guard let team = CrewRead(paths: paths, now: now).team(project) else { return .init(text: "\(project) has no team in teams.json", code: 2) }
        guard let crew = team.roles.first(where: { $0.slug == role }) else { return .init(text: "\(role) is not a role of \(project)", code: 2) }
        // theirs: server/src/modules/agent-lifecycle/adapters/records.ts#clearError at dadbc495
        if [.terminated, .terminating, .cleaningUp, .rejected].contains(crew.state) { return .init(text: "\(project)/\(role) has ended: there is no error to clear", code: 3) }
        if crew.state == .pendingApproval { return .init(text: "\(project)/\(role) is proposed and not answered: there is no error to clear", code: 3) }
        // theirs: server/src/routes/agents.ts (clear-error refuses an invalid org chain, 409) at dadbc495
        if let repair = crew.chain { return .init(text: "mend its chain before clearing its error: \(repair)", code: 3) }
        guard Store.exists(paths) else { return .init(text: "\(project)/\(role) is in no error", code: 3) }
        do {
            let found = try errors(paths, project: project, role: role)
            guard !found.isEmpty else { return .init(text: "\(project)/\(role) is in no error", code: 3) }
            var said: [String] = []
            for error in found {
                switch error {
                case .lifecycle(let words):
                    try EngineRoleStore(Store.open(paths, now: { now })).update("\(project)/\(role)") { standing in
                        guard var out = standing, out.error != nil || out.work == .error else { return nil }
                        out.error = nil
                        out.work = out.work == .error ? .idle : out.work
                        out.operation = out.operation.map { op in
                            var op = op
                            op.retryRequired = false
                            op.verificationFailures = 0
                            return op
                        }
                        out.updatedAt = now
                        return out
                    }
                    said.append("its error «\(words)» is cleared")
                case .unproven(let run):
                    if alive(run) { return .init(text: "its last run \(run.id) is cut short and its process is still seen here: stop it first (lampd task stop)", code: 3) }
                    let ended = try TaskLedger(paths: paths).transact(now: now) { tx -> Bool in
                        var seen = run.state
                        if seen == .launchUnsure {
                            guard try tx.move(Engine.Run.self, run.id, seen: seen, event: .unsure, by: "person").won != nil else { return false }
                            seen = .unknown
                        }
                        let won = try tx.move(Engine.Run.self, run.id, seen: seen, event: .cancel, by: "person") {
                            $0.endedAt = tx.at
                            $0.detail = "the person cleared its role's error"
                        }.won
                        if let won { try tx.tell(won) }
                        return won != nil
                    }
                    guard ended else { return .init(text: "its last run \(run.id) changed while it was being cleared: look again", code: 1) }
                    said.append("its last run \(run.id), cut short, is ended by you; its log stays")
                }
            }
            return .init(text: "\(project)/\(role): " + said.joined(separator: "; ") + ". It is idle; " + goOn(paths, project: project, role: role, now: now, executor: executor) + ".", code: 0)
        } catch {
            return .init(text: "\(error)", code: 1)
        }
    }

    /// A task of the role held because its run could not start (E-F13): the open card of its
    /// setup names it, sealed by lampd, and it is suspended still. Started again as `lampd task
    /// resume` does at the person's word; else nothing is started.
    static func goOn(_ paths: LampDPaths, project: String, role: String, now: Date, executor: ItemDesk.Executor?) -> String {
        guard let task = heldAtStart(paths, project: project, role: role) else { return "nothing was started" }
        guard let runner = (executor ?? ItemDesk.live(paths))() else { return CrewWords.heldNotStarted + ": no systemd-run on this machine" }
        let done = runner.resume(id: task, now: now, byPerson: true)
        return done.exitCode == 0 || done.exitCode == 3 ? "\(CrewWords.heldStarted) (\(task): \(done.line))" : "\(CrewWords.heldNotStarted): \(done.line)"
    }

    static func heldAtStart(_ paths: LampDPaths, project: String, role: String) -> String? {
        let key = "executor:setup:\(project)/\(role)"
        guard let entry = RegistroStore(paths: paths).state().all.first(where: { $0.isOpen && $0.item.identityKey == key }),
              case .resume(let task)? = CardStep.of(entry.item), CardProof(paths: paths).holds(entry.item),
              let record = (try? Store.open(paths).read { try $0.record(task) }) ?? nil,
              record.status == .suspended, record.team?.project == project, record.team?.role == role else { return nil }
        return task
    }

    /// The errors a role is in now.
    static func errors(_ paths: LampDPaths, project: String, role: String) throws -> [Error] {
        try Store.open(paths).read { tx in
            var out: [Error] = []
            if let standing = try EngineRoleStore.read(tx, "\(project)/\(role)"), standing.error != nil || standing.work == .error {
                out.append(.lifecycle(standing.error ?? "its last run failed"))
            }
            let last = try tx.all(Engine.Run.self, where: "project = ? AND role = ?", [.text(project), .text(role)], order: "createdAt DESC, n DESC").first
            if let last, [RunState.unknown, .launchUnsure].contains(last.state) { out.append(.unproven(last)) }
            return out
        }
    }
}
