// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/heartbeat/agent-status.ts at dadbc495 (`settledStatus`,
// `finalizeAgentStatus`: a run that failed or timed out puts its agent in error, any
// other end puts it back to idle, its reason cleared) and run-completion.ts
// (`keepIdleOnFailure`: a spent provider quota is no error of the agent's). MIT,
// Copyright (c) 2025 Paperclip AI. Changed: the reason is fixed words and the class of
// the failure, never what the provider said; only a role that is ready is settled.
// See Ported/PAPERCLIP.md.
// T-L20.
import Foundation

/// What a role's run, ended, makes of the role (T-L20): in error, or idle again.
public enum RoleRunSettle {

    public enum Outcome: String, Sendable { case succeeded, failed, timedOut, cancelled, interrupted }

    /// The words of an error a run left: a clear or a run that ends well takes them away.
    public static let prefix = "its last run "

    // theirs: server/src/services/heartbeat/agent-status.ts#settledStatus at dadbc495
    public static func work(_ outcome: Outcome, keepIdleOnFailure: Bool = false) -> RoleLifecycle.Work {
        switch outcome {
        case .failed: return keepIdleOnFailure ? .idle : .error
        case .timedOut: return .error
        case .succeeded, .cancelled, .interrupted: return .idle
        }
    }

    /// The outcome of a run's end, by its result and how it ended.
    public static func outcome(passed: Bool, cancelled: Bool, interrupted: Bool, code: RunErrorClass?) -> Outcome {
        if cancelled { return .cancelled }
        if interrupted { return .interrupted }
        if passed { return .succeeded }
        return code == .timeout || code == .inactivity ? .timedOut : .failed
    }

    // theirs: server/src/services/heartbeat/run-completion.ts (keepIdleOnFailure: provider_quota) at dadbc495
    public static func keepsIdle(_ code: RunErrorClass?) -> Bool { code?.family == .providerQuota }

    /// Fixed words: the class of the failure, never the provider's.
    public static func words(_ outcome: Outcome, code: RunErrorClass?) -> String {
        outcome == .timedOut ? prefix + "ran out of time (\(code?.rawValue ?? "timeout"))" : prefix + "failed (\(code?.rawValue ?? "unclassified"))"
    }

    // theirs: server/src/services/heartbeat/agent-status.ts#finalizeAgentStatus at dadbc495
    /// The role as its run's end leaves it, or nil when nothing changes. A role that is not
    /// ready (paused, ending, being prepared) is not settled by a run.
    public static func settled(_ standing: RoleStanding, _ outcome: Outcome, code: RunErrorClass?, now: Date) -> RoleStanding? {
        guard standing.state == .ready else { return nil }
        var out = standing
        out.work = work(outcome, keepIdleOnFailure: keepsIdle(code))
        if out.work == .error { out.error = words(outcome, code: code) }
        else if standing.work == .error || standing.error?.hasPrefix(prefix) == true { out.error = nil }
        guard out.work != standing.work || out.error != standing.error else { return nil }
        out.updatedAt = now
        return out
    }
}
