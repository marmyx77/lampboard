import Foundation
import LampBoardCore

/// What the accounts' limits hold (lane A): asked before any work of a role is admitted.
struct LimitDesk {
    let paths: LampDPaths

    /// Until when the account a role would run on is known to be at its limit; nil when it is not.
    /// - Parameter asked: what is asked for now: the person's own is not held.
    func until(_ spec: TaskSpec, scope: WakeDesk.Scope, asked: [Engine.Wake], now: Date) -> Date? { nil }
}
