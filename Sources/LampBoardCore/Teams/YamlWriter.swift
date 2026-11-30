// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/company-portability.ts, `renderYamlBlock` and `renderFrontmatter`,
// at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a map's keys are in the order given, the others by name; a key that is no plain
// word is quoted. See Ported/PAPERCLIP.md.
import Foundation

/// Values as YAML that `YamlReader` gives back as they were: every text in
/// double quotes, its accents as they are.
public enum YamlWriter {

    public static func text(_ value: Frontmatter.Value, first: [String] = []) -> String {
        lines(value, indent: 0, first: first).joined(separator: "\n") + "\n"
    }

    /// A markdown file's header, between its two lines.
    public static func header(_ fields: [String: Frontmatter.Value], first: [String] = []) -> String {
        fields.isEmpty ? "---\n---" : "---\n" + lines(.map(fields), indent: 0, first: first).joined(separator: "\n") + "\n---"
    }

    /// No call for each line, so that a long list is a loop, not a stack.
    public static func lines(_ value: Frontmatter.Value, indent: Int, first: [String] = []) -> [String] {
        enum Step {
            case line(String)
            case value(Frontmatter.Value, Int)
        }
        var out: [String] = []
        var stack: [Step] = [.value(value, indent)]
        while let step = stack.popLast() {
            guard case .value(let current, let level) = step else {
                if case .line(let text) = step { out.append(text) }
                continue
            }
            let margin = String(repeating: "  ", count: level)
            switch current {
            case .list(let items) where !items.isEmpty:
                for item in items.reversed() {
                    if isInline(item) {
                        stack.append(.line("\(margin)- \(scalar(item))"))
                    } else {
                        stack.append(.value(item, level + 1))
                        stack.append(.line("\(margin)-"))
                    }
                }
            case .map(let record) where !record.isEmpty:
                let order = first.filter { record[$0] != nil } + record.keys.filter { !first.contains($0) }.sorted()
                for name in order.reversed() {
                    let item = record[name]!
                    if isInline(item) {
                        stack.append(.line("\(margin)\(key(name)): \(scalar(item))"))
                    } else {
                        stack.append(.value(item, level + 1))
                        stack.append(.line("\(margin)\(key(name)):"))
                    }
                }
            default:
                out.append(margin + scalar(current))
            }
        }
        return out
    }

    private static func isInline(_ value: Frontmatter.Value) -> Bool {
        switch value {
        case .list(let items): return items.isEmpty
        case .map(let record): return record.isEmpty
        default: return true
        }
    }

    static func key(_ name: String) -> String {
        name.range(of: #"^[A-Za-z0-9_][A-Za-z0-9_.-]*\z"#, options: .regularExpression) != nil ? name : quote(name)
    }

    static func scalar(_ value: Frontmatter.Value) -> String {
        switch value {
        case .string(let s): return quote(s)
        case .number(let n): return PlainNumber.text(n)
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        case .list: return "[]"
        case .map: return "{}"
        }
    }

    /// A text that needs no quotes to be read back as itself, by any reader.
    public static func isPlain(_ s: String) -> Bool {
        s.range(of: #"^[A-Za-z]([A-Za-z0-9 ._()/-]*[A-Za-z0-9._)-])?\z"#, options: .regularExpression) != nil
            && !["true", "false", "null", "yes", "no", "on", "off", "y", "n"].contains(s.lowercased())
    }

    /// In double quotes, with what would end it or break its line escaped.
    public static func quote(_ s: String) -> String {
        var out = "\""
        for c in s.unicodeScalars {
            switch c {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case "\u{85}", "\u{2028}", "\u{2029}", "\u{FEFF}": out += "\\u" + hex(c)
            default:
                if c.value < 0x20 || c.value == 0x7F { out += "\\u" + hex(c) } else { out.unicodeScalars.append(c) }
            }
        }
        return out + "\""
    }

    private static func hex(_ c: Unicode.Scalar) -> String {
        let s = String(c.value, radix: 16)
        return String(repeating: "0", count: 4 - s.count) + s
    }
}
