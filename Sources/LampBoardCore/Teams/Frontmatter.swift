// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/teams-catalog/src/frontmatter.ts at dadbc495,
// `parseFrontmatterMarkdown` and its small YAML reader. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a nested block takes the indent it is written at (not two more than its key),
// a list may sit at its key's indent, single-quoted strings, flow lists read without JSON.
// See Ported/PAPERCLIP.md.
import Foundation

/// A team's files are markdown with a YAML header, and a sidecar in YAML (§4.7).
/// This reads the part of YAML those files use — maps, lists, scalars, flow lists —
/// and nothing more: no anchors, no multi-line strings. What it cannot read it
/// keeps as a string, so the validator can say what is wrong with it.
public enum Frontmatter {

    public indirect enum Value: Sendable, Equatable {
        case string(String)
        case number(Double)
        case bool(Bool)
        case null
        case list([Value])
        case map([String: Value])

        /// A non-empty string, trimmed.
        public var text: String? {
            guard case .string(let s) = self else { return nil }
            let trimmed = s.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? nil : trimmed
        }

        /// A list whose every entry is a non-empty string; nil otherwise.
        public var texts: [String]? {
            guard case .list(let items) = self else { return nil }
            var out: [String] = []
            for item in items {
                guard let s = item.text else { return nil }
                out.append(s)
            }
            return out
        }

        public var map: [String: Value]? {
            if case .map(let m) = self { return m }
            return nil
        }

        public var bool: Bool? {
            if case .bool(let b) = self { return b }
            return nil
        }

        /// A whole number, never a fraction.
        public var int: Int? {
            guard case .number(let n) = self, n == n.rounded(), abs(n) < 1e15 else { return nil }
            return Int(n)
        }

        public var isNull: Bool { self == .null }
    }

    public struct Document: Sendable, Equatable {
        public var fields: [String: Value]
        public var body: String
        public var hasFrontmatter: Bool
    }

    /// A markdown file: the header between the first two `---` lines, and the body.
    public static func parse(_ raw: String) -> Document {
        let text = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        // The header opens on the first line and closes on the next `---` line.
        guard lines.first == "---", let close = lines.dropFirst().firstIndex(of: "---") else {
            return Document(fields: [:], body: text.trimmingCharacters(in: .whitespacesAndNewlines), hasFrontmatter: false)
        }
        let header = lines[1..<close].joined(separator: "\n")
        let body = lines[(close + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return Document(fields: yaml(header), body: body, hasFrontmatter: true)
    }

    /// A YAML document whose top is a map (a header, or `.lampboard.yaml`).
    public static func yaml(_ raw: String) -> [String: Value] {
        let lines = prepare(raw)
        guard let first = lines.first else { return [:] }
        return block(lines, 0, first.indent).value.map ?? [:]
    }

    struct Line {
        var indent: Int
        var content: String
    }

    static func prepare(_ raw: String) -> [Line] {
        raw.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).compactMap { line in
            let indent = line.prefix { $0 == " " }.count
            let content = line.trimmingCharacters(in: .whitespaces)
            return content.isEmpty || content.hasPrefix("#") ? nil : Line(indent: indent, content: content)
        }
    }

    static func block(_ lines: [Line], _ start: Int, _ level: Int) -> (value: Value, next: Int) {
        var index = start
        guard index < lines.count, lines[index].indent >= level else { return (.map([:]), index) }

        if lines[index].indent == level, lines[index].content.hasPrefix("-") {
            var values: [Value] = []
            while index < lines.count {
                let line = lines[index]
                guard line.indent == level, line.content.hasPrefix("-") else { break }
                let rest = line.content.dropFirst().trimmingCharacters(in: .whitespaces)
                index += 1
                if rest.isEmpty {
                    let nested = block(lines, index, nestedLevel(lines, index, after: level))
                    values.append(nested.value)
                    index = nested.next
                } else {
                    values.append(scalar(rest))
                }
            }
            return (.list(values), index)
        }

        var record: [String: Value] = [:]
        while index < lines.count {
            let line = lines[index]
            if line.indent < level { break }
            if line.indent != level { index += 1; continue }
            guard let colon = line.content.firstIndex(of: ":"), colon > line.content.startIndex else { index += 1; continue }
            let key = line.content[..<colon].trimmingCharacters(in: .whitespaces)
            let rest = line.content[line.content.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            index += 1
            if rest.isEmpty {
                // A list written at its key's own indent belongs to the key.
                if index < lines.count, lines[index].indent == level, lines[index].content.hasPrefix("-") {
                    let nested = block(lines, index, level)
                    record[key] = nested.value
                    index = nested.next
                } else if index < lines.count, lines[index].indent > level {
                    let nested = block(lines, index, lines[index].indent)
                    record[key] = nested.value
                    index = nested.next
                } else {
                    record[key] = .null
                }
                continue
            }
            record[key] = scalar(rest)
        }
        return (.map(record), index)
    }

    static func nestedLevel(_ lines: [Line], _ index: Int, after level: Int) -> Int {
        index < lines.count && lines[index].indent > level ? lines[index].indent : level + 2
    }

    static func scalar(_ raw: String) -> Value {
        let s = raw.trimmingCharacters(in: .whitespaces)
        switch s {
        case "": return .string("")
        case "null", "~": return .null
        case "true": return .bool(true)
        case "false": return .bool(false)
        case "[]": return .list([])
        case "{}": return .map([:])
        default: break
        }
        if s.range(of: #"^-?\d+(\.\d)?\d*$"#, options: .regularExpression) != nil, let n = Double(s) { return .number(n) }
        if s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") { return unquoted(s) ?? .string(s) }
        if s.count >= 2, s.hasPrefix("'"), s.hasSuffix("'") {
            return .string(String(s.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'"))
        }
        if s.hasPrefix("["), s.hasSuffix("]") { return flowList(String(s.dropFirst().dropLast())) ?? .string(s) }
        return .string(s)
    }

    /// `"text"` with its escapes; nil when it does not close where it should.
    static func unquoted(_ s: String) -> Value? {
        var out = ""
        var escaped = false
        for c in s.dropFirst().dropLast() {
            if escaped {
                switch c {
                case "n": out.append("\n")
                case "t": out.append("\t")
                default: out.append(c)
                }
                escaped = false
            } else if c == "\\" {
                escaped = true
            } else if c == "\"" {
                return nil
            } else {
                out.append(c)
            }
        }
        return escaped ? nil : .string(out)
    }

    /// `a, "b", 3` as a list of scalars; nil for a nested flow it does not read.
    static func flowList(_ inner: String) -> Value? {
        let trimmed = inner.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return .list([]) }
        var parts: [String] = []
        var current = ""
        var quote: Character?
        for c in trimmed {
            if let q = quote {
                current.append(c)
                if c == q { quote = nil }
            } else if c == "\"" || c == "'" {
                quote = c
                current.append(c)
            } else if c == "," {
                parts.append(current)
                current = ""
            } else if c == "[" || c == "{" {
                return nil
            } else {
                current.append(c)
            }
        }
        guard quote == nil else { return nil }
        parts.append(current)
        return .list(parts.map { scalar($0) })
    }
}
