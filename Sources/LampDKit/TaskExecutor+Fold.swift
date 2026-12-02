import Foundation
import LampBoardCore

/// A run gone quiet after it closed its own work is over in fact (E-M3): its process ended,
/// and its run settled as having ended well. Looked at at every look, before what is queued
/// is dispatched; nothing else of a quiet run is touched here.
// theirs: server/src/modules/active-run-watchdog/application/use-cases.ts#createScanSilentActiveRuns at dadbc495
extension TaskExecutor {

    /// The quiet runs whose work closed in their own run, folded; what it came to.
    @discardableResult
    func foldSilent(_ store: Store, now: Date) -> RunFold.Scan {
        let state = RegistroStore(paths: paths).state()
        let candidates = (try? store.read { tx in try Self.foldable(tx, state: state, paths: paths, now: now) }) ?? []
        guard !candidates.isEmpty else { return .init() }
        let fold = RunFold(cleanup: cleanup, settling: { run in
            ((try? store.read { try $0.get(Engine.Run.self, run.id)?.state }) ?? nil) != .running
        }, settle: { [paths] run, ended in
            guard let item = candidates.first(where: { $0.run.id == run.id }).flatMap({ Self.item(of: $0.run, paths) }) else { return false }
            return RunFold.settle(in: (try? Store.open(paths, now: { now })) ?? store, run, closed: item, cleanup: ended)
        })
        let scan = fold.scan(candidates, now: now)
        for candidate in candidates where scan.folded > 0 {
            guard ((try? store.read { try $0.get(Engine.Run.self, candidate.run.id)?.state }) ?? nil) == .succeeded else { continue }
            _ = try? Store.open(paths, now: { now }).write { tx in
                try tx.note(run: candidate.run.id, kind: Self.foldKind, sourceEvent: Self.foldKind, by: "fold",
                            payload: .object(["item": .string(Self.item(of: candidate.run, paths) ?? "")]))
            }
        }
        return scan
    }

    static let foldKind = "run.folded"

    /// The running runs quiet past suspicion, with what the fold needs to know of each.
    static func foldable(_ tx: StoreTransaction, state: RegistroState, paths: LampDPaths, now: Date) throws -> [RunFold.Candidate] {
        let files = RunLiveFiles(paths: paths)
        return try tx.all(Engine.Run.self, where: "state = 'running' AND unit <> ?", [.text(externalUnit)], order: "createdAt, id").compactMap { run in
            let live = RunName(run.id).flatMap(files.load)
            let standing = RunSilence.standing(try RunBoard.decisions(run.id, tx), at: now)
            let execution = try tx.get(Engine.Execution.self, run.execution)
            let work = try execution?.item.flatMap { try tx.get(Engine.Work.self, $0) }
            let quiet = RunSilence.summary(running: true, RunBoard.moments(run, live), standing: standing, blocked: work.map { $0.state == .blocked }, at: now)
            guard (quiet.seconds ?? 0) >= Int(RunSilence.suspicion) else { return nil }
            let entry = execution?.item.flatMap { state[$0] }
            let closedHere = entry.map { closedBy(run, $0) } ?? false
            let recovery = try WakeDesk.wakes(tx, of: run.id, [.claimed]).contains { WakeDesk.reason($0).isRecovery }
            return RunFold.Candidate(run: run, quiet: quiet, standing: standing, work: entry.map { $0.isOpen ? (work?.state ?? .inProgress) : .done } ?? work?.state,
                                     recoveryOrigin: recovery, closedByThisRun: closedHere)
        }
    }

    /// Durable evidence of the same run: its work was closed as done by its own role, while it
    /// ran. A role has one run at a time; a close by anybody else, or before it began, is not it.
    static func closedBy(_ run: Engine.Run, _ entry: RegistroState.Entry) -> Bool {
        guard !entry.isOpen, let closed = entry.closed, [.done, .resolved, .verified].contains(closed.reason),
              let role = run.role, let from = run.startedAt, RegistroState.atOrAfter(closed.at, from) else { return false }
        // Closed by `item close` from its run, the Registro keeps «agent:» before the role.
        return entry.settledBy == role || entry.closedBy == role || entry.closedBy == ItemActor.agentPrefix + role
    }

    static func item(of run: Engine.Run, _ paths: LampDPaths) -> String? {
        ((try? Store.open(paths).read { try $0.get(Engine.Execution.self, run.execution)?.item }) ?? nil) ?? nil
    }
}

extension RegistroState {
    /// A moment of the Registro, kept to the second, at or after a moment kept to the millisecond
    /// (a run's start): in the same second counts as after it (red 9: a resolve in a run's first
    /// second was taken for one before it began).
    static func atOrAfter(_ registro: Date, _ precise: Date) -> Bool {
        registro >= Date(timeIntervalSince1970: precise.timeIntervalSince1970.rounded(.down))
    }
}
