import Foundation
import LampBoardCore

/// The words a woken director reads.
extension TeamWaker {

    /// The same, for a case to read.
    public static func instructionsForTests(project: String, director: String, digest: [String]) -> String {
        instructions(project: project, director: director, digest: digest, handoff: nil)
    }

    /// The director's wake: the digest, and how to answer it.
    static func instructions(project: String, director: String, digest: [String], handoff: String?) -> String {
        var parts: [String] = []
        if let handoff { parts.append("Your previous session's handoff note:\n\n" + handoff) }
        parts.append("""
        You are \(director), the director of \(project). You are woken because something changed of class since your last wake.
        \(Untrusted.quoted(digest.joined(separator: "\n")))

        Settle what you can yourself, under the project's directives. In your final answer:
        - for a blocked item you settle or have an opinion on, one line: NOTE <item-id>: <your decision or opinion>
        - only for a step the person alone can take, these lines: QUESTION FOR YOU: <the question>, then PROPOSAL: <what you recommend>, then DEADLINE: <yyyy-MM-dd HH:mm>
        Then one or two sentences on what you did. Nothing else is needed.
        """)
        return parts.joined(separator: "\n\n")
    }
}
