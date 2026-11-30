// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapter-utils/src/server-utils.ts and the sections of
// packages/adapters/claude-local/src/server/execute.ts at dadbc495. MIT, Copyright
// (c) 2025 Paperclip AI. Changed: LampBoard's sections; nothing is cut of what a
// person wrote. See Ported/PAPERCLIP.md.
import Foundation

/// What a run is told, its parts in one order (E-E12): a fresh conversation is told
/// who it is, what it remembers of before and its whole task; one that goes on is
/// told only what happened since.
public enum RunPrompt {

    /// - Parameters:
    ///   - note: why it is fresh when it was to go on.
    ///   - bootstrap: what its role reads first; a fresh one alone.
    ///   - history: what is left of the conversation before; a fresh one alone.
    ///   - events: what woke it, as it stands: to both.
    ///   - task: its task, whole; to a fresh one, or when it was given just now.
    ///   - compact: the task in a line, for one that goes on; none is the whole.
    ///   - assigned: it was given the task by this wake, or recovers it.
    // theirs: packages/adapter-utils/src/server-utils.ts#selectPaperclipPromptSections at dadbc495
    public static func text(fresh: Bool, note: String? = nil, bootstrap: String? = nil, history: String? = nil, events: String? = nil,
                            task: String, compact: String? = nil, assigned: Bool = false) -> String {
        func said(_ text: String?) -> String? {
            guard let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return text
        }
        let whole = fresh || assigned
        let parts = [said(note), fresh ? said(bootstrap) : nil, fresh ? said(history).map { "What is left of the conversation before:\n\n" + $0 } : nil,
                     said(events), whole ? said(task) : said(compact) ?? said(task)]
        return parts.compactMap { $0 }.joined(separator: "\n\n")
    }
}
