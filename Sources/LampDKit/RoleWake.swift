import Foundation
import LampBoardCore

/// The wake lane's door for what wakes a role from outside the round (D404): a routine's
/// dispatch wakes the assignee of the work it made (`RoutineDesk.Dispatch.wake`).
///
/// A role's own clock is not here: `WakeRound.timers` rings it, claimed once, with its
/// standing checks (T-R18) in the wake it makes. `RoutineRound.wake` stays nil, so that a role
/// has one clock and not two.
public enum RoleWake {

    /// The role that has a piece of work woken for it, once for each time it is given: written
    /// now, and started by the round when its team's roles start by themselves; kept, held,
    /// until then (G1). False when the item is nobody's, put off, or over.
    @discardableResult
    public static func assignee(paths: LampDPaths, item: String, by name: String, now: Date) throws -> Bool {
        try TaskLedger(paths: paths).transact(now: now) { tx in
            guard let row = try tx.get(Engine.Work.self, item) else { return false }
            return try CheckoutDesk.wake(tx, row, by: .agent(name), automatic: RetrySwitch.isOn(word: try tx.setting(RetrySwitch.name)))
        }
    }
}
