import Foundation

/// What a page of a team in the Hub asks the machine that runs it: a thing to
/// read, or a thing the person does to a role, to its run, to its files. It
/// travels on the Mac link as `MacToNode.crew`; the answer comes back with the
/// same id (D290). Every thing done is one the engine has a verb for, with the
/// engine's own rights: an agent's shell gets the reads and no more.
public struct CrewAsk: Codable, Equatable, Sendable {

    public enum Verb: String, Codable, Sendable, CaseIterable {
        /// Read: a project's roles as they stand, and those being set up; one role's page;
        /// a piece of a run's log; a role's files; one of them; its changes.
        case team, role, log, files, file, history
        /// A role's life (`lampd role pause|resume|terminate|retry`); its error put back to idle (`lampd role clear`, T-L20).
        case pause, resume, terminate, retry, clear
        /// A run's: stopped, gone on from where it was, said of it when it is quiet.
        case stop, again, quiet
        /// What waits for a role: taken out of line and put back; a message of theirs discarded.
        case takeOut = "take_out", putBack = "put_back", discard
        /// A role woken now; given words it reads at its next run.
        case wake, give
        /// One of what it may do, on or off.
        case may
        /// How Claude Code runs for it: `acp`, `cli`, or `default` (`lampd role engine`).
        case engine
        /// Its model: a name, or `default` (`lampd role model`, E-N6).
        case model
        /// How hard it thinks: one of its model's efforts, or `default` for its team's (T-L29).
        case effort
        /// The machine's Claude Code signed in (E-N3): `text` is `start`, `cancel`, or the code; `run` the session.
        case login
        /// Tested as it would run, saved or not.
        case test
        case write, remove
        /// The team's files, refused when somebody changed them first; back as a change left them.
        case save, restore
        case duplicate, purge
        /// What to change of a role proposed.
        case revise
        /// Whether the team's roles start by themselves (D404); a role's own clock (E-W21).
        case roles, clock
        /// What this role watches (A-M15): a piece of work set or taken off; `path` is its item,
        /// `text` the person's words, `on` false to take it off.
        case watchdog
        /// The project's setup and services (E-K7, D411): read; let as the project declares it (`on`) or turned off.
        case setup, setupLet = "setup_let"
        /// A role being set up (`lampd role draft`).
        case draftNew = "draft_new", draftSet = "draft_set", draftTest = "draft_test", draftFinish = "draft_finish", draftDrop = "draft_drop"

        public var isRead: Bool { [.team, .role, .log, .files, .file, .history, .setup].contains(self) }
        /// It is of the project, or names something else than a role.
        var needsRole: Bool {
            ![.team, .log, .stop, .again, .quiet, .takeOut, .putBack, .save, .draftNew, .draftSet, .draftTest, .draftFinish, .draftDrop, .roles, .login, .setup, .setupLet].contains(self)
        }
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
    /// The file as it was read, by its token (`lampd role files`); a draft by its revision.
    public var expect: String?
    /// A change's number; a draft's id.
    public var seq: Int?
    public var draft: String?
    public var log: RunLogQuery?
    public var change: CrewChange?
    /// A give's watchdog (A-M15): the work is made an item of the role's, watched by this role.
    public var watch: CrewGiveWatch?

    public init(id: String = UUID().uuidString, _ verb: Verb, project: String, role: String? = nil, task: String? = nil, run: String? = nil,
                wake: String? = nil, text: String? = nil, path: String? = nil, on: Bool? = nil, minutes: Int? = nil, expect: String? = nil, seq: Int? = nil,
                draft: String? = nil, log: RunLogQuery? = nil, change: CrewChange? = nil, watch: CrewGiveWatch? = nil) {
        self.id = id; self.verb = verb; self.project = project; self.role = role; self.task = task; self.run = run; self.wake = wake
        self.text = text; self.path = path; self.on = on; self.minutes = minutes; self.expect = expect; self.seq = seq; self.draft = draft; self.log = log; self.change = change; self.watch = watch
    }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case id, verb, project, role, task, run, wake, text, path, on, minutes, expect, seq, draft, log, change, watch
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
                  expect: try c.decodeIfPresent(String.self, forKey: .expect), seq: try c.decodeIfPresent(Int.self, forKey: .seq),
                  draft: try c.decodeIfPresent(String.self, forKey: .draft), log: try c.decodeIfPresent(RunLogQuery.self, forKey: .log),
                  change: try c.decodeIfPresent(CrewChange.self, forKey: .change), watch: try c.decodeIfPresent(CrewGiveWatch.self, forKey: .watch))
    }

    public static let words = 8_000

    /// Why it cannot be taken, or nil: names are names, never paths.
    public var problem: String? {
        if id.isEmpty || id.count > 64 { return "an ask has an id" }
        if !TeamAction.isName(project) { return "an ask names its project by its folder's name" }
        if let role, !TeamAction.isName(role) { return "an ask names its role by its slug" }
        if role == nil, verb.needsRole { return "\(verb.rawValue) names a role" }
        if let watch {
            if verb != .give { return "only a give has a watchdog" }
            if !TeamAction.isName(watch.role) { return "a watchdog is a role, by its slug" }
            if (watch.words?.utf8.count ?? 0) > 4000 { return "a watchdog's words are at most 4000 bytes" }
        }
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
        case .may: if on == nil || (text ?? "").isEmpty { return "which, on or off" }
        case .engine: if !["acp", "cli", "default"].contains(text ?? "") { return "an engine is acp, cli or default" }
        case .login: if (text ?? "").isEmpty { return "start, cancel, or a code" }
        case .model: if !(text == "default" || RoleModel.isName(text ?? "")) { return "a model is a name, or default" }
        case .effort: if !(text == "default" || RoleEfforts.isWord(text ?? "")) { return "an effort is a word, or default" }
        case .roles, .setupLet: if on == nil { return "on or off" }
        case .clock: if text.flatMap(CrewClock.Setting.read) == nil { return "a clock is minutes between 1 and a week, with runs and cents a day" }
        case .save: if change == nil { return "save has no change" }
        case .restore: if seq == nil { return "restore names a change" }
        case .revise:
            guard let text, !text.trimmed.isEmpty else { return "say what to change" }
            if text.count > Self.words { return "at most \(Self.words) characters" }
        case .draftNew, .draftSet, .draftTest, .draftFinish, .draftDrop:
            guard let draft, TeamAction.isName(draft) else { return "\(verb.rawValue) names a draft" }
            if [.draftNew, .draftSet].contains(verb), (text ?? "").isEmpty { return "\(verb.rawValue) has no words" }
        default: break
        }
        return nil
    }
}

/// A change of a team's files: what they become, and what they were when the
/// page read them. Written only while they still are (T-L21): `TeamDesk` compares.
public struct CrewChange: Codable, Equatable, Sendable {
    public var files: [String: String]
    /// The files as they were read; one that was not there is absent.
    public var was: [String: String]
    public var removing: [String]?

    public init(files: [String: String], was: [String: String], removing: [String]? = nil) {
        self.files = files; self.was = was; self.removing = removing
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
    /// The file's, to be said back when it is written.
    public var token: String?
    public var test: EnvironmentTest?
    /// A sign-in going on: its page, its state (E-N3).
    public var login: LoginAnswer?
    public var history: [CrewRevision]?
    /// Refused because somebody changed it first.
    public var stale: Bool?
    /// The project's setup (E-K7).
    public var setup: CrewSetup?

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

/// A give's watchdog (A-M15), as Paperclip's new issue takes one: the role that watches, and the
/// person's words for what to look for.
public struct CrewGiveWatch: Codable, Equatable, Sendable {
    public var role: String
    public var words: String?
    public init(role: String, words: String? = nil) { self.role = role; self.words = words }
}
