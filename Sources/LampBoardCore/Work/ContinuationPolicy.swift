// Ported from Paperclip (github.com/paperclipai/paperclip), server/src/routes/issues.ts
// at dadbc495, `queueResolvedInteractionContinuationWakeup`; server/src/services/
// decision-wakeup.ts and decision-continuations.ts. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a verdict with what the next turn is told, over LampBoard's request; no chat
// publications, no native review. See Ported/PAPERCLIP.md.
import Foundation

/// Whether a request that was settled wakes the role that made it, and with what
/// (A-I23, A-D10).
public enum ContinuationPolicy {

    public struct Settled: Equatable, Sendable {
        public var id: String
        public var kind: Engine.RequestKind
        public var state: RequestState
        public var policy: Engine.Continuation
        /// A confirmation of a plan: its rejection asks for changes.
        public var isPlan: Bool
        /// Why the person said no, in their words.
        public var reason: String?
        /// The options they chose, the items newly resolved.
        public var selected: [String]
        public var newlyResolved: [String]
        /// The item's last road to a review went with it.
        public var reviewPathLost: Bool
        /// The role that asked has work to go back to.
        public var hasAssignee: Bool
        public init(id: String, kind: Engine.RequestKind, state: RequestState, policy: Engine.Continuation, isPlan: Bool = false, reason: String? = nil,
                    selected: [String] = [], newlyResolved: [String] = [], reviewPathLost: Bool = false, hasAssignee: Bool = true) {
            self.id = id; self.kind = kind; self.state = state; self.policy = policy; self.isPlan = isPlan; self.reason = reason
            self.selected = selected; self.newlyResolved = newlyResolved; self.reviewPathLost = reviewPathLost; self.hasAssignee = hasAssignee
        }
    }

    public struct Wake: Equatable, Sendable {
        public var key: String
        /// What the next turn is told.
        public var message: String
        /// Said only when the wake is for that alone.
        public var reviewPathLost: Bool
    }

    /// Nil when nobody is woken.
    // theirs: server/src/routes/issues.ts#queueResolvedInteractionContinuationWakeup at dadbc495
    public static func after(_ s: Settled) -> Wake? {
        guard s.hasAssignee, s.state != .pending else { return nil }
        let allowed = s.policy == .wakeAssignee || (s.policy == .wakeAssigneeOnAccept && (s.state == .accepted || s.state == .answered))
        // «Request changes» is nothing until its author has the changes.
        let planNeedsRevision = s.state == .rejected && s.kind == .requestConfirmation && s.isPlan
        guard allowed || planNeedsRevision || s.reviewPathLost else { return nil }
        if s.state == .expired && !s.reviewPathLost { return nil }
        let lost = s.reviewPathLost && !allowed && !planNeedsRevision
        return Wake(key: WakeKey.interaction(s.id, status: s.state.rawValue), message: words(s, lost: lost), reviewPathLost: lost)
    }

    static func words(_ s: Settled, lost: Bool) -> String {
        var lines = ["\(s.id) was \(s.state.rawValue)."]
        if let reason = s.reason?.trimmed, !reason.isEmpty { lines.append(s.state == .rejected ? "Why: \(reason)" : reason) }
        if !s.selected.isEmpty { lines.append("Chosen: \(s.selected.joined(separator: ", "))") }
        if !s.newlyResolved.isEmpty { lines.append("Newly resolved: \(s.newlyResolved.joined(separator: ", "))") }
        if s.state == .rejected && s.isPlan { lines.append("Revise the plan and ask again.") }
        if lost { lines.append("Nothing else will look at this review: ask for another, or say what it waits for.") }
        return lines.joined(separator: "\n")
    }

    /// A decision's own continuation: `decision_<outcome>`, with the item and the
    /// decision. Nothing is asked of an engine that does not run.
    public enum Outcome: String, Sendable, CaseIterable { case decided, expired, cancelled }

    // theirs: server/src/services/decision-wakeup.ts#createDecisionWakeOriginAgent at dadbc495
    public static func decision(_ id: String, item: String, outcome: Outcome, engineOn: Bool) -> (key: String, reason: WakeReason, payload: Engine.JSON)? {
        guard engineOn else { return nil }
        return (WakeKey.decision(id, outcome: outcome.rawValue), .decisionResolved,
                .object(["item": .string(item), "decision": .string(id), "outcome": .string("decision_\(outcome.rawValue)")]))
    }
}
