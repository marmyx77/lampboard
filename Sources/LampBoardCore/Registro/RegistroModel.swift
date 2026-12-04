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
    /// What choosing it does, in a line.
    public var detail: String?

    public init(id: String, label: String, recommended: Bool = false, onlyYou: Bool = false, detail: String? = nil) {
        self.id = id
        self.label = label
        self.recommended = recommended
        self.onlyYou = onlyYou
        self.detail = detail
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
    /// A question the net found, and a message came into the conversation
    /// after it: seen there, not asked again (review of 28/11, finding 1).
    case seenInConversation = "seen_in_conversation"
    /// Given by the person to an agent, whose conversation has it.
    case given
    /// Its task ended, and it with it: not done, not answered. It opens again.
    case taskClosed = "task_closed"
    /// What it was about changed before it was answered: not done, not answered. It opens again.
    case staleTarget = "stale_target"
    /// A choice nobody made in its time: not done, nothing happened. It opens again.
    case lapsed
    /// Taken back from everyone by the person: no yes and no no. Its agent is told.
    case withdrawn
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
    /// What the executor writes of a run.
    public static let executor = "executor"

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
    /// Why the agent cannot do it itself (§8): the page's «Why you».
    public var why: String?
    /// The command the person runs, whole: the page's «Step», with its Copy.
    public var step: String?
    /// The item's own check, a command that exits 0 once it is done: what «I
    /// did it» runs (`ItemCheck`).
    public var check: String?
    /// What to open: a pull request, a dashboard.
    public var link: ItemLink?
    /// What happens if the person does nothing, in the agent's words.
    public var ifNothing: String?
    /// What to do, in order; and the pictures asked for, by name.
    public var steps: [ItemStep]?
    public var slots: [String]?
    /// Minutes it takes the person.
    public var estimate: Int?
    public var notBetween: ItemWindow?
    /// A decision already taken that may settle it.
    public var prior: ItemPrior?
    /// The agent offered first when nobody is on it: an id `GiveTarget` has.
    public var suggested: String?
    /// Who acts on it, as its writer says: «you», the person; «agent», an agent. Unsaid, its place is
    /// read as before. A watcher's «Who acts: <the person>» was only words, and the card sat in Waiting as
    /// «somebody is on it» while a conversation of its project ran (real use, 4 December 2026).
    public var acts: String?
    /// What is done in the same visit: other items, by id.
    public var related: [String]?
    /// What the visit is, by the other's id, in the words after «Same visit».
    public var visit: [String: String]?
    /// Written by a `lampd` whose second writing with a real change asks anew
    /// (D200): older lines read as they always did.
    public var edition: Int?
    /// What closes it, in words.
    public var closesWhen: String?
    /// The addresses after `link`, when there is more than one to open.
    public var links: [ItemLink]?
    /// The kind of work it decides about, as the agent names it (`RuleStats`).
    public var rule: String?
    /// What it lacks of its kind's format, accepted all the same (`ItemFormat`).
    public var lacks: [String]?
    /// That `lampd` wrote `step`, for this card, its project and role: a seal made with a key only
    /// `lampd` holds, and no road an agent writes on sets it (D346). Only a sealed step is pressed.
    public var stepProof: String?
    /// The person's word it comes from (J4): the first task they gave, or a task they made of a
    /// proposal, by its id. Set by `lampd` from the run that wrote it, never by an agent's words:
    /// what it makes comes back to the person to look at, and is never news decided for them.
    public var origin: String?

    public init(id: String, kind: ItemKind, title: String, detail: String? = nil, owner: ItemOwner,
                account: String, author: String, source: ItemSource, createdAt: Date,
                identityKey: String? = nil, idempotencyKey: String? = nil, options: [ItemOption] = [],
                deadline: Date? = nil, act: FrozenAct? = nil, seq: Int? = nil, waiting: WaitingReason? = nil,
                probeEvery: TimeInterval? = nil, products: [WorkProduct] = [], gesture: Bool = false,
                verified: Bool = false, proposal: RoleProposal? = nil, why: String? = nil, step: String? = nil,
                check: String? = nil, link: ItemLink? = nil, ifNothing: String? = nil) {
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
        self.why = why
        self.step = step
        self.check = check
        self.link = link
        self.ifNothing = ifNothing
    }

    /// Whether its author says the person has something to do: a gesture, a
    /// step, a reason only they can, or something to open.
    public var asksAHand: Bool { gesture || step != nil || why != nil || link != nil || (steps?.isEmpty == false && proposal == nil) || slots?.isEmpty == false }

    /// The proposal: the option marked recommended, if any.
    public var recommended: ItemOption? { options.first { $0.recommended } }
}

/// Something to open in a browser: `https` or `http`, nothing else.
public struct ItemLink: Codable, Sendable, Hashable {
    public var url: String
    /// What the button says after «Open»: «pull request 12», «the dashboard».
    public var title: String?

    /// Nil when it is not a web address.
    public init?(_ url: String, title: String? = nil) {
        guard Self.web(url) != nil else { return nil }
        self.url = url
        let title = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = title?.isEmpty == false ? title : nil
    }

    private static func web(_ text: String) -> URL? {
        guard text.count <= 2000, let parsed = URL(string: text), let scheme = parsed.scheme?.lowercased(),
              scheme == "https" || scheme == "http", parsed.host?.isEmpty == false, parsed.user == nil else { return nil }
        return parsed
    }

    /// The address to open, checked again wherever it is opened: what arrives
    /// from a machine is opened only when it is a web address.
    public var address: URL? { Self.web(url) }

    /// A change to read: drawn as a button, where any other address is drawn as one.
    public static func isPullRequest(_ url: URL) -> Bool {
        url.path.range(of: "/(pull|pulls|merge_requests|pull-requests)/[0-9]+(/|$)", options: .regularExpression) != nil
    }

    /// What the button says.
    public var label: String { "Open " + (title ?? URL(string: url)?.host ?? url) }
}

/// The item's own check, run when the person says «I did it»: one line, that
/// only looks. A command the guard refuses, or that destroys, is not a check.
public enum ItemCheck {
    /// Why `command` is not a check, or nil.
    public static func refusal(_ command: String) -> String? {
        let text = command.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty || text.count > 500 || text.contains(where: \.isNewline) { return "a check is one command, at most 500 characters" }
        if case .deny(_, let reason) = OnlyYouGuard.check(tool: "Bash", command: text, .init(stopped: false, away: false)) {
            return "a check only looks: " + reason
        }
        if let impact = PermissionImpact.of(tool: "Bash", line: text), PermissionImpact.warns(impact) {
            return "a check only looks, and this one \(impact)"
        }
        if text.range(of: #"\bgit\s+(-C\s+\S+\s+)?push\b"#, options: .regularExpression) != nil { return "a check only looks, and this one pushes" }
        return nil
    }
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

/// Who acts on an item, as its writer says (`lampd item new --acts`).
public enum ItemActs {
    public static let person = "you"
    public static let agent = "agent"
    public static let all = [person, agent]
}
