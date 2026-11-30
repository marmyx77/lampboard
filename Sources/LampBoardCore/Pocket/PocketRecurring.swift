import Foundation

/// Recurring work as a phone reads it: paused, run now, what happened. Making and
/// changing it is the Mac's.
extension Pocket {

    public struct Routine: Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        /// «Every Friday at 17:00».
        public var when: String
        /// «Rome time», when it has a clock of its own.
        public var zone: String?
        public var next: String?
        public var paused: Bool
        /// A routine nobody runs yet.
        public var draft: Bool
        /// Whether its machine starts things by itself: what is written as next is true only then.
        public var timer: Bool

        public init(_ id: String, _ title: String, when: String, zone: String? = nil, next: String? = nil, paused: Bool = false, draft: Bool = false, timer: Bool = true) {
            self.id = id; self.title = title; self.when = when; self.zone = zone; self.next = next; self.paused = paused; self.draft = draft; self.timer = timer
        }
    }

    public struct RoutineRow: Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var text: String
        public var value: String
    }

    public static func row(_ r: Routine) -> RoutineRow {
        RoutineRow(id: r.id, title: r.title, text: r.when, value: r.paused ? "paused" : r.draft ? "nobody does it" : !r.timer ? "not started by itself" : r.next ?? "")
    }

    public struct RoutineSheet: Equatable, Sendable {
        public var title: String
        public var text: String
        public var buttons: [Button]
    }

    public static func sheet(_ r: Routine, machine: Machine?, cannot: (Verb) -> String? = { _ in nil }) -> RoutineSheet {
        func button(_ title: String, _ verb: Verb, _ look: Button.Look = .plain, why: String? = nil) -> Button { Button(title, verb, look, off: off(verb, machine) ?? cannot(verb) ?? why) }
        let next = r.paused ? "Paused" : r.timer ? r.next.map { "Next: \($0)" } : "Not started by itself yet"
        let text = r.when + (r.zone.map { ", \($0)" } ?? "") + "." + (next.map { " \($0)" } ?? "")
        return RoutineSheet(title: r.title, text: text, buttons: [
            button("Run now", .runRoutine(r.id), .primary, why: r.draft ? "Nobody does it yet" : nil),
            r.paused ? button("Resume", .resumeRoutine(r.id)) : button("Pause", .pauseRoutine(r.id)),
        ])
    }

    public static let noRecurring = "Nothing recurring here."
}
