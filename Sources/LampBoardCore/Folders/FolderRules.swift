import Foundation

/// What the project's policy and the task's own settings come to.
/// Follows Paperclip's `server/src/services/execution-workspace-policy.ts` (MIT).
public enum FolderRules {

    public static let needsProjectCode = "workspace_worktree_requires_project"
    /// Theirs names a project to attach; here a task always has a folder, and it may be no repository.
    public static let needsRepository = "this task is set to work in a worktree of its own, and its folder is no git repository to make one from"

    // theirs: server/src/services/execution-workspace-policy.ts#defaultIssueExecutionWorkspaceSettingsForProject at dadbc495
    public static func taskDefault(of project: FolderPolicy?) -> FolderPolicy? {
        guard let project, project.enabled, let mode = project.mode else { return nil }
        return FolderPolicy(mode: mode)
    }

    // theirs: server/src/services/execution-workspace-policy.ts#gateProjectExecutionWorkspacePolicy at dadbc495
    public static func gated(_ policy: FolderPolicy?, worktreesOn: Bool) -> FolderPolicy? { worktreesOn ? policy : nil }

    /// Every project works in worktrees unless it says otherwise; a policy that is off says so.
    // theirs: server/src/services/execution-workspace-policy.ts#applyDefaultIsolatedExecutionWorkspacePolicy at dadbc495
    public static func withDefault(_ policy: FolderPolicy?, isolateByDefault: Bool, hasRepository: Bool) -> FolderPolicy? {
        guard isolateByDefault, hasRepository, policy == nil else { return policy }
        return FolderPolicy(mode: .isolated)
    }

    // theirs: server/src/services/execution-workspace-policy.ts#resolveExecutionWorkspaceMode at dadbc495
    public static func mode(project: FolderPolicy?, task: FolderPolicy?) -> FolderMode {
        if let mode = task?.mode { return mode }
        if let project, project.enabled { return project.mode ?? .shared }
        return .shared
    }

    // theirs: server/src/services/execution-workspace-policy.ts#resolveSharedWorkspaceConcurrency at dadbc495
    public static func concurrency(project: FolderPolicy?, task: FolderPolicy?) -> FolderConcurrency {
        task?.concurrency ?? (project?.enabled == true ? project?.concurrency : nil) ?? .auto
    }

    /// How its folder is made; nil is the project's own.
    // theirs: server/src/services/execution-workspace-policy.ts#buildExecutionWorkspaceAdapterConfig at dadbc495
    public static func strategy(project: FolderPolicy?, task: FolderPolicy?, mode: FolderMode) -> FolderStrategy? {
        let on = project?.enabled == true
        guard on || task?.mode != nil || task?.strategy != nil, mode == .isolated else { return nil }
        let base = on ? project?.strategy : nil
        return task?.strategy.map { $0.over(base) } ?? base ?? FolderStrategy(.worktree)
    }

    // theirs: server/src/services/execution-workspace-policy.ts#resolveEffectiveWorkspaceStrategyType at dadbc495
    public static func kind(_ strategy: FolderStrategy?) -> FolderStrategy.Kind { strategy?.kind ?? .primary }

    // theirs: server/src/services/execution-workspace-policy.ts#resolvePinnedIssueWorkspaceStrategyType at dadbc495
    public static func pinnedKind(_ task: FolderPolicy?) -> FolderStrategy.Kind { task?.strategy?.kind ?? .primary }

    // theirs: server/src/services/execution-workspace-policy.ts#isUnrunnableWorktreeCombo at dadbc495
    public static func cannotRun(mode: FolderMode, kind: FolderStrategy.Kind, hasRepository: Bool, hasOwn: Bool = false, fresh: Bool = false) -> Bool {
        if fresh { return false }
        guard mode == .isolated || mode == .operatorBranch, kind == .worktree else { return false }
        return !hasRepository && !hasOwn
    }

    // theirs: server/src/services/execution-workspace-policy.ts#issueExecutionWorkspaceModeForPersistedWorkspace at dadbc495
    public static func mode(persisted: String?) -> FolderMode {
        guard let persisted else { return .agentDefault }
        if let mode = FolderMode(rawValue: persisted), mode != .agentDefault { return mode }
        return ["adapter_managed", "cloud_sandbox", FolderMode.agentDefault.rawValue].contains(persisted) ? .agentDefault : .shared
    }
}
