import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// The text added to the end of Claude Code's own system prompt for a run
/// (`appendSystemPrompt`).
///
/// Claude Code 2.1.332 renders it on a conversation's first request, records it,
/// and sends the record on every later one, «even when a later launch passes
/// different text, until the conversation is compacted» (its `--system-prompt-snapshot`,
/// read in the binary). So another text needs a fresh session to be heard; and it
/// is passed on every start, a resume too, since after a compaction it is
/// rendered again from what that start was given.
public enum SystemPrompt {

    /// One argument of a command takes 128 KB; what is said once a conversation
    /// takes far less. Longer is refused, never cut: half a rule is another rule.
    public static let maxBytes = 32 * 1024

    /// Why it cannot be given, or nil.
    public static func problem(_ text: String) -> String? {
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "appendSystemPrompt is words, or null" }
        if text.utf8.count > maxBytes { return "appendSystemPrompt is at most \(maxBytes) bytes" }
        if text.unicodeScalars.contains("\u{0}") { return "appendSystemPrompt holds a NUL, which no argument can" }
        return nil
    }

    /// Two texts with the same one are the same; nil for none.
    public static func fingerprint(_ text: String?) -> String? {
        text.map { SHA256.hash(data: Data($0.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined() }
    }
}
