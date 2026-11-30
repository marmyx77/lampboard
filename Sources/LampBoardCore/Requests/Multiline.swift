// Ported from Paperclip (github.com/paperclipai/paperclip), packages/shared/src/validators/text.ts
// at dadbc495. MIT, Copyright (c) 2025 Paperclip AI. See Ported/PAPERCLIP.md.
import Foundation

/// A note whose line breaks came written out: `\\n` is a break when the note has none of its own.
public enum Multiline {
    // theirs: packages/shared/src/validators/text.ts#normalizeEscapedLineBreaks at dadbc495
    /// One with a break of its own is left alone: there, `\\n` is code, a path or a prompt.
    public static func normalize(_ text: String) -> String {
        if text.unicodeScalars.contains(where: { $0 == "\n" || $0 == "\r" }) { return text }
        return ["\\r\\n", "\\n", "\\r"].reduce(text) { $0.replacingOccurrences(of: $1, with: "\n") }
    }
}
