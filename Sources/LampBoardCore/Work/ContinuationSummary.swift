// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495:
// server/src/services/issue-continuation-summary.ts (`buildContinuationSummaryMarkdown`,
// `continuationSummaryParksExecutor`, `inferNextAction`, `extractPathCandidates`). MIT,
// Copyright (c) 2025 Paperclip AI. Changed: an item and a role; any path with a folder in it,
// not the folders of one repository; what a provider said of a failure is left to the run's
// record whole, so there is no SQL and no diagnostic to take out; no deliverables of a store
// (lane 6 has them). See Ported/PAPERCLIP.md.
import Foundation

/// Where a piece of work stands, made again after each of its runs (E-S10): what the next
/// one reads, whatever session it is.
public enum ContinuationSummary {

    public static let maxBody = 8_000
    public static let maxSection = 1_200
    public static let paths = 12

    public struct Work: Equatable, Sendable {
        public var item: String
        public var title: String
        public var detail: String?
        public var state: WorkState
        public var priority: String
        public init(item: String, title: String, detail: String? = nil, state: WorkState, priority: String = "medium") {
            self.item = item; self.title = title; self.detail = detail; self.state = state; self.priority = priority
        }
    }

    public struct Run: Equatable, Sendable {
        public var state: RunState
        public var endedAt: Date?
        /// The first line of what failed, in lampd's own words; never the provider's.
        public var error: String?
        public var code: String?
        public var result: String?
        public init(state: RunState, endedAt: Date? = nil, error: String? = nil, code: String? = nil, result: String? = nil) {
            self.state = state; self.endedAt = endedAt; self.error = error; self.code = code; self.result = result
        }
        var failed: Bool { state == .failed || state == .timedOut }
    }

    // theirs: server/src/services/issue-continuation-summary.ts#truncateText at dadbc495
    static func cut(_ text: String, _ max: Int) -> String {
        let text = text.trimmed
        guard text.count > max else { return text }
        return String(text.prefix(Swift.max(0, max - 20))).trimmed + "\n[truncated]"
    }

    /// A section of a Markdown text, between its heading and the next.
    // theirs: server/src/services/issue-continuation-summary.ts#extractMarkdownSection at dadbc495
    static func section(_ text: String?, _ heading: String) -> String? {
        guard let text else { return nil }
        var inside = false, out: [String] = []
        for line in text.components(separatedBy: "\n") {
            if line.hasPrefix("## ") || line.hasPrefix("##\t") {
                if inside { break }
                inside = line.dropFirst(2).trimmingCharacters(in: .whitespaces).lowercased() == heading.lowercased()
                continue
            }
            if inside { out.append(line) }
        }
        return out.joined(separator: "\n").trimmed.nilIfEmpty.map { cut($0, maxSection) }
    }

    /// Paths with a folder in them, the newest text's first, each once.
    // theirs: server/src/services/issue-continuation-summary.ts#extractPathCandidates at dadbc495
    static func touched(_ texts: [String?]) -> [String] {
        var out: [String] = []
        for text in texts.compactMap({ $0 }) {
            for word in text.split(whereSeparator: { $0.isWhitespace || "`\"'()<>,".contains($0) }) {
                var path = String(word)
                while let last = path.last, ").,;:".contains(last) { path.removeLast() }
                guard path.contains("/"), !path.contains("://"), !path.hasPrefix("//"), !path.hasSuffix("/"), path.count <= 200, path.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._/-".contains($0)) }),
                      path.contains(where: \.isLetter), path.split(separator: "/").last?.contains(".") == true, !out.contains(path) else { continue }
                out.append(path)
                if out.count == paths { return out }
            }
        }
        return out
    }

    static func mode(_ state: WorkState, _ run: Run) -> String {
        if state == .done || state == .inReview { return "review" }
        if run.failed || run.state == .cancelled || run.state == .interrupted { return "implementation" }
        return state == .backlog || state == .todo ? "plan" : "implementation"
    }

    // theirs: server/src/services/issue-continuation-summary.ts#inferNextAction at dadbc495
    static func next(_ state: WorkState, _ run: Run, before: String?) -> String {
        if state == .done { return "Look at what was done and close what is left to follow." }
        if state == .inReview { return "Wait for review or approval before going on with the work." }
        if run.failed { return "Look at the run that failed, fix the cause, and go on from the last thing done above." }
        if run.state == .cancelled { return "Make sure why it was stopped before starting another run." }
        return before ?? "Go on with the work from what is asked, what was said last, and this summary."
    }

    private static func list(_ items: [String], none: String) -> String { items.isEmpty ? "- \(none)" : items.map { "- \($0)" }.joined(separator: "\n") }

    // theirs: server/src/services/issue-continuation-summary.ts#extractContinuationSummaryNextAction at dadbc495
    public static func nextAction(_ body: String?) -> String? {
        section(body, "Next action")?.components(separatedBy: "\n").map { line -> String in
            line.hasPrefix("- ") || line.hasPrefix("* ") ? String(line.dropFirst(2)).trimmed : line.trimmed
        }.first { !$0.isEmpty }
    }

    /// It says to wait for somebody to look at it: nobody is started for it.
    // theirs: server/src/services/issue-continuation-summary.ts#continuationSummaryParksExecutor at dadbc495
    public static func parks(_ body: String?) -> Bool {
        guard let action = nextAction(body)?.lowercased() else { return false }
        for start in ["wait for ", "waiting for "] {
            guard let range = action.range(of: start), range.lowerBound == action.startIndex || !action[action.index(before: range.lowerBound)].isLetter else { continue }
            let rest = action[range.upperBound...]
            for word in ["review", "reviewer", "approval", "board", "human", "user", "operator", "the person"] {
                guard let found = rest.range(of: word), rest.distance(from: rest.startIndex, to: found.lowerBound) <= 160 else { continue }
                let after = rest[found.upperBound...].first, before = found.lowerBound > rest.startIndex ? rest[rest.index(before: found.lowerBound)] : " "
                if !before.isLetter, after.map({ !$0.isLetter }) ?? true { return true }
            }
        }
        return false
    }

    // theirs: server/src/services/issue-continuation-summary.ts#buildContinuationSummaryMarkdown at dadbc495
    public static func build(_ work: Work, run: Run, role: String, before: String? = nil, at: (Date) -> String) -> String {
        var recent = ["The latest run finished with status `\(run.state.rawValue)`\(run.endedAt.map { " at \(at($0))" } ?? "")."]
        recent.append(run.result?.trimmed.nilIfEmpty.map { cut($0, maxSection) } ?? "It left no summary of its own.")
        if let error = run.error?.trimmed.nilIfEmpty { recent.append("Latest run error\(run.code.map { " (\($0))" } ?? ""): \(cut(error, 500))") }
        let body = [
            "# Continuation summary", "",
            "- Item: \(work.item) — \(work.title)", "- Status: \(work.state.rawValue)", "- Priority: \(work.priority)", "- Current mode: \(mode(work.state, run))", "- Role: \(role)", "",
            "## Objective", "", cut(section(work.detail, "Objective") ?? work.detail?.trimmed.nilIfEmpty ?? "None is written.", maxSection), "",
            "## Acceptance criteria", "", section(work.detail, "Acceptance criteria") ?? "None is written.", "",
            "## Recent concrete actions", "", list(recent, none: "None."), "",
            "## Files touched", "", list(touched([run.result, section(before, "Files touched")]).map { "`\($0)`" }, none: "None was named."), "",
            "## Blockers", "", list(run.error == nil ? ["The latest run recorded none."] : ["The latest run ended with `\(run.state.rawValue)`: look at the error before going on."], none: "None."), "",
            "## Next action", "", "- \(next(work.state, run, before: nextAction(before)))",
        ].joined(separator: "\n")
        return cut(body, maxBody)
    }
}
