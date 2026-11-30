// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495: the bounds of a
// wake's payload in server/src/services/heartbeat/run-preparation.ts (140-150, 2255, 2287)
// and the rule of `enrichPromotedWakeContext` (server/src/modules/wake-queue/domain/context.ts):
// what is rendered is never carried, it is made again from the canonical ids at dispatch.
// MIT, Copyright (c) 2025 Paperclip AI. Changed: the words a wake brings and the digest's
// lines in place of a task's comments. See Ported/PAPERCLIP.md.
import Foundation

/// What a wake says in a prompt: made when the run starts, from what the wakes name,
/// and bounded, saying what was left out and how to read it.
public enum WakeWords {

    public static let messages = 8
    public static let messageChars = 4_000
    public static let messagesTotal = 12_000
    public static let descriptionChars = 12_000
    public static let attachments = 20

    public struct Message: Equatable, Sendable {
        public var id: String
        public var by: String
        public var at: Date
        public var text: String
        public init(id: String, by: String, at: Date, text: String) {
            self.id = id
            self.by = by
            self.at = at
            self.text = text
        }
    }

    /// The newest that fit, in their order, each cut where it must be.
    public static func render(_ all: [Message], more: String) -> [String] {
        var kept: [Message] = []
        var spent = 0
        for message in all.reversed() {
            guard kept.count < messages else { break }
            let room = min(messageChars, messagesTotal - spent)
            guard room > 0 else { break }
            var one = message
            one.text = cut(message.text, room, more: more)
            spent += min(message.text.count, room)
            kept.insert(one, at: 0)
        }
        var lines = kept.map { "- \($0.by), \(iso.string(from: $0.at)): \($0.text)" }
        if kept.count < all.count { lines.insert("(\(all.count - kept.count) earlier left out: \(more))", at: 0) }
        return lines
    }

    /// Cut at a length, and said so.
    public static func cut(_ text: String, _ max: Int, more: String) -> String {
        guard text.count > max else { return text }
        return String(text.prefix(max)) + " [cut at \(max) of \(text.count) characters: \(more)]"
    }

    /// A list kept to a number, and said so.
    public static func some(_ list: [String], _ max: Int, more: String) -> [String] {
        guard list.count > max else { return list }
        return Array(list.prefix(max)) + ["(\(list.count - max) more: \(more))"]
    }

    nonisolated(unsafe) static let iso = ISO8601DateFormatter()

    // MARK: the canonical ids

    /// The ids of two wakes folded into one, each once, in the order they came; the
    /// newest is the last.
    // theirs: server/src/modules/wake-queue/domain/context.ts#mergeWakeCommentIds at dadbc495
    public static func merged(_ existing: [String], _ incoming: [String]) -> [String] {
        var out: [String] = []
        for id in existing + incoming where !id.trimmed.isEmpty && !out.contains(id) { out.append(id) }
        return out
    }

    /// What the wakes folded into one run ask for together (E-W6).
    public struct Context: Equatable, Sendable {
        public var comments: [String]
        public var reasons: [String]
        public var freshSession: Bool
        /// An answered request it continues: never mixed with another's.
        public var interaction: String?
        /// Made from the ids at dispatch, and never carried.
        public var rendered: String?
        public var scope: String?
        public init(comments: [String] = [], reasons: [String] = [], freshSession: Bool = false, interaction: String? = nil,
                    rendered: String? = nil, scope: String? = nil) {
            self.comments = comments
            self.reasons = reasons
            self.freshSession = freshSession
            self.interaction = interaction
            self.rendered = rendered
            self.scope = scope
        }

        public var latestComment: String? { comments.last }

        /// - Parameter other: the one that came later.
        // theirs: server/src/services/heartbeat/run-preparation.ts#mergeCoalescedContextSnapshot at dadbc495
        public func merging(_ other: Context) -> Context {
            Context(comments: merged(comments, other.comments), reasons: merged(reasons, other.reasons),
                    // Asked for once, it stays asked for.
                    freshSession: freshSession || other.freshSession,
                    interaction: other.interaction ?? interaction, rendered: nil, scope: scope ?? other.scope)
        }

        /// As a run that starts takes it: the ids again, what had been rendered from
        /// older ids gone, an answered request kept only by its own wake.
        // theirs: server/src/modules/wake-queue/domain/context.ts#enrichPromotedWakeContext at dadbc495
        public func atDispatch(adding comment: String? = nil, scope fallback: String? = nil, isInteraction: Bool) -> Context {
            var out = self
            out.comments = WakeWords.merged(comments, [comment].compactMap { $0 })
            out.rendered = nil
            if !isInteraction { out.interaction = nil }
            out.scope = scope ?? fallback
            return out
        }

        /// Each answered request is a run of its own, and is never folded with
        /// anything else, in whichever order they come.
        // theirs: server/src/modules/wake-queue/domain/context.ts#wakeMustNotJoinActiveRun at dadbc495
        public static func mustNotJoin(active: Context, incoming: Context) -> Bool {
            active.interaction != nil || incoming.interaction != nil
        }
    }
}
