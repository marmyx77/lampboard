// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/modules/wake-queue/domain/policy.ts at dadbc495: `decidePreDrain`,
// `decideQueuedCommentAction`, `decideWakeOutcome`, `decideReleaseRecovery`,
// `deriveImmediateRecoveryContextLabels`. MIT, Copyright (c) 2025 Paperclip AI. Changed:
// Swift values; the facts keep their names. See Ported/PAPERCLIP.md.
import Foundation

/// What a run's end does with what waited behind it (E-W11, E-W12). Pure. Nothing it
/// queues starts while retries are off.
public enum ReleasePolicy {

    public enum Notice: String, Sendable, CaseIterable {
        case workspaceValidation = "workspace_validation"
        case configurationIncomplete = "configuration_incomplete"
        case reviewParticipant = "execution_review_participant"
        case immediatePath = "immediate_execution_path"
    }

    // MARK: before the drain

    public struct PreDrain: Sendable, Equatable {
        public var itemPresent = true
        public var runHoldsIt = true
        public var workspaceFailed = false
        public var configurationFailed = false
        public var status: WorkState = .inProgress
        public var hasPerson = false
        public var sameRole = true
        public var needsReconciliation = false
        public var stopAcknowledged = false
        public init() {}
    }
    public enum PreDrainVerdict: Equatable, Sendable { case released, blocked(Notice), proceed }

    // theirs: server/src/modules/wake-queue/domain/policy.ts#decidePreDrain at dadbc495
    public static func preDrain(_ f: PreDrain) -> PreDrainVerdict {
        if !f.itemPresent || !f.runHoldsIt { return .released }
        if f.workspaceFailed || f.configurationFailed, f.status == .todo || f.status == .inProgress, !f.hasPerson, f.sameRole {
            return .blocked(f.configurationFailed ? .configurationIncomplete : .workspaceValidation)
        }
        if f.needsReconciliation || f.stopAcknowledged { return .released }
        return .proceed
    }

    // MARK: one waiting wake

    public struct Words: Sendable, Equatable {
        public var hasIds = false
        public var liveOthers = 0
        public var differ = false
        public var ownOnly = false
        public var independent = false
        public init() {}
    }
    public enum WordsVerdict: Equatable, Sendable { case cancelEmpty(selfAuthored: Bool), normalize, proceed }

    /// The words a wake carries, against those that are still there.
    // theirs: server/src/modules/wake-queue/domain/policy.ts#decideQueuedCommentAction at dadbc495
    public static func words(_ f: Words) -> WordsVerdict {
        if f.hasIds && f.liveOthers == 0 && !f.independent { return .cancelEmpty(selfAuthored: f.ownOnly) }
        return f.hasIds && f.differ ? .normalize : .proceed
    }

    public struct Agent: Sendable, Equatable {
        public var found = true
        public var invokable = true
        public var paused = false
        /// A hold covers the item, and whether this wake is one that survives it.
        public var held = false
        public var survivesHold = false
        public init() {}
    }
    public enum AgentVerdict: Equatable, Sendable { case notInvokable, deferPause, cancelHold, promote }

    // theirs: server/src/modules/wake-queue/domain/policy.ts#decideWakeOutcome at dadbc495
    public static func agent(_ f: Agent) -> AgentVerdict {
        if !f.found || (!f.invokable && !f.paused) { return .notInvokable }
        if f.held && !f.survivesHold { return .cancelHold }
        return f.paused ? .deferPause : .promote
    }

    // MARK: nothing was promoted

    public struct Recovery: Sendable, Equatable {
        public var suppressed = false
        public var reviewApplies = false
        public var reviewWasRecovery = false
        public var immediateApplies = false
        public var dispositionRepair = false
        public var explicitBlocker = false
        public var workspaceFailed = false
        public var configurationFailed = false
        public var alreadyFailed = false
        public var retryableBeforeWork = false
        public var needsExplicit = false
        public var hasPath = false
        public var hasMonitor = false
        public var held = false
        public var strandedOrigin = false
        public var rolePresent = true
        public var roleInvokable = true
        public init() {}
    }
    public enum RecoveryVerdict: Equatable, Sendable { case released, blockedInPlace, blocked(Notice), queueReview, queue }

    // theirs: server/src/modules/wake-queue/domain/policy.ts#decideReleaseRecovery at dadbc495
    public static func recovery(_ f: Recovery) -> RecoveryVerdict {
        if f.reviewApplies {
            if f.suppressed || f.hasPath || f.hasMonitor || f.held { return .released }
            if f.strandedOrigin { return .blockedInPlace }
            return !f.roleInvokable || !f.rolePresent || f.reviewWasRecovery ? .blocked(.reviewParticipant) : .queueReview
        }
        if f.dispositionRepair || !f.immediateApplies || f.suppressed || f.hasPath || f.hasMonitor || f.explicitBlocker || f.held { return .released }
        if f.strandedOrigin { return .blockedInPlace }
        if f.needsExplicit || !f.roleInvokable || !f.rolePresent || f.workspaceFailed || f.configurationFailed || (f.alreadyFailed && !f.retryableBeforeWork) {
            return .blocked(f.workspaceFailed ? .workspaceValidation : f.configurationFailed ? .configurationIncomplete : .immediatePath)
        }
        return f.alreadyFailed ? .released : .queue
    }

    /// Why the run that takes the item up again is woken.
    // theirs: server/src/modules/wake-queue/domain/policy.ts#deriveImmediateRecoveryContextLabels at dadbc495
    public static func recoveryReason(_ status: WorkState) -> WakeReason { status == .todo ? .assignmentRecovery : .continuationNeeded }
}
