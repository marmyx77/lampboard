// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/heartbeat-stop-metadata.ts at dadbc495. MIT, Copyright (c)
// 2025 Paperclip AI. Changed: who asked for a stop is read from the run's row and
// not from a message's words; no remote targets. See Ported/PAPERCLIP.md.
import Foundation

/// Why a run ended, in one word, on every run that did (E-F10).
// theirs: server/src/services/heartbeat-stop-metadata.ts#HeartbeatRunStopReason at dadbc495
public enum RunStopReason: String, Codable, Sendable, CaseIterable {
    case completed, interrupted, timeout, cancelled
    case budgetPaused = "budget_paused"
    case paused
    case maxTurns = "max_turns_exhausted"
    case processLost = "process_lost"
    case backgroundStopped = "unmanaged_background_task_stopped"
    case adapterFailed = "adapter_failed"

    /// A word of a later version is a failure nobody here can name.
    public init(from decoder: Decoder) throws {
        self = RunStopReason(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .adapterFailed
    }

    /// - Parameters:
    ///   - stopBy: who asked for it to stop, as its row says (`runs.stopBy`).
    ///   - asked: the runner was told to stop and by nobody who said a name: the
    ///     machine shuts down, the unit is stopped.
    ///   - lost: whoever ran it is gone and said nothing.
    ///   - background: it left something running, which was stopped.
    // theirs: server/src/services/heartbeat-stop-metadata.ts#inferHeartbeatRunStopReason at dadbc495
    public static func infer(outcome: TaskOutcome?, code: RunErrorClass?, stopBy: String? = nil, asked: Bool = false, lost: Bool = false,
                             background: Bool = false) -> RunStopReason {
        // What it had said before it was told to stop stands.
        if outcome == .pass { return .completed }
        if lost { return .processLost }
        if code == .maxTurns { return .maxTurns }
        switch stopBy {
        case RunEvidence.budget?: return .budgetPaused
        case "pause"?: return .paused
        case .some: return .cancelled
        case nil: break
        }
        if asked { return .interrupted }
        if code == .timeout { return .timeout }
        if background { return .backgroundStopped }
        return .adapterFailed
    }

    /// For the row of a list; nil where its outcome already says it.
    public var words: String? {
        switch self {
        case .completed, .adapterFailed: return nil
        case .interrupted: return "interrupted"
        case .timeout: return "its time was over"
        case .cancelled: return "stopped"
        case .budgetPaused: return "its cap was reached"
        case .paused: return "its role was paused"
        case .maxTurns: return "its turns were over"
        case .processLost: return "its process was lost"
        case .backgroundStopped: return "what it left running was stopped"
        }
    }
}

/// How long a run was given, and who said so.
// theirs: server/src/services/heartbeat-stop-metadata.ts#resolveHeartbeatRunTimeoutPolicy at dadbc495
public struct RunTimeoutPolicy: Codable, Equatable, Sendable {
    /// `task`: the task's own. `default`: the executor's, when the task says none.
    public enum Source: String, Codable, Sendable { case task, `default` }

    /// Seconds; 0 is no end.
    public var seconds: Int
    public var source: Source
    public var fired: Bool

    public init(seconds: Int, source: Source, fired: Bool = false) {
        self.seconds = max(0, seconds)
        self.source = source
        self.fired = fired
    }

    public static func of(_ spec: TaskSpec, else fallback: TimeInterval, fired: Bool) -> RunTimeoutPolicy {
        if let own = spec.timeoutSeconds { return RunTimeoutPolicy(seconds: own, source: .task, fired: fired) }
        return RunTimeoutPolicy(seconds: Int(fallback.rounded(.down)), source: .default, fired: fired)
    }
}
