import Foundation
import LampBoardCore

/// Work that has no one to take it on (lane B): the engine's three questions to `RecoveryDesk`.
extension TaskExecutor {

    /// When an item is next to be judged again: past the grace of a run that just ended
    /// (E-R3), and when a refused state may be asked again (E-R7).
    static func recoveryMoments(_ tx: StoreTransaction, after: Date) throws -> [Date] { try RecoveryDesk.moments(tx, after: after) }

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
        }
        desk.settleClaims(now: now)
    }
}
