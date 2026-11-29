import Foundation

/// What a run is told of where it works (E-K5).
/// Follows Paperclip's `packages/adapter-utils/src/server-utils.ts` (MIT).
public struct FolderHints: Equatable, Sendable {
    public var cwd: String?
    public var source: String?
    public var strategy: String?
    public var id: String?
    public var repository: String?
    public var ref: String?
    public var branch: String?
    public var worktree: String?

    public init(cwd: String? = nil, source: String? = nil, strategy: String? = nil, id: String? = nil, repository: String? = nil, ref: String? = nil, branch: String? = nil, worktree: String? = nil) {
        self.cwd = cwd
        self.source = source
        self.strategy = strategy
        self.id = id
        self.repository = repository
        self.ref = ref
        self.branch = branch
        self.worktree = worktree
    }

    public static let prefix = "LAMPBOARD_WORKSPACE_"

    // theirs: packages/adapter-utils/src/server-utils.ts#applyPaperclipWorkspaceEnv at dadbc495
    public var variables: [String: String] {
        let all: [(String, String?)] = [("CWD", cwd), ("SOURCE", source), ("STRATEGY", strategy), ("ID", id), ("REPO_URL", repository.map(Self.withoutSecrets)),
                                        ("REPO_REF", ref), ("BRANCH", branch), ("WORKTREE_PATH", worktree)]
        return all.reduce(into: [:]) { out, pair in if let v = pair.1, !v.isEmpty { out[Self.prefix + pair.0] = v } }
    }

    /// A remote's address with no sign-in in it.
    public static func withoutSecrets(_ url: String) -> String {
        guard let scheme = url.range(of: "://") else { return url }
        let rest = url[scheme.upperBound...]
        let host = rest.prefix { $0 != "/" }
        guard let at = host.lastIndex(of: "@") else { return url }
        return String(url[..<scheme.upperBound]) + rest[rest.index(after: at)...]
    }

    /// A name as the prompt says it: no control character, and no backtick that closes it.
    // theirs: packages/adapter-utils/src/server-utils.ts#normalizePaperclipWakeExecutionWorkspace at dadbc495
    // theirs: packages/adapter-utils/src/server-utils.ts#markdownInlineCode at dadbc495
    public static func code(_ raw: String) -> String? {
        let kept = String(String.UnicodeScalarView(raw.unicodeScalars.filter { $0.value > 0x1f && $0.value != 0x7f })).trimmingCharacters(in: .whitespaces)
        guard !kept.isEmpty else { return nil }
        let name = String(kept.prefix(300))
        var longest = 0, run = 0
        for c in name { run = c == "`" ? run + 1 : 0; longest = max(longest, run) }
        guard longest > 0 else { return "`\(name)`" }
        let fence = String(repeating: "`", count: longest + 1)
        return "\(fence) \(name) \(fence)"
    }

    /// Said to a session that begins, not to one that goes on.
    public static func branchWords(_ branch: String?, resumed: Bool) -> String? {
        guard !resumed, let name = branch.flatMap(code) else { return nil }
        return "You work in a worktree of this task's own, on branch \(name). Do not switch, rename, or re-point this branch; keep all commits on it."
    }

    /// Others at work in the same folder right now.
    // theirs: server/src/services/heartbeat/environment-selection.ts#concurrentWorkspaceNote at dadbc495
    public static func besideWords(_ runs: [String]) -> String? {
        let names = runs.prefix(5).compactMap(code)
        guard !names.isEmpty else { return nil }
        return "Your folder is worked in right now by \(names.count == 1 ? "run" : "runs") \(names.joined(separator: ", "))\(runs.count > 5 ? " and \(runs.count - 5) more" : ""): expect changes you did not make, and coordinate through commits."
    }

    /// A folder the task had and that was left as it was.
    public struct Prior: Codable, Equatable, Sendable {
        public var path: String
        public var branch: String?
        public var why: String
        public var changed: [String]
        public var more: Int
        public init(path: String, branch: String?, why: String, changed: [String], more: Int = 0) {
            self.path = path
            self.branch = branch
            self.why = why
            self.changed = changed
            self.more = more
        }
        public static let shown = 20

        public var words: String {
            var out = "This task had another worktree, kept unmodified at \(FolderHints.code(path) ?? "?")"
            if let branch = branch.flatMap(FolderHints.code) { out += ", on branch \(branch)" }
            out += " (\(why)). Do not work in it; read it if you need what is there."
            let names = changed.prefix(Self.shown).compactMap(FolderHints.code)
            if !names.isEmpty {
                let left = more + max(0, changed.count - Self.shown)
                out += " Not committed there: \(names.joined(separator: ", "))\(left > 0 ? " and \(left) more" : "")."
            }
            return out
        }
    }
}
