// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/run-liveness.ts at dadbc495, its patterns. MIT, Copyright
// (c) 2025 Paperclip AI. Unchanged but the syntax. See Ported/PAPERCLIP.md.
import Foundation

/// The words of a run that say what is to come.
enum RunLivenessWords {

    private static func rx(_ pattern: String, lines: Bool = false) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: lines ? [.caseInsensitive, .anchorsMatchLines] : [.caseInsensitive])
    }

    // theirs: server/src/services/run-liveness.ts#PLANNING_ONLY_RE at dadbc495
    static let planning = rx(#"\b(?:i(?:'ll| will| am going to|'m going to)|let me|i need to|next(?:,| i will| i'll)?|my next step is|the next step is)\s+(?:first\s+)?(?:inspect|check|review|look|investigate|analy[sz]e|open|read|start|begin|work on|implement|fix|test|update|create|add)\b"#)
    // theirs: server/src/services/run-liveness.ts#NEXT_STEPS_RE at dadbc495
    static let steps = rx(#"^\s*(?:(?:next steps?|plan)|next(?: steps?| action)?)\s*:"#, lines: true)
    // theirs: server/src/services/run-liveness.ts#BLOCKER_RE at dadbc495
    static let blocker = rx(#"\b(?:blocked|can't proceed|cannot proceed|unable to proceed|waiting on|need(?:s|ed)? .{0,80}\b(?:approval|access|credential|credentials|secret|api key|token|input|clarification)|requires? .{0,80}\b(?:approval|access|credential|credentials|secret|api key|token|input|clarification))\b"#)
    static let blockedBy = rx(#"\b(?:credential|secret|api key|token|access|input|clarification)\b"#)
    // theirs: server/src/services/run-liveness.ts#NEGATED_BLOCKER_RE at dadbc495
    static let unblocked = rx(#"\b(?:not blocked|no blocker|no blockers|unblocked)\b"#)
    // theirs: server/src/services/run-liveness.ts#APPROVAL_REQUIRED_RE at dadbc495
    static let approval = rx(#"\b(?:approval required|requires? .{0,80}\bapproval|need(?:s|ed)? .{0,80}\bapproval|waiting on .{0,80}\bapproval|pending approval|board approval|human approval|user approval|operator approval)\b"#)
    // theirs: server/src/services/run-liveness.ts#EXTERNAL_BLOCKER_RE at dadbc495
    static let external = rx(#"\b(?:can't proceed|cannot proceed|unable to proceed|waiting on|blocked by|blocked on|need(?:s|ed)?|requires?) .{0,120}\b(?:access|credential|credentials|secret|secrets|api key|token|password|login|account|permission|permissions|input|clarification)\b"#)
    // theirs: server/src/services/run-liveness.ts#MANAGER_REVIEW_RE at dadbc495
    static let review = rx(#"\b(?:manager review|human review|manual review|security review|escalate|production deploy|deploy(?:ing)? to production|deploy(?:ing)? to prod|prod deploy|production access|rotate .{0,40}\b(?:secret|key|token)|delete .{0,40}\bproduction|security-sensitive|credentialed operation|budget-sensitive|cost approval|spend approval)\b"#)
    // theirs: server/src/services/run-liveness.ts#RUNNABLE_RE at dadbc495
    static let runnable = rx(#"\b(?:(?:run|rerun|execute)\s+(?:pnpm|npm|yarn|bun|vitest|jest|pytest|cargo|go test|curl|tests?|typecheck|build|lint|package|verification)|(?:inspect|check|review|look|investigate|analy[sz]e|open|read|start|begin|continue|implement|fix|test|update|create|add|write|verify|validate|report)\b)"#)
    private static let noise = [rx(#"^(?:command|status|exit_code|tool|tool_call|tool_result|stdout|stderr|event|payload|session|cwd|ref_id)\s*:"#),
                                rx(#"^(?:\{|\[).{0,80}(?:tool|event|stdout|stderr|cmd|command|payload)"#),
                                rx(#"^\$?\s*(?:rg|sed|cat|ls|git|pnpm|npm|yarn|curl|node|python)\b"#)]
    private static let label = rx(#"^next(?: steps?| action)?\s*:\s*(.*)$"#)
    private static let bullet = rx(#"^\s*(?:[-*]|\d+\.)\s+"#)

    static func has(_ re: NSRegularExpression?, _ text: String) -> Bool {
        re?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    // theirs: server/src/services/run-liveness.ts#looksLikePlanningOnly at dadbc495
    static func isPlan(_ text: String) -> Bool { !text.isEmpty && (has(planning, text) || has(steps, text)) }

    // theirs: server/src/services/run-liveness.ts#classifyRunActionability at dadbc495
    static func actionability(_ text: String) -> RunLiveness.Actionability {
        if text.isEmpty { return .unknown }
        if has(unblocked, text) { return has(runnable, text) ? .runnable : .unknown }
        if has(approval, text) { return .approvalRequired }
        if has(external, text) || (has(blocker, text) && has(blockedBy, text)) { return .blockedExternal }
        if has(review, text) { return .managerReview }
        return has(runnable, text) ? .runnable : .unknown
    }

    // theirs: server/src/services/run-liveness.ts#isNoisyTranscriptLine at dadbc495
    static func isNoise(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty || noise.contains { has($0, trimmed) }
    }

    // theirs: server/src/services/run-liveness.ts#stripNoisyTranscriptLines at dadbc495
    static func quiet(_ text: String) -> String { lines(text).filter { !isNoise($0) }.joined(separator: "\n") }

    private static func lines(_ text: String) -> [String] {
        text.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func bare(_ line: String) -> String {
        guard let bullet else { return line }
        return bullet.stringByReplacingMatches(in: line, range: NSRange(line.startIndex..., in: line), withTemplate: "").trimmingCharacters(in: .whitespaces)
    }

    // theirs: server/src/services/run-liveness.ts#extractNextAction at dadbc495
    static func next(_ candidates: [String]) -> String? {
        candidates.lazy.compactMap(next(in:)).first.map { $0.count <= 500 ? $0 : String($0.prefix(497)) + "..." }
    }

    // theirs: server/src/services/run-liveness.ts#extractNextActionFromText at dadbc495
    private static func next(in text: String) -> String? {
        let all = lines(text)
        for (i, raw) in all.enumerated() where !isNoise(raw) {
            let line = bare(raw)
            if let match = label?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)), let range = Range(match.range(at: 1), in: line) {
                let same = bare(String(line[range]))
                return same.isEmpty ? all[(i + 1)...].map(bare).first { !$0.isEmpty && !isNoise($0) } : same
            }
            if has(planning, line) { return line }
        }
        return nil
    }
}
