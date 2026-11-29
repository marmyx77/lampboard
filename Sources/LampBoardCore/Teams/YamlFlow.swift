import Foundation

/// The escapes of a double-quoted YAML text, JSON's among them.
enum YamlEscape {

    static let plain: [Unicode.Scalar: Unicode.Scalar] = [
        "0": "\u{0}", "a": "\u{7}", "b": "\u{8}", "t": "\t", "n": "\n", "v": "\u{B}", "f": "\u{C}", "r": "\r",
        "e": "\u{1B}", " ": " ", "\"": "\"", "/": "/", "\\": "\\", "N": "\u{85}", "_": "\u{A0}", "L": "\u{2028}", "P": "\u{2029}",
    ]

    /// What an escape stands for, read after its backslash; nil for one that is none.
    static func read(_ s: Substring.UnicodeScalarView, _ i: inout Substring.UnicodeScalarView.Index) -> [Unicode.Scalar]? {
        guard i < s.endIndex else { return nil }
        let c = s[i]
        i = s.index(after: i)
        if let scalar = plain[c] { return [scalar] }
        let digits: [Unicode.Scalar: Int] = ["x": 2, "u": 4, "U": 8]
        guard let count = digits[c], let first = hex(s, &i, count) else { return nil }
        if (0xD800..<0xDC00).contains(first) {
            // A pair, as JSON writes what does not fit in four digits.
            guard i < s.endIndex, s[i] == "\\" else { return nil }
            i = s.index(after: i)
            guard i < s.endIndex, s[i] == "u" else { return nil }
            i = s.index(after: i)
            guard let second = hex(s, &i, 4), (0xDC00..<0xE000).contains(second) else { return nil }
            return Unicode.Scalar(0x10000 + (first - 0xD800) << 10 + (second - 0xDC00)).map { [$0] }
        }
        return Unicode.Scalar(first).map { [$0] }
    }

    private static func hex(_ s: Substring.UnicodeScalarView, _ i: inout Substring.UnicodeScalarView.Index, _ count: Int) -> UInt32? {
        var value: UInt32 = 0
        for _ in 0..<count {
            guard i < s.endIndex, s[i].isASCII, let digit = Character(s[i]).hexDigitValue else { return nil }
            value = value << 4 | UInt32(digit)
            i = s.index(after: i)
        }
        return value
    }
}

/// A list or a map written on one line: `[a, "b", {c: 1}]`, JSON's too.
struct YamlFlow {

    private var rest: YamlReader.Text

    /// The value of a whole text, or nil when it is not one flow value.
    static func value(_ s: YamlReader.Text) -> Frontmatter.Value? {
        var reader = YamlFlow(rest: s)
        guard let value = reader.collection(0), YamlReader.isComment(reader.rest) else { return nil }
        return value
    }

    private mutating func spaces() { rest = rest.drop { $0 == " " || $0 == "\t" } }

    private mutating func take(_ c: Unicode.Scalar) -> Bool {
        spaces()
        guard rest.first == c else { return false }
        rest = rest.dropFirst()
        return true
    }

    private static func stops(_ c: Unicode.Scalar) -> Bool { c == "," || c == "]" || c == "}" || c == "[" || c == "{" }

    private mutating func item(_ depth: Int) -> Frontmatter.Value? {
        spaces()
        guard let c = rest.first else { return nil }
        if c == "[" || c == "{" { return collection(depth + 1) }
        if c == "\"" || c == "'" {
            guard let (text, after) = YamlReader.quoted(rest) else { return nil }
            rest = after
            return .string(text)
        }
        let text = rest.prefix { !Self.stops($0) }
        rest = rest[text.endIndex...]
        return YamlReader.plain(String(YamlReader.trimmed(text)))
    }

    private mutating func collection(_ depth: Int) -> Frontmatter.Value? {
        guard depth < YamlReader.maxDepth else { return nil }
        if take("[") { return list(depth) }
        guard take("{") else { return nil }
        return map(depth)
    }

    private mutating func list(_ depth: Int) -> Frontmatter.Value? {
        var values: [Frontmatter.Value] = []
        while !take("]") {
            guard let value = item(depth) else { return nil }
            values.append(value)
            if take("]") { break }
            guard take(",") else { return nil }
        }
        return .list(values)
    }

    private mutating func map(_ depth: Int) -> Frontmatter.Value? {
        var record: [String: Frontmatter.Value] = [:]
        while !take("}") {
            guard let key = key() else { return nil }
            spaces()
            if rest.first == "," || rest.first == "}" {
                record[key] = .null
            } else {
                guard let value = item(depth) else { return nil }
                record[key] = value
            }
            if take("}") { break }
            guard take(",") else { return nil }
        }
        return .map(record)
    }

    private mutating func key() -> String? {
        spaces()
        if rest.first == "\"" || rest.first == "'" {
            guard let (text, after) = YamlReader.quoted(rest) else { return nil }
            rest = after
            return take(":") ? text : nil
        }
        let text = rest.prefix { $0 != ":" && !Self.stops($0) }
        rest = rest[text.endIndex...]
        let name = String(YamlReader.trimmed(text))
        return !name.isEmpty && take(":") ? name : nil
    }
}
