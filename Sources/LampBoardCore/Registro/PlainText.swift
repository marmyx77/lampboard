import Foundation

/// An agent's Markdown as plain words, for a title: what a person reads in a
/// row and in an alert, where no one draws bold or links.
public enum PlainText {

    private static let rules: [(NSRegularExpression, String)] = [
        // An image or a link: its words.
        (#"!?\[([^\]]*)\]\([^)\s]*(?:\s+"[^"]*")?\)"#, "$1"),
        // Bold, italic, struck: the words between a pair of marks.
        (#"(?<![\w*])\*{1,3}(?=\S)(.+?)(?<=\S)\*{1,3}(?![\w*])"#, "$1"),
        // Underscores only around several words: `__init__` is a name.
        (#"(?<!\w)_{1,2}(?=\S)([^_]*\s[^_]*)(?<=\S)_{1,2}(?!\w)"#, "$1"),
        (#"~~(?=\S)(.+?)(?<=\S)~~"#, "$1"),
        (#"`+([^`]+)`+"#, "$1"),
        // A mark whose pair was cut off with the rest of the sentence.
        (#"(^|\s)\*{2,3}(?=\S)|(?<=\S)\*{2,3}(?=\s|$|[.,:;!?])"#, "$1"),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    private static let head = try! NSRegularExpression(pattern: #"^\s*(#{1,6}\s+|>\s+|[-*+]\s+|\d{1,2}[.)]\s+)+"#)

    /// The text with its inline marks taken off, its own words untouched.
    public static func inline(_ text: String) -> String {
        rules.reduce(text) { partial, rule in
            rule.0.stringByReplacingMatches(in: partial, range: NSRange(partial.startIndex..., in: partial), withTemplate: rule.1)
        }
    }

    /// One plain line: no heading, quote or list mark at its start, no inline
    /// marks, spaces folded.
    public static func line(_ text: String) -> String {
        let words = inline(text)
        let cut = head.stringByReplacingMatches(in: words, range: NSRange(words.startIndex..., in: words), withTemplate: "")
        let plain = cut.isEmpty ? words : cut
        return plain.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

/// The project a folder belongs to: its own name, and for a worktree kept in
/// `<repository>/.claude/worktrees/`, the repository's, never the worktree's.
public enum ProjectName {
    public static func of(_ folder: String) -> String {
        let path = folder.range(of: "/.claude/worktrees/").map { String(folder[..<$0.lowerBound]) } ?? folder
        let name = (path as NSString).lastPathComponent
        return name.isEmpty ? (folder as NSString).lastPathComponent : name
    }
}
