// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/shared/src/frontmatter.ts and server/src/services/company-portability.ts,
// `parseYamlBlock` and `parseYamlScalar`, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a nested block takes the indent it is written at; a list may sit at its key's
// indent; single quotes; a quoted text's escapes are YAML's; flow lists and maps read
// without JSON; a plain text may go on over indented lines; a `:` in a list's item is a
// key only before a space (theirs reads `- https://x` as a map); a number that would lose
// a digit stays a text; nesting has a limit. See Ported/PAPERCLIP.md.
import Foundation

/// The part of YAML the teams' and the skills' files use: maps, lists, scalars,
/// block scalars, flow lists and maps. No anchors, no tags, no comments after a
/// plain text.
struct YamlReader {

    typealias Value = Frontmatter.Value

    struct Line {
        var indent: Int
        var content: String
        /// The line as written, for a block scalar, whose spaces count.
        var raw: Substring
        var isBlank: Bool { content.isEmpty }
        var isSkipped: Bool { content.isEmpty || content.hasPrefix("#") }
        var isItem: Bool { content == "-" || content.hasPrefix("- ") }
    }

    /// Deeper than this nothing is read: a file cannot make the reader's stack its own.
    static let maxDepth = 64

    private var lines: [Line]
    private var index = 0

    init(_ raw: String) {
        lines = raw.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map { line in
            Line(indent: line.prefix { $0 == " " }.count, content: line.trimmingCharacters(in: .whitespaces), raw: line)
        }
    }

    mutating func document() -> Value {
        guard let first = peek() else { return .map([:]) }
        return block(first.indent, 0)
    }

    /// The next line that says something, reached.
    private mutating func peek() -> Line? {
        while index < lines.count, lines[index].isSkipped { index += 1 }
        return index < lines.count ? lines[index] : nil
    }

    private mutating func block(_ level: Int, _ depth: Int) -> Value {
        guard depth < Self.maxDepth else {
            while let line = peek(), line.indent >= level { index += 1 }
            return .null
        }
        guard let first = peek(), first.indent >= level else { return .map([:]) }
        return first.isItem ? list(level, depth) : map(level, depth)
    }

    /// What a key or a dash with nothing after it holds.
    private mutating func nested(_ level: Int, _ depth: Int, itemsAtLevel: Bool) -> Value {
        guard let line = peek() else { return .null }
        if line.indent > level { return block(line.indent, depth + 1) }
        if itemsAtLevel, line.indent == level, line.isItem { return block(level, depth + 1) }
        return .null
    }

    private mutating func list(_ level: Int, _ depth: Int) -> Value {
        var values: [Value] = []
        while let line = peek(), line.indent == level, line.isItem {
            let rest = line.content.dropFirst().trimmingCharacters(in: .whitespaces)
            if rest.isEmpty {
                index += 1
                values.append(nested(level, depth, itemsAtLevel: false))
            } else if rest == "-" || rest.hasPrefix("- ") || (Self.key(rest) != nil && Self.blockHeader(rest) == nil) {
                // `- kind: x`, with its other keys under it: the item is a block of its own.
                let column = level + line.content.count - rest.count
                lines[index].indent = column
                lines[index].content = rest
                values.append(block(column, depth + 1))
            } else {
                index += 1
                values.append(scalar(rest, level))
            }
        }
        return .list(values)
    }

    private mutating func map(_ level: Int, _ depth: Int) -> Value {
        var record: [String: Value] = [:]
        while let line = peek(), line.indent >= level {
            guard line.indent == level, !line.isItem, let (name, rest) = Self.key(line.content) ?? Self.looseKey(line.content) else {
                index += 1
                continue
            }
            index += 1
            record[name] = rest.isEmpty ? nested(level, depth, itemsAtLevel: true) : scalar(rest, level)
        }
        return .map(record)
    }

    // MARK: keys

    /// `key: rest` or `key:`, the key quoted or not; nil when the line has no key.
    static func key(_ content: String) -> (String, String)? {
        if let quote = content.first, quote == "\"" || quote == "'" {
            guard let (text, after) = quoted(Substring(content)), after.first == ":" else { return nil }
            let rest = after.dropFirst()
            guard rest.isEmpty || rest.first == " " else { return nil }
            return (text, rest.trimmingCharacters(in: .whitespaces))
        }
        if content.hasPrefix("[") || content.hasPrefix("{") { return nil }
        var i = content.startIndex
        while let colon = content[i...].firstIndex(of: ":") {
            let next = content.index(after: colon)
            if next == content.endIndex || content[next] == " " {
                let name = content[..<colon].trimmingCharacters(in: .whitespaces)
                return name.isEmpty ? nil : (name, content[next...].trimmingCharacters(in: .whitespaces))
            }
            i = next
        }
        return nil
    }

    /// `key:rest` in a map, as Paperclip reads it.
    static func looseKey(_ content: String) -> (String, String)? {
        guard let colon = content.firstIndex(of: ":"), colon > content.startIndex, !content.hasPrefix("\""), !content.hasPrefix("'") else { return nil }
        return (content[..<colon].trimmingCharacters(in: .whitespaces), content[content.index(after: colon)...].trimmingCharacters(in: .whitespaces))
    }

    // MARK: scalars

    /// A value that starts on a key's or a dash's own line and may go on under it.
    private mutating func scalar(_ first: String, _ parent: Int) -> Value {
        if let header = Self.blockHeader(first) { return .string(blockScalar(header, parent)) }
        if first.hasPrefix("\"") || first.hasPrefix("'") {
            var text = first
            while Self.quoted(Substring(text)) == nil, let more = continuation(parent) { text += " " + more }
            return Self.value(text)
        }
        if first.hasPrefix("[") || first.hasPrefix("{") {
            var text = first
            while YamlFlow.value(text) == nil, let more = continuation(parent) { text += " " + more }
            return Self.value(text)
        }
        var text = first
        while index < lines.count, lines[index].indent > parent, !lines[index].isSkipped, !lines[index].isItem,
              Self.key(lines[index].content) == nil {
            text += " " + lines[index].content
            index += 1
        }
        return Self.value(text)
    }

    private mutating func continuation(_ parent: Int) -> String? {
        guard index < lines.count, lines[index].isBlank || lines[index].indent > parent else { return nil }
        defer { index += 1 }
        return lines[index].content
    }

    static func value(_ raw: String) -> Value {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("\"") || s.hasPrefix("'") {
            guard let (text, after) = quoted(Substring(s)), isComment(after) else { return .string(s) }
            return .string(text)
        }
        if s.hasPrefix("[") || s.hasPrefix("{") { return YamlFlow.value(s) ?? .string(s) }
        return plain(s)
    }

    static func isComment(_ rest: Substring) -> Bool {
        let text = rest.trimmingCharacters(in: .whitespaces)
        return text.isEmpty || (text.hasPrefix("#") && rest.first == " ")
    }

    static func plain(_ s: String) -> Value {
        switch s {
        case "": return .string("")
        case "null", "~": return .null
        case "true": return .bool(true)
        case "false": return .bool(false)
        default: break
        }
        // A code with leading zeros, or more digits than a number keeps, is a text.
        if s.utf8.count <= 16, s.range(of: #"^-?(0|[1-9][0-9]*)(\.[0-9]+)?$"#, options: .regularExpression) != nil, let n = Double(s) {
            return .number(n)
        }
        return .string(s)
    }

    /// A quoted text at the start, and what follows its closing quote; nil when
    /// it does not close, or has an escape that is none.
    static func quoted(_ s: Substring) -> (String, Substring)? {
        guard let quote = s.first else { return nil }
        if quote == "'" {
            var out = ""
            var rest = s.dropFirst()
            while let end = rest.firstIndex(of: "'") {
                out += rest[..<end]
                rest = rest[rest.index(after: end)...]
                guard rest.first == "'" else { return (out, rest) }
                out += "'"
                rest = rest.dropFirst()
            }
            return nil
        }
        var out = String.UnicodeScalarView()
        let scalars = s.unicodeScalars
        var i = scalars.index(after: scalars.startIndex)
        while i < scalars.endIndex {
            let c = scalars[i]
            i = scalars.index(after: i)
            if c == "\"" { return (String(out), s[i...]) }
            guard c == "\\" else {
                out.append(c)
                continue
            }
            guard let found = YamlEscape.read(scalars, &i) else { return nil }
            out.append(contentsOf: found)
        }
        return nil
    }

    // MARK: block scalars

    struct BlockHeader {
        var folded: Bool
        var chomp: Character?
        var indent: Int?
    }

    static func blockHeader(_ s: String) -> BlockHeader? {
        guard s.range(of: #"^[|>]([+-][1-9]?|[1-9][+-]?)?( +#.*)?$"#, options: .regularExpression) != nil else { return nil }
        let marks = s.prefix { $0 != " " }
        return BlockHeader(folded: s.first == ">", chomp: marks.first { $0 == "+" || $0 == "-" },
                           indent: marks.first { $0.isNumber }.flatMap { $0.wholeNumberValue })
    }

    private mutating func blockScalar(_ header: BlockHeader, _ parent: Int) -> String {
        var texts: [String] = []
        var column = header.indent.map { parent + $0 }
        while index < lines.count {
            let line = lines[index]
            if line.isBlank {
                texts.append(column.map { String(line.raw.dropFirst($0)) } ?? "")
            } else {
                let at = column ?? line.indent
                guard at > parent, line.indent >= at else { break }
                column = at
                texts.append(String(line.raw.dropFirst(at)))
            }
            index += 1
        }
        var trailing = 0
        while let last = texts.last, last.isEmpty {
            texts.removeLast()
            trailing += 1
        }
        guard !texts.isEmpty else { return header.chomp == "+" ? String(repeating: "\n", count: trailing) : "" }
        let body = header.folded ? Self.fold(texts) : texts.joined(separator: "\n")
        switch header.chomp {
        case "-": return body
        case "+": return body + String(repeating: "\n", count: trailing + 1)
        default: return body + "\n"
        }
    }

    /// Folded lines: one after the other is a space, an empty one is a break, and
    /// a line set further in keeps its own.
    private static func fold(_ texts: [String]) -> String {
        var out = ""
        var blanks = 0
        var lastSet = false
        for (i, text) in texts.enumerated() {
            if text.isEmpty {
                blanks += 1
                continue
            }
            let set = text.hasPrefix(" ") || text.hasPrefix("\t")
            if i > 0, !out.isEmpty || blanks > 0 {
                if set || lastSet { out += String(repeating: "\n", count: out.isEmpty ? blanks : blanks + 1) }
                else { out += blanks > 0 ? String(repeating: "\n", count: blanks) : " " }
            }
            out += text
            blanks = 0
            lastSet = set
        }
        return out
    }
}
