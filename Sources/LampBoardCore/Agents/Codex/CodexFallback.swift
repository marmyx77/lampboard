// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/heartbeat/retries.ts (`resolveCodexTransientFallbackMode`) and
// packages/adapters/codex-local/src/server/execute.ts (`buildCodexTransientHandoffNote`,
// the safer invocation) at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: read from the run's own lane and attempt, and the handoff in LampBoard's words.
// See Ported/PAPERCLIP.md.
import Foundation

/// How a Codex run tried again after a passing failure goes (E-T10): the first retry on its
/// session, the second without fast mode, the third in a fresh session from a note, then both.
public enum CodexFallback: String, Sendable, CaseIterable {
    case sameSession = "same_session"
    case saferInvocation = "safer_invocation"
    case freshSession = "fresh_session"
    case freshSessionSaferInvocation = "fresh_session_safer_invocation"

    /// Of a retry in the lane of passing failures; nil for a first run, another lane or another agent.
    // theirs: server/src/services/heartbeat/retries.ts#resolveCodexTransientFallbackMode at dadbc495
    public static func of(adapter: TaskAdapter, lane: Engine.RetryLane?, attempt: Int) -> CodexFallback? {
        guard adapter == .codex, lane == .transient, attempt >= 1 else { return nil }
        switch attempt {
        case 1: return .sameSession
        case 2: return .saferInvocation
        case 3: return .freshSession
        default: return .freshSessionSaferInvocation
        }
    }

    var safer: Bool { self == .saferInvocation || self == .freshSessionSaferInvocation }
    var fresh: Bool { self == .freshSession || self == .freshSessionSaferInvocation }

    /// The run's spec as this retry starts it. Only fast mode is taken away: the person's other
    /// settings stand.
    public func applied(_ spec: TaskSpec) -> TaskSpec {
        var out = spec
        if safer, out.flag("fastMode") == true { out.settings?["fastMode"] = .bool(false) }
        if fresh {
            out.instructions = Self.handoff(leaving: spec.session, mode: self) + "\n\n" + spec.instructions
            out.session = nil
        }
        return out
    }

    /// What a fresh session is told of the one it leaves.
    // theirs: packages/adapters/codex-local/src/server/execute.ts#buildCodexTransientHandoffNote at dadbc495
    static func handoff(leaving: String?, mode: CodexFallback) -> String {
        [Optional("This is a new session in place of one that failed again and again for a passing reason."),
         leaving.map { "- Previous session: \($0)" },
         "- Fallback: \(mode.rawValue)",
         "Go on from where the task stands now. Rebuild only the context you need."].compactMap { $0 }.joined(separator: "\n")
    }

    /// What the run's evidence says of it.
    public var note: String { "Codex retry: \(rawValue)" }
}
