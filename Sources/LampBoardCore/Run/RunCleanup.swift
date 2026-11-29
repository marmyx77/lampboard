import Foundation

/// What of a run was stopped by its runner, not by itself.
public struct RunCleanup: Codable, Sendable, Equatable {
    /// It had said its last word: what was stopped is what it left behind
    /// (Paperclip's `unmanaged_background_task_stopped`).
    public var afterResult: Bool
    /// The names of the processes stopped.
    public var stopped: [String]
    /// SIGTERM was not enough.
    public var killed: Bool

    public init(afterResult: Bool, stopped: [String], killed: Bool) {
        self.afterResult = afterResult
        self.stopped = stopped
        self.killed = killed
    }
}
