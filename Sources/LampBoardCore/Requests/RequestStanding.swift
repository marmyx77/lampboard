// Follows Paperclip's server/src/services/issue-question-context.ts at dadbc495,
// `historicalQuestionCondition` and `activeIssueInteractionCondition`, and the terminal rule
// of issue-thread-interactions.ts, `expirePendingInteractionsForTerminalIssue`. MIT, Copyright
// (c) 2025 Paperclip AI. Changed: newer direction is the person's word on the item itself
// (D196), never a transcript that grew. See Ported/PAPERCLIP.md.
import Foundation

/// Where a pending request stands besides its answer: overtaken by a newer word of the
/// person's (A-I18), or left without its task (A-I14).
public enum RequestStanding {

    /// A task as a request sees it.
    public enum Task: Sendable, Equatable { case open, done, cancelled }

    // theirs: server/src/services/issue-question-context.ts#historicalQuestionCondition at dadbc495
    /// An ordinary question older than the person's newer word on it: still answerable, no
    /// reminder, and nothing waits for it. A yes, a list, a verdict or work proposed keeps its
    /// gate whatever is said: only its own answer decides it.
    public static func isHistorical(_ entry: RegistroState.Entry, kind: Engine.RequestKind) -> Bool {
        guard kind == .askUserQuestions, entry.isOpen else { return false }
        // What it asked before is a mark in its conversation; the file keeps whole seconds, so
        // within one the order says which came first.
        let since = entry.thread.lastIndex { $0.message.what == "asked" }.map { $0 + 1 } ?? 0
        return entry.thread[since...].contains { isDirection($0.message, since: entry.askedAt) }
    }

    /// A newer direction: what the person wrote on the item, or that they wrote in its
    /// conversation. Not an agent's word, a rule's, an answer, a picture alone, words kept
    /// from an older question, or the note of something taken back or set aside.
    static func isDirection(_ message: ItemMessage, since asked: Date) -> Bool {
        guard message.by == "you", message.at >= asked.addingTimeInterval(-1) else { return false }
        return message.what == nil || message.what == "spoke"
    }

    /// Whether the task's end closes it: a cancelled task closes all, a done one all but what
    /// is history, which may still be answered.
    public static func closes(_ task: Task, historical: Bool) -> Bool {
        switch task {
        case .open: return false
        case .cancelled: return true
        case .done: return !historical
        }
    }

    // theirs: server/src/services/issue-question-context.ts#activeIssueInteractionCondition at dadbc495
    /// The requests that still hold a task: pending, not history, not set aside.
    public static func gates(_ pending: [(item: String, kind: Engine.RequestKind, historical: Bool, dismissed: Bool)]) -> [String] {
        pending.filter { !$0.historical && !$0.dismissed }.map(\.item)
    }

    /// What an agent is told of what still waits, so that it follows the newer direction.
    public static let guidance = """
    An earlier question of yours was overtaken by what the person said since. Follow the newer direction; go on with what does not need the answer; \
    withdraw the question when it no longer matters. If something still stops you, name it and ask only for that.
    """
}
