// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/codex-local/src/server/output-inactivity-monitor.ts at
// dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: asked for the moment
// instead of armed with a timer, for every agent. See Ported/PAPERCLIP.md.
import Foundation

// theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.ts#createCodexOutputInactivityMonitor at dadbc495
/// How long a run has neither written nor worked, and whether that is too long. Any
/// byte of either stream counts, and any work of its processes; once it says it is too
/// long it says nothing more.
public struct RunInactivity: Equatable, Sendable {
    public static let standard: TimeInterval = 30 * 60
    /// From SIGTERM to SIGKILL of a run of Codex's that stands still.
    public static let grace: TimeInterval = 5

    public let timeout: TimeInterval
    public private(set) var lastActivityAt: Date
    public private(set) var firedAt: Date?
    public private(set) var workCount = 0

    /// - Parameter timeout: nil for never, as 0 is in a spec.
    public init?(timeout: TimeInterval?, startedAt: Date) {
        guard let timeout, timeout > 0 else { return nil }
        self.timeout = timeout
        lastActivityAt = startedAt
    }

    // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.ts#resolveCodexInactivityTimeout at dadbc495
    /// A spec's seconds: nothing said is half an hour, 0 is never.
    public static func timeout(_ seconds: Int?) -> TimeInterval? {
        guard let seconds else { return standard }
        return seconds > 0 ? TimeInterval(seconds) : nil
    }

    /// The last byte of either stream came at that moment.
    public mutating func wrote(at: Date) {
        guard firedAt == nil else { return }
        lastActivityAt = max(lastActivityAt, at)
    }

    public mutating func worked(at: Date) {
        guard firedAt == nil else { return }
        workCount += 1
        lastActivityAt = max(lastActivityAt, at)
    }

    /// True once, at the first look past the limit.
    public mutating func isOver(now: Date) -> Bool {
        guard firedAt == nil, now.timeIntervalSince(lastActivityAt) >= timeout else { return false }
        firedAt = now
        return true
    }

    // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.ts#formatOutputInactivityMonitorErrorMessage at dadbc495
    /// `monitor: no codex activity (output or process) for 30m 0s`.
    public static func message(_ agent: String, elapsed: TimeInterval) -> String {
        let total = max(0, Int(elapsed.rounded()))
        return "monitor: no \(agent) activity (output or process) for \(total / 60)m \(total % 60)s"
    }
}
