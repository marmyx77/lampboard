import Foundation
import LampBoardCore

/// What the accounts' limits hold (lane A): asked before any work of a role is admitted.
struct LimitDesk {
    let paths: LampDPaths

    /// Until when the account a role would run on is known to be at its limit; nil when it is not.
    func until(_ spec: TaskSpec, now: Date) -> Date? { nil }
}
