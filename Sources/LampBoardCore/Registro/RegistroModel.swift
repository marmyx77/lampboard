import Foundation

/// The Registro (ADR-69): the one place for what waits on the person — a
/// question with its proposal and deadline, a step only they can take, a
/// problem that is a state and comes back on its own, what the agents decided,
/// delivered, or made ready to try. Append-only: an item is never edited, it
/// changes by events (`RegistroEvent`), and `RegistroFold` reads the events
/// into the items as they stand now.
///
/// The types here are plain values, shared by `lampd` (which keeps the file),
/// the Mac's Hub and the phone (which show the Inbox).
public enum Registro {

    /// Format of a line in the file; a reader skips a line of a newer one.
    public static let version = 1
}

/// What an item is. The kind decides which section of the Inbox holds it and
/// how it leaves.
public enum ItemKind: String, Codable, Sendable, CaseIterable {
    /// A question with options, a recommended one, and a deadline.
    case question
    /// A step only the person can take (a login, a payment, a signature…).
    case onlyYou = "only_you"
    /// A problem: a state with a probe, not a message.
    case problem
    /// An agent decided, under the project's directives; the person can undo it.
    case decided
    /// Work delivered, verified or not.
    case delivered
    /// Something ready to try: a preview, a recording, a document.
    case readyToTry = "ready_to_try"
    /// An agent proposes a new role. Never a default.
    case roleProposal = "role_proposal"
    /// A role is stopped. Addressed to the director, never to the Inbox.
    case blocked
    /// An account ran out of its window. One per account, not per project.
    case quotaExhausted = "quota_exhausted"
}

/// Who answers for an item: a project and, in a team, its role; or a
/// conversation with the chain of its ids. Never a bare session id, which dies
/// with `/clear`, a fork, or a rotation (B5).
public struct ItemOwner: Codable, Sendable, Hashable {
    public var project: String
    public var role: String?
    /// The conversation's ids, oldest first; the last is the live one.
    public var chain: [String]

    public init(project: String, role: String? = nil, chain: [String] = []) {
        self.project = project
        self.role = role
        self.chain = chain
    }

    /// The stable name: `project/role`, or the project with its first id.
    public var key: String {
        if let role { return "\(project)/\(role)" }
        if let first = chain.first { return "\(project)#\(first)" }
        return project
    }

    public var liveSession: String? { chain.last }
}

/// One option of a question. `recommended` is the proposal (as in Paperclip's
/// interactions): what happens if the person does nothing, when the deadline
/// may run it.
public struct ItemOption: Codable, Sendable, Hashable {
    public var id: String
    public var label: String
    public var recommended: Bool
    /// A step only the person can take: never first, never highlighted,
    /// biometrics on the phone.
    public var onlyYou: Bool

    public init(id: String, label: String, recommended: Bool = false, onlyYou: Bool = false) {
        self.id = id
        self.label = label
        self.recommended = recommended
        self.onlyYou = onlyYou
    }
}

/// A problem's phases (§3.3). `cantTell` is the fifth: the probe errs or has
/// not run within its cadence; it is shown in Broken and never fades (B4).
public enum ProblemPhase: String, Codable, Sendable {
    case checking
    case broken
    case back
    case history
    case cantTell = "cant_tell"
}

/// How an item left the open sections. The reason stays with it in History.
public enum CloseReason: String, Codable, Sendable {
    case answered
    case done
    case resolved
    case superseded
    case recovered
    case expiredExecuted = "expired_executed"
    case expiredHeld = "expired_held"
    case notNow = "not_now"
    case archived
    case acceptedUnverified = "accepted_unverified"
    case verified
    case undone
    /// A question the net found, and the person wrote in the conversation
    /// after it: seen there, not asked again (review of 28/11, finding 1).
    case seenInConversation = "seen_in_conversation"
}

/// Why a role waits: a closed list (Paperclip's assigned-work invariant). Open
/// work has exactly one of: a live run, a durable intent, or one of these.
public enum WaitingReason: String, Codable, Sendable, CaseIterable {
    case question
    case approval
    case dependency
    case review
    case providerLimit = "provider_limit"
    case budget
    case credential
    case userStop = "user_stop"
}

/// Where an item comes from: the session and the text copied when it was born
/// (transcripts last thirty days).
public struct ItemSource: Codable, Sendable, Hashable {
    public var session: String?
    public var turn: String?
    public var text: String
    /// `ask_person`, `report`, the transcript net, an adapter, a probe…
    public var via: String

    public init(session: String? = nil, turn: String? = nil, text: String, via: String) {
        self.session = session
        self.turn = turn
        self.text = text
        self.via = via
    }
}

/// An item as written when it is born. What happens to it after is in events.
public struct RegistroItem: Codable, Sendable, Hashable {
    public var id: String
    public var kind: ItemKind
    public var title: String
    public var detail: String?
    public var owner: ItemOwner
    /// The account whose agents may read the text (ZN1). The person sees all.
    public var account: String
    /// The writer: `director`, a role, `lampd`, an adapter.
    public var author: String
    public var source: ItemSource
    public var createdAt: Date
    /// Same key, same failure or request: one item with a counter, reopened
    /// within seven days of closing.
    public var identityKey: String?
    /// The same write twice is one item.
    public var idempotencyKey: String?
    public var options: [ItemOption]
    public var deadline: Date?
    /// What the deadline would run.
    public var act: FrozenAct?
    /// The conversation's position when the item was written: an answer to an
    /// older position does not go (loopjacking), a default does not run.
    public var seq: Int?
    /// For a `blocked` item.
    public var waiting: WaitingReason?
    /// For a `problem`: how often the probe runs, in seconds.
    public var probeEvery: TimeInterval?
    /// For a `delivered` or `ready_to_try` item: what was made.
    public var products: [WorkProduct]
    /// A step only the person can take, by rule (Q8b): login, payment,
    /// signature, App Store, a message out.
    public var gesture: Bool
    /// For a `delivered` item: checked by a probe, not by the agent's word.
    public var verified: Bool
    /// For a `role_proposal`: the role proposed (§9).
    public var proposal: RoleProposal?

    public init(id: String, kind: ItemKind, title: String, detail: String? = nil, owner: ItemOwner,
                account: String, author: String, source: ItemSource, createdAt: Date,
                identityKey: String? = nil, idempotencyKey: String? = nil, options: [ItemOption] = [],
                deadline: Date? = nil, act: FrozenAct? = nil, seq: Int? = nil, waiting: WaitingReason? = nil,
                probeEvery: TimeInterval? = nil, products: [WorkProduct] = [], gesture: Bool = false,
                verified: Bool = false, proposal: RoleProposal? = nil) {
        self.id = id
        self.kind = kind
        self.title = title
        self.detail = detail
        self.owner = owner
        self.account = account
        self.author = author
        self.source = source
        self.createdAt = createdAt
        self.identityKey = identityKey
        self.idempotencyKey = idempotencyKey
        self.options = options
        self.deadline = deadline
        self.act = act
        self.seq = seq
        self.waiting = waiting
        self.probeEvery = probeEvery
        self.products = products
        self.gesture = gesture
        self.verified = verified
        self.proposal = proposal
    }

    /// The proposal: the option marked recommended, if any.
    public var recommended: ItemOption? { options.first { $0.recommended } }
}

/// A thing made by the work (Paperclip's work products): a pull request, a
/// preview, an artifact, a document, a commit.
public struct WorkProduct: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable { case pullRequest = "pull_request", preview, artifact, document, commit, branch }
    public var kind: Kind
    public var url: String
    public var title: String?

    public init(kind: Kind, url: String, title: String? = nil) {
        self.kind = kind
        self.url = url
        self.title = title
    }
}
