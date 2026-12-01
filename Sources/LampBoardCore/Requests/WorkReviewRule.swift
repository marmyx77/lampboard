// Ported from Paperclip (github.com/paperclipai/paperclip), server/src/services/issue-review-policy.ts
// and the review verdict part of issue-thread-interactions.ts at dadbc495. MIT, Copyright (c) 2025
// Paperclip AI. Changed: a role for an agent, the person for a user; who handed the work over is
// written when it is, not read back from an activity log; an agent may only tighten the rule.
// See Ported/PAPERCLIP.md.
import Foundation

/// Who may give the verdict on a piece of work in review (A-I27): its own rule, re-read at every
/// verb that gives one. The same three words as a request's (`ResolverPolicy`).
public enum WorkReviewRule {

    /// The rule of one piece of work, and who handed it over to be looked at.
    public struct Standing: Sendable, Equatable {
        public var policy: ResolverPolicy
        /// `<project>/<role>` of the run that handed it over; nil when nobody knows.
        public var requester: String?

        public init(policy: ResolverPolicy = .anyone, requester: String? = nil) {
            self.policy = policy
            self.requester = requester
        }
    }

    /// Who gives a verdict.
    public enum Who: Sendable, Equatable {
        case person
        /// `<project>/<role>`.
        case agent(String)
    }

    /// The code a refusal ends with, as Paperclip's.
    public static let code = "review_policy_denied"

    // theirs: server/src/services/issue-review-policy.ts#assertIssueReviewVerdictActorAllowed at dadbc495
    /// Why this one may not give the verdict, or nil when it may.
    public static func refusal(_ who: Who, _ standing: Standing) -> String? {
        switch standing.policy {
        case .anyone: return nil
        case .humanOnly:
            if who == .person { return nil }
            return "Only the person approves or refuses this review; an agent does not give the verdict. Ask the person to give it on their app."
        case .notCreator:
            guard let requester = standing.requester else {
                return "Somebody other than who handed this over for review decides it, and it is not known who did. "
                    + "Hand it over again with lampd work review, so that it is written who did, and let somebody else give the verdict."
            }
            guard case .agent(let id) = who, id == requester else { return nil }
            return "Who handed this over for review does not also approve or refuse it: somebody else gives the verdict."
        }
    }

    // theirs: server/src/services/issue-review-policy.ts#isIssueReviewVerdictInteraction at dadbc495
    /// A request is a verdict on the work it was asked from when the one that handed the work over
    /// asked it, while the work is in review. With nobody known to have handed it over, it is none.
    /// - Parameter creator: `<project>/<role>` of who asked the request.
    public static func isVerdict(creator: String?, inReview: Bool, _ standing: Standing) -> Bool {
        guard inReview, let requester = standing.requester, let creator else { return false }
        return creator == requester
    }

    // theirs: server/src/services/issue-thread-interaction-resolution.ts#reviewRestrictionExcludesActor at dadbc495
    /// What the rule adds to a review request's own: it may only narrow who answers.
    public static func restriction(_ standing: Standing) -> ResolverPolicy.Restriction? {
        guard standing.policy != .anyone else { return nil }
        return ResolverPolicy.Restriction(standing.policy, excluded: standing.requester.map { .agent($0) } ?? .unknown, isReview: true)
    }

    /// Why the rule may not be changed so by this one, or nil: the person says anything, an agent
    /// only makes it stricter, and never while it is the one the rule keeps out.
    // theirs: server/src/__tests__/issue-stalled-review-decision-routes.test.ts › stalled review decision routes › does not let an excluded actor relax an existing review policy in a separate patch
    public static func changeRefusal(from: Standing, to next: ResolverPolicy, _ who: Who) -> String? {
        if who == .person || next.rank >= from.policy.rank { return nil }
        return "The review rule is \(from.policy.rawValue): only the person makes it looser. \(refusal(who, from) ?? "")".trimmed
    }

    /// The custom target key of a review card: accepted, and no other is waiting, the work is done.
    public static let cardKey = "completion_review"
}
