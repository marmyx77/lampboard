// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/services/native-runtime/provider-limit-resume.ts `planProviderLimitResume`,
// `providerLimitNextAction`, `requestProviderLimitResumeRetry`, `NOT_RETRIED`. MIT,
// Copyright (c) 2025 Paperclip AI. Changed: a pure decision over facts; whose authority a
// resume has is whether the role, or the task, is still there to go on. See
// Ported/PAPERCLIP.md.
import Foundation

/// Whether work that a limit stopped goes on by itself when it resets (E-L4).
public enum LimitResume {

    // theirs: server/src/services/native-runtime/provider-limit-resume.ts#PROVIDER_LIMIT_RESUME_MAX_WAIT_MS at dadbc495
    public static let maxWait: TimeInterval = 8 * 24 * 3600
    public static let staleAfter: TimeInterval = 24 * 3600
    public static let maxInARow = 3

    /// Why it does not, each in words that take the place of the promise.
    // theirs: server/src/services/native-runtime/provider-limit-resume.ts#NOT_RETRIED at dadbc495
    public enum Not: String, Sendable, CaseIterable {
        case sourceRunMismatch = "source_run_mismatch"
        case resetUnknown = "reset_unknown"
        case taskChanged = "task_changed"
        case nobodysWork = "no_accountable_user"
        case budgetUsed = "automatic_retry_budget_used"
        case stale = "retry_stale"
        case refused = "retry_refused"
        case resetStale = "reset_stale"
        case beyondWait = "reset_beyond_wait"

        public var words: String {
            switch self {
            case .sourceRunMismatch: return "the run that met the limit is no longer the one that failed on it"
            case .resetUnknown: return "the provider's reset could not be read"
            case .taskChanged: return "the task changed meanwhile"
            case .nobodysWork: return "the role it was for is no more"
            case .budgetUsed: return "three resumes in a row did not bring it back"
            case .stale: return "a newer run of it exists"
            case .refused: return "it may not start now"
            case .resetStale: return "the reset passed more than a day ago"
            case .beyondWait: return "the reset is further off than eight days"
            }
        }
    }

    public struct Facts: Equatable, Sendable {
        /// The run ended on a limit, and nothing of it is going.
        public var endedOnLimit = true
        public var resetsAt: Date?
        public var observedAt: Date
        public var taskStands = true
        public var ownerStands = true
        /// Resumes of this kind since the last run that went well.
        public var resumes = 0
        public var newerRun = false
        public var refusal: String?
        public init(resetsAt: Date?, observedAt: Date) { self.resetsAt = resetsAt; self.observedAt = observedAt }
    }

    public enum Verdict: Equatable, Sendable {
        case resume
        case wait(until: Date)
        case no(Not)
    }

    // theirs: server/src/services/native-runtime/provider-limit-resume.ts#requestProviderLimitResumeRetry at dadbc495
    public static func decide(_ f: Facts, now: Date) -> Verdict {
        guard f.endedOnLimit else { return .no(.sourceRunMismatch) }
        guard let reset = f.resetsAt, reset > f.observedAt else { return .no(.resetUnknown) }
        guard reset.timeIntervalSince(f.observedAt) <= maxWait else { return .no(.beyondWait) }
        if reset > now { return .wait(until: reset) }
        if now.timeIntervalSince(reset) > staleAfter { return .no(.resetStale) }
        guard f.taskStands else { return .no(.taskChanged) }
        guard f.ownerStands else { return .no(.nobodysWork) }
        guard f.resumes < maxInARow else { return .no(.budgetUsed) }
        if f.newerRun { return .no(.stale) }
        if f.refusal != nil { return .no(.refused) }
        return .resume
    }

    /// What the person reads of a limit: what happens, and what they may do sooner.
    // theirs: server/src/services/native-runtime/provider-limit-resume.ts#providerLimitNextAction at dadbc495
    public static func nextAction(resetsAt: Date?, estimated: Bool, automatic: Bool) -> String {
        guard let resetsAt else { return "Nobody said when it resets. Once the account has room again, start the work again" }
        let at = ISO8601DateFormatter().string(from: resetsAt)
        let head = estimated ? "Nobody said when it resets; \(at) is an estimate, an hour on" : "It resets at \(at)"
        return automatic ? "\(head). The work goes on by itself then; you may start it sooner"
            : "\(head). Start the work again after that, or sooner if there is room"
    }
}
