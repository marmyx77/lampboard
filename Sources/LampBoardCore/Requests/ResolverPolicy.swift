// Ported from Paperclip (github.com/paperclipai/paperclip), server/src/services/
// issue-thread-interaction-resolution.ts and `resolveInteractionPolicy` of
// issue-thread-interactions.ts at dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: a role
// for an agent, the person for a user; every kind is the person's until it asks otherwise and the
// project lets it. See Ported/PAPERCLIP.md.
import Foundation

/// Who may answer a request (A-I20): a rule, and nothing that answers. No road lets an agent
/// answer by it yet; only the person answers.
public enum ResolverPolicy: String, Codable, Sendable, CaseIterable {
    case anyone
    case notCreator = "not_creator"
    case humanOnly = "human_only"

    public var rank: Int { ResolverPolicy.allCases.firstIndex(of: self) ?? 2 }

    // MARK: asked, and held

    public enum Provenance: String, Codable, Sendable { case explicit, inherited }
    public enum Source: String, Codable, Sendable {
        case requested
        case cap
        case governed
    }

    /// Kept as it was when the request was made: a cap that changes after it changes nothing of it.
    public struct Snapshot: Codable, Sendable, Equatable {
        public var requested: ResolverPolicy
        public var effective: ResolverPolicy
        public var provenance: Provenance
        public var source: Source

        public init(requested: ResolverPolicy, effective: ResolverPolicy, provenance: Provenance = .explicit, source: Source = .requested) {
            self.requested = requested
            self.effective = effective
            self.provenance = provenance
            self.source = source
        }
    }

    // theirs: server/src/services/issue-thread-interactions.ts#resolveInteractionPolicy at dadbc495
    /// - Parameters:
    ///   - standard: what a kind is when nobody asks; the person's, where the project says nothing.
    ///   - cap: the project's; it narrows and never widens.
    ///   - governed: what it lets be done needs its own leave: the person's, whatever is asked.
    public static func snapshot(requested: ResolverPolicy?, standard: ResolverPolicy? = nil, cap: ResolverPolicy? = nil, governed: Bool = false) -> Snapshot {
        let asked = requested ?? standard ?? .humanOnly
        var out = Snapshot(requested: asked, effective: asked, provenance: requested == nil ? .inherited : .explicit)
        if governed {
            (out.effective, out.source) = (.humanOnly, .governed)
        } else if let cap, cap.rank > asked.rank {
            (out.effective, out.source) = (cap, .cap)
        }
        return out
    }

    // MARK: who answers

    public enum Actor: Sendable, Equatable {
        case person(String)
        /// - relayed: the person whose own word it carries, verified; it makes no agent a person.
        case agent(String?, run: String?, relayed: String? = nil)
        case system
    }

    /// What was asked, as far as who may answer it.
    public struct Asked: Sendable, Equatable {
        public var agent: String?
        public var person: String?
        public var run: String?
        public var toAgent: String?
        public var toPerson: String?
        public var policy: Snapshot

        public init(agent: String? = nil, person: String? = nil, run: String? = nil, toAgent: String? = nil, toPerson: String? = nil, policy: Snapshot) {
            self.agent = agent
            self.person = person
            self.run = run
            self.toAgent = toAgent
            self.toPerson = toPerson
            self.policy = policy
        }
    }

    /// A rule of what it is bound to, a review: it may only narrow.
    public struct Restriction: Sendable, Equatable {
        public enum Excluded: Sendable, Equatable {
            case nobody
            /// Somebody is excluded, and it is not known who: nobody passes.
            case unknown
            case agent(String), person(String)
        }
        public var policy: ResolverPolicy
        public var excluded: Excluded
        public var isReview: Bool

        public init(_ policy: ResolverPolicy, excluded: Excluded = .nobody, isReview: Bool = false) {
            self.policy = policy
            self.excluded = excluded
            self.isReview = isReview
        }
    }

    public enum Denial: String, Sendable, CaseIterable {
        case notFound = "interaction_not_found"
        case runNeeded = "interaction_run_attribution_required"
        case scope = "interaction_scope_denied"
        case humanOnly = "interaction_human_only"
        case creator = "interaction_creator_excluded"
        case addressee = "interaction_addressee_mismatch"
        case staleTarget = "interaction_stale_target"
        case superseded = "interaction_superseded"
        case resolved = "interaction_already_resolved"
        case closed = "interaction_issue_closed"
        case governed = "interaction_governed_action_denied"
        case review = "review_policy_denied"
        case owner = "interaction_conversation_owner_required"
    }

    public enum Reason: String, Sendable { case anyone = "allow_anyone", addressee = "allow_addressee", human = "allow_human", system = "allow_system", override = "allow_human_override", relayed = "allow_relayed_human" }

    public enum Verdict: Sendable, Equatable {
        case allowed(ResolverPolicy, Reason)
        case denied(ResolverPolicy, Denial, String)

        public var isAllowed: Bool { if case .allowed = self { return true }; return false }
        public var denial: Denial? { if case .denied(_, let code, _) = self { return code }; return nil }
        public var words: String? { if case .denied(_, _, let words) = self { return words }; return nil }
        public var policy: ResolverPolicy {
            switch self {
            case .allowed(let policy, _), .denied(let policy, _, _): return policy
            }
        }
    }

    // theirs: server/src/services/issue-thread-interaction-resolution.ts#evaluateIssueThreadInteractionResolverAudience at dadbc495
    /// Of the person and not of who asked are two rules, not one scale: both may hold.
    public static func evaluate(_ actor: Actor, _ asked: Asked, restriction: Restriction? = nil, governed: Bool = false) -> Verdict {
        let notCreator = asked.policy.effective == .notCreator || restriction?.policy == .notCreator
        let human = governed || asked.policy.effective == .humanOnly || restriction?.policy == .humanOnly
        let policy: ResolverPolicy = human ? .humanOnly : notCreator ? .notCreator : .anyone
        func no(_ code: Denial, _ words: String) -> Verdict { .denied(policy, code, words) }
        switch actor {
        case .system: return .allowed(policy, .system)
        case .person(let id):
            if let to = asked.toPerson, to != id { return no(.addressee, "Only the one it is addressed to answers it.") }
            if notCreator, asked.person == id { return no(.creator, "It needs somebody other than who asked it.") }
            if let words = excluded(restriction, .person(id)) { return no(.review, words) }
            return .allowed(policy, asked.toPerson != nil ? .addressee : asked.toAgent != nil ? .override : .human)
        case .agent(let id, let run, let relayed):
            guard let id, let run, !run.trimmed.isEmpty else { return no(.runNeeded, "An agent answers from a run of its own, which is written beside the answer.") }
            if governed { return no(.governed, "What it lets be done needs its own leave: the person's.") }
            if human {
                if isRelayed(asked, id, relayed, restriction) { return .allowed(policy, .relayed) }
                guard let to = asked.toPerson else { return no(.humanOnly, "Only the person answers it.") }
                return no(.humanOnly, addressed(nil, notThem: relayed.map { $0 != to } ?? false))
            }
            if asked.toPerson != nil { return no(.addressee, "It is addressed to the person.") }
            if let to = asked.toAgent, to != id { return no(.addressee, "Only \(to), or the person, answers it.") }
            if notCreator, asked.agent == id || (asked.run != nil && asked.run == run) { return no(.creator, "It needs somebody other than who asked it, or than the run that did.") }
            if let words = excluded(restriction, .agent(id)) { return no(.review, words) }
            return .allowed(policy, asked.toAgent != nil ? .addressee : .anyone)
        }
    }

    // theirs: server/src/services/issue-thread-interaction-resolution.ts#relayedHumanDecisionAllowed at dadbc495
    /// The agent's own request, which it asked the person itself: not one a cap made theirs.
    private static func isRelayed(_ asked: Asked, _ id: String, _ relayed: String?, _ restriction: Restriction?) -> Bool {
        guard let relayed, asked.policy.effective == .humanOnly, asked.agent == id, restriction == nil else { return false }
        return asked.policy.provenance == .explicit && asked.policy.source == .requested && (asked.toPerson ?? relayed) == relayed
    }

    // theirs: server/src/services/issue-thread-interaction-resolution.ts#reviewRestrictionExcludesActor at dadbc495
    private static func excluded(_ restriction: Restriction?, _ who: Restriction.Excluded) -> String? {
        guard let restriction, restriction.policy == .notCreator, restriction.isReview else { return nil }
        if restriction.excluded == .unknown { return "Somebody other than who sent this for review decides it, and it is not known who did." }
        return restriction.excluded == who ? "Who sent this for review does not also approve or refuse it: somebody else gives the verdict." : nil
    }

    // theirs: server/src/services/issue-thread-interaction-resolution.ts#addressedHumanOnlyDenialMessage at dadbc495
    public static func addressed(_ name: String?, notThem: Bool) -> String {
        let who = name?.trimmed.nilIfEmpty
        let words = "Only the person answers it, and it is addressed to \(who ?? "one person, its addressee"). Only \(who ?? "the addressee") answers it; no agent does for them."
        return notThem ? words + " Who asks now is not that one, and their word is not the answer: say it waits on \(who ?? "the addressee"), and do not ask them to answer it." : words
    }
}
