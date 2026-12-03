import Foundation
import LampBoardCore

/// The runs of the projects' first conversations, started by lampd's service whether its
/// executor is on or not (J2). The person's word in the conversation (an answer, a word, a
/// choice, a change, «Try again») starts the chief's next run as the start did: nothing else
/// turns on, neither the executor nor the team's roles. Every brake of a start still holds:
/// STOP, the project's stop, its caps, its account's quota.
public enum InterviewRound {

    /// Each open first conversation: its queued run started, or, with no run going, the
    /// person's word that came after its last run started again on its own task. Once per word:
    /// the run takes the word's wake with it.
    @discardableResult
    public static func run(_ paths: LampDPaths, executor: TaskExecutor, now: Date) -> [String: TaskExecutor.Outcome] {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return [:] }
        let open = (try? store.read { tx in
            try tx.query("SELECT task FROM interviews WHERE closedAt IS NULL ORDER BY createdAt").compactMap { $0["task"]?.text }
        }) ?? []
        var out: [String: TaskExecutor.Outcome] = [:]
        for task in open {
            guard let look = (try? store.read { tx in try look(tx, paths, task) }) ?? nil else { continue }
            switch look {
            case .dispatch(let run):
                guard TaskExecutor.backoff.allows(run, mark: "interview", person: true, now: now) else { continue }
                let outcome = executor.dispatch(run, now: now)
                if case .refused(let why) = outcome {
                    TaskExecutor.backoff.note(run, mark: "interview", at: now)
                    executor.keepWait(run, why, now: now)
                } else { TaskExecutor.backoff.forget(run) }
                out[run] = outcome
            case .resume:
                out[task] = executor.resume(id: task, now: now)
            }
        }
        return out
    }

    enum Look: Equatable { case dispatch(String), resume }

    /// What its first task needs now; nil for nothing.
    static func look(_ tx: StoreTransaction, _ paths: LampDPaths, _ task: String) throws -> Look? {
        guard let record = try tx.record(task), let team = record.team else { return nil }
        let open = try tx.openRuns(of: task)
        if let queued = open.first(where: { $0.state == .queued }) { return .dispatch(queued.id) }
        guard open.isEmpty else { return nil }
        // Held (a cap, a quota, its answer awaited) or dropped: its own road, not this one.
        guard [.done, .failed, .ready].contains(record.status) else { return nil }
        // A team whose roles lampd runs hears the word on its own round.
        let scope = WakeDesk.Scope(project: team.project, role: team.role)
        if TeamCommand.executorRuns(paths, scope) { return nil }
        // A word no run took yet: said while none went, or while one went that had already read its wakes.
        // One a run took and gave back is that run's; the person's «Try again» is its road.
        let word = try WakeDesk.wakes(tx, scope, [.requested]).contains { $0.item == task && $0.actorKind == RewakeThrottle.Actor.person.rawValue }
        return word ? .resume : nil
    }
}
