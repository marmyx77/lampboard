import Foundation

/// Where the tasks of a project work, as the person set it (E-K3, E-K4).
/// Follows Paperclip's `server/src/services/execution-workspace-policy.ts` (MIT).
public enum FolderMode: String, Codable, CaseIterable, Sendable {
    /// The project's own folder, with whoever else is in it.
    case shared = "shared_workspace"
    /// A worktree of the task's own.
    case isolated = "isolated_workspace"
    /// A branch the person chose.
    case operatorBranch = "operator_branch"
    /// Whatever the role runs in by itself: the project's folder, and no worktree.
    case agentDefault = "agent_default"

    static func parse(_ raw: String?) -> FolderMode? {
        switch raw {
        case "project_primary": return .shared
        case "isolated": return .isolated
        case "adapter_default": return .agentDefault
        default: return raw.flatMap(FolderMode.init(rawValue:))
        }
    }
}

/// Two runs in one folder at once.
// theirs: server/src/services/execution-workspace-policy.ts#parseSharedWorkspaceConcurrency at dadbc495
public enum FolderConcurrency: String, Codable, CaseIterable, Sendable {
    case auto, serialize, allow
}

/// How a folder is made.
// theirs: server/src/services/execution-workspace-policy.ts#parseExecutionWorkspaceStrategy at dadbc495
public struct FolderStrategy: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case primary = "project_primary", worktree = "git_worktree" }

    /// Not said, said to be nothing, or said: nothing takes a project's word away.
    public enum Word: Equatable, Sendable {
        case unsaid, none, said(String)
        public var value: String? { if case .said(let v) = self, !v.isEmpty { return v }; return nil }
        static func read(_ raw: Engine.JSON?) -> Word {
            switch raw {
            case .string(let v)?: return .said(v)
            case .null?: return .none
            default: return .unsaid
            }
        }
        var json: Engine.JSON? {
            switch self {
            case .unsaid: return nil
            case .none: return .null
            case .said(let v): return .string(v)
            }
        }
        func or(_ other: Word) -> Word { self == .unsaid ? other : self }
    }

    public var kind: Kind
    public var baseRef = Word.unsaid
    public var branchTemplate = Word.unsaid
    /// A branch there is already, taken as it is: never made, renamed or moved.
    public var existingBranch: String?
    public var parent = Word.unsaid

    public init(_ kind: Kind, baseRef: Word = .unsaid, branchTemplate: Word = .unsaid, existingBranch: String? = nil, parent: Word = .unsaid) {
        self.kind = kind
        self.baseRef = baseRef
        self.branchTemplate = branchTemplate
        self.existingBranch = existingBranch
        self.parent = parent
    }

    public static func parse(_ raw: Engine.JSON?) -> FolderStrategy? {
        guard case .object(let o)? = raw, case .string(let type)? = o["type"], let kind = Kind(rawValue: type) else { return nil }
        var pinned: String?
        if case .string(let v)? = o["existingBranch"] { pinned = FolderPolicy.trimmed(v) }
        return FolderStrategy(kind, baseRef: .read(o["baseRef"]), branchTemplate: .read(o["branchTemplate"]), existingBranch: pinned,
                              parent: .read(o["worktreeParentDir"]))
    }

    public var json: Engine.JSON {
        var o: [String: Engine.JSON] = ["type": .string(kind.rawValue)]
        o["baseRef"] = baseRef.json
        o["branchTemplate"] = branchTemplate.json
        o["existingBranch"] = existingBranch.map { .string($0) }
        o["worktreeParentDir"] = parent.json
        return .object(o)
    }

    public init(from decoder: Decoder) throws {
        guard let read = Self.parse(try Engine.JSON(from: decoder)) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "no strategy"))
        }
        self = read
    }
    public func encode(to encoder: Encoder) throws { try json.encode(to: encoder) }

    /// The task's over the project's, of the same kind; another kind begins anew.
    func over(_ base: FolderStrategy?) -> FolderStrategy {
        guard let base, base.kind == kind else { return self }
        var out = FolderStrategy(kind, baseRef: baseRef.or(base.baseRef), branchTemplate: branchTemplate.or(base.branchTemplate),
                                 existingBranch: existingBranch ?? base.existingBranch, parent: parent.or(base.parent))
        // A pinned branch is that branch: no template makes another.
        if existingBranch != nil, branchTemplate == .unsaid { out.branchTemplate = .unsaid }
        return out
    }
}

/// A project's policy, or a task's own settings over it.
public struct FolderPolicy: Codable, Equatable, Sendable {
    /// Of a project only: a policy that is off is the person's choice to stay in the folder.
    public var enabled: Bool
    public var mode: FolderMode?
    public var concurrency: FolderConcurrency?
    public var strategy: FolderStrategy?
    /// Its work ends in a pull request: refused where nothing can be pushed (E-K8).
    public var pullRequest: Bool?

    public init(enabled: Bool = true, mode: FolderMode? = nil, concurrency: FolderConcurrency? = nil, strategy: FolderStrategy? = nil, pullRequest: Bool? = nil) {
        self.enabled = enabled
        self.mode = mode
        self.concurrency = concurrency
        self.strategy = strategy
        self.pullRequest = pullRequest
    }

    static func trimmed(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private static func fields(_ o: [String: Engine.JSON], mode key: String, enabled: Bool) -> FolderPolicy {
        func text(_ k: String) -> String? { if case .string(let v)? = o[k] { return v }; return nil }
        func flag(_ k: String) -> Bool? { if case .bool(let v)? = o[k] { return v }; return nil }
        return FolderPolicy(enabled: enabled, mode: FolderMode.parse(text(key)), concurrency: text("sharedWorkspaceConcurrency").flatMap(FolderConcurrency.init),
                            strategy: FolderStrategy.parse(o["workspaceStrategy"]), pullRequest: flag("pullRequest"))
    }

    // theirs: server/src/services/execution-workspace-policy.ts#parseProjectExecutionWorkspacePolicy at dadbc495
    public static func project(_ raw: Engine.JSON?) -> FolderPolicy? {
        guard case .object(let o)? = raw, !o.isEmpty else { return nil }
        var on = false
        if case .bool(let v)? = o["enabled"] { on = v }
        return fields(o, mode: "defaultMode", enabled: on)
    }

    // theirs: server/src/services/execution-workspace-policy.ts#parseIssueExecutionWorkspaceSettings at dadbc495
    public static func task(_ raw: Engine.JSON?) -> FolderPolicy? {
        guard case .object(let o)? = raw, !o.isEmpty else { return nil }
        return fields(o, mode: "mode", enabled: true)
    }

    public func json(project: Bool) -> Engine.JSON {
        var o: [String: Engine.JSON] = [:]
        if project { o["enabled"] = .bool(enabled) }
        o[project ? "defaultMode" : "mode"] = mode.map { .string($0.rawValue) }
        o["sharedWorkspaceConcurrency"] = concurrency.map { .string($0.rawValue) }
        o["workspaceStrategy"] = strategy?.json
        o["pullRequest"] = pullRequest.map { .bool($0) }
        return .object(o)
    }

    /// Why it cannot be kept, or nil: said when the person sets it.
    // theirs: packages/shared/src/validators/issue.ts#issueExecutionWorkspaceSettingsSchema at dadbc495
    public var problem: String? {
        guard let strategy else { return nil }
        if let pinned = strategy.existingBranch {
            // Anywhere else it could land in the project's own folder.
            guard mode == .isolated, strategy.kind == .worktree else { return "a branch there is already is worked on in a worktree of its own, and nowhere else" }
            if strategy.branchTemplate != .unsaid { return "a branch there is already is taken as it is: no template makes its name" }
            if let why = FolderBranch.problem(pinned) { return why }
        }
        if case .said(let ref) = strategy.baseRef, !ref.isEmpty, let why = FolderBranch.refProblem(ref) { return why }
        if case .said(let parent) = strategy.parent, parent.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f }) {
            return "a folder's name has no control characters"
        }
        return nil
    }
}
