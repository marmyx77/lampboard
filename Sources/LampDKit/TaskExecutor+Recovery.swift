import Foundation
import LampBoardCore

/// Work that has no one to take it on (lane B): the engine's three questions to `RecoveryDesk`.
extension TaskExecutor {

    /// When an item is next to be judged again: past the grace of a run that just ended
    /// (E-R3), and when a refused state may be asked again (E-R7).
    /// What recovery may take up by itself (E-T9, E-R6): nothing while the switch is off
    /// (D328); on, the one cap of every automatic road, and its spacing.
    static func recoveryAllowance(brakes: Set<RetrySwitch.Brake>) -> RecoveryDesk.Brake {
        { tx, project, item in
            guard RetrySwitch.isOn(word: try tx.setting(RetrySwitch.name), built: brakes) else { return try RecoveryDesk.noBrake(tx, project, item) }
            let since = EngineRowCodec.stamp(tx.at.addingTimeInterval(-RetryAllowance.window))
            // Of the item's own task, or of a role's run a wake about the item started: as its
            // launch said it in its own events, which no hold reaches (E-R4), or as the wake says.
            let starts = try tx.query("""
                SELECT r.createdAt AS at FROM runs r WHERE r.project = ? AND r.createdAt > ?
                AND (EXISTS (SELECT 1 FROM executions x WHERE x.id = r.execution AND x.item = ?) OR EXISTS (SELECT 1 FROM wakes w WHERE w.run = r.id AND w.item = ?)
                     OR EXISTS (SELECT 1 FROM runEvents e, json_each(e.payload, '$.items') j WHERE e.run = r.id AND e.kind = ? AND j.value = ?))
                """, [.text(project), .text(since), .text(item), .text(item), .text(aboutKind), .text(item)]).compactMap { $0["at"]?.text.flatMap(EngineRowCodec.date) }
            if case .refused(let until, _) = RetryAllowance.continuation(starts, now: tx.at) { return until }
            return nil
        }
    }

    static let aboutKind = "work.about"

    /// Said at its launch, in the run's own events: the items its wakes were about. A hold
    /// takes a wake's run away; this stays, so the hour of an item keeps its starts (E-R4).
    static func noteAbout(_ tx: StoreTransaction, _ run: Engine.Run) throws {
        let items = Set(try WakeDesk.wakes(tx, of: run.id, [.queued, .claimed]).compactMap(\.item)).sorted()
        guard !items.isEmpty else { return }
        try tx.note(run: run.id, kind: aboutKind, sourceEvent: aboutKind, by: "dispatcher", payload: .object(["items": .array(items.map(Engine.JSON.string))]))
    }

    static func recoveryMoments(_ tx: StoreTransaction, after: Date, built: Set<RetrySwitch.Brake> = RetrySwitch.built) throws -> [Date] {
        try RecoveryDesk.moments(tx, after: after, built: built) + monitorMoments(tx, after: after)
    }

    /// At every round, with a `systemd-run` here or not: what waits and nobody takes (E-Q14).
    static func stalled(_ paths: LampDPaths, now: Date) -> [RegistroEvent] { RecoveryDesk(paths: paths).stalled(now: now) }

    /// Work that has no one to take it on (lane B): looked at at the end of every look.
    /// Nothing it queues starts while `RetrySwitch` is off.
    func recover(now: Date, enabled: Set<String>, teams: TeamsConfig, stopped: Bool) {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return }
        let desk = RecoveryDesk(paths: paths)
        let on = retriesOn(store)
        desk.dropPointless(now: now)
        desk.questions(executor: self, now: now)
        desk.ends(executor: self, enabled: enabled, teams: teams, on: on, now: now)
        for (project, team) in teams.projects.sorted(by: { $0.key < $1.key }) where enabled.contains(project) {
            desk.sweep(project: project, team: team, executor: self, stopped: stopped || RegistroSwitches(paths: paths).projectStopped(project), on: on, now: now)
            if on { desk.drive(project: project, team: team, executor: self, now: now) }
            // Blocked behind a leaf nobody will move (E-R13, E-R14).
            desk.graph(project: project, team: team, on: on, now: now)
        }
        desk.settleClaims(now: now)
    }
}
