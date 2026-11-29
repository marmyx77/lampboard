// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/company-portability.ts, the declarations an export makes of its inputs
// (`extractPortableEnvInputs`), and packages/shared/src/portability-fidelity.ts, at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a team's folder instead of a company; what is left behind is LampBoard's.
// See Ported/PAPERCLIP.md.
import Foundation

/// A team as a template to take elsewhere: its files, with no value of anybody's.
public struct TeamExport: Sendable, Equatable {

    public var files: [String: String]
    /// What did not go with it, in a line each.
    public var warnings: [String]

    /// What is left behind, counted.
    public struct Left: Codable, Sendable, Equatable {
        public var values: Int
        public var keptSkills: Int
        public var answers: Int
        public init(values: Int = 0, keptSkills: Int = 0, answers: Int = 0) {
            self.values = values
            self.keptSkills = keptSkills
            self.answers = answers
        }

        /// nil when it is not a count: a negative one, or a thing that is none.
        public init?(_ json: Data) {
            guard let object = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { return nil }
            var counts: [Int] = []
            for key in ["values", "keptSkills", "answers"] {
                guard let n = object[key] as? NSNumber, n.doubleValue.isFinite, n.doubleValue >= 0, n.doubleValue == n.doubleValue.rounded(),
                      n.doubleValue < 1e15 else { return nil }
                counts.append(n.intValue)
            }
            self.init(values: counts[0], keptSkills: counts[1], answers: counts[2])
        }

        public var warnings: [String] {
            [(values, "value is", "values are"), (keptSkills, "kept skill is", "kept skills are"), (answers, "answer is", "answers are")]
                .filter { $0.0 > 0 }.map { "\($0.0) \($0.0 == 1 ? $0.1 : $0.2) not included in the export." }
        }
    }

    /// The team's files as they travel. A value in a header (`env:`) becomes the
    /// declaration of an input, a secret's with no value; the sidecar says no
    /// account of anybody's. Files that are no text of the team are left.
    public static func make(_ files: [String: String], left: Left = Left(), name: String) -> TeamExport {
        var out: [String: String] = [:], values = left.values
        for (path, text) in files {
            let last = path.split(separator: "/").last.map(String.init) ?? ""
            switch last {
            case "AGENTS.md", "PROJECT.md", "TASK.md":
                let (changed, found) = declared(text)
                out[path] = changed
                values += found
            default: out[path] = path == TeamFormat.sidecar ? sidecar(text) : text
            }
        }
        var counted = left
        counted.values = values
        out["README.md"] = readme(out, name: name)
        return TeamExport(files: out, warnings: counted.warnings)
    }

    /// A document with its `env:` turned into `inputs.env`, and how many values were left out.
    static func declared(_ text: String) -> (String, Int) {
        let doc = Frontmatter.parse(text)
        guard doc.hasFrontmatter, let env = doc.fields["env"]?.map, !env.isEmpty else { return (text, 0) }
        var fields = doc.fields
        var inputs = fields["inputs"]?.map ?? [:]
        var declared = inputs["env"]?.map ?? [:]
        var left = 0
        for (key, value) in env where declared[key] == nil {
            let secret = SecretName.matches(key)
            var one: [String: Frontmatter.Value] = ["kind": .string(secret ? "secret" : "plain"), "requirement": .string("optional")]
            let given = value.map?["value"]?.words ?? value.words
            if secret { left += given == nil ? 0 : 1 } else if let given { one["default"] = .string(given) }
            declared[key] = .map(one)
        }
        inputs["env"] = .map(declared)
        fields["inputs"] = .map(inputs)
        fields["env"] = nil
        return (YamlWriter.header(fields, first: ["name", "slug", "title", "reportsTo"]) + "\n\n" + doc.body + "\n", left)
    }

    static func sidecar(_ text: String) -> String {
        var fields = Frontmatter.yaml(text)
        fields["account"] = .string("default")
        return YamlWriter.text(.map(fields), first: ["schema", "mode", "director", "account", "budget", "origin", "roles"])
    }

    /// What it is, who is in it and who they report to, what it needs. A loop in
    /// the chart ends where it comes round.
    static func readme(_ files: [String: String], name: String) -> String {
        var lines = ["# \(name)", ""]
        if let d = Frontmatter.parse(files[TeamFormat.entry] ?? "").fields["description"]?.text { lines += [d, ""] }
        var boss: [String: String] = [:], names: [String: String] = [:]
        for (path, text) in files {
            let parts = path.split(separator: "/").map(String.init)
            guard parts.count == 3, parts[0] == "agents", parts[2] == "AGENTS.md" else { continue }
            let fields = Frontmatter.parse(text).fields
            names[parts[1]] = fields["name"]?.text ?? parts[1]
            if let to = fields["reportsTo"]?.text, to != "null" { boss[parts[1]] = to }
        }
        if !names.isEmpty { lines += ["## Roles", ""] }
        var said: Set<String> = []
        func say(_ slug: String, _ depth: Int) {
            guard said.insert(slug).inserted else { return }
            lines.append(String(repeating: "  ", count: depth) + "- \(names[slug] ?? slug) (`\(slug)`)")
            for under in boss.filter({ $0.value == slug }).keys.sorted() { say(under, depth + 1) }
        }
        for slug in names.keys.sorted() where boss[slug].map({ names[$0] == nil }) ?? true { say(slug, 0) }
        for slug in names.keys.sorted() { say(slug, 0) }
        let inputs = TeamNeeds.inputs(files).inputs
        if !inputs.isEmpty {
            lines += ["", "## Values it needs", ""] + inputs.map { "- `\($0.key)`: \($0.kind.rawValue), \($0.required ? "required" : "optional")" }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
