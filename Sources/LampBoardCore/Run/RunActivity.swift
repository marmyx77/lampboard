// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/codex-local/src/server/process-activity-monitor.ts at
// dadbc495, `createCodexProcessActivityMonitor`. MIT, Copyright (c) 2025
// Paperclip AI. Changed: the comparison alone; who samples and when is the
// caller's. See Ported/PAPERCLIP.md.
import Foundation

/// Whether a silent run works: two samples of its processes compared.
// theirs: packages/adapters/codex-local/src/server/process-activity-monitor.ts#createCodexProcessActivityMonitor at dadbc495
public struct RunActivity: Sendable {

    public struct Sample: Equatable, Sendable {
        public var ticks: Int
        public var bytes: Int
        public var pids: [Int32]
        public init(ticks: Int, bytes: Int, pids: [Int32]) {
            self.ticks = ticks
            self.bytes = bytes
            self.pids = pids
        }
    }

    private var previous: Sample?
    private let minimumTicks: Int

    /// - Parameter every: seconds between samples; a tick a second is work.
    public init(every: TimeInterval) { minimumTicks = max(1, Int(every)) }

    /// - Returns: it worked since the last sample. The first is the baseline,
    ///   and one that could not be taken starts again from the next.
    public mutating func worked(_ current: Sample?) -> Bool {
        defer { previous = current }
        guard let current, let previous else { return false }
        return current.ticks - previous.ticks >= minimumTicks || current.bytes > previous.bytes || current.pids != previous.pids
    }
}
