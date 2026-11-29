import Foundation
import LampBoardCore

/// The checkpoints of the runs going, one small file each, replaced whole.
struct RunCheckpoints {
    let folder: String

    init(paths: LampDPaths) { folder = paths.stateDirectory + "/task-usage" }

    func path(_ task: String, _ run: Int) -> String { "\(folder)/\(task)-\(run).json" }

    func save(_ checkpoint: UsageCheckpoint, task: String, run: Int) throws {
        try LampDPaths.makeDirectory(folder)
        try AtomicFile.write(try TaskContract.encoder.encode(checkpoint), to: path(task, run))
    }

    func load(_ task: String, _ run: Int) -> UsageCheckpoint? {
        FileManager.default.contents(atPath: path(task, run)).flatMap { try? TaskContract.decoder.decode(UsageCheckpoint.self, from: $0) }
    }

    /// The run's row has the count now.
    func settle(_ task: String, _ run: Int) { try? FileManager.default.removeItem(atPath: path(task, run)) }

    /// A run that never said it ended, with what it had spent when last seen.
    func lost(_ run: TaskRunRecord) -> TaskRunRecord {
        guard let seen = load(run.task, run.run) else { return run }
        var out = run
        out.tokens = seen.tokens
        out.session = out.session ?? seen.session
        out.costUsd = seen.costUsd
        var evidence = out.evidence ?? RunEvidence()
        evidence.model = seen.model
        evidence.usageComplete = seen.complete
        out.evidence = evidence
        return out
    }
}
