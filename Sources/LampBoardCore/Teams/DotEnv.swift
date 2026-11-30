import Foundation

/// A project's `.env`, read for its names and added to at its end: no byte a
/// person wrote there is written again.
public enum DotEnv {

    public static func isName(_ s: String) -> Bool { s.range(of: #"^[A-Za-z_][A-Za-z0-9_]*\z"#, options: .regularExpression) != nil }

    /// A line as it stands, with its end, or a value in quotes over several lines.
    struct Entry {
        var text: String
        var name: String?
        var isSet: Bool
        /// Its value opens a quote that never closes.
        var isOpen = false
    }

    /// The file entry by entry: put together again they are the file.
    static func entries(_ text: String) -> [Entry] {
        var out: [Entry] = []
        var rest = Substring(text).unicodeScalars
        while !rest.isEmpty {
            let end = rest.firstIndex(of: "\n").map { rest.index(after: $0) } ?? rest.endIndex
            var line = rest[..<end]
            guard let (name, value) = assignment(line) else {
                out.append(Entry(text: String(line), name: nil, isSet: false))
                rest = rest[end...]
                continue
            }
            // A quote that opens here and closes on a later line: its lines are the value's.
            var isOpen = false
            if let quote = rest[value..<end].first, "'\"`".unicodeScalars.contains(quote) {
                let close = closing(quote, rest[rest.index(after: value)...])
                isOpen = close == nil
                if let close, close >= end { line = rest[..<(rest[close...].firstIndex(of: "\n").map { rest.index(after: $0) } ?? rest.endIndex)] }
            }
            let said = String(rest[value..<line.endIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            out.append(Entry(text: String(line), name: name, isSet: !said.isEmpty && !["\"\"", "''", "``"].contains(said), isOpen: isOpen))
            rest = rest[line.endIndex...]
        }
        return out
    }

    /// The name a line sets, and where its value starts.
    private static func assignment(_ line: Substring.UnicodeScalarView) -> (String, Substring.UnicodeScalarView.Index)? {
        var left = line.drop { $0 == " " || $0 == "\t" || $0 == "\u{FEFF}" }
        if String(left.prefix(6)) == "export", let after = left.dropFirst(6).first, after == " " || after == "\t" { left = left.dropFirst(6).drop { $0 == " " || $0 == "\t" } }
        guard let equals = left.firstIndex(of: "=") else { return nil }
        let name = String(left[..<equals]).trimmingCharacters(in: .whitespaces)
        guard isName(name) else { return nil }
        let value = left[left.index(after: equals)...].firstIndex { $0 != " " && $0 != "\t" } ?? line.endIndex
        return (name, value)
    }

    /// Where a quote closes: an escaped one does not, inside double quotes.
    private static func closing(_ quote: Unicode.Scalar, _ text: Substring.UnicodeScalarView) -> Substring.UnicodeScalarView.Index? {
        var escaped = false
        for i in text.indices {
            if escaped { escaped = false } else if text[i] == "\\", quote == "\"" { escaped = true } else if text[i] == quote { return i }
        }
        return nil
    }

    /// The names that have a value.
    public static func names(_ text: String) -> Set<String> { Set(entries(text).filter(\.isSet).compactMap(\.name)) }

    /// What goes at the file's end for those values: nothing a person wrote is written
    /// again, and a name that has a value there is the person's to change.
    public static func addition(_ values: [String: String], to text: String) throws -> String {
        let all = entries(text), had = Set(all.filter(\.isSet).compactMap(\.name))
        let taken = values.keys.filter(had.contains).sorted()
        guard taken.isEmpty else { throw TeamNeeds.Problem("\(taken.joined(separator: ", ")) has a value in .env: it is changed there, by you") }
        guard !all.contains(where: \.isOpen) else { throw TeamNeeds.Problem("a quote in .env never closes: nothing is added after it") }
        guard !values.isEmpty else { return "" }
        // As the file ends its lines.
        let usual = all.first { $0.text.unicodeScalars.last == "\n" }.map { $0.text.unicodeScalars.dropLast().last == "\r" ? "\r\n" : "\n" } ?? "\n"
        return (text.isEmpty || text.unicodeScalars.last == "\n" ? "" : usual) + values.keys.sorted().map { "\($0)=\(quoted(values[$0]!))\(usual)" }.joined()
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
