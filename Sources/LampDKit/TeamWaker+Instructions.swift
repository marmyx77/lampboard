import Foundation
import LampBoardCore

/// The words a woken director reads.
extension TeamWaker {

    /// The same, for a case to read.
    public static func instructionsForTests(project: String, director: String, digest: [String]) -> String {
        instructions(project: project, director: director, wakes: [], digest: digest, handoff: nil)
    }

    /// The director's wake: why, what was said to it, the digest, and how to answer it.
    static func instructions(project: String, director: String, wakes: [Engine.Wake], digest: [String], handoff: String?, preamble: String? = nil, goal: String? = nil,
                             isDirector: Bool = true) -> String {
        let read = "lampd item list --project \(project) --open"
        var parts: [String] = []
        if let preamble { parts.append(preamble) }
        if let goal { parts.append("The project's goal, the person's: \(Untrusted.line(goal))") }
        if let handoff { parts.append("Your previous session's handoff note:\n\n" + handoff) }
        parts.append("You are \(director), \(isDirector ? "the director" : "a role") of \(project). You are woken because something changed of class since your last wake"
                     + (reasons(wakes).map { " (\($0))" } ?? "") + ".")
        let words = wakes.compactMap { wake in
            WakeDesk.words(wake).map { WakeWords.Message(id: wake.id, by: wake.actor, at: wake.requestedAt, text: $0) }
        }
        if !words.isEmpty { parts.append("Said to you:\n" + WakeWords.render(words, more: read).joined(separator: "\n")) }
        parts.append(digest.isEmpty ? "Nothing new is in the Registro." : Untrusted.quoted(WakeWords.cut(digest.joined(separator: "\n"), WakeWords.descriptionChars, more: read)))
        guard isDirector else { return parts.joined(separator: "\n\n") }
        parts.append("""
        Settle what you can yourself, under the project's directives. In your final answer:
        - for a blocked item you settle or have an opinion on, one line: NOTE <item-id>: <your decision or opinion>
        - only for a step the person alone can take, these lines: QUESTION FOR YOU: <the question>, then PROPOSAL: <what you recommend>, then DEADLINE: <yyyy-MM-dd HH:mm>
        Then one or two sentences on what you did. Nothing else is needed.
        """)
        return parts.joined(separator: "\n\n")
    }

    /// `item_blocked ×2, person_answered`.
    static func reasons(_ wakes: [Engine.Wake]) -> String? {
        var counts: [(String, Int)] = []
        for wake in wakes {
            if let i = counts.firstIndex(where: { $0.0 == wake.reason }) { counts[i].1 += 1 } else { counts.append((wake.reason, 1)) }
        }
        return counts.isEmpty ? nil : counts.map { $0.1 > 1 ? "\($0.0) ×\($0.1)" : $0.0 }.joined(separator: ", ")
    }
}
