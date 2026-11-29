import Foundation
import LampBoardCore

/// Where a run works (lane D).
extension TaskExecutor {

    /// Why a queued run waits for its folder; nil when it may go. Asked in the launch's
    /// own transaction: it waits, it is not refused (E-T13, E-T17).
    func folderHeld(_ tx: StoreTransaction, _ run: Engine.Run, _ record: TaskRecord) throws -> String? { nil }

    /// That it waits, written after the launch's transaction was rolled back.
    func folderWaits(_ run: String, now: Date) {}

    /// The folder its unit starts in: made ready outside every transaction, its row `launching`.
    func place(_ run: Engine.Run, _ record: TaskRecord, now: Date) throws -> String { record.spec.folder }

    /// It could not be made ready.
    func notPlaced(_ run: Engine.Run, _ record: TaskRecord, _ error: Error, now: Date) -> Outcome {
        settle(launch: run, record: record, .failed("\(error)"), now: now)
    }

    /// At the last look before anything is spawned: why its folder is not what was recorded.
    func folderGate(_ run: Engine.Run, _ record: TaskRecord) -> String? { nil }

    /// What the person is told of a run its folder held at the last look.
    func folderItems(_ record: TaskRecord, _ held: LastGate, now: Date) -> [RegistroEvent] { [] }

    /// The spec and the process, with what they are told of where they work.
    func placed(_ spec: TaskSpec, _ run: Engine.Run) -> TaskSpec { spec }
    func placed(_ process: TaskProcess, _ run: Engine.Run) -> TaskProcess { process }

    /// Before its end is written: what it left in its folder.
    func folderLeft(_ run: Engine.Run, now: Date) {}

    /// After its end: the first run that waits for its folder.
    func nextInFolder(_ run: Engine.Run, now: Date) {}
}

/// Why a run was not started in its folder.
enum FolderRefusal {
    static let code = "folder_refused"
}

/// `lampd folder …` (lane D).
public enum FolderCommand {
    public static func main(_ arguments: [String], paths: LampDPaths, environment: [String: String]) -> Int32 {
        FileHandle.standardError.write(Data("lampd: folder: nothing here yet\n".utf8))
        return 2
    }
}
