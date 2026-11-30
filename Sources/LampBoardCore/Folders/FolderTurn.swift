import Foundation

/// A folder's name is its bytes: two names that read the same, one letter and its
/// accent written apart, are two folders, and Swift's «==» says they are one.
public enum FolderPath {
    public static func same(_ a: String, _ b: String) -> Bool { a.utf8.elementsEqual(b.utf8) }
    /// Whether `inner` is `outer` or inside it.
    public static func inside(_ inner: String, _ outer: String) -> Bool {
        if same(inner, outer) || same(outer, "/") { return true }
        let i = Array(inner.utf8), o = Array(outer.utf8)
        return i.count > o.count && i.starts(with: o) && i[o.count] == UInt8(ascii: "/")
    }
}

/// Where a run works, as the turn is taken in it: the top of its checkout, or the folder.
public struct FolderSpot: Codable, Equatable, Sendable {
    public var path: String
    public var checkout: Bool
    public init(_ path: String, checkout: Bool) {
        self.path = path
        self.checkout = checkout
    }
    /// One run in each would write the same files. A checkout inside another, a worktree
    /// or a submodule, is a folder of its own.
    public func meets(_ other: FolderSpot) -> Bool {
        if FolderPath.same(path, other.path) { return true }
        if checkout && other.checkout { return false }
        return FolderPath.inside(path, other.path) || FolderPath.inside(other.path, path)
    }
}

/// Whose turn it is in a folder somebody works in (E-T13): set to `serialize`, the second
/// waits, queued and uncharged, in the order they came; otherwise it goes in and is told.
/// Follows Paperclip's `server/src/modules/run-dispatch/adapters/workspace-busy-wait.ts` (MIT).
public enum FolderTurn {

    /// A holder nobody can say is alive, silent this long, holds nothing any more.
    // theirs: server/src/modules/run-dispatch/domain/wake-context.ts#WORKSPACE_BUSY_HOLDER_STALE_AFTER_MS at dadbc495
    public static let staleAfter: TimeInterval = 60 * 60
    /// An earlier one that has not asked for this long is not waiting for the folder any more.
    // theirs: server/src/modules/run-dispatch/domain/wake-context.ts#WORKSPACE_BUSY_PARKED_RECHECK_MS at dadbc495
    public static let recheck: TimeInterval = 5 * 60

    public struct Holder: Equatable, Sendable {
        public var run: String
        public var task: String
        /// Output beats start beats creation.
        public var lastActivity: Date
        /// Its process is there, whatever it says.
        public var alive: Bool
        /// Its own settings let others in beside it: all but `serialize`.
        public var shares: Bool
        public init(run: String, task: String, lastActivity: Date, alive: Bool = false, shares: Bool = true) {
            self.run = run
            self.task = task
            self.lastActivity = lastActivity
            self.alive = alive
            self.shares = shares
        }
        /// A clock set back makes nobody stale.
        func holds(_ now: Date) -> Bool { alive || now.timeIntervalSince(lastActivity) < FolderTurn.staleAfter }
    }

    public struct Waiter: Equatable, Sendable {
        public var run: String
        public var since: Date
        public var askedAt: Date
        /// Nothing else is in its way.
        public var free: Bool
        public init(run: String, since: Date, askedAt: Date, free: Bool = true) {
            self.run = run
            self.since = since
            self.askedAt = askedAt
            self.free = free
        }
    }

    public enum Answer: Equatable, Sendable {
        /// With the runs that are in the folder beside it, to be told.
        case go(beside: [String])
        case wait(for: String, String)
    }

    // theirs: server/src/services/heartbeat/retries.ts#findSharedWorkspaceHolder at dadbc495
    // theirs: server/src/modules/run-dispatch/adapters/workspace-busy-wait.ts#parkWorkspaceBusyRetryInTx at dadbc495
    public static func ask(run: String, concurrency: FolderConcurrency, holders: [Holder], waiters: [Waiter], since: Date, folder: String, now: Date) -> Answer {
        let holders = holders.filter { $0.run != run && $0.holds(now) }.sorted { ($0.lastActivity, $0.run) < ($1.lastActivity, $1.run) }
        // On a folder of the person's own machine theirs never locks: «auto» and «allow» go in beside,
        // and are told. «serialize» waits; and one inside that asked to be alone is waited for by all.
        let alone = concurrency == .serialize ? holders.first : holders.first { !$0.shares }
        if let one = alone { return .wait(for: one.run, "\(one.run) works in \(folder)") }
        guard concurrency == .serialize else { return .go(beside: holders.map(\.run)) }
        let before = waiters.filter { $0.run != run && $0.free && ($0.since, $0.run) < (since, run) && abs(now.timeIntervalSince($0.askedAt)) <= recheck }
        if let one = before.min(by: { ($0.since, $0.run) < ($1.since, $1.run) }) { return .wait(for: one.run, "\(one.run) came first for \(folder)") }
        return .go(beside: [])
    }
}
