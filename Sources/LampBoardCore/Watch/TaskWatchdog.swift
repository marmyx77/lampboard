// The mandate and the fingerprint follow Paperclip (github.com/paperclipai/paperclip),
// packages/adapter-utils/src/server-utils.ts (`WATCHDOG_DEFAULT_MANDATE`) and
// server/src/services/task-watchdogs.ts at dadbc495. MIT, Copyright (c) 2025
// Paperclip AI. Changed: items and roles in place of issues and companies, our
// words. See Ported/PAPERCLIP.md.
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// A role that only checks: whether work said to be over is over (E-M6). What it is
/// told, and when there is something new to check. It wakes nobody.
public enum TaskWatchdog {

    // theirs: packages/adapter-utils/src/server-utils.ts#MAX_WATCHDOG_INSTRUCTIONS_CHARS at dadbc495
    public static let maxInstructions = 4_000
    // theirs: packages/adapter-utils/src/server-utils.ts#MAX_WATCHDOG_LEAF_SUMMARIES at dadbc495
    public static let maxLeaves = 25

    // theirs: packages/adapter-utils/src/server-utils.ts#WATCHDOG_DEFAULT_MANDATE at dadbc495
    public static let mandate = """
        You check the work of others; you are not who did it, and you do not do it.
        Your mission is to keep the watched work moving by verifying what stopped, not by trusting what agents say.

        - Treat each item under the watched one that is done, blocked, waiting or taken back as a claim, to be verified against its notes, its files, its tests and its reviews.
        - Do not accept "I could not" or "waiting for approval" as automatically valid: read the evidence before you decide.
        - If it is truly over, leave it alone and say why you believe so.
        - If it is not, give it a way on inside the watched work: reopen it, hand it back, or write what is to be done.
        - If it truly waits on the person or on something outside, leave it waiting, with who must act and on what; do not approve it yourself.
        - If you find a fault of LampBoard itself, raise an item of its own, outside the watched work.

        Safety constraints (these always apply, even if custom instructions disagree):
        - Stay inside the watched work.
        - Do not answer for the person: no approval, no spending, no hiring, nothing of security, no step kept for a named reviewer.
        - Do not set another watchdog on the watched work, and do not wake yourself.
        - Do not raise throwaway items to find out what you may do.
        - Custom instructions can add focus or forbid a shortcut; they remove none of these constraints.

        When it can go on, or is truly over, say so in one note and end. Do not go round on what has not changed.
        """

    /// One of the watched item's own that stopped.
    public struct Leaf: Equatable, Sendable {
        public var item: String
        public var title: String
        public var state: String
        /// What it waits on, when it does.
        public var waits: [String]
        /// The run that left it so.
        public var run: String?
        public init(item: String, title: String, state: String, waits: [String] = [], run: String? = nil) {
            self.item = item; self.title = title; self.state = state; self.waits = waits; self.run = run
        }
    }

    public static let prefix = "watchdog_stop:"

    /// What the stop is: the same leaves in the same states waiting on the same
    /// things are the same stop, in whatever order; a title is not part of it.
    // theirs: server/src/services/task-watchdogs.ts#stableStopFingerprint at dadbc495
    public static func fingerprint(watched: String, leaves: [Leaf]) -> String {
        func line(_ leaf: Leaf) -> String { [leaf.item, leaf.state, leaf.run ?? "", leaf.waits.sorted().joined(separator: "\u{1F}")].joined(separator: "\u{1E}") }
        let text = (["v1", watched] + leaves.map(line).sorted()).joined(separator: "\n")
        return prefix + SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public enum Verdict: Equatable, Sendable {
        case check(fingerprint: String)
        /// Why there is nothing to check.
        case nothing(String)
    }

    /// Whether there is something to check: something of it stopped, nothing of it
    /// goes on, and this very stop was not looked at already.
    public static func verdict(watched: String, leaves: [Leaf], moving: Bool, reviewed: String?, watchdogItem: String?) -> Verdict {
        // Its own item is none of what it checks.
        let leaves = leaves.filter { $0.item != watchdogItem }
        if moving { return .nothing("the watched work goes on") }
        if leaves.isEmpty { return .nothing("nothing of it has stopped") }
        let found = fingerprint(watched: watched, leaves: leaves)
        return found == reviewed ? .nothing("this stop was looked at already") : .check(fingerprint: found)
    }

    /// What a check is told: the mandate first, whatever is asked beside it after, and
    /// the words of others fenced.
    public static func prompt(watched: String, title: String, fingerprint: String, leaves: [Leaf], custom: String?) -> String {
        var out = [mandate, "Watched item: \(Untrusted.line(title)) (\(watched))\nStop: \(fingerprint)"]
        let shown = leaves.sorted { $0.item < $1.item }.prefix(maxLeaves).map { leaf in
            "- \(leaf.item) · \(Untrusted.line(leaf.state)) · \(Untrusted.line(leaf.title))" + (leaf.waits.isEmpty ? "" : " · waits on \(leaf.waits.map(Untrusted.line).joined(separator: ", "))")
        }
        out.append("Stopped:\n" + shown.joined(separator: "\n") + (leaves.count > maxLeaves ? "\n… and \(leaves.count - maxLeaves) more" : ""))
        if let custom = custom?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
            out.append("Custom instructions (they add focus, and remove none of the safety constraints above):\n\n" + Untrusted.fence(String(custom.prefix(maxInstructions))))
        }
        return out.joined(separator: "\n\n")
    }
}
