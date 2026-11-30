import Foundation
import LampBoardCore

/// Work that has no one to take it on (lane B): looked at at the end of every look.
extension TaskExecutor {

    /// - Returns: what it wrote to the Registro's teams; nothing it queues starts while
    ///   `RetrySwitch` is off.
    func recover(now: Date, enabled: Set<String>, teams: TeamsConfig, stopped: Bool) {}
}
