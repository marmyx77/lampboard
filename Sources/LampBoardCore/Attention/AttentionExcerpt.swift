// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/services/attention.ts `stripMarkdown`, `excerpt`, `DETAIL_EXCERPT_LENGTH`,
// `DETAIL_IMAGE_LIMIT`. MIT, Copyright (c) 2025 Paperclip AI. Changed: NSRegularExpression in
// place of JavaScript's. See Ported/PAPERCLIP.md.
import Foundation

/// What a card's detail shows of a text (A-A26): its words, not its markdown.
public enum AttentionExcerpt {

    public static let length = 160
    public static let images = 3

    private static let rules: [(NSRegularExpression?, String)] = [
        (#"```[\s\S]*?```"#, " "), (#"`([^`]+)`"#, "$1"), (#"!\[[^\]]*\]\([^)]*\)"#, " "), (#"\[([^\]]+)\]\([^)]*\)"#, "$1"),
        (#"^#{1,6}\s+"#, ""), (#"^\s*(?:[-*_]\s*){3,}$"#, " "), (#"^\s*>+\s?"#, ""), (#"^\s*[-*+]\s+"#, ""),
        // JavaScript's `\w` with no `u` flag: ASCII alone.
        (#"(\*\*|__|~~)(?=\S)([\s\S]*?\S)\1"#, "$2"), (#"(^|[^A-Za-z0-9_*])[*_](?=\S)([^*_\n]*?\S)[*_](?=[^A-Za-z0-9_*]|$)"#, "$1$2"),
        (#"\s+"#, " "),
    ].map { (try? NSRegularExpression(pattern: $0.0, options: [.anchorsMatchLines]), $0.1) }

    // theirs: server/src/services/attention.ts#stripMarkdown at dadbc495
    public static func strip(_ text: String) -> String {
        var out = text
        for (rule, template) in rules {
            guard let rule else { continue }
            out = rule.stringByReplacingMatches(in: out, range: NSRange(out.startIndex..., in: out), withTemplate: template)
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // theirs: server/src/services/attention.ts#excerpt at dadbc495
    public static func of(_ text: String?, length: Int = length) -> String? {
        guard let text else { return nil }
        let cleaned = strip(text)
        guard !cleaned.isEmpty else { return nil }
        // Counted as JavaScript counts a string: in UTF-16 units, not in what a person sees.
        let units = Array(cleaned.utf16)
        guard units.count > length else { return cleaned }
        let cut = String(decoding: units.prefix(max(0, length - 1)), as: UTF16.self)
        return cut.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression) + "..."
    }
}
