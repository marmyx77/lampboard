// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/shared/src/frontmatter.ts and server/src/services/company-portability.ts,
// `parseYamlBlock` and `parseYamlScalar`, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a nested block takes the indent it is written at; a list may sit at its key's
// indent; single quotes; a quoted text's escapes are YAML's; flow lists and maps read
// without JSON; a plain text may go on over indented lines; a `:` in a list's item is a
// key only before a space (theirs reads `- https://x` as a map); a number that would not be
// written back the same stays a text; nesting has a limit. See Ported/PAPERCLIP.md.
import Foundation

/// The part of YAML the teams' and the skills' files use: maps, lists, scalars,
/// block scalars, flow lists and maps. No anchors, no tags, no comments after a
/// plain text.
///
/// Read by unicode scalar, never by character: a quote followed by a combining
/// mark is a quote. Each line is looked at once, whatever it leaves open.
struct YamlReader {

    typealias Value = Frontmatter.Value
    typealias Text = Substring.UnicodeScalarView

    struct Line {
        var indent: Int
        var content: Text
        /// The line as written, for a block scalar, whose spaces count.
        var raw: Text
        var isBlank: Bool { content.isEmpty }
        var isSkipped: Bool { content.first == nil || content.first == "#" }
        var isItem: Bool { YamlReader.isItem(content) }
    }

    /// Deeper than this nothing is read: a file cannot make the reader's stack its own.
    static let maxDepth = 64

    private var lines: [Line]
    private var index = 0

    init(_ raw: String) {
        let all = raw.replacingOccurrences(of: "\r\n", with: "\n", options: .literal)
        lines = Substring(all).unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            Line(indent: line.prefix { $0 == " " }.count, content: Self.trimmed(line), raw: line)
        }
    }

    static func trimmed(_ s: Text) -> Text {
        var out = s.drop { $0 == " " || $0 == "\t" || $0 == "\r" }
        while let last = out.last, last == " " || last == "\t" || last == "\r" { out.removeLast() }
        return out
    }

    static func isItem(_ s: Text) -> Bool {
        guard s.first == "-" else { return false }
        let rest = s.dropFirst()
        return rest.isEmpty || rest.first == " " || rest.first == "\t"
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
            let rest = Self.trimmed(line.content.dropFirst())
            if rest.isEmpty {
                index += 1
                values.append(nested(level, depth, itemsAtLevel: false))
            } else if Self.isItem(rest) || (Self.key(rest) != nil && Self.blockHeader(rest) == nil) {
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
    static func key(_ content: Text) -> (String, Text)? {
        guard let first = content.first, first != "[", first != "{" else { return nil }
        if first == "\"" || first == "'" {
            guard let (text, after) = quoted(content), after.first == ":" else { return nil }
            let rest = after.dropFirst()
            guard rest.isEmpty || rest.first == " " || rest.first == "\t" else { return nil }
            return (text, trimmed(rest))
        }
        var i = content.startIndex
        while let colon = content[i...].firstIndex(of: ":") {
            let next = content.index(after: colon)
            if next == content.endIndex || content[next] == " " || content[next] == "\t" {
                let name = trimmed(content[..<colon])
                return name.isEmpty ? nil : (String(name), trimmed(content[next...]))
            }
            i = next
        }
        return nil
    }

    /// `key:rest` in a map, as Paperclip reads it.
    static func looseKey(_ content: Text) -> (String, Text)? {
        guard content.first != "\"", content.first != "'", let colon = content.firstIndex(of: ":"), colon > content.startIndex else { return nil }
        return (String(trimmed(content[..<colon])), trimmed(content[content.index(after: colon)...]))
    }

    // MARK: scalars

    /// A value that starts on a key's or a dash's own line and may go on under it.
    private mutating func scalar(_ first: Text, _ parent: Int) -> Value {
        if let header = Self.blockHeader(first) { return .string(blockScalar(header, parent)) }
        guard let opening = first.first, opening == "\"" || opening == "'" || opening == "[" || opening == "{" else {
            return plainScalar(first, parent)
        }
        // What is open is followed one letter at a time, and read once, when it is closed.
        var open = YamlOpen()
        open.take(first)
        var parts = [String(first)]
        while !open.isClosed, let more = continuation(parent) {
            open.take(" ")
            open.take(more)
            parts.append(String(more))
        }
        return Self.value(Substring(parts.joined(separator: " ")).unicodeScalars)
    }

    private mutating func plainScalar(_ first: Text, _ parent: Int) -> Value {
        var parts = [String(first)]
        while index < lines.count, lines[index].indent > parent, !lines[index].isSkipped, !lines[index].isItem,
              Self.key(lines[index].content) == nil {
            parts.append(String(lines[index].content))
            index += 1
        }
        return Self.value(Substring(parts.joined(separator: " ")).unicodeScalars)
    }

    private mutating func continuation(_ parent: Int) -> Text? {
        guard index < lines.count, lines[index].isBlank || lines[index].indent > parent else { return nil }
        defer { index += 1 }
        return lines[index].content
    }

    static func value(_ raw: Text) -> Value {
        let s = trimmed(raw)
        if s.first == "\"" || s.first == "'" {
            guard let (text, after) = quoted(s), isComment(after) else { return .string(String(s)) }
            return .string(text)
        }
        if s.first == "[" || s.first == "{" { return YamlFlow.value(s) ?? .string(String(s)) }
        return plain(String(s))
    }

    /// Nothing, or a comment after a space.
    static func isComment(_ rest: Text) -> Bool {
        guard let first = rest.first else { return true }
        let text = trimmed(rest)
        return text.isEmpty || (text.first == "#" && (first == " " || first == "\t"))
    }

    static func plain(_ s: String) -> Value {
        switch s {
        case "": return .string("")
        case "null", "~": return .null
        case "true": return .bool(true)
        case "false": return .bool(false)
        default: return PlainNumber.exact(s).map(Value.number) ?? .string(s)
        }
    }

    /// A quoted text at the start, and what follows its closing quote; nil when
    /// it does not close, or has an escape that is none.
    static func quoted(_ s: Text) -> (String, Text)? {
        guard let quote = s.first else { return nil }
        var out = String.UnicodeScalarView()
        var i = s.index(after: s.startIndex)
        while i < s.endIndex {
            let c = s[i]
            i = s.index(after: i)
            if c == quote {
                guard quote == "'", i < s.endIndex, s[i] == "'" else { return (String(out), s[i...]) }
                out.append("'")
                i = s.index(after: i)
            } else if c == "\\", quote == "\"" {
                guard let found = YamlEscape.read(s, &i) else { return nil }
                out.append(contentsOf: found)
            } else {
                out.append(c)
            }
        }
        return nil
    }

    // MARK: block scalars

    struct BlockHeader {
        var folded: Bool
        var chomp: Unicode.Scalar?
        var indent: Int?
    }

    static func blockHeader(_ s: Text) -> BlockHeader? {
        guard let first = s.first, first == "|" || first == ">" else { return nil }
        let marks = s.dropFirst().prefix { $0 != " " && $0 != "\t" }
        let rest = trimmed(s[marks.endIndex...])
        guard marks.count <= 2, rest.isEmpty || rest.first == "#" else { return nil }
        let chomps = marks.filter { $0 == "+" || $0 == "-" }, digits = marks.filter { ("1"..."9").contains($0) }
        guard chomps.count <= 1, digits.count <= 1, chomps.count + digits.count == marks.count else { return nil }
        return BlockHeader(folded: first == ">", chomp: chomps.first, indent: digits.first.map { Int($0.value) - 48 })
    }

    private mutating func blockScalar(_ header: BlockHeader, _ parent: Int) -> String {
        var texts: [Text] = []
        var column = header.indent.map { parent + $0 }
        while index < lines.count {
            let line = lines[index]
            if line.isBlank {
                texts.append(column.map { line.raw.dropFirst($0) } ?? Substring("").unicodeScalars)
            } else {
                let at = column ?? line.indent
                guard at > parent, line.indent >= at else { break }
                column = at
                texts.append(line.raw.dropFirst(at))
            }
            index += 1
        }
        var trailing = 0
        while let last = texts.last, last.isEmpty {
            texts.removeLast()
            trailing += 1
        }
        guard !texts.isEmpty else { return header.chomp == "+" ? String(repeating: "\n", count: trailing) : "" }
        let body = header.folded ? Self.fold(texts) : texts.map { String($0) }.joined(separator: "\n")
        switch header.chomp {
        case "-": return body
        case "+": return body + String(repeating: "\n", count: trailing + 1)
        default: return body + "\n"
        }
    }

    /// Folded lines: one after the other is a space, an empty one is a break, and
    /// a line set further in keeps its own.
    private static func fold(_ texts: [Text]) -> String {
        var out = ""
        var blanks = 0
        var lastSet = false
        for (i, text) in texts.enumerated() {
            if text.isEmpty {
                blanks += 1
                continue
            }
            let set = text.first == " " || text.first == "\t"
            if i > 0, !out.isEmpty || blanks > 0 {
                if set || lastSet { out += String(repeating: "\n", count: out.isEmpty ? blanks : blanks + 1) }
                else { out += blanks > 0 ? String(repeating: "\n", count: blanks) : " " }
            }
            out += String(text)
            blanks = 0
            lastSet = set
        }
        return out
    }
}

/// Whether a quoted text or a flow value that goes on over lines is closed yet:
/// followed, not read again at each line.
struct YamlOpen {
    private var depth = 0
    private var quote: Unicode.Scalar?
    private var escaped = false
    private var started = false
    /// The last letter that is not a space: a quote opens a text only where one may start.
    private var last: Unicode.Scalar = "["

    var isClosed: Bool { started && depth == 0 && quote == nil }

    mutating func take(_ s: String) { take(Substring(s).unicodeScalars) }

    mutating func take(_ s: YamlReader.Text) {
        for c in s {
            started = true
            if let q = quote {
                // Two single quotes close and open again, which comes to the same.
                if escaped { escaped = false } else if c == "\\", q == "\"" { escaped = true } else if c == q { quote = nil }
            } else if (c == "\"" || c == "'") && ("[{,:".unicodeScalars.contains(last) || (c == "'" && last == "'")) {
                quote = c
            } else if c == "[" || c == "{" {
                depth += 1
            } else if c == "]" || c == "}" {
                depth -= 1
            }
            if depth < 0 { depth = 0 }
            if c != " ", c != "\t" { last = c }
        }
    }
}
