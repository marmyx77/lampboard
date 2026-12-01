// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/recovery/issue-graph-liveness.ts (`addAgentChainCandidates`,
// `ownerCandidatesForRecoveryIssue`) at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: the owners are tried one after the other, each for a window, and the person is
// at the top; a director that answers to nobody is the team's root. See Ported/PAPERCLIP.md.
import Foundation

/// The escalation path (T-C15): what a role cannot settle goes to the role it answers to,
/// then to that one's manager, up the reporting line, and at the top to the person. Each
/// manager has the window to say its word; one that is paused or no longer a role is passed.
public enum EscalationLine {

    /// How long each manager has, as the director had alone (Q8).
    public static let window: TimeInterval = 30 * 60

    // theirs: issue-graph-liveness.ts#addAgentChainCandidates at dadbc495
    /// The managers that can take it, nearest first: the reporting line walked to its top, one
    /// that cannot work skipped, a missing one or one met twice the end of it; then the director
    /// when the line did not reach it (theirs: the root agent).
    public static func ladder(from role: String, among members: [RoleChain.Member], director: String?) -> [String] {
        let bySlug = Dictionary(members.map { ($0.slug, $0) }, uniquingKeysWith: { first, _ in first })
        func works(_ m: RoleChain.Member?) -> Bool { m.map { RoleEligibility.mayBeWoken($0.status) && !$0.check } ?? false }
        var out: [String] = [], seen: Set<String> = [role]
        var current = bySlug[role]?.reportsTo
        while let slug = current, seen.insert(slug).inserted, let boss = bySlug[slug], out.count < RoleChain.maxHops {
            if works(boss) { out.append(slug) }
            current = boss.reportsTo
        }
        if let director, director != role, !out.contains(director), works(bySlug[director] ?? RoleChain.Member(slug: director)) { out.append(director) }
        return out
    }

    /// Where an item passed up stands now.
    public struct Place: Codable, Equatable, Sendable {
        /// The managers in order; the person comes after the last.
        public var ladder: [String]
        /// The one it is with now: `ladder.count` is the person.
        public var at: Int
        /// When it came to them.
        public var since: Date
        public var withPerson: Bool { at >= ladder.count }
        /// The role it is with; nil with the person.
        public var role: String? { withPerson ? nil : ladder[at] }
        public init(ladder: [String], at: Int, since: Date) { (self.ladder, self.at, self.since) = (ladder, at, since) }
    }

    /// Each manager's window, one after the other, from when it was asked.
    public static func place(_ ladder: [String], openedAt: Date, now: Date) -> Place {
        // Clamped as a Double first: a moment far off (a test's, a clock gone wrong) is no trap.
        let windows = now.timeIntervalSince(openedAt) / window
        let at = windows.isFinite ? Int(max(0, min(Double(ladder.count), windows.rounded(.down)))) : (windows > 0 ? ladder.count : 0)
        return Place(ladder: ladder, at: at, since: openedAt.addingTimeInterval(Double(at) * window))
    }

    /// What the item's page says: who has it, and who is next.
    public static func words(_ place: Place, from role: String?) -> String {
        let line = ([role].compactMap { $0 } + place.ladder + ["you"]).joined(separator: " → ")
        if let now = place.role {
            let next = place.at + 1 < place.ladder.count ? place.ladder[place.at + 1] : "you"
            return "Passed up: \(line). With \(now) now; it goes to \(next) if \(now) says nothing in 30 minutes."
        }
        return place.ladder.isEmpty ? "Passed up: \(line). Nobody above it can take it: it is yours."
            : "Passed up: \(line). No manager said a word in time: it is yours."
    }
}
