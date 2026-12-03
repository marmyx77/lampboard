import Foundation

/// What a phone asks a machine of its projects' goals (mock 8, D311): the projects
/// with a team and how each role answers to another, a goal shown, a goal set. Over
/// v1 as the op `goal` (a read on either key), and to `lampd ask` (a set, the person's).
public struct GoalAsk: Codable, Equatable, Sendable {
    public enum Verb: String, Codable, Sendable, CaseIterable {
        /// The projects of teams.json, each with its goal and its chart.
        case list
        case show, set
        public var isRead: Bool { self != .set }
    }

    public var id: String
    public var verb: Verb
    public var project: String?
    /// `set`: the fields changed, as `lampd goal set` takes them; nil leaves one.
    public var edit: Edit?

    public struct Edit: Codable, Equatable, Sendable {
        public var text, measure, target, current, by, status, owner: String?
        /// The project whose goal it serves (T-G05); empty: none.
        public var parent: String?
        /// The revision it was read at: a goal changed meanwhile is not overwritten.
        public var expect: Int?
        public init(text: String? = nil, measure: String? = nil, target: String? = nil, current: String? = nil, by: String? = nil,
                    status: String? = nil, owner: String? = nil, parent: String? = nil, expect: Int? = nil) {
            self.text = text; self.measure = measure; self.target = target; self.current = current; self.by = by
            self.status = status; self.owner = owner; self.parent = parent; self.expect = expect
        }
        public var isEmpty: Bool { [text, measure, target, current, by, status, owner, parent].allSatisfy { $0 == nil } }
    }

    public init(id: String = UUID().uuidString, _ verb: Verb, project: String? = nil, edit: Edit? = nil) {
        self.id = id; self.verb = verb; self.project = project; self.edit = edit
    }

    public var problem: String? {
        if id.isEmpty || id.count > 64 { return "an ask has an id" }
        if verb == .list { return project == nil && edit == nil ? nil : "list takes no project" }
        guard let project, TeamAction.isName(project) else { return "a goal names its project by its folder's name" }
        if verb == .set {
            guard let edit, !edit.isEmpty else { return "set says what changes" }
            if let status = edit.status, ProjectGoal.Status(rawValue: status) == nil { return "a goal's status is planned, active, achieved or cancelled" }
            for value in [edit.text, edit.measure, edit.target, edit.current, edit.by, edit.owner].compactMap({ $0 }) where value.count > ProjectGoal.maxWords {
                return "at most \(ProjectGoal.maxWords) characters"
            }
            if let parent = edit.parent, !parent.isEmpty {
                guard TeamAction.isName(parent) else { return "a parent goal is another project's, by its folder's name" }
                if parent == project { return "a goal cannot be under itself" }
            }
        } else if edit != nil {
            return "show changes nothing"
        }
        return nil
    }

    /// What lampd's goal command takes of it.
    public var change: ProjectGoal.Edit? {
        guard let edit else { return nil }
        return ProjectGoal.Edit(text: edit.text, measure: edit.measure, target: edit.target, current: edit.current, by: edit.by,
                                status: edit.status.flatMap(ProjectGoal.Status.init(rawValue:)), owner: edit.owner, parent: edit.parent, expecting: edit.expect)
    }
}

public struct GoalAnswer: Codable, Equatable, Sendable {
    /// A project of the machine that has a team.
    public struct Project: Codable, Equatable, Sendable {
        public var name: String
        /// Where it is on its machine: its rows are found by it.
        public var folder: String?
        /// Each role, and the one it answers to.
        public var roles: [String]
        public var bosses: [String: String]
        public var goal: ProjectGoal?
        public init(name: String, folder: String? = nil, roles: [String] = [], bosses: [String: String] = [:], goal: ProjectGoal? = nil) {
            self.name = name; self.folder = folder; self.roles = roles; self.bosses = bosses; self.goal = goal
        }
    }

    public var id: String
    public var ok: Bool
    public var words: String?
    public var goal: ProjectGoal?
    public var projects: [Project]?

    public init(id: String, ok: Bool, words: String? = nil, goal: ProjectGoal? = nil, projects: [Project]? = nil) {
        self.id = id; self.ok = ok; self.words = words; self.goal = goal; self.projects = projects
    }
}

/// One ask of a team's page, whichever desk answers it: what `lampd ask` reads on its
/// standard input, one JSON object, and what goes back on its output.
public enum TeamAsk: Codable, Equatable, Sendable {
    case crew(CrewAsk)
    case spend(SpendAsk)
    case goal(GoalAsk)

    public var isRead: Bool {
        switch self {
        case .crew(let ask): return ask.verb.isRead
        case .spend(let ask): return ask.verb.isRead
        case .goal(let ask): return ask.verb.isRead
        }
    }

    public var problem: String? {
        switch self {
        case .crew(let ask): return ask.problem
        case .spend(let ask): return ask.problem
        case .goal(let ask): return ask.problem
        }
    }

    public var id: String {
        switch self {
        case .crew(let ask): return ask.id
        case .spend(let ask): return ask.id
        case .goal(let ask): return ask.id
        }
    }

    private enum Keys: String, CodingKey { case crew, spend, goal }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        guard c.allKeys.count == 1 else { throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "one ask, of one desk")) }
        if let ask = try c.decodeIfPresent(CrewAsk.self, forKey: .crew) { self = .crew(ask) }
        else if let ask = try c.decodeIfPresent(SpendAsk.self, forKey: .spend) { self = .spend(ask) }
        else { self = .goal(try c.decode(GoalAsk.self, forKey: .goal)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .crew(let ask): try c.encode(ask, forKey: .crew)
        case .spend(let ask): try c.encode(ask, forKey: .spend)
        case .goal(let ask): try c.encode(ask, forKey: .goal)
        }
    }
}

public enum TeamAnswer: Codable, Equatable, Sendable {
    case crew(CrewAnswer)
    case spend(SpendAnswer)
    case goal(GoalAnswer)

    public var ok: Bool {
        switch self {
        case .crew(let answer): return answer.ok
        case .spend(let answer): return answer.ok
        case .goal(let answer): return answer.ok
        }
    }

    public var words: String? {
        switch self {
        case .crew(let answer): return answer.words
        case .spend(let answer): return answer.words
        case .goal(let answer): return answer.words
        }
    }

    private enum Keys: String, CodingKey { case crew, spend, goal }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        if let answer = try c.decodeIfPresent(CrewAnswer.self, forKey: .crew) { self = .crew(answer) }
        else if let answer = try c.decodeIfPresent(SpendAnswer.self, forKey: .spend) { self = .spend(answer) }
        else { self = .goal(try c.decode(GoalAnswer.self, forKey: .goal)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        switch self {
        case .crew(let answer): try c.encode(answer, forKey: .crew)
        case .spend(let answer): try c.encode(answer, forKey: .spend)
        case .goal(let answer): try c.encode(answer, forKey: .goal)
        }
    }
}

/// How a team page's ask and answer are written outside v1 (`lampd ask`'s input and
/// output): as v1 writes them, dates and all.
public enum TeamWire {
    public static func data<T: Encodable>(_ value: T) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try? encoder.encode(value)
    }

    /// The script that hands an ask to the machine's `lampd ask`. What lampd says is its
    /// answer whatever its exit (a refusal exits 1, T-G05): only a machine that is not
    /// reached comes back as no answer at all.
    public static func askScript(_ ask: TeamAsk) -> String? {
        guard let data = data(ask), data.count <= 64 << 10 else { return nil }
        return NewSession.posix("printf %s \(data.base64EncodedString()) | base64 -d | \"$HOME/.local/bin/lampd\" ask 2>&1; exit 0")
    }

    public static func read<T: Decodable>(_ type: T.Type, _ data: Data) -> T? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(type, from: data)
    }
}

/// What a goal's Save comes to on the Mac (T-G05): the goal to show, what to say, and
/// whether the form stays open.
public enum GoalSave {
    public struct Outcome: Equatable, Sendable {
        public var goal: ProjectGoal?
        public var problem: String?
        public var editing: Bool
    }

    /// - Parameter sent: the revision the Save went with.
    public static func outcome(_ answer: GoalAnswer?, said: String?, sent: Int?, host: String, before: ProjectGoal?) -> Outcome {
        guard let answer else { return Outcome(goal: before, problem: "\(said ?? "\(host) did not answer"): nothing was saved.", editing: true) }
        if answer.ok { return Outcome(goal: answer.goal, problem: nil, editing: false) }
        let refused = "lampd on \(host) refused it: " + (answer.words ?? "no reason given")
        // Changed meanwhile: what is kept now is shown, and the next Save goes with its revision.
        if let now = answer.goal, now.revision != (sent ?? 0) {
            return Outcome(goal: now, problem: refused + ". The goal is read again above; Save writes yours over it.", editing: true)
        }
        return Outcome(goal: answer.goal ?? before, problem: refused, editing: true)
    }
}

extension GoalSave {
    /// The card the Mac draws (m8): the phone's words for the goal lampd keeps.
    /// The phone's words, and the goal it serves after who looks after it.
    public static func card(_ goal: ProjectGoal) -> Pocket.GoalCard {
        var card = Pocket.card(Pocket.goal(goal))
        if let parent = goal.parent, !parent.isEmpty {
            card.foot = [card.foot, "under \(parent)'s goal"].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        return card
    }

    public struct Refused: Error, Equatable, Sendable {
        public let why: String
        public init(why: String) { self.why = why }
    }

    /// «New number» (m8): only the number, at the revision read; the one that stands when nothing is written.
    public static func number(_ text: String, _ goal: ProjectGoal) -> Result<GoalAsk.Edit, Refused> {
        switch Pocket.reading(text, Pocket.goal(goal)) {
        case .ok(let value): return .success(GoalAsk.Edit(current: Pocket.number(value), expect: goal.revision))
        case .refused(let why): return .failure(Refused(why: why))
        }
    }
}
