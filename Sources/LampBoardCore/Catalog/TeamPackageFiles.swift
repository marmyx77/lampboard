import Foundation

/// What a team from outside may bring, and nothing else: its two files, the words
/// of its roles and projects, and skills as the audit has them. A file an agent
/// reads by its name, or a program runs, comes with the person or not at all.
public struct TeamPackageFiles: Sendable, Equatable {

    /// The team's files, as `TeamFormat.check` wants them.
    public var files: [String: String] = [:]
    /// The bytes of its skills, for the audit.
    public var skills: [String: Data] = [:]
    public var problems: [String] = []

    /// What is outside the team's own places is left, and not said.
    /// - Parameter expected: how many files were sent, when their sender said so.
    // theirs: server/src/services/company-portability.ts#assertInlineSourceComplete at dadbc495
    public static func take(_ bytes: [String: Data], expected: Int? = nil) -> TeamPackageFiles {
        var out = TeamPackageFiles()
        if let expected, expected != bytes.count { out.problems.append("the package is not whole: \(bytes.count) of \(expected) files came") }
        for path in bytes.keys.sorted() {
            let data = bytes[path]!, parts = PlainPath.parts(path)
            guard path == TeamFormat.entry || path == TeamFormat.sidecar || TeamFolder.places.contains(parts[0]) else { continue }
            if let why = refusal(path, parts, String(decoding: data, as: UTF8.self)) {
                out.problems.append("\(path) \(why)")
            } else if parts[0] == "skills" {
                out.skills[path] = data
                out.add(path, data)
            } else {
                out.add(path, data)
            }
        }
        return out
    }

    private mutating func add(_ path: String, _ data: Data) {
        guard let text = String(data: data, encoding: .utf8), !data.contains(0) else { return problems.append("\(path) is not text") }
        files[path] = text
    }

    /// What a project's or a task's header may not set: where it runs, with what, as whom.
    // theirs: server/src/services/company-portability.ts#the agent-safe checks of projects, issues and routines at dadbc495
    private static func asks(_ text: String) -> String? {
        let words = ["adapter", "workspace", "command", "permission", "hook", "execution", "runtime", "account", "model"]
        func odd(_ fields: [String: Frontmatter.Value]) -> String? {
            fields.keys.sorted().first { key in words.contains { key.lowercased().contains($0) } || (key == "env" && fields[key]?.map?.isEmpty == false) }
        }
        let fields = Frontmatter.parse(text).fields
        return odd(fields) ?? fields["routine"]?.map.flatMap(odd)
    }

    /// Why a file is none of those a team may bring, or nil.
    public static func refusal(_ path: String, _ text: String) -> String? { refusal(path, PlainPath.parts(path), text) }

    private static func refusal(_ path: String, _ parts: [String], _ text: String) -> String? {
        guard PlainPath.read(path) == path else { return "is not a path of a team's" }
        if path == TeamFormat.entry || path == TeamFormat.sidecar { return nil }
        if path.hasSuffix("/TASK.md") || path.hasSuffix("/PROJECT.md"), let key = asks(text) { return "asks for \(key): a team from outside may not" }
        guard TeamFolder.places.contains(parts[0]) else { return "is in none of a team's places" }
        if parts.count == 1 { return "is a file where a folder of the team's is" }
        if parts[0] == "skills" {
            guard parts.count > 2 else { return "is none of a team's: a skill lives at skills/<skill>/SKILL.md" }
            let inside = parts[2...].joined(separator: "/")
            if CatalogInventory.skillKind(of: inside) == .script { return "is a script, and a team from outside brings none" }
            return SkillAudit.refusal(file: inside).map { "is refused: \($0)" }
        }
        if parts.contains(where: { $0.hasPrefix(".") }) { return "is hidden, and a team from outside brings nothing hidden" }
        // A closed list: a file a program reads by its name is named by nobody here, whatever tomorrow's is called (D307).
        let shapes = [["agents", "*", "AGENTS.md"], ["projects", "*", "PROJECT.md"], ["projects", "*", "tasks", "*", "TASK.md"]]
        let fits = shapes.contains { shape in shape.count == parts.count && zip(shape, parts).allSatisfy { $0 == "*" || $0 == $1 } }
        return fits ? nil : "is none of a team's: a role brings agents/<role>/AGENTS.md, a project projects/<project>/PROJECT.md and its tasks/<task>/TASK.md"
    }
}
