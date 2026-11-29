// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/teams-catalog/src/frontmatter.ts at dadbc495,
// `parseFrontmatterMarkdown`. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: the YAML is `YamlReader`'s; a byte order mark is not a missing header.
// See Ported/PAPERCLIP.md.
import Foundation

/// A team's files are markdown with a YAML header, and a sidecar in YAML (§4.7).
/// This reads the part of YAML those files use (`YamlReader`). What it cannot read
/// it keeps as a string, so the validator can say what is wrong with it.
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
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }

        /// A scalar as it reads: a number and yes/no too.
        public var words: String? {
            switch self {
            case .number(let n): return PlainNumber.text(n)
            case .bool(let b): return b ? "true" : "false"
            default: return text
            }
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
        var text = raw.replacingOccurrences(of: "\r\n", with: "\n", options: .literal)
        if text.unicodeScalars.first == "\u{FEFF}" { text.unicodeScalars.removeFirst() }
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
        var reader = YamlReader(raw)
        return reader.document().map ?? [:]
    }
}
