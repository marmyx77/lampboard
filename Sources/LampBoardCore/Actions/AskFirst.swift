// Follows Paperclip (github.com/paperclipai/paperclip) at dadbc495: the action requests of
// server/src/services/tool-access.ts, tool-action-review.ts, tool-approval-execution.ts and
// tool-review-expiry.ts. MIT, Copyright (c) 2025 Paperclip AI. Changed: a call is a command a run
// asks lampd to run for it, in its own folder, never through a shell; the person approves it on a
// card of lampd's own. See Ported/PAPERCLIP.md.
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation

/// An ask-first action (A-I30): one call a run asks the person for, stored and signed as it was
/// asked, run by lampd exactly once on the person's yes, its result given back to the run's role.
public enum AskFirst {

    // theirs: tool-review-expiry.ts (a pending action request lives one hour) at dadbc495
    public static let life: TimeInterval = 60 * 60
    /// A call's words, whole, at most: a longer one is refused, never cut and run.
    public static let longest = 16 * 1024
    /// One word shown at most this long; a longer one is withheld from the card.
    public static let shown = 2000
    /// What a run's output keeps.
    public static let resultKept = 4000
    /// How long the command may run.
    public static let deadline: TimeInterval = 120

    // theirs: tool-approval-execution.ts (approved → executing → executed | failed; pending → expired) at dadbc495
    public enum State: String, Codable, Sendable, CaseIterable {
        case pending, approved, executing, executed, failed, declined, expired
        public var isOver: Bool { [.executed, .failed, .declined, .expired].contains(self) }
    }

    /// What a run asks: a tool's name, its words, where.
    public struct Call: Codable, Equatable, Sendable {
        public var tool: String
        public var argv: [String]
        public var cwd: String
        public var summary: String?
        public init(tool: String, argv: [String], cwd: String, summary: String? = nil) {
            (self.tool, self.argv, self.cwd, self.summary) = (tool, argv, cwd, summary)
        }

        /// Why it cannot be asked, or nil.
        public var problem: String? {
            if !Self.isName(tool) { return "a tool is named with letters, digits and ._- (at most 64)" }
            if argv.isEmpty || argv[0].isEmpty { return "argv names the program first" }
            if !argv[0].hasPrefix("/") && argv[0].contains("/") { return "the program is a name, or a path from /" }
            if argv.contains(where: { $0.contains("\u{0}") }) { return "a word holds a NUL" }
            if !cwd.hasPrefix("/") || cwd == "/" { return "cwd is a folder from /, not / itself" }
            if canonical.utf8.count > AskFirst.longest { return "the call is longer than \(AskFirst.longest / 1024) KB: it is refused, not cut" }
            if let summary, summary.utf8.count > 500 { return "a summary is at most 500 bytes" }
            return nil
        }

        static func isName(_ s: String) -> Bool {
            !s.isEmpty && s.count <= 64 && s.unicodeScalars.allSatisfy { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "._-".unicodeScalars.contains($0)) }
        }

        /// The call's words as one text: what is signed and what makes two calls one.
        public var canonical: String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            struct Bare: Encodable { var tool: String; var argv: [String]; var cwd: String }
            return (try? encoder.encode(Bare(tool: tool, argv: argv, cwd: cwd))).map { String(decoding: $0, as: UTF8.self) } ?? ""
        }

        public var digest: String { SHA256.hash(data: Data(canonical.utf8)).map { String(format: "%02x", $0) }.joined() }

        // theirs: tool-action-review.ts (redacted arguments, withheld when too long) at dadbc495
        /// Its words as the person reads them before saying yes: a secret's value redacted, a word
        /// too long for a card withheld with its size.
        public var shownWords: [String] {
            argv.map { word in
                guard word.utf8.count <= AskFirst.shown else { return "[withheld: \(word.utf8.count) bytes]" }
                return SecretRedaction.command(word)
            }
        }
    }

    /// The card's lines: what runs, where, and how long it may wait.
    public static func detail(_ call: Call, who: String, expires: Date) -> String {
        var lines = ["\(who) asks to run, once, exactly this:", "", "  " + call.shownWords.joined(separator: " "), "", "in \(call.cwd)"]
        if let summary = call.summary { lines += ["", "Why: " + summary] }
        lines += ["", "It waits until \(EngineStamp.string(expires)); then it is not run."]
        return lines.joined(separator: "\n")
    }

    /// What became of it, for its run's role and for its card.
    public static func outcome(_ state: State, tool: String, result: String?) -> String {
        switch state {
        case .executed: return "\(tool) ran, once: " + (result ?? "exit 0")
        case .failed: return "\(tool) failed: " + (result ?? "no reason kept")
        case .declined: return "The person declined \(tool): it did not run."
        case .expired: return "Nobody approved \(tool) within an hour: it did not run."
        case .pending, .approved, .executing: return "\(tool) is \(state.rawValue)"
        }
    }
}

/// A moment as lampd writes it in words.
enum EngineStamp {
    static func string(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm 'UTC'"
        return f.string(from: date)
    }
}
