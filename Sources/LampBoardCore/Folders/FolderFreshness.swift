import Foundation

/// Whether the worktree a task has is still the one its settings ask for (E-K4).
/// Follows Paperclip's `server/src/services/heartbeat/workspaces.ts` (MIT).
public struct FolderFreshness: Equatable, Sendable {

    public enum Category: String, Codable, CaseIterable, Sendable {
        case mode, project, strategy, repository, terms
        /// Another folder is made when it changes.
        var replaces: Bool { self != .terms }
        public var words: String {
            switch self {
            case .mode: return "where it works"
            case .project: return "the project's folder"
            case .strategy: return "how its worktree is made"
            case .repository: return "the repository or what it begins from"
            case .terms: return "the terms it works on"
            }
        }
    }

    public enum Action: String, Equatable, Sendable { case create, reuse, refresh, replace }

    /// What a worktree was made from, a word a category.
    public struct Print: Codable, Equatable, Sendable {
        public static let version = 1
        public var version: Int
        public var words: [String: String]

        public init(mode: FolderMode, project: String, strategy: FolderStrategy?, repository: String, base: String?, concurrency: FolderConcurrency, pullRequest: Bool) {
            version = Self.version
            func word(_ w: FolderStrategy.Word?) -> String { switch w { case .said(let v)?: return "=" + v; case .none?: return "-"; default: return "" } }
            words = [Category.mode.rawValue: mode.rawValue, Category.project.rawValue: project,
                     Category.strategy.rawValue: [strategy?.kind.rawValue ?? "", word(strategy?.branchTemplate), strategy?.existingBranch ?? "", word(strategy?.parent)].joined(separator: "\u{1}"),
                     Category.repository.rawValue: repository + "\u{1}" + (base ?? ""),
                     Category.terms.rawValue: concurrency.rawValue + "\u{1}" + (pullRequest ? "pr" : "")]
        }
    }

    public var action: Action
    public var changed: [Category]
    /// What it was made from is known.
    public var known: Bool

    public init(action: Action, changed: [Category], known: Bool) {
        self.action = action
        self.changed = changed
        self.known = known
    }

    // theirs: server/src/services/heartbeat/workspaces.ts#resolveExecutionWorkspaceConfigFreshness at dadbc495
    public static func decide(stored: Print?, exists: Bool, next: Print) -> FolderFreshness {
        guard exists else { return .init(action: .create, changed: [], known: stored != nil) }
        guard let stored, stored.version == next.version else { return .init(action: .replace, changed: Category.allCases, known: false) }
        let changed = Category.allCases.filter { stored.words[$0.rawValue] != next.words[$0.rawValue] }
        if changed.isEmpty { return .init(action: .reuse, changed: [], known: true) }
        return .init(action: changed.contains(where: \.replaces) ? .replace : .refresh, changed: changed, known: true)
    }

    /// A pinned branch outranks the worktree the task had.
    // theirs: server/src/services/heartbeat/workspaces.ts#resolveExecutionWorkspaceReuseRequestForIssue at dadbc495
    public static func may(reuse branch: String?, pinned: String?) -> Bool { pinned == nil || branch == pinned }

    /// Why the folder is another one, said once; nil when nothing changed. No setting is in it.
    // theirs: server/src/services/heartbeat/workspaces.ts#buildWorkspaceConfigFreshnessOperation at dadbc495
    public var said: String? {
        guard action == .replace || action == .refresh else { return nil }
        let what = known ? changed.map(\.words).joined(separator: ", ") : "what it was made from is not known"
        return action == .replace ? "another worktree was made: \(what) changed".replacingOccurrences(of: "known changed", with: "known") : "its worktree was kept: \(what) changed"
    }
}

/// Whether the worktree a task left may be taken up again: as its last run left it,
/// with nobody inside and nothing half done.
public enum FolderQuiet {

    public struct Seen: Equatable, Sendable {
        /// What a look at the folder found wrong with it (`FolderGuard`).
        public var wrong: FolderRefusal?
        public var operation: String?
        public var processes: [Int32] = []
        public var head: String?
        /// A hash of what is changed and not committed; nil when nothing is.
        public var changes: String?
        public init(wrong: FolderRefusal? = nil, operation: String? = nil, processes: [Int32] = [], head: String? = nil, changes: String? = nil) {
            self.wrong = wrong
            self.operation = operation
            self.processes = processes
            self.head = head
            self.changes = changes
        }
    }

    /// What the last run of the task left there; nil when it never said.
    public struct Left: Codable, Equatable, Sendable {
        public var head: String?
        public var changes: String?
        /// It ended by itself, and well or waiting for an answer.
        public var ended: Bool
        public init(head: String?, changes: String?, ended: Bool) {
            self.head = head
            self.changes = changes
            self.ended = ended
        }
    }

    public enum Answer: Equatable, Sendable {
        case reuse
        /// Another worktree is made and this one is left as it is.
        case another(String)
        /// Nothing runs: the person is told.
        case refused(FolderRefusal)
    }

    /// - Parameter made: the commit it was made at, when nothing of it was ever run.
    public static func decide(_ seen: Seen, left: Left?, made: String?) -> Answer {
        // On another branch, or not where it was: somebody moved it, and nobody guesses for them.
        if let wrong = seen.wrong { return wrong.reason == .gone ? .another("the folder it had is not there any more") : .refused(wrong) }
        if let pid = seen.processes.first { return .another("process \(pid) is inside the folder it had") }
        if let operation = seen.operation { return .another("a \(operation) is under way in the folder it had") }
        guard let left else {
            if seen.changes == nil, seen.head == made { return .reuse }
            return .another("what is in the folder it had was not left by a run that said so")
        }
        if seen.head != left.head || seen.changes != left.changes { return .another("somebody else worked in the folder it had") }
        if left.changes != nil, !left.ended { return .another("its last run was cut short with work not committed in the folder it had") }
        return .reuse
    }
}
