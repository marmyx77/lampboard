import Foundation
import LampBoardCore

/// Who can be reached from this machine about an item: its owner's
/// conversation, and the agents of its project — the roles of the team whose
/// conversation is known, and the conversations running there now. What the
/// item's page offers as «Open session» and «Give to…», and what the courier
/// carries to.
public struct ItemReach: Sendable {

    public struct Running: Sendable, Equatable {
        public let id: String
        public let cwd: String
        public let name: String?
        public init(id: String, cwd: String, name: String?) {
            self.id = id
            self.cwd = cwd
            self.name = name
        }
    }

    /// How many agents a page offers: a choice, not a register.
    public static let offered = 12

    let running: [Running]
    let teams: TeamsConfig
    let state: RegistroState
    /// A role's last conversation, by `project/role`, from the executor's runs.
    let ran: [String: String]
    /// The directors the executor wakes by itself, by `project/role`.
    let woken: Set<String>
    let claude: String

    public init(paths: LampDPaths, state: RegistroState, config: LampDConfig? = nil) {
        let config = config ?? LampDConfig.load(paths.configFile).config
        self.state = state
        running = SessionBoxes(directory: paths.claudeDirectory + "/sessions").running()
        teams = TeamsConfig.load(paths.teamsFile)
        claude = paths.claudeDirectory
        var ran: [String: String] = [:]
        let snapshot = TaskLedger(paths: paths).snapshot()
        for record in snapshot.all {
            guard let team = record.team, let session = snapshot.runs[record.id]?.reversed().compactMap(\.session).first else { continue }
            ran["\(team.project)/\(team.role)"] = session
        }
        self.ran = ran
        woken = config.executor ? Set(teams.projects.compactMap { project, team in
            config.teams.contains(project) && team.mode == .org ? team.director.map { "\(project)/\($0)" } : nil
        }) : []
    }

    /// The Registro's Inbox as this machine answers it, with what each item's
    /// page needs.
    public static func inbox(paths: LampDPaths, state: RegistroState, now: Date, heartbeat: Date?) -> RegistroInbox {
        let config = LampDConfig.load(paths.configFile).config
        let reach = ItemReach(paths: paths, state: state, config: config)
        return RegistroInbox(state: state, context: .init(
            now: now, heartbeat: heartbeat, runs: config.executor ? config.deadlines : [],
            stopped: RegistroSwitches(paths: paths).stopped,
            session: { reach.session(of: $0) }, targets: { reach.targets(project: $0) }))
    }

    // MARK: - Conversations

    func live(_ id: String) -> Running? { running.first { $0.id == id } }

    /// The id a conversation has now: after `/clear` or a rotation, the last of
    /// the chain the Registro relinked.
    func current(_ session: String) -> String {
        state.all.last { $0.item.owner.chain.contains(session) }?.item.owner.liveSession ?? session
    }

    /// A role's conversation: the director's own, the last the executor ran, or
    /// the one that last wrote as that role.
    func conversation(project: String, role: String) -> String? {
        if let team = teams.projects[project], team.director == role, let session = team.directorSession { return current(session) }
        let wrote = state.all.last { $0.item.owner.project == project && $0.item.owner.role == role && $0.item.owner.liveSession != nil }?
            .item.owner.liveSession
        let candidates = [wrote, ran["\(project)/\(role)"]].compactMap { $0 }
        return candidates.first { live($0) != nil } ?? candidates.first
    }

    /// The conversation a gift goes to: `project/role`, `project#session`, or a
    /// bare role of `project`.
    func conversation(of target: String, project: String) -> String? {
        if let hash = target.firstIndex(of: "#") { return current(String(target[target.index(after: hash)...])) }
        if let slash = target.lastIndex(of: "/") {
            return conversation(project: String(target[..<slash]), role: String(target[target.index(after: slash)...]))
        }
        return conversation(project: project, role: target)
    }

    /// The owner's conversation: its own chain, or its role's.
    func session(of item: RegistroItem) -> ItemFacts.Session? {
        let id = item.owner.liveSession ?? item.owner.role.flatMap { conversation(project: item.owner.project, role: $0) }
        guard let id else { return nil }
        let now = live(id)
        return ItemFacts.Session(id: id, live: now != nil, folder: now?.cwd ?? Self.folder(of: id, claude: claude), name: now?.name)
    }

    /// The project's agents: the team's roles that have a conversation to
    /// reach, the director first, then the other conversations running there.
    public func targets(project: String) -> [GiveTarget] {
        var out: [GiveTarget] = []
        var taken: Set<String> = []
        if let team = teams.projects[project] {
            let roles = ([team.director].compactMap { $0 } + (team.roles ?? []).filter { $0 != team.director })
            for role in roles {
                let key = "\(project)/\(role)"
                let session = conversation(project: project, role: role)
                guard session != nil || woken.contains(key) else { continue }
                if let session { taken.insert(session) }
                out.append(GiveTarget(id: key, name: role, live: session.flatMap(live) != nil))
            }
        }
        for session in running where ProjectName.of(session.cwd) == project && !taken.contains(session.id) {
            out.append(GiveTarget(id: "\(project)#\(session.id)", name: session.name ?? "conversation \(session.id.prefix(8))", live: true))
        }
        return Array(out.prefix(Self.offered))
    }

    /// Whether the executor's wake will carry what is given to this target.
    func wakes(_ target: String) -> Bool { woken.contains(target) }

    /// The folder a conversation started in, from the head of its transcript.
    static func folder(of session: String, claude: String) -> String? {
        guard V1Validation.isSessionId(session) else { return nil }
        let projects = claude + "/projects"
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(atPath: projects),
              let path = folders.map({ "\(projects)/\($0)/\(session).jsonl" }).first(where: fm.fileExists),
              let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        let head = String(decoding: handle.readData(ofLength: 128 * 1024), as: UTF8.self)
        for line in head.split(separator: "\n") {
            guard let record = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  let cwd = record["cwd"] as? String, cwd.hasPrefix("/") else { continue }
            return cwd
        }
        return nil
    }
}

extension SessionBoxes {

    /// The conversations running here that take a message: each with its folder
    /// and its name, oldest process first.
    public func running() -> [ItemReach.Running] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return [] }
        let pids = names.compactMap { $0.hasSuffix(".json") ? Int($0.dropLast(".json".count)) : nil }.filter(Self.exists).sorted()
        return pids.compactMap { pid in
            guard let data = readOwn("\(pid).json", private: false),
                  let address = PeerBox.address(fromSessionFile: data), address.pid == pid,
                  Self.isLive(pid: pid, procStart: address.procStart), Self.isOwnSocket(address.socketPath),
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let cwd = object["cwd"] as? String, cwd.hasPrefix("/") else { return nil }
            let name = (object["name"] as? String)?.trimmed.nilIfEmpty.map { String($0.prefix(60)) }
            return ItemReach.Running(id: address.sessionId, cwd: cwd, name: name)
        }
    }
}
