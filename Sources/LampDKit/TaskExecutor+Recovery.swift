import Foundation
import LampBoardCore

/// Work that has no one to take it on (lane B): looked at at the end of every look.
extension TaskExecutor {

    /// - Returns: what it wrote to the Registro's teams; nothing it queues starts while
    ///   `RetrySwitch` is off.
    static func recoveryMoments(_ tx: StoreTransaction, after: Date) throws -> [Date] { [] }

    /// At every round, with a `systemd-run` here or not: what waits and nobody takes (E-Q14).
    static func stalled(_ paths: LampDPaths, now: Date) -> [RegistroEvent] { [] }

    func recover(now: Date, enabled: Set<String>, teams: TeamsConfig, stopped: Bool) {}
}
