// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/issue-assignment-wakeup.ts (`queueIssueAssignmentWakeup`) and what
// server/src/services/recovery says of a task whose assignee cannot run, at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI. Changed: pure, over an item given and the role's
// life; the wake itself is the waker's (D272). See Ported/PAPERCLIP.md.
import Foundation

/// What giving an item to a role does (T-C12): it is woken with the reason, or the item
/// waits and says why, or nothing is to be started.
public enum AssignmentWake: Equatable, Sendable {
    /// Woken, once: the same key is the same wake, however often it is looked at.
    case wake(key: String, words: String)
    /// Kept until the role goes on; `tells` its manager when no person is the reason.
    case waits(words: String, tells: Bool)
    /// Nothing to start.
    case none

    // theirs: server/src/services/issue-assignment-wakeup.ts#queueIssueAssignmentWakeup at dadbc495
    /// - Parameters:
    ///   - role: whom it is given to.
    ///   - holds: what keeps the role still; empty when nothing does.
    public static func of(_ entry: RegistroState.Entry, role: String, name: String, eligibility: RoleEligibility, holds: [RoleHold]) -> AssignmentWake {
        let key = "\(entry.item.owner.project)/\(role)"
        // Closed, taken back, or somebody else's by now.
        guard entry.isOpen, entry.givenTo.flatMap({ GiveSuggestion($0, project: entry.item.owner.project)?.text }) == key, let at = entry.givenAt else { return .none }
        switch eligibility.waking {
        case .terminated, .missing, .pendingApproval, .invalidChain, .unknown: return .none
        case .eligible, .paused: break
        }
        if let until = entry.snoozedUntil, until > at { return .waits(words: "put off: \(name) is told when it comes back", tells: false) }
        if eligibility.waking == .paused || !holds.isEmpty {
            let theirs = holds.allSatisfy { $0 == .manual || $0 == .stop || $0 == .projectStop }
            let why = RoleHold.sentence(holds).map { $0.prefix(1).lowercased() + $0.dropFirst() } ?? "not ready"
            return .waits(words: "\(name) can't work on it now (\(why)). It is still given to \(name): "
                + (theirs ? "it starts once when you resume it." : "resume or mend \(name), or give it to another."), tells: !theirs)
        }
        return .wake(key: "given:\(entry.item.id):\(Int(at.timeIntervalSince1970 * 1000))", words: "given: «\(entry.item.title)»")
    }
}
