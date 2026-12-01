import Foundation

/// Where a decision stands, beside its request (A-D07).
public enum DecisionState: String, EngineState {
    case open
    /// Chosen: its effects are being done, one by one.
    case running
    case succeeded, partial, failed
    case dismissed, cancelled, expired

    public static let noun = "decision"

    public enum Event: String, CaseIterable, Sendable { case decide, succeed, part, fail, dismiss, cancel, expire }

    public static let moves: [Event: [DecisionState: DecisionState]] = [
        .decide: [.open: .running],
        .succeed: [.running: .succeeded, .succeeded: .succeeded],
        .part: [.running: .partial, .partial: .partial],
        .fail: [.running: .failed, .failed: .failed],
        .dismiss: [.open: .dismissed, .dismissed: .dismissed],
        .cancel: [.open: .cancelled, .cancelled: .cancelled],
        .expire: [.open: .expired, .expired: .expired],
    ]
}

extension Engine {

    /// Who proposed it, what it was about then, and how it went.
    public struct Decision: EngineRow {
        public static let table = "decisions"
        public static let key = ["item"]
        public static let columns: [String: Column] = ["version": .int, "snapshots": .json, "inputs": .json, "expiresAt": .date, "decidedAt": .date, "createdAt": .date, "updatedAt": .date]

        public var item: String
        public var project: String
        public var role: String?
        public var session: String?
        public var run: String?
        public var ruleKey: String?
        public var bundle: String?
        public var state: DecisionState
        /// What each item it names was when it was proposed, as it was signed.
        public var snapshots: JSON
        public var signature: String
        public var chosen: String?
        public var inputs: JSON?
        public var decidedBy: String?
        public var decidedAt: Date?
        public var reason: String?
        /// The person's choice, signed by the step that took it: a row written otherwise carries none.
        public var proof: String?
        public var tellsOrigin: String?
        public var expiresAt: Date
        public var version: Int
        public var createdAt: Date
        public var updatedAt: Date

        public init(item: String, project: String, role: String?, session: String?, run: String?, ruleKey: String?, bundle: String?, snapshots: JSON,
                    signature: String, tellsOrigin: Bool, expiresAt: Date, at: Date) {
            self.item = item; self.project = project; self.role = role; self.session = session; self.run = run
            self.ruleKey = ruleKey; self.bundle = bundle; state = .open; self.snapshots = snapshots; self.signature = signature
            self.tellsOrigin = tellsOrigin ? "yes" : nil; self.expiresAt = expiresAt
            version = 1; createdAt = at; updatedAt = at
        }
    }

    /// One effect of the option that was chosen: done once, and what came of it.
    public struct DecisionEffectRun: EngineRow {
        public static let table = "decisionEffects"
        public static let key = ["item", "n"]
        public static let columns: [String: Column] = ["n": .int, "result": .json, "at": .date]

        public enum Status: String, Codable, Sendable, CaseIterable { case executed, failed, skipped }

        public var item: String
        public var n: Int
        public var type: String
        public var target: String
        public var status: Status
        public var error: String?
        public var result: JSON?
        public var at: Date

        public init(item: String, n: Int, type: String, target: String, status: Status, error: String? = nil, result: JSON? = nil, at: Date) {
            self.item = item; self.n = n; self.type = type; self.target = target; self.status = status
            self.error = error; self.result = result; self.at = at
        }
    }

    /// Under which item a piece of work was made: the tree a stop goes down.
    public struct ItemLink: EngineRow {
        public static let table = "itemLinks"
        public static let key = ["item"]
        public static let columns: [String: Column] = ["createdAt": .date]
        public var item: String
        public var parent: String
        public var project: String
        public var createdAt: Date
        public init(item: String, parent: String, project: String, at: Date) { self.item = item; self.parent = parent; self.project = project; createdAt = at }
    }
}

/// What an item is at a moment, and whether it is another thing now (A-D03).
public struct ItemSnapshot: Sendable, Equatable {
    public var status: String
    public var owner: String
    /// Moves with everything that changes the item or its place in the work.
    public var mark: String
    /// Of a tree that may be stopped: what is under it, as it was shown.
    public var under: [String]?
    /// Of a card an archive proposal names (D420): what it asks, and when anything last
    /// happened to it, as they were proposed. Theirs pins a version and an activity.
    public var print: String?
    public var activity: String?

    public init(status: String, owner: String, mark: String, under: [String]? = nil, print: String? = nil, activity: String? = nil) {
        self.status = status
        self.owner = owner
        self.mark = mark
        self.under = under
        self.print = print
        self.activity = activity
    }

    /// The pin of a card put away on a proposal: its fingerprint, and whether it is away.
    public static func pin(_ entry: RegistroState.Entry) -> (print: String, activity: String) {
        (entry.fingerprint + (entry.archive == nil ? "" : "|away"), "\(entry.changedAt.timeIntervalSince1970)")
    }

    // theirs: server/src/services/decision-retention.ts#archiveReviewedManifest (archive_proposal_stale) at dadbc495
    /// Not what it was when it was signed: another mark, or, where it was pinned, another print or moment.
    public func moved(from signed: ItemSnapshot) -> Bool {
        mark != signed.mark || (signed.print != nil && (print != signed.print || activity != signed.activity))
    }

    public init(_ entry: RegistroState.Entry, work: Engine.Work?, under: [String]? = nil, pinned: Bool = false) {
        status = work?.state.rawValue ?? entry.closed?.reason.rawValue ?? "open"
        owner = entry.givenTo ?? "\(entry.item.owner.project)/\(entry.item.owner.role ?? "")"
        mark = [entry.item.title, entry.closed?.reason.rawValue ?? "open", entry.givenTo ?? "", entry.item.owner.role ?? "", "\(entry.thread.count)", "\(entry.askedAt.timeIntervalSince1970)",
                work.map { "\($0.state.rawValue)@\($0.version)" } ?? "-"].joined(separator: "|")
        self.under = under
        if pinned { (print, activity) = Self.pin(entry) }
    }

    /// Settled, the way work is: nothing is left to do there.
    public var isOver: Bool { ["done", "resolved", "verified", "recovered", "accepted_unverified"].contains(status) }
    public var isGone: Bool { ["cancelled", "superseded"].contains(status) }

    public var json: Engine.JSON {
        var out: [String: Engine.JSON] = ["status": .string(status), "owner": .string(owner), "mark": .string(mark)]
        if let under { out["under"] = .array(under.map(Engine.JSON.string)) }
        if let print { out["print"] = .string(print) }
        if let activity { out["activity"] = .string(activity) }
        return .object(out)
    }

    public init?(_ json: Engine.JSON?) {
        guard case .object(let fields)? = json, case .string(let status)? = fields["status"], case .string(let owner)? = fields["owner"], case .string(let mark)? = fields["mark"] else { return nil }
        var under: [String]?
        if case .array(let ids)? = fields["under"] { under = ids.compactMap { if case .string(let id) = $0 { return id }; return nil } }
        var print: String?, activity: String?
        if case .string(let text)? = fields["print"] { print = text }
        if case .string(let text)? = fields["activity"] { activity = text }
        self.init(status: status, owner: owner, mark: mark, under: under, print: print, activity: activity)
    }

    public static func read(_ json: Engine.JSON) -> [String: ItemSnapshot] {
        guard case .object(let fields) = json else { return [:] }
        return fields.compactMapValues { ItemSnapshot($0) }
    }
}
