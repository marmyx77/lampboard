// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/run-liveness.ts at dadbc495. MIT, Copyright (c) 2025
// Paperclip AI. Changed: items, files and tools of a run in place of an issue's
// comments, documents and work products; the two connection cards of their
// server are not here. See Ported/PAPERCLIP.md.
import Foundation

/// What a run that ended really moved, from what it left and not from what it
/// says: a run that only planned is no work done (E-F12). A reading: nothing is
/// started or retried by it.
public struct RunLiveness: Codable, Equatable, Sendable {

    // theirs: server/src/services/run-liveness.ts#classifyRunLiveness at dadbc495
    public enum State: String, Codable, Sendable {
        case advanced, completed, blocked
        case planOnly = "plan_only"
        case emptyResponse = "empty_response"
        case needsFollowup = "needs_followup"
        case failed

        public init(from decoder: Decoder) throws {
            self = State(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .needsFollowup
        }
    }

    // theirs: server/src/services/run-liveness.ts#RunLivenessActionability at dadbc495
    public enum Actionability: String, Codable, Sendable {
        case runnable
        case managerReview = "manager_review"
        case blockedExternal = "blocked_external"
        case approvalRequired = "approval_required"
        case unknown

        public init(from decoder: Decoder) throws {
            self = Actionability(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .unknown
        }
    }

    public enum Ended: Equatable, Sendable { case succeeded, interrupted(String?), failed(String?) }
    /// The state of the work it was on, when it was on one.
    public enum Work: String, Sendable { case open, blocked, closed }

    /// What it left behind.
    // theirs: server/src/services/run-liveness.ts#RunLivenessEvidenceInput at dadbc495
    public struct Evidence: Equatable, Sendable {
        public var items: Int, notes: Int, files: Int, plans: Int, tools: Int, folders: Int
        /// What it put on its item to be looked at: a pull request, a page, a document (A-W15).
        public var products: Int
        public var latestAt: Date?

        /// - Parameters:
        ///   - tools: tools that did something; one that only read moved nothing.
        ///   - folders: workspaces made, which is preparation and no progress.
        public init(items: Int = 0, notes: Int = 0, files: Int = 0, plans: Int = 0, tools: Int = 0, folders: Int = 0, products: Int = 0, latestAt: Date? = nil) {
            (self.items, self.notes, self.files) = (max(0, items), max(0, notes), max(0, files))
            self.products = max(0, products)
            (self.plans, self.tools, self.folders) = (max(0, plans), max(0, tools), max(0, folders))
            self.latestAt = latestAt
        }

        // theirs: server/src/services/run-liveness.ts#hasConcreteActionEvidence at dadbc495
        public var isConcrete: Bool { items + notes + files + products + tools > 0 }

        // theirs: server/src/services/run-liveness.ts#evidenceReason at dadbc495
        var words: String {
            func said(_ n: Int, _ one: String) -> String? { n > 0 ? "\(n) \(one)\(n == 1 ? "" : "s")" : nil }
            return [said(items, "item"), said(notes, "note"), said(files, "file"), said(products, "product"), said(folders, "workspace"), said(tools, "action")].compactMap { $0 }.joined(separator: ", ")
        }
    }

    public var state: State
    public var reason: String
    public var actionability: Actionability
    /// The next thing it said is to be done.
    public var nextAction: String?
    public var lastUsefulAt: Date?

    /// - Parameters:
    ///   - notes: what it wrote for others: read before its own last words.
    ///   - text: its last words.
    ///   - raw: its output, when it left no words: read last, its noise left out.
    ///   - planning: it was asked for a plan, by a field and not by its title.
    ///   - background: it left work behind that was stopped.
    public static func classify(ended: Ended, work: Work? = nil, text: String = "", next: String? = nil, notes: [String] = [], raw: [String] = [], planning: Bool = false,
                                background: Bool = false, evidence: Evidence = Evidence()) -> RunLiveness {
        let high = (notes + [[next, text].compactMap { $0.flatMap(read) }.joined(separator: "\n")]).compactMap(read)
        let low = raw.compactMap(read).map(RunLivenessWords.quiet).filter { !$0.isEmpty }
        let said = high.isEmpty ? low.joined(separator: "\n") : high.joined(separator: "\n")
        let actionability = RunLivenessWords.actionability(said)
        let nextAction = RunLivenessWords.next(notes + [next.flatMap(read).map { "Next action: \($0)" }, text].compactMap { $0 } + low)
        func out(_ state: State, _ reason: String, next: String? = nil) -> RunLiveness {
            let useful = state == .advanced || state == .completed || state == .blocked
            return RunLiveness(state: state, reason: reason.count <= 500 ? reason : String(reason.prefix(497)) + "...", actionability: actionability, nextAction: next,
                               lastUsefulAt: useful && evidence.isConcrete ? evidence.latestAt : nil)
        }
        switch ended {
        case .interrupted(let code): return out(.needsFollowup, code.map { "the run was interrupted (\($0))" } ?? "the run was interrupted")
        case .failed(let code):
            if background { return out(.failed, "work left in the background was stopped; nothing durable goes on") }
            return out(.failed, code.map { "the run failed (\($0))" } ?? "the run failed")
        case .succeeded: break
        }
        if work == .closed { return out(.completed, "its work is closed") }
        if work == .blocked { return out(.blocked, "its work is blocked", next: nextAction) }
        if actionability == .blockedExternal || actionability == .approvalRequired { return out(.blocked, "it declared what blocks it", next: nextAction) }
        if said.isEmpty, !evidence.isConcrete { return out(.emptyResponse, "it succeeded with no words and nothing done") }
        if evidence.isConcrete { return out(.advanced, "it left " + evidence.words) }
        if planning || evidence.plans > 0, !said.isEmpty { return out(.advanced, "a plan was what was asked, or was written down") }
        if RunLivenessWords.isPlan(said) || nextAction != nil {
            return actionability == .runnable ? out(.planOnly, "it described work to be done and did none", next: nextAction)
                : out(.needsFollowup, "it described work that is not to be gone on with by itself", next: nextAction)
        }
        return out(.needsFollowup, "it said something and left nothing done", next: nextAction)
    }

    private static func read(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
