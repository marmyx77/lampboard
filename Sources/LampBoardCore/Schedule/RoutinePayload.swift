import Foundation

/// The recurring work of a machine as a screen reads it: `lampd routine list --json`
/// and `show --json`. What is not there was not known; dates are ISO 8601.
public enum RoutinePayload {

    public struct List: Codable, Sendable, Equatable {
        public var schema = 1
        /// Whether anything starts by itself on this machine.
        public var isOn: Bool
        public var at: Date
        public var routines: [Row]
        public var offers: [Offer]
        public init(isOn: Bool, at: Date, routines: [Row], offers: [Offer]) {
            self.isOn = isOn
            self.at = at
            self.routines = routines
            self.offers = offers
        }
    }

    public enum Kind: String, Codable, Sendable { case time, call, standing, none }

    public struct Row: Codable, Sendable, Equatable {
        public var id: String
        public var project: String
        public var title: String
        public var text: String?
        public var role: String?
        public var state: String
        public var isDraft: Bool
        public var revision: Int
        public var kind: Kind
        /// Why it cannot be given to its role, when it cannot.
        public var refused: String?
        /// STOP holds its project.
        public var projectStopped: Bool
        public var concurrency: String
        public var catchUp: String
        public var gate: String
        public var scope: String
        public var variables: [RoutineVariable]
        public var env: [String]
        public var triggers: [Trigger]
        /// The next moment, when it has one and nothing holds it.
        public var next: Date?
        public var last: Run?
        /// One of its runs is live.
        public var running: Run?
        /// The last one was not fine: it failed, or a call was refused.
        public var isNotFine: Bool

        public init(_ r: Engine.Routine, kind: Kind, refused: String?, projectStopped: Bool, scope: RoutineActivity.Scope, triggers: [Trigger], next: Date?, last: Run?, running: Run?, isNotFine: Bool) {
            let inputs = RoutineInputs(r.variables)
            (id, project, title, text, role, state, isDraft, revision) = (r.id, r.project, r.title, r.description, r.role, r.state.rawValue, r.isDraft, r.revision)
            (self.kind, self.refused, self.projectStopped) = (kind, refused, projectStopped)
            (concurrency, catchUp, gate, self.scope) = (r.concurrency.rawValue, r.catchUp.rawValue, r.activityGate.rawValue, scope.rawValue)
            (variables, env, self.triggers, self.next, self.last, self.running, self.isNotFine) = (inputs.declared, inputs.env, triggers, next, last, running, isNotFine)
        }
    }

    public struct Trigger: Codable, Sendable, Equatable {
        public var id: String
        public var kind: String
        public var label: String?
        public var enabled: Bool
        public var archived: Bool
        public var cron: String?
        public var zone: String?
        /// The next moments, when it has a clock: none is «never».
        public var next: [Date]
        public var standing: Bool
        /// The end of its address; the key is never here.
        public var address: String?
        public var mode: String?
        public var window: Int?
        public var testing: Bool
        public var lastCall: WebhookDelivery?
        public var lastResult: String?

        public init(_ t: Engine.RoutineTrigger, archived: Bool, next: [Date], standing: Bool, address: String?, mode: String?, window: Int?, testing: Bool, lastCall: WebhookDelivery?) {
            (id, kind, label, enabled, cron, zone, lastResult) = (t.id, t.kind.rawValue, t.label, t.enabled, t.cron, t.timezone, t.lastResult)
            (self.archived, self.next, self.standing, self.address, self.mode, self.window, self.testing, self.lastCall) = (archived, next, standing, address, mode, window, testing, lastCall)
        }
    }

    public struct Run: Codable, Sendable, Equatable {
        public var id: String
        public var word: RoutineHistory.Word
        /// Why, or its values: the line under it.
        public var detail: String
        public var at: Date
        public var due: Date?
        public var ended: Date?
        public var source: String
        public var label: String?
        public var by: String
        public var role: String?
        public var item: String?
        public var into: String?
        /// The run of the engine that asked for it (R24).
        public var causedBy: String?
        /// It failed, and its task went on and passed then.
        public var passedAt: Date?
        public var payload: Engine.JSON?
        /// Who caused it, up the chain (T-R24): when a run asked for it, or an agent with no token.
        public var chain: RoutineAncestry.Chain?

        public init(id: String, word: RoutineHistory.Word, detail: String, at: Date, due: Date?, ended: Date?, source: String, label: String?, by: String, role: String?, item: String?, into: String?,
                    causedBy: String?, passedAt: Date? = nil, payload: Engine.JSON?, chain: RoutineAncestry.Chain? = nil) {
            (self.id, self.word, self.detail, self.at, self.due, self.ended, self.source, self.label) = (id, word, detail, at, due, ended, source, label)
            (self.by, self.role, self.item, self.into, self.causedBy, self.payload) = (by, role, item, into, causedBy, payload)
            self.passedAt = passedAt
            self.chain = chain
        }
    }

    public struct Revision: Codable, Sendable, Equatable {
        public var n: Int
        public var summary: String
        public var by: String
        public var at: Date
        public var restoredFrom: Int?
        public var changes: [String]
        public init(n: Int, summary: String, by: String, at: Date, restoredFrom: Int?, changes: [String]) {
            (self.n, self.summary, self.by, self.at, self.restoredFrom, self.changes) = (n, summary, by, at, restoredFrom, changes)
        }
    }

    public struct Page: Codable, Sendable, Equatable {
        public var schema = 1
        public var isOn: Bool
        public var at: Date
        public var routine: Row
        public var history: [Run]
        public var revisions: [Revision]
        public init(isOn: Bool, at: Date, routine: Row, history: [Run], revisions: [Revision]) {
            (self.isOn, self.at, self.routine, self.history, self.revisions) = (isOn, at, routine, history, revisions)
        }
    }

    public struct Offer: Codable, Sendable, Equatable {
        public var task: String
        public var project: String
        public var role: String
        public var title: String
        public var instructions: String
        public var message: String?
        public var cron: String
        public var words: String
        public init(task: String, project: String, role: String, title: String, instructions: String, message: String?, cron: String, words: String) {
            (self.task, self.project, self.role, self.title, self.instructions, self.message, self.cron, self.words) = (task, project, role, title, instructions, message, cron, words)
        }
    }

    // MARK: a list, filtered (R25)

    public struct Filter: Codable, Sendable, Equatable {
        public enum State: String, Codable, Sendable, CaseIterable { case on, paused, draft, archived, notFine = "not_fine" }
        public var words: String?
        public var projects: [String]
        public var roles: [String]
        public var states: [State]

        public init(words: String? = nil, projects: [String] = [], roles: [String] = [], states: [State] = []) {
            (self.words, self.projects, self.roles, self.states) = (words, projects, roles, states)
        }

        /// All of the categories that say something, any of what each says. One put
        /// away is shown only when it is asked for.
        // theirs: ui/src/lib/routine-list-view.ts#filterRoutines at dadbc495
        public func matches(_ r: Row) -> Bool {
            if !projects.isEmpty, !projects.contains(r.project) { return false }
            if !roles.isEmpty, !roles.contains(r.role ?? "") { return false }
            if states.isEmpty ? r.state == "archived" : !states.contains(where: { Self.holds($0, r) }) { return false }
            let text = [r.title, r.project, r.role ?? "", r.text ?? ""].joined(separator: "\n").lowercased()
            return (words ?? "").lowercased().split(whereSeparator: \.isWhitespace).allSatisfy { text.contains($0) }
        }

        private static func holds(_ s: State, _ r: Row) -> Bool {
            switch s {
            case .on: return r.state == "active" && !r.isDraft
            case .paused: return r.state == "paused" && !r.isDraft
            case .draft: return r.isDraft && r.state != "archived"
            case .archived: return r.state == "archived"
            case .notFine: return r.isNotFine && r.state != "archived"
            }
        }
    }
}
