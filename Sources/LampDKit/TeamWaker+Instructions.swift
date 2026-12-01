import Foundation
import LampBoardCore

/// The words a woken director reads.
extension TeamWaker {

    /// The same, for a case to read.
    public static func instructionsForTests(project: String, director: String, digest: [String]) -> String {
        instructions(project: project, director: director, wakes: [], digest: digest, handoff: nil)
    }

    /// The director's wake: why, what was said to it, the digest, and how to answer it.
    /// - Parameter fresh: the run starts a conversation of its own (no session to resume): it is
    ///   told so, and given what is left of the one before, quoted (E-E12, lane work's conditions).
    /// - Parameter standing: its standing checks, when its clock woke it (R18).
    static func instructions(project: String, director: String, wakes: [Engine.Wake], digest: [String], handoff: String?, preamble: String? = nil, goal: String? = nil,
                             isDirector: Bool = true, fresh: Bool = false, standing: String? = nil) -> String {
        let read = "lampd item list --project \(project) --open"
        var parts: [String] = []
        if let preamble { parts.append(preamble) }
        if let goal { parts.append("The project's goal, the person's: \(Untrusted.line(goal))") }
        parts.append("You are \(director), \(isDirector ? "the director" : "a role") of \(project). You are woken because something changed of class since your last wake"
                     + (reasons(wakes).map { " (\($0))" } ?? "") + ".")
        // After who it is: a role's own words come first, as ever.
        parts += freshParts(fresh, handoff: handoff, read: read)
        let words = wakes.compactMap { wake in
            WakeDesk.words(wake).map { WakeWords.Message(id: wake.id, by: wake.actor, at: wake.requestedAt, text: $0) }
        }
        if !words.isEmpty { parts.append("Said to you:\n" + WakeWords.render(words, more: read).joined(separator: "\n")) }
        parts.append(digest.isEmpty ? "Nothing new is in the Registro." : Untrusted.quoted(WakeWords.cut(digest.joined(separator: "\n"), WakeWords.descriptionChars, more: read)))
        if let standing { parts.append(standing) }
        guard isDirector else { return parts.joined(separator: "\n\n") }
        parts.append("""
        Settle what you can yourself, under the project's directives. In your final answer:
        - for a blocked item you settle or have an opinion on, one line: NOTE <item-id>: <your decision or opinion>
        - only for a step the person alone can take, these lines: QUESTION FOR YOU: <the question>, then PROPOSAL: <what you recommend>, then DEADLINE: <yyyy-MM-dd HH:mm>
        Then one or two sentences on what you did. Nothing else is needed.
        """)
        return parts.joined(separator: "\n\n")
    }

    // theirs: packages/adapter-utils/src/server-utils.ts#selectPaperclipPromptSections at dadbc495 (a fresh session has its bootstrap and history; the words are ours)
    /// A fresh session's words, the same on every road a run is woken by (E-E12): it is new, and
    /// what is left of the one before is data, quoted, whole or a pointer when too long.
    static func freshParts(_ fresh: Bool, handoff: String?, read: String) -> [String] {
        guard fresh else { return [] }
        guard let handoff, !handoff.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [freshNote] }
        let kept = handoff.utf8.count <= SystemPrompt.maxBytes
            ? "What is left of your conversation before, as its last session wrote it:\n" + Untrusted.quoted(handoff.replacingOccurrences(of: "\u{0}", with: ""))
            : "What is left of your conversation before is too long to be given here: what matters of it is in the Registro (\(read))."
        return [freshNote, kept]
    }

    static let freshNote = "This is a new conversation: nothing of an earlier one is in it. What you need is in the Registro and in the project's files."

    /// `item_blocked ×2, person_answered`.
    static func reasons(_ wakes: [Engine.Wake]) -> String? {
        var counts: [(String, Int)] = []
        for wake in wakes {
            if let i = counts.firstIndex(where: { $0.0 == wake.reason }) { counts[i].1 += 1 } else { counts.append((wake.reason, 1)) }
        }
        return counts.isEmpty ? nil : counts.map { $0.1 > 1 ? "\($0.0) ×\($0.1)" : $0.0 }.joined(separator: ", ")
    }
}
