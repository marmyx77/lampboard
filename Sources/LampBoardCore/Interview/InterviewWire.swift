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
    /// What holds its role's run, when something does (J7): said in place of «reading».
    public var hold: InterviewHold?
    /// Where its role's run stands (J2): «reading» only while one is queued or going. Nil from a
    /// lampd that does not say it.
    public var run: InterviewRun?
    /// What the work said yes to made, each a file of the project's folder.
    public var made: [Made]?
    /// The project's folder on its machine, where what it made is.
    public var folder: String?
    /// While it is made: what it made waits for the person's look (item 111). Nil from a lampd that does not say it.
    public var inReview: Bool?

    public struct Made: Codable, Sendable, Equatable {
        public var title: String
        /// Its path, from the project's folder.
        public var file: String?
        public init(title: String, file: String?) { (self.title, self.file) = (title, file) }
    }

    /// The person's answers to the role's questions, as one message of theirs: nil before Send.
    /// The chat shows it as theirs (real use, 4 December 2026: after Send it was nowhere).
    public var answered: String? {
        if skipped { return Self.skippedWords }
        let text = Self.answerText(questions, answers)
        return text.isEmpty ? nil : text
    }

    /// Each question with the option chosen, a line each: as lampd writes them on the task.
    public static func answerText(_ questions: [Question], _ answers: [String: Int]) -> String {
        questions.compactMap { q in answers[q.id].flatMap { q.options.indices.contains($0) ? "\(q.text) \(q.options[$0])" : nil } }.joined(separator: "\n")
    }

    /// What lampd writes on the task when the person skips the questions.
    public static let skippedWords = "No questions: propose with what you have."

    /// The card after the yes: its title and the line under it.
    public var madeCard: (title: String, hint: String) {
        if stage == .making, inReview == true { return ("Ready for your review", "\(role) handed over what it made: it waits for your look in the Inbox.") }
        guard stage == .made else { return ("Creating what you approved", "\(role) makes them in its run. What it makes shows here when it is done.") }
        return ("Done", madeFiles.isEmpty ? "\(role) finished. It handed over no file: the project has what it did." : "\(role) finished. What it made:")
    }

    /// Each file it made, where it is on its machine.
    public var madeFiles: [(title: String, path: String)] {
        guard let folder else { return [] }
        var seen: Set<String> = []
        return (made ?? []).compactMap { one in
            guard let file = one.file, !file.isEmpty else { return nil }
            let path = file.hasPrefix("/") ? file : (folder as NSString).appendingPathComponent(file)
            return seen.insert(path).inserted ? (one.title, path) : nil
        }
    }

    public init(task: String, project: String, role: String, way: Way?, words: String?, stage: Stage, questions: [Question], answers: [String: Int], skipped: Bool,
                version: Int?, title: String?, text: String?, rows: [Row], chosen: [String], hold: InterviewHold? = nil) {
        self.hold = hold
        (self.task, self.project, self.role, self.way, self.words, self.stage) = (task, project, role, way, words, stage)
        (self.questions, self.answers, self.skipped, self.version, self.title, self.text, self.rows, self.chosen) = (questions, answers, skipped, version, title, text, rows, chosen)
    }

    /// The stage of a conversation, from its last facts.
    public static func stage(closed: Bool, asked: Bool, answered: Bool, latest: FirstTaskProposal?, done: Bool = false) -> Stage {
        guard let p = latest else { return closed ? .refused : asked && !answered ? .questions : .open }
        switch p.decision?.outcome {
        // Done when its role closes the interview, or when its first task is done: a role that never
        // closed it left the card on «Creating» for ever (real use, 4 December 2026).
        case .accepted?: return closed || done ? .made : .making
        case .rejected?: return .refused
        case nil: return p.dismissedAt != nil ? .aside : .proposal
        }
    }
}

/// What the person does to an interview, from a screen. Each is the person's own:
/// the node asks who sent it as it asks any verb of theirs (D307).
public struct InterviewAction: Codable, Sendable, Equatable {
    /// `account`: the team goes on another registered account, and a run its old one held goes on (J7).
    public enum Verb: String, Codable, Sendable, CaseIterable { case start, answer, skip, say, choose, change, no, later, account, retry }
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

/// A question about an interview on the Mac's link: an action, or with none the
/// interview's state read again. Its answer carries its name.
public struct InterviewAsk: Codable, Sendable, Equatable {
    public var ask: String
    public var task: String?
    public var action: InterviewAction?
    public init(ask: String = UUID().uuidString, task: String? = nil, action: InterviewAction? = nil) {
        self.ask = ask
        self.task = task ?? action?.task
        self.action = action
    }

    /// Why it cannot be taken, or nil: no word of it may read as an option, no name as a path.
    public var problem: String? {
        if ask.isEmpty || ask.utf8.count > 64 { return "a question about an interview has a name of its own" }
        if let task, !TeamAction.isName(task) { return "not an interview's name" }
        guard let a = action else { return task == nil ? "which interview" : nil }
        if let p = a.project, !TeamAction.isName(p) { return "a project is named by its folder's name" }
        if let r = a.role, !TeamAction.isName(r) { return "not a role's name" }
        if (a.rows ?? []).contains(where: { $0.isEmpty || $0.utf8.count > 200 }) { return "not a row of the proposal" }
        if (a.words ?? "").utf8.count > 20_000 { return "too many words" }
        if a.verb == .account, !TeamAction.isName(a.words ?? "") { return "not an account's name" }
        return a.verb == .start ? (a.project == nil ? "a first task is of a project" : nil) : (a.task == nil ? "which interview" : nil)
    }
}

public struct InterviewAnswer: Codable, Sendable, Equatable {
    public var ask: String
    public var why: String?
    public var wire: InterviewWire?
    public init(ask: String, why: String? = nil, wire: InterviewWire? = nil) { (self.ask, self.why, self.wire) = (ask, why, wire) }
}
