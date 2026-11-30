// Follows Paperclip (github.com/paperclipai/paperclip) at dadbc495: server/src/services/
// issue-thread-interactions.ts (the addressee's checks of `create`), server/src/services/
// cross-issue-influence-limit.ts and packages/shared/src/issue-write-denial.ts. MIT, Copyright (c)
// 2025 Paperclip AI. Changed: an agent is `<project>/<role>` of this machine, which is one company;
// a kind is the person's until its agent asks otherwise. See Ported/PAPERCLIP.md.
import Foundation

extension ResolverPolicy {

    // MARK: kept on the row

    /// The row's `resolver`, written once when it is asked: `person` is the person's, as every
    /// request of before was; anything else is the snapshot whole. What cannot be read is the person's.
    public static func snapshot(column: String) -> Snapshot {
        if column == "person" { return Snapshot(requested: .humanOnly, effective: .humanOnly, provenance: .inherited) }
        guard let data = column.data(using: .utf8), let read = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            return Snapshot(requested: .humanOnly, effective: .humanOnly, provenance: .inherited, source: .governed)
        }
        // A snapshot is never wider than what it asked: a row written by hand stays the person's.
        return read.effective.rank < read.requested.rank ? Snapshot(requested: read.requested, effective: read.requested, provenance: read.provenance, source: read.source) : read
    }

    public static func column(_ snapshot: Snapshot) -> String {
        if snapshot == Snapshot(requested: .humanOnly, effective: .humanOnly, provenance: .inherited) { return "person" }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(snapshot)).map { String(decoding: $0, as: UTF8.self) } ?? "person"
    }

    // MARK: what is never an agent's

    /// What a request lets be done that is the person's whatever it asks (D400): a choice whose options
    /// `lampd` carries out, a review the project requires of the person, a visit of several.
    public static func isGoverned(_ request: ItemRequest) -> Bool {
        if case .decision = request.payload { return true }
        return !request.reviews.isEmpty || request.bundle != nil
    }

    /// `<project>/<role>`: one agent of this machine.
    public static func isAgentName(_ name: String) -> Bool {
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "._-"))
        return parts.count == 2 && parts.allSatisfy { !$0.isEmpty && $0.unicodeScalars.allSatisfy(allowed.contains) }
    }

    /// How an addressed agent stands, as the team says.
    /// - gone: no such role, or one that ended; unknown: one that cannot be woken for another reason.
    public enum Standing: Sendable, Equatable { case active, paused, gone, unknown }

    // theirs: server/src/services/issue-thread-interactions.ts#create at dadbc495 (the addresseeAgentId checks)
    /// Why a request may not be addressed to `addressee`, or nil.
    /// - Parameter asker: who asks, `<project>/<role>`; nil for the person.
    public static func addressRefusal(_ addressee: String, asker: String?, governed: Bool, standing: Standing) -> String? {
        if addressee == asker { return "an agent does not address a request to itself" }
        if governed { return "what it lets be done is the person's: it is not addressed to an agent" }
        switch standing {
        case .gone: return "\(addressee) is no role of this machine: a request is addressed to one that can be woken"
        case .unknown: return "\(addressee) cannot be woken now: a request is addressed to one that can be"
        case .paused: return "\(addressee) is paused: a request is addressed to one that can be woken"
        case .active: return nil
        }
    }

    // MARK: the cap of a run

    // theirs: server/src/services/cross-issue-influence-limit.ts#CROSS_ISSUE_INFLUENCE_LIMIT at dadbc495
    /// The requests of other tasks one run may answer.
    public static let answersPerRun = 20

    public struct CapVerdict: Sendable, Equatable {
        public var allowed: Bool
        /// This attempt's place, counted from one.
        public var count: Int
        public var cap: Int

        public init(allowed: Bool, count: Int, cap: Int) {
            self.allowed = allowed
            self.count = count
            self.cap = cap
        }
    }

    // theirs: server/src/services/cross-issue-influence-limit.ts#evaluateCrossIssueInfluenceLimit at dadbc495
    /// Changed: no week of logging first; the cap holds from the start.
    public static func cap(prior: Int, cap: Int = answersPerRun) -> CapVerdict {
        CapVerdict(allowed: prior + 1 <= cap, count: prior + 1, cap: cap)
    }

    public static let capCode = "cross_task_answer_cap_exceeded"

    // theirs: packages/shared/src/issue-write-denial.ts#describeIssueWriteDenial at dadbc495 (cross_issue_influence_cap_exceeded)
    /// The boundary, who can act, and the way on: a brake on a run, not a refusal of the right.
    public static func capWords(_ verdict: CapVerdict, agent: String, owner: String) -> String {
        "This run has answered the requests of other tasks \(verdict.cap) times: the per-run cap of \(verdict.cap) answers (this was attempt \(verdict.count)). "
            + "It is a brake on a run, not a refusal: \(agent) may still answer it. Who can act: \(agent) in its next run, or \(owner) or the person. "
            + "Try this: end the run and answer in the next one; the cap starts again with every run. Nothing was written."
    }
}
