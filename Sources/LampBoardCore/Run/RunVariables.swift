// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/execute.ts (`buildClaudeRuntimeConfig`)
// and packages/adapter-utils/src/server-utils.ts (the identity keys) at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI. Changed: LampBoard's names, no API address
// and no key here: a run's token is the registry's of the agents. See
// Ported/PAPERCLIP.md.
import Foundation

/// What a run's process is told of itself (E-E3).
public struct RunVariables: Equatable, Sendable {
    public static let run = "LAMPBOARD_RUN_ID"
    public static let task = "LAMPBOARD_TASK_ID"
    public static let project = "LAMPBOARD_RUN_PROJECT"
    public static let role = "LAMPBOARD_RUN_ROLE"
    public static let origin = "LAMPBOARD_RUN_ORIGIN"
    public static let reason = "LAMPBOARD_WAKE_REASON"
    public static let items = "LAMPBOARD_WAKE_ITEMS"
    public static let scratch = "LAMPBOARD_RUN_SCRATCH"
    /// A run's own credential, whoever gives it: never inherited.
    public static let token = "LAMPBOARD_RUN_TOKEN"
    static let own = [run, task, project, role, origin, reason, items, scratch, token, "LAMPBOARD_RUN_MARK"]

    public var values: [String: String]

    /// - Parameter run: `<task>#<n>`.
    public init(run: String, task: String, project: String, role: String?, origin: String, reason: String? = nil, items: [String] = []) {
        var values = [Self.run: run, Self.task: task, Self.project: project, Self.origin: origin]
        if let role = role?.trimmingCharacters(in: .whitespacesAndNewlines), !role.isEmpty { values[Self.role] = role }
        if let reason = reason?.trimmingCharacters(in: .whitespacesAndNewlines), !reason.isEmpty { values[Self.reason] = reason }
        let named = items.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty && !$0.contains(",") }
        if !named.isEmpty { values[Self.items] = named.joined(separator: ",") }
        self.values = values
    }

    /// A name that says who a run is, in any case: what another run, or whoever
    /// started the service, had under it is not this run's.
    // theirs: packages/adapter-utils/src/server-utils.ts#isPaperclipRuntimeEnvKey at dadbc495
    public static func isOwn(_ name: String) -> Bool { own.contains(name.uppercased()) }
}
