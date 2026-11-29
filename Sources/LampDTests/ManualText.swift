import Foundation

/// The `lampd …` a text says, as words: in code blocks and in code spans.
enum ManualText {

    static func commands(_ text: String) -> [String] {
        var out: [String] = [], prose = "", fenced = false, open = ""
        for line in text.components(separatedBy: "\n") {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { fenced.toggle(); continue }
            guard fenced else { prose += line + "\n"; continue }
            let joined = open + line.trimmingCharacters(in: .whitespaces)
            if joined.hasSuffix("\\") { open = joined.dropLast().trimmingCharacters(in: .whitespaces) + " "; continue }
            open = ""
            // A quoted value may go on at the next line.
            if joined.hasPrefix("lampd "), joined.filter({ $0 == "'" }).count % 2 == 1 { open = joined + " "; continue }
            if joined.hasPrefix("lampd ") { out.append(joined.components(separatedBy: "   #")[0].components(separatedBy: " <<")[0]) }
        }
        for span in prose.components(separatedBy: "`").enumerated() where span.offset % 2 == 1 {
            let code = span.element.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            if code.hasPrefix("lampd ") { out.append(code) }
        }
        return out
    }

    /// Split as a shell would, quotes kept together; `[…]` is what may be left out.
    static func words(_ command: String) -> [String] {
        var out: [String] = [], word = "", quote: Character?, started = false
        for c in command {
            if let q = quote {
                if c == q { quote = nil } else { word.append(c) }
            } else if c == "'" || c == "\"" {
                quote = c
                started = true
            } else if c == " " {
                if started || !word.isEmpty { out.append(word) }
                word = ""
                started = false
            } else if c == "<" {
                quote = ">"
                started = true
                word.append("a-")
            } else if c == "[" || c == "]" {
                continue
            } else {
                word.append(c)
            }
        }
        if started || !word.isEmpty { out.append(word) }
        return out
    }
}
