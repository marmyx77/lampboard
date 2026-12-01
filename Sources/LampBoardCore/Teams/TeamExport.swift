// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/company-portability.ts, the declarations an export makes of its inputs
// (`extractPortableEnvInputs`), and packages/shared/src/portability-fidelity.ts, at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a team's folder instead of a company; what is left behind is LampBoard's.
// See Ported/PAPERCLIP.md.
import Foundation

/// A team as a template to take elsewhere: its files, with no secret's value. A
/// plain value goes as a default, and is said; a role's own files go as they are.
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
        var out: [String: String] = [:], values = left.values, outside: [String] = []
        for (path, text) in files {
            let last = path.split(separator: "/").last.map(String.init) ?? ""
            switch last {
            case "AGENTS.md", "PROJECT.md", "TASK.md":
                let (changed, found) = declared(text)
                out[path] = changed
                values += found
            default:
                if path == TeamFormat.sidecar {
                    let (text, left) = sidecar(text)
                    out[path] = text
                    outside += left
                } else {
                    out[path] = text
                }
            }
        }
        var counted = left
        counted.values = values
        var warnings = counted.warnings + outside
        for (path, text) in out.sorted(by: { $0.key < $1.key }) where SecretName.isShown(in: text) { warnings.append("\(path) has what looks like a key in it, and goes as it is: look at it.") }
        let plain = TeamNeeds.inputs(out).inputs.filter { $0.defaultValue != nil }.map(\.key)
        if !plain.isEmpty { warnings.append("plain values go with it as defaults: \(plain.joined(separator: ", ")).") }
        out["README.md"] = readme(out, name: name)
        return TeamExport(files: out, warnings: warnings)
    }

    /// A document with its `env:` turned into `inputs.env`, and how many values were left out.
    static func declared(_ text: String) -> (String, Int) {
        let doc = Frontmatter.parse(text)
        var fields = doc.fields
        let env = fields["env"]?.map ?? [:]
        var inputs = fields["inputs"]?.map ?? [:]
        var declared = inputs["env"]?.map ?? [:]
        var left = 0
        // One declared already with a secret for its default goes without it.
        for (key, value) in declared {
            guard var one = value.map, let given = one["default"], !given.isNull, SecretName.matches(key) || given.words.map(SecretName.isShown) == true || one["kind"]?.text != "plain" else { continue }
            one["default"] = nil
            one["kind"] = .string("secret")
            declared[key] = .map(one)
            left += 1
        }
        guard doc.hasFrontmatter, !env.isEmpty || left > 0 else { return (text, 0) }
        for (key, value) in env where declared[key] == nil {
            let given = value.map?["value"]?.words ?? value.words
            let secret = SecretName.matches(key) || given.map(SecretName.isShown) == true
            var one: [String: Frontmatter.Value] = ["kind": .string(secret ? "secret" : "plain"), "requirement": .string("optional")]
            if secret { left += given == nil ? 0 : 1 } else if let given { one["default"] = .string(given) }
            declared[key] = .map(one)
        }
        inputs["env"] = .map(declared)
        fields["inputs"] = .map(inputs)
        fields["env"] = nil
        return (YamlWriter.header(fields, first: ["name", "slug", "title", "reportsTo"]) + "\n\n" + doc.body + "\n", left)
    }

    /// The sidecar as it goes: on the default account, and without what a team from outside
    /// may not ask for itself (F24), which would refuse it where it comes back in; each said.
    static func sidecar(_ text: String) -> (String, [String]) {
        var fields = Frontmatter.yaml(text)
        fields["account"] = .string("default")
        var left: [String] = []
        if var roles = fields["roles"]?.map {
            for (slug, value) in roles.sorted(by: { $0.key < $1.key }) {
                guard var table = value.map else { continue }
                if table["permissions"]?.text == RoleSettings.Permissions.skip.rawValue {
                    table["permissions"] = nil
                    left.append("\(slug) skips permissions here: left out, as a team from outside may not ask it. Grant it where it is installed.")
                }
                if table["agent"]?.text == RoleSettings.Agent.command.rawValue {
                    table["agent"] = nil
                    left.append("\(slug) runs a command of this machine: left out, as a team from outside may not ask it. Say its agent where it is installed.")
                }
                roles[slug] = .map(table)
            }
            fields["roles"] = .map(roles)
        }
        return (YamlWriter.text(.map(fields), first: ["schema", "mode", "director", "account", "budget", "origin", "roles"]), left)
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
