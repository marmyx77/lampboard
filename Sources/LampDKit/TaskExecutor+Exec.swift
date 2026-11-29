import Foundation
import LampBoardCore

/// What the unit runs.
extension TaskExecutor {

    // MARK: exec

    /// What the unit runs: the run claimed, the task run, its result kept, and its
    /// end written as one. Nil when the run is not this unit's to run.
    /// - Parameter interrupted: the unit was told to stop from outside.
    @discardableResult
    public func exec(id: String, run n: Int, process: TaskProcess, claude: String?, home: String,
                     interrupted: () -> Bool = { false }, now: () -> Date = Date.init) -> TaskResult? {
        // Claimed by compare-and-set: a second `exec` of the same run finds it running.
        guard let (run, record) = claim(id: id, run: n, now: now()) else { return nil }
        WorkFault.reach(.claimed)
        // Read again now, with the run its own: what was said between the row and here holds (E-Q17).
        if let held = lastGate(run, record) {
            endUnread(run, record, held, now: now())
            return nil
        }
        let result = TaskRunner.run(record.spec, process: process, claude: claude, home: home, deadline: deadline, now: now)
        WorkFault.reach(.answered)
        let end = now()
        keep(result, run: n)
        WorkFault.reach(.kept)
        finish(run, record, result, interrupted: interrupted(), now: end)
        return result
    }

    /// The whole result, where `task list --json` and a person find it, and where
    /// the sweep reads it when the process that had it was killed.
    func keep(_ result: TaskResult, run: Int) {
        let folder = paths.stateDirectory + "/task-results"
        try? LampDPaths.makeDirectory(folder)
        try? AtomicFile.write(Data(TaskContract.json(result).utf8), to: Self.resultFile(paths, result.id, run))
    }

    static func resultFile(_ paths: LampDPaths, _ execution: String, _ run: Int) -> String {
        "\(paths.stateDirectory)/task-results/\(execution)-\(run).json"
    }

    /// The result kept of a run whose process is gone.
    func kept(_ run: Engine.Run) -> TaskResult? {
        guard let data = FileManager.default.contents(atPath: Self.resultFile(paths, run.execution, run.n)) else { return nil }
        return try? TaskContract.decoder.decode(TaskResult.self, from: data)
    }
}
