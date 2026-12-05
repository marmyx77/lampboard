import Foundation

/// The bar at the top of the wide panel (UX §2, D77): one box that finds a
/// session, runs an action, or puts a question to LampMaster. Pure: the panel
/// draws the results and does what the chosen one says.
public enum CommandBar {

    public enum Query: Sendable, Equatable {
        case empty
        case text(String)
        /// `@name message`: a session, and what to say to it (D73, D81); a name
        /// alone finds it.
        case mention(name: String, message: String)
        /// `?question`: to LampMaster.
        case ask(String)
        /// `/name argument`: an action by its name.
        case command(name: String, argument: String)
    }

    public enum Action: String, Sendable, CaseIterable {
        case settings, gettingStarted, samples, capabilities, checkForUpdates, legend, week
        /// The Hub's own places and forms.
        case inbox, today, newSession, newProject

        public var title: String {
            switch self {
            case .settings: return "Settings"
            case .gettingStarted: return "Getting started"
            case .samples: return "Practice with samples"
            case .capabilities: return ActionName.capabilities.title
            case .checkForUpdates: return "Check for updates"
            case .legend: return ActionName.legend.title
            case .week: return "This week"
            case .inbox: return "Inbox"
            case .today: return "Today"
            case .newSession: return ActionName.newSession.label
            case .newProject: return ActionName.newProject.label
            }
        }

        /// The words an action answers to, besides its title.
        var words: [String] {
            switch self {
            case .settings: return ["settings", "preferences", "options"]
            case .gettingStarted: return ["getting", "started", "setup", "hooks"]
            case .samples: return ["samples", "practice", "tour", "tutorial", "demo"]
            case .capabilities: return ["can", "features", "catalogue", "catalog", "what"]
            case .checkForUpdates: return ["update", "upgrade", "version"]
            case .legend: return ["legend", "colours", "colors", "help"]
            case .week: return ["week", "weekly", "summary", "recap"]
            case .inbox: return ["inbox", "needs", "broken"]
            case .today: return ["today", "digest", "news"]
            case .newSession: return ["session", "start"]
            case .newProject: return ["project"]
            }
        }
    }

    public struct Result: Sendable, Equatable, Identifiable {
        public enum Kind: Sendable, Equatable { case session, action, ask, send, askSession, conversation, handoff, project }
        public let id: String
        public let kind: Kind
        public let title: String
        public let detail: String
        public let sessionId: String?
        public let action: Action?
        public let status: SessionStatus?
        /// The session a handoff goes to (5.4).
        public var targetId: String? = nil
        /// The project a `.project` result opens.
        public var project: ProjectHit? = nil
    }

    /// A project the Hub lists, with or without a session in it: found by its name.
    public struct ProjectHit: Sendable, Equatable {
        public let name: String
        public let root: String
        /// Its machine; `nil` is this Mac.
        public let host: String?

        public init(name: String, root: String, host: String?) {
            self.name = name
            self.root = root
            self.host = host
        }
    }

    /// A conversation the search index found (0.7): which session, what it is
    /// called, where it ran, and the words around the match.
    public struct Found: Sendable, Equatable {
        public let sessionId: String
        public let title: String
        public let cwd: String?
        public let snippet: String
        /// The machine it ran on, when not this Mac (M7).
        public let host: String?

        public init(sessionId: String, title: String, cwd: String?, snippet: String, host: String? = nil) {
            self.sessionId = sessionId
            self.title = title
            self.cwd = cwd
            self.snippet = snippet
            self.host = host
        }
    }

    /// The most results a list shows: past eight, the bar has stopped narrowing.
    public static let shownAtOnce = 8

    public static func parse(_ raw: String) -> Query {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = text.first else { return .empty }
        let rest = String(text.dropFirst())
        let (head, tail) = split(rest)
        switch first {
        case "@": return .mention(name: head, message: tail)
        case "?": return .ask(rest.trimmingCharacters(in: .whitespaces))
        case "/": return .command(name: head.lowercased(), argument: tail)
        default: return .text(text)
        }
    }

    public static func results(for query: Query, rows: [ColumnRow], now: Date, lampMasterEnabled: Bool,
                               sendingEnabled: Bool = false, askable: Set<String> = [], found: [Found] = [],
                               projects: [ProjectHit] = [], gone: Set<String> = []) -> [Result] {
        switch query {
        case .empty:
            return Array(rows.filter { $0.status.clearsOnFocus }
                .sorted { ($0.status.urgencyRank, $0.displayName) < ($1.status.urgencyRank, $1.displayName) }
                .map { session($0, now: now) }.prefix(shownAtOnce))
        case .text(let text):
            let words = text.lowercased()
            let live = sessions(matching: words, rows: rows, now: now, namesOnly: false)
            // What was said, after what is open: a conversation already a row is that row.
            let open = Set(rows.flatMap { $0.sessions.map(\.id) })
            // A conversation whose folder is no longer on its machine (a project taken away, its folder
            // in the Trash) cannot be taken up: not offered (101).
            let said = found.filter { !open.contains($0.sessionId) && !isGone($0, gone) }.map { hit in
                Result(id: "found:" + hit.sessionId, kind: .conversation, title: RowActivity.flat(hit.title),
                       detail: RowActivity.flat(hit.snippet), sessionId: hit.sessionId, action: nil, status: nil)
            }
            // The projects by their name, a new one with no session too, after the open conversations.
            return Array((live + self.projects(matching: words, in: projects) + actions(matching: words) + said).prefix(shownAtOnce))
        case .mention(let name, let message):
            let found = Array(sessions(matching: name.lowercased(), rows: rows, now: now, namesOnly: true).prefix(shownAtOnce))
            guard !message.isEmpty else { return found }
            // A session on another machine, by row id, with the machine's name.
            let remote = Dictionary(rows.compactMap { row in row.workspace.host.map { ("session:" + row.id, $0) } },
                                    uniquingKeysWith: { first, _ in first })
            if message.hasPrefix("?") {
                return asks(found, question: String(message.dropFirst()).trimmed, remote: remote,
                            sendingEnabled: sendingEnabled, askable: askable)
            }
            // One line, like a title: what is about to be said is read before it is.
            let said = RowActivity.flat(message)
            return found.map { session in
                // A session on another machine has its box there, reached over
                // ssh (B3): said, so a message is not taken to stay on this Mac.
                let host = remote[session.id]
                let detail = !sendingEnabled ? sendingOff
                    : host.map { "into its conversation on \($0), as you" } ?? "into its conversation, as you"
                return Result(id: "send:" + session.id, kind: .send, title: "Send to \(session.title): \(said)",
                              detail: detail, sessionId: session.sessionId, action: nil, status: session.status)
            }
        case .command(let name, let argument):
            guard !name.isEmpty, Handoff.command.hasPrefix(name) else { return actions(matching: name) }
            let handoff = handoffs(argument, rows: rows, now: now, sendingEnabled: sendingEnabled, askable: askable)
            // Its hint never above an action a short prefix also names (`/ho`, hooks).
            return name == Handoff.command || !argument.isEmpty ? handoff + actions(matching: name) : actions(matching: name) + handoff
        case .ask(let question):
            guard !question.isEmpty else { return [] }
            return [Result(id: "ask", kind: .ask, title: "Ask LampMaster: " + question,
                           detail: lampMasterEnabled ? "LampMaster reads your sessions and answers here"
                                                     : "LampMaster is switched off in Settings",
                           sessionId: nil, action: nil, status: nil)]
        }
    }

    /// How a conversation found by the field is reached in the Hub: opened, when it has a row; else
    /// taken up again in its folder, as «Resume a past conversation» does; else, with no folder
    /// known, the command a person pastes.
    public enum Reach: Equatable, Sendable {
        case open
        case resume(folder: String)
        case command
    }

    public static func reach(sessionId: String, open: Bool, cwd: String?) -> Reach {
        if open { return .open }
        // Started as a command: an id of a session's shape, a whole path with no control character.
        guard ModReport.isSessionId(sessionId), let cwd, cwd.hasPrefix("/"),
              cwd.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) else { return .command }
        return .resume(folder: cwd)
    }

    /// Where a past conversation found by the search is taken up (Mac round 04/12, row 43): the
    /// machine its transcript was read from; with none named, this Mac when its folder is here;
    /// else the one machine asked that has the folder. Claude Code keeps copies of another
    /// machine's conversations on the Mac (`~/.claude/projects/ssh-<id>`), read as this Mac's.
    public enum Birthplace: Equatable, Sendable {
        case here
        case machine(String)
        /// Nowhere asked has the folder, or more than one machine has it.
        case unknown
        /// Its machine said its folder is not there any more (101): nothing to take it up in.
        case gone(String)
    }

    /// Whether a found conversation's folder is one its machine said is not there (101), by
    /// `ProjectList.key(path:host:)`.
    public static func isGone(_ hit: Found, _ gone: Set<String>) -> Bool {
        guard let cwd = hit.cwd else { return false }
        return gone.contains(ProjectList.key(path: cwd, host: hit.host))
    }

    /// - Parameter folderOnHost: for a conversation of another machine, whether that machine has
    ///   its folder; nil when it was not asked or did not answer.
    public static func birthplace(host: String?, folderHere: Bool, machinesWithFolder: [String], folderOnHost: Bool? = nil) -> Birthplace {
        if let host { return folderOnHost == false ? .gone(host) : .machine(host) }
        if folderHere { return .here }
        return machinesWithFolder.count == 1 ? .machine(machinesWithFolder[0]) : .unknown
    }

    static let askNeedsMod = "Its session needs the LampBoard helper 1.5.0: restart it after the update"

    /// `@name ?question`: each session found, asked without disturbing it
    /// (D82) — only one whose mod said it can answer, on this Mac.
    private static func asks(_ found: [Result], question: String, remote: [String: String],
                             sendingEnabled: Bool, askable: Set<String>) -> [Result] {
        guard !question.isEmpty else { return found }
        let asked = RowActivity.flat(question)
        return found.map { session in
            let can = session.sessionId.map(askable.contains) == true
            let place = remote[session.id].map { " on \($0)" } ?? ""
            let detail = !can ? askNeedsMod
                : (sendingEnabled ? "answered from its conversation\(place), with no turn" : sendingOff)
            return Result(id: "ask:" + session.id, kind: .askSession,
                          title: "Ask \(session.title) without disturbing it: \(asked)", detail: detail,
                          sessionId: can ? session.sessionId : nil, action: nil, status: session.status)
        }
    }

    /// `/handoff @from @to` (5.4): the first session, asked without a turn, writes
    /// what the second needs. Half typed, or naming no two sessions, a hint.
    private static func handoffs(_ argument: String, rows: [ColumnRow], now: Date,
                                 sendingEnabled: Bool, askable: Set<String>) -> [Result] {
        let names = argument.split(whereSeparator: \.isWhitespace).map { String($0.drop { $0 == "@" }).lowercased() }
        func best(_ name: String) -> Result? { sessions(matching: name, rows: rows, now: now, namesOnly: true).first }
        func hint(_ detail: String) -> [Result] {
            [Result(id: "handoff", kind: .handoff, title: "Hand a session over: /handoff @from @to",
                    detail: detail, sessionId: nil, action: nil, status: nil)]
        }
        guard names.count >= 2, let from = best(names[0]), let to = best(names[1]) else {
            return hint("the first writes what the second needs; you send it")
        }
        guard from.sessionId != to.sessionId else { return hint("two different sessions: one hands over to another") }
        let host = rows.first { "session:" + $0.id == to.id }?.workspace.host
        let can = from.sessionId.map(askable.contains) == true
        let detail = !can ? askNeedsMod : !sendingEnabled ? sendingOff
            : "\(from.title) writes it from its conversation, with no turn; "
                + (host.map { "copied for \(to.title) on \($0)" } ?? "it waits in \(to.title)'s terminal in the Hub, for you to send")
        return [Result(id: "handoff:\(from.id):\(to.id)", kind: .handoff, title: "Hand \(from.title) over to \(to.title)",
                       detail: detail, sessionId: can && sendingEnabled ? from.sessionId : nil, action: nil,
                       status: from.status, targetId: to.sessionId)]
    }

    /// The sessions a name finds, as `@name` would — only the one called
    /// exactly that, when there is one: what a `/handoff` typed inside a
    /// session names (5.4, T2). More than one, and the name is not enough.
    public static func sessions(named name: String, rows: [ColumnRow], now: Date) -> [Result] {
        let wanted = String(name.drop { $0 == "@" }).lowercased()
        let found = sessions(matching: wanted, rows: rows, now: now, namesOnly: true)
        let exact = found.filter { $0.title.lowercased() == wanted }
        return exact.count == 1 ? exact : found
    }

    static let sendingOff = "Turn on \"Send messages to sessions\" in Settings › \(SettingsCatalog.actingOnSessions) first"

    /// The results while the same words stay typed, each in the place it was drawn in: one that
    /// comes back in another shape (a session that ended, found as a past conversation) keeps its
    /// place by its session; one that went stays until the words change; a new one goes at the
    /// end. A click lands on the row under the pointer (Mac round, 04/12).
    public static func steady(_ shown: [Result], _ next: [Result]) -> [Result] {
        var rest = next, out: [Result] = []
        let conversations: Set<Result.Kind> = [.session, .conversation]
        for old in shown {
            let same = rest.firstIndex { $0.id == old.id }
                ?? rest.firstIndex { old.sessionId != nil && $0.sessionId == old.sessionId && conversations.contains($0.kind) && conversations.contains(old.kind) }
            out.append(same.map { rest.remove(at: $0) } ?? old)
        }
        return Array((out + rest).prefix(max(shownAtOnce, shown.count)))
    }

    /// The selection after a move, kept inside the list.
    public static func move(_ index: Int, by step: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(index + step, 0), count - 1)
    }

    // MARK: - Internals

    private static func split(_ text: String) -> (String, String) {
        guard let space = text.firstIndex(where: \.isWhitespace) else { return (text, "") }
        return (String(text[..<space]), text[space...].trimmingCharacters(in: .whitespaces))
    }

    private static func session(_ row: ColumnRow, now: Date) -> Result {
        // A title can come from a transcript: one line, no control or bidi
        // character, as the row's own second line is.
        Result(id: "session:" + row.id, kind: .session, title: RowActivity.flat(row.displayName),
               detail: RowActivity.line(for: row, now: now), sessionId: row.primary.id, action: nil, status: row.status)
    }

    /// How well a name answers what was typed: exact, from the start, from a word, anywhere.
    private static func nameScore(_ name: String, _ query: String) -> Int? {
        let name = name.lowercased()
        if name == query { return 100 }
        if name.hasPrefix(query) { return 80 }
        if name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(query) }) { return 60 }
        if name.contains(query) { return 40 }
        return nil
    }

    private static func projects(matching query: String, in projects: [ProjectHit]) -> [Result] {
        guard !query.isEmpty else { return [] }
        return projects.compactMap { p in nameScore(p.name, query).map { ($0, p) } }
            .sorted { ($1.0, $0.1.name) < ($0.0, $1.1.name) }
            .map { _, p in
                var r = Result(id: "project:" + (p.host ?? "") + ":" + p.root, kind: .project, title: RowActivity.flat(p.name),
                               detail: "Project on " + (p.host ?? "this Mac"), sessionId: nil, action: nil, status: nil)
                r.project = p
                return r
            }
    }

    /// Names first — exact, from the start, from a word, anywhere — and then
    /// what a session says or is titled. Ties go to the more urgent.
    private static func sessions(matching query: String, rows: [ColumnRow], now: Date, namesOnly: Bool) -> [Result] {
        guard !query.isEmpty else { return [] }
        let scored: [(Int, ColumnRow)] = rows.compactMap { row in
            let name = row.displayName.lowercased()
            let score: Int
            if name == query { score = 100 }
            else if name.hasPrefix(query) { score = 80 }
            else if name.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(query) }) { score = 60 }
            else if name.contains(query) { score = 40 }
            else if !namesOnly, ([row.primary.title ?? "", RowActivity.line(for: row, now: now)]
                .contains { $0.lowercased().contains(query) }) { score = 20 }
            else { return nil }
            return (score, row)
        }
        return scored
            .sorted { ($1.0, $0.1.status.urgencyRank, $0.1.displayName) < ($0.0, $1.1.status.urgencyRank, $1.1.displayName) }
            .map { session($0.1, now: now) }
    }

    private static func actions(matching query: String) -> [Result] {
        let query = query.lowercased()
        guard !query.isEmpty else { return [] }
        return Action.allCases.filter { action in
            let words = action.words + action.title.lowercased().split(separator: " ").map(String.init)
            return words.contains { $0.hasPrefix(query) } || action.title.lowercased().hasPrefix(query)
        }.map { Result(id: "action:" + $0.rawValue, kind: .action, title: $0.title, detail: "", sessionId: nil, action: $0, status: nil) }
    }
}
