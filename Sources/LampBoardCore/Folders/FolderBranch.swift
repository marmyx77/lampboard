import Foundation

/// A branch's name, and the folder it has.
public enum FolderBranch {

    public static let template = "{{issue.identifier}}-{{slug}}"
    public static let fallback = "lampboard-work"
    static let most = 120

    /// What a template is made of.
    public struct Names: Equatable, Sendable {
        public var task: String, title: String, project: String, role: String, ref: String
        public init(task: String, title: String = "", project: String = "", role: String = "", ref: String = "") {
            self.task = task
            self.title = title
            self.project = project
            self.role = role
            self.ref = ref
        }
    }

    // theirs: server/src/services/workspace-runtime.ts#sanitizeBranchName at dadbc495
    public static func sanitized(_ raw: String) -> String {
        var out = ""
        for c in raw.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars {
            let kept = c.isASCII && (("a"..."z").contains(c) || ("A"..."Z").contains(c) || ("0"..."9").contains(c) || c == "." || c == "_" || c == "/" || c == "-")
            let next: Unicode.Scalar = kept ? c : "-"
            if next == "-", out.unicodeScalars.last == "-" { continue }
            out.unicodeScalars.append(next)
        }
        out = trimmed(out)
        // Theirs stops here; git refuses «..», «//», «/.» and «.lock», and this is the branch's own name.
        while out.contains("..") { out = out.replacingOccurrences(of: "..", with: ".") }
        while out.contains("//") { out = out.replacingOccurrences(of: "//", with: "/") }
        out = out.split(separator: "/").map { part in
            var p = trimmed(String(part))
            while p.hasSuffix(".lock") { p = trimmed(String(p.dropLast(5))) }
            return p
        }.filter { !$0.isEmpty }.joined(separator: "/")
        // Cut first, trimmed again: a cut can end in «-» or «.».
        out = trimmed(String(out.prefix(most)))
        while out.hasSuffix(".lock") { out = trimmed(String(out.dropLast(5))) }
        return out.isEmpty ? fallback : out
    }

    private static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: CharacterSet(charactersIn: "-/.")) }

    // theirs: server/src/services/workspace-runtime.ts#sanitizeSlugPart at dadbc495
    static func slug(_ raw: String, else fallback: String) -> String {
        var out = ""
        for c in raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().unicodeScalars {
            let kept = c.isASCII && (("a"..."z").contains(c) || ("0"..."9").contains(c) || c == "_" || c == "-")
            if !kept || c == "-" { if out.last != "-" { out.append("-") } } else { out.unicodeScalars.append(c) }
        }
        out = out.trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        return out.isEmpty ? fallback : out
    }

    // theirs: server/src/services/workspace-runtime.ts#renderWorkspaceTemplate at dadbc495
    public static func rendered(_ template: String?, _ names: Names) -> String {
        let slug = Self.slug(names.title, else: Self.slug(names.task, else: "issue"))
        let values = ["issue.identifier": names.task, "issue.id": names.task, "issue.title": names.title, "agent.name": names.role, "agent.id": names.role,
                      "project.id": names.project, "workspace.repoRef": names.ref, "slug": slug]
        var out = "", rest = Substring(template.flatMap { $0.isEmpty ? nil : $0 } ?? Self.template)
        while let open = rest.range(of: "{{") {
            out += rest[..<open.lowerBound]
            guard let close = rest[open.upperBound...].range(of: "}}") else { rest = rest[open.lowerBound...]; break }
            out += values[rest[open.upperBound..<close.lowerBound].trimmingCharacters(in: .whitespaces)] ?? ""
            rest = rest[close.upperBound...]
        }
        return sanitized(out + rest)
    }

    /// Why git, or this, would refuse a branch's name.
    public static func problem(_ name: String) -> String? {
        let bad = "«\(name.prefix(80))» is no branch's name"
        if name.isEmpty || name.utf8.count > 200 || name.hasPrefix("-") || name.hasPrefix("/") || name.hasSuffix("/") || name.hasSuffix(".") || name == "@" || name == "HEAD" { return bad }
        if name.contains("..") || name.contains("//") || name.contains("@{") { return bad }
        for c in name.unicodeScalars where c.value <= 0x20 || c.value == 0x7f || "~^:?*[\\".unicodeScalars.contains(c) { return bad }
        for part in name.split(separator: "/", omittingEmptySubsequences: false) where part.isEmpty || part.hasPrefix(".") || part.hasSuffix(".lock") { return bad }
        return nil
    }

    /// The same of what a worktree begins from: a ref, a tag or a commit, and never an option.
    public static func refProblem(_ ref: String) -> String? {
        guard let why = problem(ref), ref != "HEAD" else { return nil }
        // A commit some steps back is a word git reads.
        return ref.range(of: #"^[A-Za-z0-9][A-Za-z0-9._/-]*([~^][0-9]*)+$"#, options: .regularExpression) != nil && !ref.contains("..") ? nil : why
    }

    /// The folder of a branch inside `parent`; nil when it would be outside of it.
    public static func folder(_ branch: String, in parent: String) -> String? {
        let parts = branch.split(separator: "/", omittingEmptySubsequences: true)
        guard !parts.isEmpty, !parts.contains(".."), !parts.contains(".") else { return nil }
        // One folder a branch, flat: «a» and «a/b» are two, and neither is inside the other.
        return parent + "/" + parts.joined(separator: "+")
    }

    /// The n-th attempt's name: the first has none.
    public static func attempt(_ branch: String, _ n: Int) -> String {
        guard n > 1 else { return branch }
        let tail = "-\(n)"
        return String(branch.prefix(most - tail.count)) + tail
    }
}
