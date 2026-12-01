// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/routines.ts, `evaluateActivityGate` and `ACTIVITY_GATE_IGNORED_ACTIONS`,
// at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: the Registro's events and a repository's commits in place of their log; a project in
// place of a company's projects. See Ported/PAPERCLIP.md.
import Foundation

/// Whether anything happened since a routine last ran: only then does one that
/// asks for it fire.
public enum RoutineActivity {

    public enum Scope: String, Codable, Sendable, CaseIterable { case everywhere, project }

    /// One thing that happened.
    public struct Entry: Sendable, Equatable {
        public var at: Date
        public var what: String
        public var project: String
        public var item: String?
        /// Who did it, as the Registro has it; a routine's own clock is `routine`.
        public var by: String?
        public init(at: Date, what: String, project: String, item: String? = nil, by: String? = nil) {
            self.at = at
            self.what = what
            self.project = project
            self.item = item
            self.by = by
        }
    }

    /// What is looked at, put away and put off is no work done.
    static let bookkeeping: Set<String> = ["seen", "snoozed", "probe", "delivery", "handed", "carried", "picked", "nudged", "deadline"]

    public struct Window: Sendable, Equatable {
        public var fire: Bool
        public var since: Date?
        public var matched: Entry?
        public init(fire: Bool, since: Date?, matched: Entry?) {
            (self.fire, self.since, self.matched) = (fire, since, matched)
        }
    }

    /// - Parameters:
    ///   - last: when the routine was last carried out; nil fires.
    ///   - own: the items this routine made, and nothing under them that another role works at.
    ///   - scope: everywhere, or its project alone.
    public static func gate(last: Date?, now: Date, project: String, scope: Scope, own: Set<String>, role: String?, _ entries: [Entry]) -> Window {
        guard let last else { return Window(fire: true, since: nil, matched: nil) }
        let matched = entries.filter { e in
            guard e.at > last, e.at <= now, !bookkeeping.contains(e.what) else { return false }
            if scope == .project, e.project != project { return false }
            if e.by == "routine" { return false }
            // Its own work, done by its own role or by the program for it; another's word on it counts.
            if let item = e.item, own.contains(item), e.by == nil || e.by == role || e.by == role.map({ "\(project)/\($0)" }) { return false }
            return true
        }.min { ($0.at, $0.what) < ($1.at, $1.what) }
        return Window(fire: matched != nil, since: last, matched: matched)
    }

    /// The Registro's events as things that happened.
    public static func entries(_ events: [RegistroEvent], projects: (String) -> String?) -> [Entry] {
        events.compactMap { e in
            let (what, item, by) = e.change.activity
            if case .created(let made) = e.change {
                return Entry(at: e.at, what: what, project: made.owner.project, item: made.id, by: made.source.via == "routine" ? "routine" : made.author)
            }
            guard let item, let project = projects(item) else { return nil }
            return Entry(at: e.at, what: what, project: project, item: item, by: by)
        }
    }
}

extension RegistroEvent.Change {
    /// The name of what happened, what it happened to, and who did it.
    var activity: (what: String, item: String?, by: String?) {
        switch self {
        case .created(let item): return ("created", item.id, nil)
        case .probe: return ("probe", nil, nil)
        case .answered(let item, _, _, _, let device, _): return ("answered", item, device)
        case .freeMessage: return ("freeMessage", nil, nil)
        case .resolved(let item, let by, _): return ("resolved", item, by)
        case .withdrawn(let item, let by): return ("withdrawn", item, by)
        case .snoozed(let item, _): return ("snoozed", item, nil)
        case .given(let item, _): return ("given", item, nil)
        case .seen(let item, let device): return ("seen", item, device)
        case .deadline(let item, _): return ("deadline", item, nil)
        case .closed(let item, _, let by): return ("closed", item, by)
        case .relinked: return ("relinked", nil, nil)
        case .ownerGone: return ("ownerGone", nil, nil)
        case .directorNote(let item, _): return ("directorNote", item, nil)
        case .rescheduled(let item, _): return ("rescheduled", item, nil)
        case .delivery(let item, _, _, _): return ("delivery", item, nil)
        case .handed(let item, _, _, _, _): return ("handed", item, nil)
        case .did(let item, let by): return ("did", item, by)
        case .checked(let item, _): return ("checked", item, nil)
        case .ran(let item, let by, _, _): return ("ran", item, by)
        case .split(let item, let by): return ("split", item, by)
        case .reopened(let item, let by): return ("reopened", item, by)
        case .said(let item, _, _): return ("said", item, nil)
        case .carried(let item, _, _, _, _): return ("carried", item, nil)
        case .picked(let item, _): return ("picked", item, nil)
        case .nudged(let item, _): return ("nudged", item, nil)
        case .settled(let item, let by): return ("settled", item, by)
        case .ticked(let item, _, _, let by): return ("ticked", item, by)
        case .woken(let item, let by): return ("woken", item, by)
        case .changed(let item, let by): return ("changed", item, by)
        case .retried(let item, _, let by): return ("retried", item, by)
        case .joined(let item, _, let by): return ("joined", item, by)
        case .spoke(let item, let device): return ("spoke", item, device)
        // The list's (D350-D352): put away, brought back, kept, by when, not read.
        case .archived(let item, let by): return ("archived", item, by)
        case .restored(let item, let by): return ("restored", item, by)
        case .tidied(let item, let by, _, _, _): return ("tidied", item, by)
        case .kept(let item, let by): return ("kept", item, by)
        case .triaged(let item, _, let by): return ("triaged", item, by)
        case .unread(let item, let device): return ("unread", item, device)
        }
    }
}
