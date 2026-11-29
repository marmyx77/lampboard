import Foundation
import LampBoardCore

/// Who has an item in hand (lane C, E-Q15, E-Q5).
struct CheckoutDesk {
    let paths: LampDPaths

    /// Why a run is not wanted any more (E-Q8): its code, and the words.
    struct Stale: Equatable, Sendable {
        var code: String
        var words: String
        /// How its task is left.
        var status: TaskRecord.Status = .done
    }

    /// In the launch's transaction: why a queued run waits; nil when it may go (E-Q5, E-Q9, E-W8).
    func held(_ tx: StoreTransaction, _ run: Engine.Run, _ record: TaskRecord) throws -> String? { nil }

    /// In the launch's transaction: why a queued run is not wanted any more.
    func gone(_ tx: StoreTransaction, _ run: Engine.Run, _ record: TaskRecord) throws -> Stale? { nil }

    /// With the cancel of a run nobody wants: its wakes, whose cause is gone.
    func letGo(_ tx: StoreTransaction, _ run: Engine.Run, _ stale: Stale) throws {}

    /// Called in the claim's own transaction, when a run becomes `running`.
    func claimed(_ tx: StoreTransaction, _ run: Engine.Run, _ record: TaskRecord) throws {}

    /// Called in the end's own write, with how it ended.
    func ended(_ tx: StoreTransaction, _ run: Engine.Run, well: Bool) throws {}

    /// Called at the last look before anything is spawned: why it is not its to do any more.
    func stale(_ tx: StoreTransaction, _ run: Engine.Run, _ record: TaskRecord) throws -> Stale? { nil }
}
