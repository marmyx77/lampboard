import Foundation
import LampBoardCore

/// The standing chat of a project with its primary agent (T-O08), its welcome (T-O09)
/// and whom it is with (T-O12): `lampd team chat` and `lampd team primary`. The chat is
/// one item of the Registro, talk and never work; a suggestion of the chief's becomes a
/// task only by the person's accept, once.
public struct ChatDesk {
    let paths: LampDPaths
    let now: () -> Date

    public init(paths: LampDPaths, now: @escaping () -> Date = Date.init) {
        self.paths = paths
        self.now = now
    }

    public struct Problem: Error, CustomStringConvertible {
        public var description: String
        init(_ text: String) { description = text }
    }

    public static func item(_ project: String) -> String { "chat-\(TaskExecutor.slug(project))" }
    /// What a suggestion of the chat is written with: `lampd item new --via chat`.
    public static let via = StandingChat.via
    static func welcomeKey(_ project: String) -> String { "chat-welcome:\(project)" }

    func run(_ g: SkillCommand.Given, asker: RoutineAsker) throws -> TeamCommand.Output {
        let project = try SkillCommand.need(g, "project")
        // The first conversation with the chief still open is where talking to it goes (J4): no
        // chat beside it, no welcome, nothing started; once it is over, the chat is the way.
        let json = g.options["json"] != nil
        if g.one("task") == nil, asker.isPerson, let first = try? InterviewDesk(paths: paths, now: now).openInterview(project: project) {
            let said = "your first conversation with \(first.role) is open: it goes on there, and nothing new was started"
            // The Mac opens that conversation's page from its task, never from these words (J2).
            if json { return .init(text: ChatOpened(chat: first.task, role: first.role, item: first.task, interview: first.task, text: said).json, code: 0) }
            return .init(text: "chat \(first.task) with \(first.role): item \(first.task)\n\(said)", code: 0)
        }
        let (chat, id) = try open(project)
        var lines = ["chat \(chat.id) with \(chat.role): item \(id)"]
        if g.options["welcome"] != nil {
            guard asker.isPerson else { throw Problem("only the person opens the chat's welcome") }
            lines.append(try welcome(project))
        }
        if let suggestion = g.one("task") {
            guard asker.isPerson else { throw Problem("only the person makes a suggestion a task") }
            lines.append(try accept(project, suggestion: suggestion))
        }
        if json { return .init(text: ChatOpened(chat: chat.id, role: chat.role, item: id, interview: nil, text: lines.dropFirst().joined(separator: "\n")).json, code: 0) }
        if g.options["welcome"] == nil, g.one("task") == nil { lines += ["", chat.prompt] }
        return .init(text: lines.joined(separator: "\n"), code: 0)
    }

    // MARK: the chat

    /// The one chat of the project, with its primary: kept in chats.json, held as its item.
    public func open(_ project: String) throws -> (StandingChat, String) {
        guard let team = TeamsConfig.load(paths.teamsFile).projects[project] else { throw Problem("\(project) has no team in teams.json") }
        guard let chief = team.primaryRole else { throw Problem("\(project) has nobody to talk to") }
        var seed = StandingChat.Seed(organization: project)
        // One goal: lampd's, else the CLAUDE.md line.
        if let goal = GoalStore(paths: paths).goal(project)?.line { seed.goals = [goal] } else if let folder = team.folder,
            let text = FileManager.default.contents(atPath: folder + "/CLAUDE.md").flatMap({ String(data: $0, encoding: .utf8) }) {
            seed.goals = text.split(separator: "\n").filter { $0.hasPrefix("- Goal:") }.map { $0.dropFirst(7).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        let file = paths.stateDirectory + "/chats.json"
        try LampDPaths.makeDirectory(paths.stateDirectory)
        let chat = try FileLock.with(file + ".lock") { () -> StandingChat in
            let decoder = JSONDecoder(), encoder = JSONEncoder()
            decoder.dateDecodingStrategy = .iso8601
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            let had = try FileManager.default.contents(atPath: file).map { try decoder.decode([StandingChat].self, from: $0) } ?? []
            let out = StandingChat.open(had, project: project, role: chief, seed: seed, id: UUID().uuidString, at: now())
            if out.chats != had { try AtomicFile.write(try encoder.encode(out.chats), to: file) }
            // Its item, made under the same lock: opened at once from everywhere, it is one.
            let id = Self.item(project), store = RegistroStore(paths: paths)
            if store.state()[id] == nil {
                let made = RegistroItem(id: id, kind: .question, title: "Chat with \(out.chat.role)", detail: out.chat.prompt, owner: ItemOwner(project: project, role: out.chat.role),
                                        account: team.account ?? "default", author: "you", source: ItemSource(text: "The person's chat with \(out.chat.role)", via: "lampd team chat"),
                                        createdAt: now())
                try store.append(RegistroEvent(at: now(), .created(made)))
            }
            return out.chat
        }
        return (chat, Self.item(project))
    }

    // MARK: the welcome

    // theirs: server/src/services/onboarding-chat.ts#startOnboardingGreeting at dadbc495
    /// The chief woken once to greet: keyed by the project, never again while one stands,
    /// asked again when the last one failed; none when the person wrote first.
    public func welcome(_ project: String) throws -> String {
        let (chat, id) = try open(project)
        if Self.personWrote(RegistroStore(paths: paths).state()[id]) { return "no welcome: the person wrote first" }
        let key = Self.welcomeKey(project)
        let wake = WakeDesk.make(.init(project: project, role: chat.role), .personMessage, source: .onDemand, item: id,
                                 payload: .object(["why": .string("The person opened the chat with you. Greet them in one or two lines on its item, \(id), and offer to interview them; start no work. Your words reach them only on the item: lampd item say --item \(id) --text \"…\" --back; what you write here they do not see.")]),
                                 by: .person, "you", key: key, at: now())
        let (made, fresh) = try TaskLedger(paths: paths).transact(now: now()) { tx -> (Engine.Wake, Bool) in
            let standing = try tx.query("SELECT id FROM wakes WHERE idempotencyKey = ? AND state NOT IN ('skipped', 'cancelled', 'failed') LIMIT 1", [.text(key)])
            if let had = standing.first?["id"]?.text, let row = try tx.get(Engine.Wake.self, had) { return (row, false) }
            let done = try WakeDesk.request(tx, wake)
            return (done.wake, done.made)
        }
        return fresh ? "welcome asked of \(chat.role) (\(made.state.rawValue))" : "welcome asked already (\(made.state.rawValue))"
    }

    /// Whether the person said anything on the chat's item.
    static func personWrote(_ entry: RegistroState.Entry?) -> Bool { entry?.thread.contains { $0.message.by == "you" } == true }

    /// A welcome not yet begun is let go when the person wrote first: read at its claim.
    static func supersedes(_ wake: Engine.Wake, _ state: RegistroState) -> Bool {
        guard wake.idempotencyKey?.hasPrefix("chat-welcome:") == true, let item = wake.item else { return false }
        return personWrote(state[item])
    }

    // MARK: accepting a suggestion

    /// A suggestion of the chat made a task: its words, given to the primary, once.
    public func accept(_ project: String, suggestion: String) throws -> String {
        let (chat, _) = try open(project)
        let state = RegistroStore(paths: paths).state()
        guard let s = state[suggestion], s.item.owner.project == project, s.item.source.via == Self.via else { throw Problem("\(suggestion) is no suggestion of \(project)'s chat") }
        let id = "task-" + suggestion
        if state[id] == nil {
            let made = RegistroItem(id: id, kind: .question, title: s.item.title, detail: s.item.detail, owner: ItemOwner(project: project, role: chat.role),
                                    account: s.item.account, author: "you", source: ItemSource(text: "Accepted from the chat: \(suggestion)", via: "lampd team chat"), createdAt: now())
            try RegistroStore(paths: paths).append(RegistroEvent(at: now(), .created(made)))
        }
        let given = try WorkCommand.assign(paths, id, to: chat.role, backlog: false, priority: nil, .person, executor: { nil }, now: now())
        // The suggestion is settled by the person's word: it leaves what waits on them.
        if given.code == 0, state[suggestion]?.isOpen == true {
            try RegistroStore(paths: paths).append(RegistroEvent(at: now(), .resolved(item: suggestion, by: "you", result: "made a task: \(id)")))
        }
        return "\(suggestion) accepted: \(given.text)"
    }

    // MARK: the primary

    static func primary(_ g: SkillCommand.Given, paths: LampDPaths, asker: RoutineAsker) throws -> TeamCommand.Output {
        let project = try SkillCommand.need(g, "project")
        guard let role = g.one("role") else {
            let team = TeamsConfig.load(paths.teamsFile).projects[project]
            let why = team?.primary != nil ? "" : team?.primaryInitialized == true ? " (its primary ended: its director or first role until you choose another)"
                : " (no primary chosen: its director or first role)"
            return .init(text: team?.primaryRole.map { "\(project): \($0)" + why } ?? "\(project) has nobody to talk to", code: 0)
        }
        guard asker.isPerson else { throw Problem("the primary is the person's to choose") }
        if let standing = try? RoleKeeper(paths: paths, runs: NoRoleRuns()).standings(project).first(where: { $0.role == role }), standing.state == .terminated {
            throw Problem("\(role) has ended: choose a role that works")
        }
        var refused = false
        try TeamCommand.updateTeams(paths) { config in
            guard let entry = config.projects[project], let chosen = TeamsConfig.choosing(entry, primary: role) else { refused = true; return }
            config.projects[project] = chosen
        }
        if refused { throw Problem("\(role) is no role of \(project)") }
        return .init(text: "\(project): \(role), your choice", code: 0)
    }

    /// An ended role is nobody's primary; its initialization stays, so nothing crowns another.
    static func unprimary(project: String, role: String, paths: LampDPaths) throws {
        guard TeamsConfig.load(paths.teamsFile).projects[project]?.primary == role else { return }
        try TeamCommand.updateTeams(paths) { config in
            if let entry = config.projects[project] { config.projects[project] = TeamsConfig.ending(entry, role: role) }
        }
    }
}
