import Foundation
import LampBoardCore

/// Where a run works (lane D).
extension TaskExecutor {

    /// The folder its unit starts in: asked at the launch, outside every transaction.
    func place(_ record: TaskRecord) -> String { record.spec.folder }

    /// Why a queued run waits for its folder; nil when it may go. Asked in the launch's
    /// own transaction: it waits, it is not refused (E-T13, E-T17).
    func folderHeld(_ tx: StoreTransaction, _ run: Engine.Run, _ record: TaskRecord) throws -> String? { nil }
}
