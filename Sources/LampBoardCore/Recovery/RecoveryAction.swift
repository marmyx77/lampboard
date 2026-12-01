// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495:
// server/src/services/recovery/service.ts `classifyContinuationFailure` and its two lists,
// `upsertSourceScopedStrandedRecoveryAction`; server/src/services/issue-recovery-actions.ts
// (one active record per cause and fingerprint); server/src/services/recovery/
// stranded-notice.ts `buildStrandedRecoveryEscalationNotice`, `withoutRetryInstruction`.
// MIT, Copyright (c) 2025 Paperclip AI. Changed: LampBoard's own error classes; a card in
// the person's Inbox in place of a comment on an issue; no environment provider, plugin or
// remote workspace. See Ported/PAPERCLIP.md.
import Foundation

/// What lampd does about a piece of work that went wrong (E-R21): one record for an item,
/// a cause and what it depends on, with whose move it is and the next thing to do.
public struct RecoveryAction: Codable, Sendable, Equatable {

    public enum Cause: String, Codable, Sendable, CaseIterable {
        /// Assigned, and nothing runs it or will.
        case stranded = "stranded_assigned_issue"
        /// Its continuation failed as well.
        case continuationFailed = "continuation_failed"
        case processLost = "process_lost"
        case configuration = "configuration_incomplete"
        case signIn = "sign_in"
        case providerQuota = "provider_quota"
        case reviewRecovery = "execution_review_participant_recovery"
        /// Nobody can say whether its process is there.
        case ownerUnprovable = "ownership_owner_unprovable"
        case queueStalled = "queued_run_stalled"
        case livenessExhausted = "run_liveness_exhausted"
        case wordMissing = "missing_word"
        case dispositionMissing = "successful_run_missing_state"
        case waitWithoutTarget = "deliberate_wait_without_target"

        /// Whose move a cause is, when it is the person's.
        // theirs: server/src/services/recovery/assigned-work-invariant.ts#WAITING_RECOVERY_CAUSES at dadbc495
        public var personWait: AssignedWork.Wait? {
            switch self {
            case .configuration, .signIn: return .credential
            case .ownerUnprovable: return .confirmation
            default: return nil
            }
        }
    }

    public enum State: String, Codable, Sendable { case active, escalated, resolved, cancelled
        public var isOpen: Bool { self == .active || self == .escalated }
    }
    public enum Outcome: String, Codable, Sendable { case restored, delegated, falsePositive = "false_positive", blocked, escalated, cancelled }
    public enum Owner: Codable, Sendable, Equatable { case person, lampd, role(String)
        public var word: String { switch self { case .person: return "person"; case .lampd: return "lampd"; case .role(let r): return "role:" + r } }
        public init(word: String) { self = word == "person" ? .person : word.hasPrefix("role:") ? .role(String(word.dropFirst(5))) : .lampd }
    }

    public var id: String
    public var project: String
    /// The Registro's item, or the execution where there is none.
    public var item: String
    public var role: String?
    public var cause: Cause
    /// What the cause depends on: another one is another record.
    public var fingerprint: String
    public var owner: Owner
    public var nextAction: String
    public var state: State
    public var outcome: Outcome?
    public var attempts: Int
    public var maxAttempts: Int
    public var run: String?
    public var resumeAt: Date?
    public var offersRetry: Bool
    public var card: String?
    public var note: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: String, project: String, item: String, role: String?, cause: Cause, fingerprint: String, owner: Owner, nextAction: String, state: State = .active,
                attempts: Int = 1, maxAttempts: Int, run: String? = nil, resumeAt: Date? = nil, offersRetry: Bool = false, at: Date) {
        self.id = id; self.project = project; self.item = item; self.role = role; self.cause = cause; self.fingerprint = fingerprint
        self.owner = owner; self.nextAction = nextAction; self.state = state; self.attempts = attempts; self.maxAttempts = maxAttempts
        self.run = run; self.resumeAt = resumeAt; self.offersRetry = offersRetry; createdAt = at; updatedAt = at
    }

    /// The same thing said again: the record there is, with what is new of it. One that the
    /// automatic tries are spent of takes no more of them.
    // theirs: server/src/services/issue-recovery-actions.ts#issueRecoveryActionService at dadbc495
    public func folding(_ next: RecoveryAction) -> RecoveryAction {
        var out = self
        // Seen again over the same run is no new try.
        if next.run != run { out.attempts = min(attempts + 1, maxAttempts) }
        out.run = next.run ?? run
        out.resumeAt = next.resumeAt
        out.updatedAt = next.updatedAt
        // Who was made its owner keeps it.
        if state == .active, owner == .lampd || next.owner == .person { out.owner = next.owner; out.nextAction = next.nextAction; out.offersRetry = next.offersRetry }
        return out
    }

    public var isSpent: Bool { attempts >= maxAttempts }
}

/// How a run that did not end well is continued (E-R20).
public enum ContinuationClass: Equatable, Sendable {
    case transient, never, deliberateWait, plain

    public static let transientAttempts = 3
    public static let transientBase: TimeInterval = 60
    public static let plainAttempts = 1

    public var attempts: Int {
        switch self {
        case .transient: return Self.transientAttempts
        case .never: return 0
        case .deliberateWait: return DispositionRepair.attempts
        case .plain: return Self.plainAttempts
        }
    }
    public var base: TimeInterval { self == .transient || self == .deliberateWait ? Self.transientBase : 0 }

    public static let waitingOnReview = "issue_continuation_waiting_on_review"

    /// Nothing is gained by trying it again: it wants a hand, or it never ran for a reason that stands.
    // theirs: server/src/services/recovery/service.ts#NON_RETRYABLE_CONTINUATION_ERROR_CODES at dadbc495
    static let neverCodes: Set<String> = ["queued_run_claim_rejected", "role_ended", "cap", "budget", "stopped_before_start", "nothing_to_do", "workspace_validation_failed"]
    // theirs: server/src/services/recovery/service.ts#TRANSIENT_INFRA_CONTINUATION_ERROR_CODES at dadbc495
    static let transientCodes: Set<String> = ["process_lost", "never_started", "launch_failed", RunCancellation.shutdownCode]

    // theirs: server/src/services/recovery/service.ts#classifyContinuationFailure at dadbc495
    /// - Parameter category: what another adapter said, where there is no class.
    public static func of(_ code: String?, category: TaskFailure.Category? = nil) -> ContinuationClass {
        guard let code else {
            switch category {
            case .transient, .quotaExhausted: return .transient
            case .loginRequired, .modelNotFound, .refusal, .imageProcessing: return .never
            default: return .plain
            }
        }
        if code == waitingOnReview { return .deliberateWait }
        if neverCodes.contains(code) { return .never }
        if transientCodes.contains(code) { return .transient }
        guard let known = RunErrorClass(rawValue: code) else { return .plain }
        switch known {
        case .loginRequired, .accountAction, .quotaAction, .modelQuota, .networkAction, .modelNotFound, .maxBudget, .refusal, .denied, .imageProcessing,
             .invalidRequest, .configuration, .overBudget: return .never
        case .busy, .connection, .quota, .timeout, .inactivity, .killed, .couldNotStart: return .transient
        default: return .plain
        }
    }
}

/// What the person reads of it, by cause: what happened and the next thing to do, in words
/// and with no code.
public enum RecoveryNotice {

    public struct Seed: Equatable, Sendable {
        public var title: String
        public var body: String
        public var next: String
    }

    public static let retry = "Press Retry to start it again."

    // theirs: server/src/services/recovery/stranded-notice.ts#buildStrandedRecoveryEscalationNotice at dadbc495
    public static func seed(_ cause: RecoveryAction.Cause, title item: String, role: String?, attempts: Int = 1, why: String? = nil) -> Seed {
        let who = role ?? "Its task"
        let tries = attempts > 1 ? " after \(attempts) tries" : ""
        let detail = why.map { " " + sentence($0) } ?? ""
        switch cause {
        case .stranded:
            return Seed(title: "\(item) could not continue", body: "Nothing is running it, and nothing will start it\(tries).\(detail)", next: retry)
        case .continuationFailed:
            return Seed(title: "\(item) could not continue", body: "lampd tried to continue it, and it still could not go on\(tries).\(detail)", next: retry)
        case .processLost:
            return Seed(title: "\(item) was cut short", body: "\(who)'s process ended and said nothing\(tries). What it did before that may be done in part.\(detail)", next: retry)
        case .configuration:
            return Seed(title: "\(item) cannot start: something is not set", body: "\(who) did not start.\(detail)", next: "Set what is missing, then start it again.")
        case .signIn:
            return Seed(title: "\(item) waits for a sign-in", body: "\(who) is not signed in.\(detail)", next: "Sign in, then start it again.")
        case .providerQuota:
            return Seed(title: "\(item): usage limit reached", body: "\(who)'s account is at its limit.\(detail)", next: "Nothing to do before it opens again.")
        case .reviewRecovery:
            return Seed(title: "\(item): its review stalled", body: "The reviewer did not finish the review, even after being asked again.\(detail)", next: "Choose a reviewer, or press Retry to ask the same one again.")
        case .ownerUnprovable:
            return Seed(title: "Was \(item) still working?", body: "Nothing on this machine can say whether the process of its last run is still there.\(detail)",
                        next: "Look; if it is not, confirm that it has stopped, and the work goes on.")
        case .queueStalled:
            return Seed(title: "\(item) keeps being passed over", body: "It has waited over an hour to start, while \(who) started other work.\(detail)", next: "Start it now, or leave it in line.")
        case .livenessExhausted:
            return Seed(title: "\(item): no progress", body: "\(who) ended \(attempts) times without concrete progress.\(detail)", next: "Say more of the task, mark it blocked, or give it a concrete next step.")
        case .wordMissing:
            return Seed(title: "\(item): no word of what was done", body: "\(who) was asked once more for a word and left none.\(detail)", next: "Look at its run, or ask it again.")
        case .dispositionMissing:
            return Seed(title: "\(item) was left open", body: "\(who) ended well and did not say where it stands, though it was asked\(tries).\(detail)", next: "Close it, send it to review, or say what it waits for.")
        case .waitWithoutTarget:
            return Seed(title: "\(item) waits for nobody", body: "\(who) said it waits for a review, and there is nobody to review it\(tries).\(detail)", next: "Choose a reviewer, or say what it waits for.")
        }
    }

    /// A card that offers no Retry does not speak of one.
    // theirs: server/src/services/recovery/stranded-notice.ts#withoutRetryInstruction at dadbc495
    public static func withoutRetry(_ text: String) -> String {
        sentences(text).filter { $0.range(of: #"\bretry\b"#, options: [.regularExpression, .caseInsensitive]) == nil }.joined(separator: " ")
    }

    static func sentences(_ text: String) -> [String] {
        var out: [String] = [], current = ""
        for (i, c) in text.enumerated() {
            if c == " ", let last = current.last, ".!?".contains(last) { out.append(current); current = ""; continue }
            current.append(c)
            _ = i
        }
        if !current.isEmpty { out.append(current) }
        return out
    }

    /// One sentence: its first line, with a full stop.
    static func sentence(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces) ?? ""
        let cut = line.count > 300 ? String(line.prefix(299)) + "…" : line
        return cut.isEmpty || ".!?…".contains(cut.last!) ? cut : cut + "."
    }
}
