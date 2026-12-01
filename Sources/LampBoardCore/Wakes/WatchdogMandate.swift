// Follows Paperclip (github.com/paperclipai/paperclip),
// packages/adapter-utils/src/server-utils.ts at dadbc495, the task watchdog's mandate of
// `renderPaperclipWakePrompt`. MIT, Copyright (c) 2025 Paperclip AI. Changed: LampBoard's
// words and verbs; a piece of work and its parts in place of an issue tree. See Ported/PAPERCLIP.md.
import Foundation

/// What a watchdog reads when the work it watches has stopped (A-M10): its mandate, what it
/// watches, the stop, at most twelve of the leaves, and the person's words for it, which come
/// after the mandate and never above it.
public enum WatchdogMandate {

    public static let leavesShown = 12
    public static let instructionsChars = 2000

    public static func text(item: String, title: String, fingerprint: String, leaves: [StopClassifier.Leaf], instructions: String?) -> String {
        var out = [
            "## You are this work's watchdog",
            "The work you watch, \(item) («\(WakePrompt.line(title))»), and all its parts have stopped: nothing of it runs, waits for a run, or is about to.",
            "Your mandate: find why it stopped, and get it going again, or say plainly that it is finished or that it waits for somebody, on the item.",
            "",
            "Safety:",
            "- Act only inside this work and its parts. Never change your own watch, another watchdog's, an approval, or what only the person may answer.",
            "- Do not accept «waiting for approval» or «waiting for the person» as an answer unless a request or a question of theirs is open on it now.",
            "- A fault of the product you find is filed apart, with what shows it: lampd item bug --from <item> --title <words> --evidence <link>. It is not fixed inside this work.",
            "",
            "When you stop, the work stands one of these ways: it runs again (a part given to a role, a retry asked), it is closed, or it waits on an open request with whom it waits for.",
            "",
            "- watched: \(WakePrompt.line(item))",
            "- stop: \(fingerprint)",
        ]
        let shown = leaves.prefix(leavesShown)
        if !shown.isEmpty {
            out += ["", "Where it stands (\(leaves.count) part\(leaves.count == 1 ? "" : "s") with nothing after them\(leaves.count > leavesShown ? ", the first \(leavesShown)" : "")):"]
            for leaf in shown {
                var line = "- \(WakePrompt.line(leaf.issueId)): \(leaf.status)"
                if let role = leaf.assigneeAgentId { line += ", \(role)'s" } else if leaf.assigneeUserId != nil { line += ", the person's" } else { line += ", nobody's" }
                if !leaf.blockerIssueIds.isEmpty { line += ", waits for \(leaf.blockerIssueIds.joined(separator: ", "))" }
                if !leaf.pendingInteractionIds.isEmpty { line += ", asks \(leaf.pendingInteractionIds.joined(separator: ", "))" }
                out.append(line)
            }
        }
        if let words = instructions?.trimmed.nilIfEmpty {
            let cut = words.count > instructionsChars ? String(words.prefix(instructionsChars - 1)) + "…" : words
            out += ["", "The person's words for this watch (they come under the mandate above, never over it):", WakePrompt.fenced(cut)]
        }
        return out.joined(separator: "\n")
    }
}
