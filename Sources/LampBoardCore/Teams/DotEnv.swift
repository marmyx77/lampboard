import Foundation

/// A project's `.env`, read for its names and changed a line at a time: what a
/// person wrote there stays as they wrote it.
public enum DotEnv {

    public static func isName(_ s: String) -> Bool { s.range(of: #"^[A-Za-z_][A-Za-z0-9_]*\z"#, options: .regularExpression) != nil }

    private static func name(of line: Substring) -> String? {
        var text = line.drop { $0 == " " || $0 == "\t" }
        if text.hasPrefix("export ") { text = text.dropFirst(7).drop { $0 == " " } }
        guard let equals = text.firstIndex(of: "=") else { return nil }
        let name = text[..<equals].trimmingCharacters(in: .whitespaces)
        return isName(name) ? name : nil
    }

    /// The names that have a value.
    public static func names(_ text: String) -> Set<String> {
        var out: Set<String> = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            guard let name = name(of: line), let equals = line.firstIndex(of: "=") else { continue }
            let value = line[line.index(after: equals)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty, value != "\"\"", value != "''" { out.insert(name) }
        }
        return out
    }

    /// The text with those values in place of the lines that had them, or at its end.
    public static func setting(_ values: [String: String], in text: String) -> String {
        var lines = text.isEmpty ? [] : text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        var left = values
        for (i, line) in lines.enumerated() {
            guard let name = name(of: Substring(line)), let value = values[name] else { continue }
            // Every line of that name: a second one would win over the first.
            lines[i] = "\(name)=\(quoted(value))"
            left[name] = nil
        }
        lines += left.keys.sorted().map { "\($0)=\(quoted(left[$0]!))" }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Single quotes, which nothing inside is read between; double ones for a
    /// value with a single quote in it.
    static func quoted(_ value: String) -> String {
        if value.range(of: #"^[A-Za-z0-9_./:@%+,-]+\z"#, options: .regularExpression) != nil { return value }
        if !value.contains("'"), !value.contains("\n") { return "'\(value)'" }
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "$", with: "\\$").replacingOccurrences(of: "`", with: "\\`").replacingOccurrences(of: "\n", with: "\\n")
        return "\"\(escaped)\""
    }
}

/// The values a team needs, and which it has.
public struct TeamNeeds: Sendable, Equatable, Codable {

    public struct Need: Sendable, Equatable, Codable {
        public var input: EnvInput
        /// It has a value where the project keeps them; the value is never here.
        public var isSet: Bool
    }

    public struct Problem: Error, Equatable, CustomStringConvertible {
        public var description: String
        init(_ text: String) { description = text }
    }

    public var needs: [Need]
    public var missing: [String] { needs.filter { $0.input.required && !$0.isSet }.map(\.input.key) }

    /// What a team's files ask for, each name once for a role or a project.
    public static func inputs(_ files: [String: String]) -> (inputs: [EnvInput], problems: [String]) {
        var out: [EnvInput] = [], problems: [String] = []
        for path in files.keys.sorted() {
            let parts = path.split(separator: "/").map(String.init)
            let fields = Frontmatter.parse(files[path]!).fields
            if parts.count == 3, parts[0] == "agents", parts[2] == "AGENTS.md" {
                out += EnvInput.read(fields, role: parts[1], project: nil, file: path, &problems)
            } else if parts.last == "PROJECT.md" {
                out += EnvInput.read(fields, role: nil, project: fields["slug"]?.text ?? TeamFormat.slugOf(path), file: path, &problems)
            }
        }
        var seen: Set<String> = []
        return (out.filter { seen.insert("\($0.role ?? "")|\($0.project ?? "")|\($0.key)").inserted }, problems)
    }

    public static func of(_ files: [String: String], env: String) -> TeamNeeds {
        let has = DotEnv.names(env)
        return TeamNeeds(needs: inputs(files).inputs.map { Need(input: $0, isSet: has.contains($0.key)) })
    }

    /// The values a person gives, checked together: one wrong and none is taken.
    /// A plain input nobody gave has its default.
    public static func filling(_ given: [String: String], inputs: [EnvInput], env: String) throws -> [String: String] {
        let names = Set(inputs.map(\.key))
        for key in given.keys.sorted() {
            guard names.contains(key) else { throw Problem("\(key) is not an input of this team") }
            guard !given[key]!.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Problem("\(key) is empty") }
            guard !given[key]!.contains("\0") else { throw Problem("\(key) is not a text") }
        }
        let has = DotEnv.names(env)
        var out = given
        for input in inputs where out[input.key] == nil && !has.contains(input.key) {
            if let value = input.defaultValue { out[input.key] = value }
        }
        let missing = Set(inputs.filter { $0.required && out[$0.key] == nil && !has.contains($0.key) }.map(\.key)).sorted()
        guard missing.isEmpty else { throw Problem("required and not given: \(missing.joined(separator: ", "))") }
        return out
    }
}
