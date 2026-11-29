import Foundation
import LampBoardCore

/// Who has an item in hand (lane C, E-Q15, E-Q5).
struct CheckoutDesk {
    let paths: LampDPaths

    /// Called in the claim's own transaction, when a run becomes `running`.
    func claimed(_ tx: StoreTransaction, _ run: Engine.Run, _ record: TaskRecord) throws {}

    /// Called in the end's own write, with how it ended.
    func ended(_ tx: StoreTransaction, _ run: Engine.Run, well: Bool) throws {}

    /// Called at the last look before anything is spawned: why it is not its to do any more.
    func stale(_ tx: StoreTransaction, _ run: Engine.Run, _ record: TaskRecord) throws -> String? { nil }
}
