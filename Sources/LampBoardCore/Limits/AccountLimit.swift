// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/services/native-runtime/native-startup-retry.ts `limitEvidence`,
// `agentProviderLimitCooldown`; server/src/services/provider-quota-reset.ts
// `isProviderQuotaActionRequired`; server/src/services/system-recovery-state.ts
// `PROVIDER_LIMIT_DEFAULT_COOLDOWN_MS`. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: over the runs of an account, whatever their role; a window said spent with no
// reset beside it is one that comes back, where theirs waits for a person; a limit that
// names a model is that model's. See Ported/PAPERCLIP.md.
import Foundation

/// What is known of an account's limit, from how its last runs ended (E-L1, E-L3).
/// Pure: the ends in, until when the account is out.
public enum AccountLimit {

    /// With no reset said (E-L3).
    // theirs: server/src/services/system-recovery-state.ts#PROVIDER_LIMIT_DEFAULT_COOLDOWN_MS at dadbc495
    public static let unknownReset: TimeInterval = 60 * 60
    /// Evidence older than this is none, and no limit holds longer without being looked at again.
    // theirs: server/src/services/native-runtime/native-startup-retry.ts#NATIVE_PROVIDER_LIMIT_WINDOW_MS at dadbc495
    public static let evidenceLife: TimeInterval = 24 * 3600
    /// From the reset to the first look, so that a clock a little ahead does not ask too soon.
    public static let afterReset: TimeInterval = 1

    /// A run of the account that ended.
    public struct End: Equatable, Sendable {
        public var run: String
        public var startedAt: Date
        public var endedAt: Date
        public var succeeded: Bool
        public var failure: TaskFailure?
        /// The model it ran, as its task says it; nil for the account's own.
        public var model: String?
        public init(run: String, startedAt: Date, endedAt: Date, succeeded: Bool, failure: TaskFailure? = nil, model: String? = nil) {
            self.run = run; self.startedAt = startedAt; self.endedAt = endedAt
            self.succeeded = succeeded; self.failure = failure; self.model = model
        }
    }

    public struct Limit: Equatable, Sendable {
        public var resetsAt: Date
        /// Nobody said when: an hour, and said so (E-L3).
        public var estimated: Bool
        /// The run whose end says it.
        public var run: String
        public var observedAt: Date
        /// Whose quota: a model's own, or the whole account's.
        public var model: String?
        public init(resetsAt: Date, estimated: Bool, run: String, observedAt: Date, model: String? = nil) {
            self.resetsAt = resetsAt; self.estimated = estimated; self.run = run; self.observedAt = observedAt; self.model = model
        }
    }

    /// What one failure says of the account.
    public enum Reading: Equatable, Sendable {
        case resets(Date, estimated: Bool)
        /// Credits, billing, a model nobody pays for: no wait brings it back.
        case needsPerson
        case nothing
    }

    // theirs: server/src/services/native-runtime/native-startup-retry.ts#limitEvidence at dadbc495
    // theirs: server/src/services/provider-quota-reset.ts#isProviderQuotaActionRequired at dadbc495
    public static func read(_ failure: TaskFailure, observedAt: Date) -> Reading {
        let spent = failure.code == .quota || failure.code == .quotaAction || failure.code == .modelQuota
            || (failure.code == nil && failure.category == .quotaExhausted)
        guard spent else { return .nothing }
        if let reset = failure.resetsAt { return .resets(reset, estimated: false) }
        if failure.code == .modelQuota { return .needsPerson }
        // A window comes back by itself, whether or not the words say when.
        let whose = RunFailure.spent(failure.detail)
        let window = whose.window && !whose.model || RunFailure.matches(windowSpent, failure.detail)
        guard window, !RunFailure.matches(RunFailure.credits, failure.detail) else { return .needsPerson }
        return .resets(observedAt.addingTimeInterval(unknownReset), estimated: true)
    }

    /// «5-hour limit reached», «session limit reached», «weekly limit reached».
    static let windowSpent = RunFailure.rx(#"\b(?:5[-\s]?hour|five[-\s]?hour|session|weekly|daily)\s+limit\s+(?:reached|exceeded)"#)

    /// The model a limit names, when the words name one and the run ran one.
    static func model(_ end: End) -> String? {
        guard let failure = end.failure, RunFailure.spent(failure.detail).model else { return nil }
        return end.model ?? "?"
    }

    /// Until when the account is out for a run of `model`; nil when it is not.
    /// - Parameters:
    ///   - ends: the account's, in any order.
    ///   - releasedAt: a later word than any end before it (E-L2): the person's, or a window read.
    // theirs: server/src/services/native-runtime/native-startup-retry.ts#agentProviderLimitCooldown at dadbc495
    public static func limit(_ ends: [End], model wanted: String?, releasedAt: Date? = nil, now: Date) -> Limit? {
        var latest: Limit?
        var works = false
        let recent = ends.filter { $0.startedAt >= now.addingTimeInterval(-evidenceLife) && $0.endedAt <= now && $0.endedAt > (releasedAt ?? .distantPast) }
            .sorted { ($0.endedAt, $0.run) > ($1.endedAt, $1.run) }
        for end in recent {
            if end.succeeded {
                // It was given work after this point. Work of another model proves the account, not this one's own limit.
                if wanted == nil || end.model == wanted { break }
                works = true
                continue
            }
            guard let failure = end.failure else { continue }
            // A model's own limit says nothing of another's.
            let scope = model(end)
            if scope == nil && works { continue }
            if let scope, scope != (wanted ?? "?") { continue }
            switch read(failure, observedAt: end.endedAt) {
            case .nothing: continue
            // A newer word of billing is above an older reset.
            case .needsPerson: return settle(latest, now)
            case .resets(let at, let estimated):
                if latest == nil || at > latest!.resetsAt {
                    latest = Limit(resetsAt: at, estimated: estimated, run: end.run, observedAt: end.endedAt, model: scope)
                }
            }
        }
        return settle(latest, now)
    }

    private static func settle(_ limit: Limit?, _ now: Date) -> Limit? {
        // It holds until a second after its reset: a clock a little ahead does not ask too soon.
        guard var limit, limit.resetsAt.addingTimeInterval(afterReset) > now else { return nil }
        limit.resetsAt = min(limit.resetsAt, now.addingTimeInterval(evidenceLife))
        return limit
    }

    /// Why work is held, and when it is looked at again.
    // theirs: server/src/services/heartbeat/provider-limit-wait.ts#createProviderLimitWait at dadbc495
    public static func words(_ limit: Limit) -> String {
        let at = ISO8601DateFormatter().string(from: limit.resetsAt)
        let whose = limit.model.map { $0 == "?" ? "the model's limit" : "\($0)'s limit" } ?? "the account's limit"
        return limit.estimated
            ? "\(whose) is spent and nobody said when it resets: looked at again at \(at), an estimate; it may still hold then"
            : "\(whose) is spent: it resets at \(at)"
    }
}
