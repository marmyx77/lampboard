import Foundation

/// An interview as a screen shows it (mock 7), and what the person does to it over the
/// Mac's link. The words are the role's; the stage is worked out here, from what was
/// said and decided, never written by anybody.
public struct InterviewWire: Codable, Sendable, Equatable {

    /// Where the conversation is: one word, in this order of life.
    public enum Stage: String, Codable, Sendable, CaseIterable {
        /// Open: nothing asked or proposed yet.
        case open
        /// The role asked its questions, and the person has not answered them.
        case questions
        /// A proposal waits for the person.
        case proposal
        /// The person put the latest proposal away: it can still be said yes to.
        case aside
        /// The person said no to the latest one.
        case refused
        /// The person said yes: the role makes what was chosen.
        case making
        /// It is closed after a yes.
        case made
    }

    /// How the person started it: a few questions, or one task of theirs.
    public enum Way: String, Codable, Sendable, CaseIterable { case ask, task }

    public struct Question: Codable, Sendable, Equatable {
        public var id: String
        public var text: String
        public var options: [String]
        public init(id: String, text: String, options: [String]) { (self.id, self.text, self.options) = (id, text, options) }
    }

    /// A row of a proposal: a role, a task, or recurring work.
    public struct Row: Codable, Sendable, Equatable {
        public var id: String
        public var name: String
        public var about: String?
        public var kind: String?
        public init(id: String, name: String, about: String?, kind: String?) { (self.id, self.name, self.about, self.kind) = (id, name, about, kind) }
    }

    public var schema = 1
    public var task: String
    public var project: String
    public var role: String
    public var way: Way?
    /// The person's one task, when that is how it started.
    public var words: String?
    public var stage: Stage
    public var questions: [Question]
    /// Each answered question's chosen option, by its id; empty when skipped or not yet answered.
    public var answers: [String: Int]
    public var skipped: Bool
    /// The latest proposal's number: a yes is for this one.
    public var version: Int?
    public var title: String?
    public var text: String?
    public var rows: [Row]
    /// What the person chose of it, when they said yes.
    public var chosen: [String]

    public init(task: String, project: String, role: String, way: Way?, words: String?, stage: Stage, questions: [Question], answers: [String: Int], skipped: Bool,
                version: Int?, title: String?, text: String?, rows: [Row], chosen: [String]) {
        (self.task, self.project, self.role, self.way, self.words, self.stage) = (task, project, role, way, words, stage)
        (self.questions, self.answers, self.skipped, self.version, self.title, self.text, self.rows, self.chosen) = (questions, answers, skipped, version, title, text, rows, chosen)
    }

    /// The stage of a conversation, from its last facts.
    public static func stage(closed: Bool, asked: Bool, answered: Bool, latest: FirstTaskProposal?) -> Stage {
        guard let p = latest else { return closed ? .refused : asked && !answered ? .questions : .open }
        switch p.decision?.outcome {
        case .accepted?: return closed ? .made : .making
        case .rejected?: return .refused
        case nil: return p.dismissedAt != nil ? .aside : .proposal
        }
    }
}

/// What the person does to an interview, from a screen. Each is the person's own:
/// the node asks who sent it as it asks any verb of theirs (D307).
public struct InterviewAction: Codable, Sendable, Equatable {
    public enum Verb: String, Codable, Sendable, CaseIterable { case start, answer, skip, say, choose, change, no, later }
    public var verb: Verb
    /// The first task, for every verb but `start`.
    public var task: String?
    /// For `start`.
    public var project: String?
    public var role: String?
    public var way: InterviewWire.Way?
    /// The person's words: their one task, a message, what to change.
    public var words: String?
    public var answers: [String: Int]?
    /// The proposal it is for, and what of it is chosen.
    public var version: Int?
    public var rows: [String]?

    public init(verb: Verb, task: String? = nil, project: String? = nil, role: String? = nil, way: InterviewWire.Way? = nil, words: String? = nil,
                answers: [String: Int]? = nil, version: Int? = nil, rows: [String]? = nil) {
        (self.verb, self.task, self.project, self.role, self.way, self.words, self.answers, self.version, self.rows) = (verb, task, project, role, way, words, answers, version, rows)
    }
}
