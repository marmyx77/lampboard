import Foundation

/// What a page of a team in the Hub asks the machine that runs it: a thing to
/// read, or a thing the person does to a role, to its run, to its files. It
/// travels on the Mac link as `MacToNode.crew`; the answer comes back with the
/// same id (D290). Every thing done is one the engine has a verb for, with the
/// engine's own rights: an agent's shell gets the reads and no more.
public struct CrewAsk: Codable, Equatable, Sendable {

    public enum Verb: String, Codable, Sendable, CaseIterable {
        /// Read: a project's roles as they stand; one role's page; a piece of a run's
        /// log; a role's files; one of them.
        case team, role, log, files, file, history
        /// A role's life (`lampd role pause|resume|terminate|retry`).
        case pause, resume, terminate, retry
        /// A run's: stopped, gone on from where it was, said of it when it is quiet.
        case stop, again, quiet
        /// What waits for a role: taken out of line; a message of theirs discarded.
        case takeOut = "take_out", putBack = "put_back", discard
        /// A role woken now; given words it reads at its next run.
        case wake, give
        case may
        /// Tested as it would run: a role of the team, or one not in it yet.
        case test, draft
        case write, remove
        /// The team's files, refused when somebody changed them first.
        case save
        /// A role that enters by the person's hand: written, prepared and tested.
        case add
        /// A change from outside, kept.
        case keep

        public var isRead: Bool { [.team, .role, .log, .files, .file, .history].contains(self) }
    }

    public var id: String
    public var verb: Verb
    public var project: String
    public var role: String?
    /// A task's id, for what is done to a run.
    public var task: String?
    public var run: String?
    /// A wake's id.
    public var wake: String?
    public var text: String?
    public var path: String?
    public var on: Bool?
    /// Minutes a quiet run is left alone; nil with `quiet` is «not a problem».
    public var minutes: Int?
    public var agent: String?
    public var log: RunLogQuery?
    public var change: CrewChange?

    public init(id: String = UUID().uuidString, _ verb: Verb, project: String, role: String? = nil, task: String? = nil, run: String? = nil,
                wake: String? = nil, text: String? = nil, path: String? = nil, on: Bool? = nil, minutes: Int? = nil, agent: String? = nil,
                log: RunLogQuery? = nil, change: CrewChange? = nil) {
        self.id = id; self.verb = verb; self.project = project; self.role = role; self.task = task; self.run = run; self.wake = wake
        self.text = text; self.path = path; self.on = on; self.minutes = minutes; self.agent = agent; self.log = log; self.change = change
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id, verb, project, role, task, run, wake, text, path, on, minutes, agent, log, change
    }

    /// A field this does not know may narrow what is asked: without knowing it, nothing is done.
    public init(from decoder: Decoder) throws {
        try StrictKeys.check(decoder, Set(CodingKeys.allCases.map(\.rawValue)), "a team page's ask")
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), try c.decode(Verb.self, forKey: .verb), project: try c.decode(String.self, forKey: .project),
                  role: try c.decodeIfPresent(String.self, forKey: .role), task: try c.decodeIfPresent(String.self, forKey: .task),
                  run: try c.decodeIfPresent(String.self, forKey: .run), wake: try c.decodeIfPresent(String.self, forKey: .wake),
                  text: try c.decodeIfPresent(String.self, forKey: .text), path: try c.decodeIfPresent(String.self, forKey: .path),
                  on: try c.decodeIfPresent(Bool.self, forKey: .on), minutes: try c.decodeIfPresent(Int.self, forKey: .minutes),
                  agent: try c.decodeIfPresent(String.self, forKey: .agent), log: try c.decodeIfPresent(RunLogQuery.self, forKey: .log),
                  change: try c.decodeIfPresent(CrewChange.self, forKey: .change))
    }

    public static let words = 8_000

    /// Why it cannot be taken, or nil: names are names, never paths.
    public var problem: String? {
        if id.isEmpty || id.count > 64 { return "an ask has an id" }
        if !TeamAction.isName(project) { return "an ask names its project by its folder's name" }
        if let role, !TeamAction.isName(role) { return "an ask names its role by its slug" }
        if role == nil, ![.team, .log, .stop, .again, .quiet, .takeOut, .putBack, .discard, .draft, .save].contains(verb) { return "\(verb.rawValue) names a role" }
        switch verb {
        case .stop, .again, .takeOut, .putBack: if (task ?? "").isEmpty { return "\(verb.rawValue) names a task" }
        case .quiet:
            guard let run, RunName(run) != nil else { return "quiet names a run" }
            if let minutes, !(1...10_080).contains(minutes) { return "a run is left alone for a minute to a week" }
        case .discard: if (wake ?? "").isEmpty { return "discard names a message" }
        case .give:
            guard let text, !text.trimmed.isEmpty else { return "say what to do" }
            if text.count > Self.words { return "at most \(Self.words) characters" }
        case .file, .write, .remove:
            guard let path else { return "\(verb.rawValue) names a file" }
            if let why = RoleBundle.problem(path) { return why }
            if verb == .write, text == nil { return "write has no words" }
        case .log:
            guard let log else { return "which log" }
            return log.problem
        case .draft: if agent.flatMap(RoleSettings.Agent.init(rawValue:)) == nil { return "which agent" }
        case .may: if on == nil { return "on or off" }
        case .save, .add: if change == nil { return "\(verb.rawValue) has no change" }
        default: break
        }
        return nil
    }
}

/// A change of a team's files: what they become, and what they were when the
/// page read them. Written only while they still are (T-L21).
public struct CrewChange: Codable, Equatable, Sendable {
    public var files: [String: String]
    /// The files as they were read; one that was not there is absent.
    public var was: [String: String]
    public var removing: [String]?

    public init(files: [String: String], was: [String: String], removing: [String]? = nil) {
        self.files = files; self.was = was; self.removing = removing
    }

    /// The files somebody changed meanwhile, of those this would change.
    public func stale(now: [String: String]) -> [String] {
        changed.keys.filter { now[$0] != was[$0] && now[$0] != files[$0] }.sorted()
    }

    /// What it really changes: a file left as it was read is nobody's to write back.
    public var changed: [String: String] { files.filter { was[$0.key] != $0.value } }
}

/// What the machine says back: the thing read, or whether it was done.
public struct CrewAnswer: Codable, Equatable, Sendable {
    public var id: String
    /// Done, or read. Not done: `words` says why.
    public var ok: Bool
    public var words: String?
    public var team: CrewTeam?
    public var role: CrewRolePage?
    public var log: RunLogPage?
    public var files: [RoleBundle.File]?
    public var text: String?
    public var test: EnvironmentTest?
    public var history: CrewHistory?
    /// The files somebody changed first, as they are now.
    public var now: [String: String]?

    public init(id: String, ok: Bool, words: String? = nil) {
        self.id = id; self.ok = ok; self.words = words
    }
}

/// Decoders that refuse what they do not know.
enum StrictKeys {
    private struct AnyKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    static func check(_ decoder: Decoder, _ known: Set<String>, _ what: String) throws {
        if let odd = try decoder.container(keyedBy: AnyKey.self).allKeys.first(where: { !known.contains($0.stringValue) }) {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "\(what) does not know \(odd.stringValue)"))
        }
    }
}
