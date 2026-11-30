import Foundation

/// Why a run does not work in a folder: nothing is spawned, and the person is told (E-K1, E-K2).
public struct FolderRefusal: Error, Equatable, Sendable, CustomStringConvertible {
    public static let code = "workspace_validation_failed"

    public enum Reason: String, Codable, Sendable, CaseIterable {
        case missing = "missing_effective_cwd"
        case relative = "relative_cwd"
        case notAFolder = "not_a_folder"
        case tooWide = "fallback_agent_home_cwd"
        case protected = "protected_folder"
        case gone = "missing_worktree"
        case moved = "persisted_cwd_mismatch"
        case notRepository = "git_worktree_base_not_git_checkout"
        case bare = "bare_repository"
        case noMetadata = "missing_git_metadata"
        case otherRepository = "wrong_repository_root"
        case notRegistered = "not_registered"
        case otherBranch = "git_worktree_branch_mismatch"
        case underWay = "git_operation_in_progress"
        case noBranch = "existing_branch_not_found"
        case pinnedElsewhere = "existing_branch_worktree_not_reusable"
        case noBase = "base_ref_not_found"
        case escapes = "worktree_path_escapes_parent_dir"
        case taken = "worktree_path_taken"
        case notMade = "worktree_not_made"
        case noPush = "missing_git_push_remote"
        case unknown = "git_inspection_failed"
    }
    public var reason: Reason
    public var words: String
    public init(_ reason: Reason, _ words: String) {
        self.reason = reason
        self.words = words
    }
    public var description: String { words }
}

/// What a run's folder was when it was given to it, against what it is now.
public enum FolderGuard {

    public struct Given: Codable, Equatable, Sendable {
        /// The folder as it was named, and where it was: a link is another folder when it points elsewhere.
        public var path: String
        public var real: String
        /// The repository's own directory, for one in a repository.
        public var repository: String?
        public var worktree: Bool
        /// A worktree's branch; the project's own folder is on whatever the person is.
        public var branch: String?
        /// The worktree's top, when the folder is one inside it.
        public var top: String?
        /// The folder itself, as the kernel names it: its device and inode when it was given.
        public var device: UInt64?
        public var inode: UInt64?
        public init(path: String, real: String, repository: String? = nil, worktree: Bool = false, branch: String? = nil, top: String? = nil) {
            self.top = top
            self.path = path
            self.real = real
            self.repository = repository
            self.worktree = worktree
            self.branch = branch
        }
    }

    public struct Seen: Equatable, Sendable {
        public var real: String?
        public var isFolder: Bool
        public var repository: String?
        /// The top of the checkout git finds there.
        public var top: String?
        public var bare = false
        public var registered: Bool?
        public var branch: String?
        public var operation: String?
        /// git could not be asked, and why.
        public var failed: String?
        public init(real: String?, isFolder: Bool = true, repository: String? = nil, top: String? = nil, registered: Bool? = nil, branch: String? = nil, operation: String? = nil, failed: String? = nil) {
            self.real = real
            self.isFolder = isFolder
            self.repository = repository
            self.top = top
            self.registered = registered
            self.branch = branch
            self.operation = operation
            self.failed = failed
        }
    }

    /// Folders of the home no run works in, wherever a link points from: keys, and lampd's and Claude Code's own.
    public static let protected = [".ssh", ".gnupg", ".aws", ".kube", ".docker", ".config/lampd", ".local/state/lampd", ".claude"]

    // theirs: server/src/services/heartbeat/workspaces.ts#assertGitSensitiveAdapterWorkspaceValid at dadbc495
    // theirs: server/src/services/workspace-runtime.ts#inspectManagedGitWorktreeBranch at dadbc495
    public static func check(_ given: Given, _ seen: Seen, home: String) -> FolderRefusal? {
        if given.path.isEmpty { return .init(.missing, "no folder was made out for it") }
        if !given.path.hasPrefix("/") { return .init(.relative, "\(given.path) is no absolute path") }
        guard let real = seen.real else { return .init(given.worktree ? .gone : .notAFolder, "\(given.path) is not there any more") }
        guard seen.isFolder else { return .init(.notAFolder, "\(given.path) is not a folder") }
        if FolderPath.same(real, "/") || FolderPath.same(real, home) { return .init(.tooWide, "\(given.path) is not a folder of its own to work in") }
        if let kept = Self.protected.first(where: { FolderPath.inside(real, home + "/" + $0) }) { return .init(.protected, "\(given.path) is in ~/\(kept), where no run works") }
        if !FolderPath.same(real, given.real) { return .init(.moved, "\(given.path) is now \(real), and it was \(given.real)") }
        guard let was = given.repository else { return nil }
        if let failed = seen.failed { return .init(.unknown, "git could not be asked of \(given.path): \(failed)") }
        guard let repository = seen.repository else { return .init(.noMetadata, "\(given.path) was in a git repository, and has none now") }
        if !FolderPath.same(repository, was) { return .init(.otherRepository, "\(given.path) is now of the repository \(repository), and it was of \(was)") }
        guard given.worktree else { return nil }
        if seen.registered == false { return .init(.notRegistered, "\(given.path) is no worktree of its repository any more") }
        if !FolderPath.same(seen.top ?? "", given.top ?? real) { return .init(.otherRepository, "git finds \(seen.top ?? "nothing") at \(given.path)") }
        if let branch = given.branch, !FolderPath.same(seen.branch ?? "", branch) {
            return .init(.otherBranch, "\(given.path) is on \(seen.branch.map { "«\($0)»" } ?? "no branch") and not on «\(branch)», where its work is")
        }
        return nil
    }
}
