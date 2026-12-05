import Foundation
import LampBoardCore

/// Who can be reached from this machine about an item: its owner's
/// conversation, and the agents of its project — the roles of the team whose
/// conversation is known, and the conversations running there now. What the
/// item's page offers as «Open session» and «Give to…», and what the courier
/// carries to — the same `route`, asked when it is needed, so that the page never
/// names a conversation the words do not reach.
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
    /// The roles with a run of theirs going now, by `project/role`.
    let going: Set<String>
    /// The items a deferred task waits on: its resume carries their answers.
    let awaited: Set<String>
    /// The tasks each item holds: deferred, waiting on it.
    let holds: [String: Int]
    /// The items every task that waited on them is closed: done, or dropped (A-A05).
    let tasksClosed: Set<String>
    /// The task that waits on each item: the first written (A-U11).
    let waitedBy: [String: String]
    /// The items whose own work was refused at its start, and why (item 55).
    let held: [String: String]
    let claude: String
    /// The roles that may not be given work, by `project/role`, and why.
    let refused: [String: String]
    /// The folders of the projects the person keeps in the list here.
    let attached: [String]
    /// The role each piece of work is with now, by item: the person's words on it wake that role (E-W2).
    let workRoles: [String: String]
    /// The projects' chats with their top role, by item: the person's words there wake that role,
    /// its team's roles on or off, as on the first task (J4).
    let chats: Set<String>

    public init(paths: LampDPaths, state: RegistroState, config: LampDConfig? = nil) {
        let config = config ?? LampDConfig.load(paths.configFile).config
        self.state = state
        running = SessionBoxes(directory: paths.claudeDirectory + "/sessions").running()
        teams = TeamsConfig.load(paths.teamsFile)
        claude = paths.claudeDirectory
        attached = ProjectsStore(paths: paths).list().map(\.path)
        var refused: [String: String] = [:]
        for (project, team) in teams.projects where team.roles != nil {
            let members = RoleMembers.live(project, paths: paths)
            for member in members { refused["\(project)/\(member.slug)"] = RoleEligibility.of(member.slug, among: members).assignmentRefusal() }
        }
        self.refused = refused
        chats = Set(teams.projects.compactMap { project, team in team.primaryRole.map { _ in ChatDesk.item(project) } })
        // As `WakeRound.comments` reads them: with a role, and not ended nor put off.
        workRoles = Store.exists(paths) ? ((try? Store.open(paths).read { tx in
            try tx.all(Engine.Work.self, where: "role IS NOT NULL AND state NOT IN ('done', 'cancelled', 'backlog')", order: "item")
        })?.reduce(into: [String: String]()) { out, row in out[row.item] = row.role }) ?? [:] : [:]
        var ran: [String: String] = [:], going: Set<String> = []
        let snapshot = TaskLedger(paths: paths).snapshot()
        var awaited: Set<String> = []
        var holds: [String: Int] = [:]
        var waited: [String: [TaskRecord.Status]] = [:], waitedBy: [String: String] = [:]
        for record in snapshot.all {
            for item in Set(record.waitingOn) {
                waited[item, default: []].append(record.status)
                if waitedBy[item] == nil { waitedBy[item] = record.id }
            }
            if record.status == .deferred {
                awaited.formUnion(record.waitingOn)
                for item in Set(record.waitingOn) { holds[item, default: 0] += 1 }
            }
            if let team = record.team, snapshot.lastRun(record.id)?.phase.isLive == true { going.insert("\(team.project)/\(team.role)") }
            guard let team = record.team, let session = snapshot.runs[record.id]?.reversed().compactMap(\.session).first else { continue }
            ran["\(team.project)/\(team.role)"] = session
        }
        self.ran = ran
        self.going = going
        self.holds = holds
        self.waitedBy = waitedBy
        held = Self.held(snapshot.all, state: state)
        tasksClosed = Set(waited.filter { !$0.value.isEmpty && $0.value.allSatisfy { [.done, .dropped].contains($0) } }.keys)
        self.awaited = config.executor ? awaited : []
        // And, when the person lets lampd run a team's roles, each of them: its next run reads what
        // waits (G8). The switch is the team's own, or everybody's (p-wake's roles --project).
        woken = config.executor ? Set(teams.projects.flatMap { project, team -> [String] in
            guard config.teams.contains(project) else { return [] }
            let director = team.mode == .org ? team.director.map { ["\(project)/\($0)"] } ?? [] : []
            return director + (TeamWaker.runsRoles(paths, project: project) ? (team.roles ?? []).map { "\(project)/\($0)" } : [])
        }) : []
    }

    /// The items whose work was refused at its start, and why: the task that works on the item
    /// failed, and its failure is the one the executor's «cannot start» card says (`rejectedItem`).
    /// A run that failed once it was going is no hold: its card is another (item 55).
    static func held(_ records: [TaskRecord], state: RegistroState) -> [String: String] {
        var out: [String: String] = [:]
        for record in records where record.status == .failed {
            guard let item = record.item, let why = record.reason,
                  let card = state.current(identity: "\(TaskExecutor.project(record)):start:\(record.id)"), card.isOpen,
                  card.item.source.text == why else { continue }
            out[item] = why
        }
        return out
    }

    /// The Registro's Inbox as this machine answers it, with what each item's
    /// page needs.
    public static func inbox(paths: LampDPaths, state: RegistroState, now: Date, heartbeat: Date?) -> RegistroInbox {
        var context = context(paths: paths, state: state, now: now, heartbeat: heartbeat)
        context.hidden = AttentionRequests.older(paths, state: state)
        return RegistroInbox(state: state, context: context)
    }

    /// The Inbox as it travels to the person's devices, with the person's word on tidying (D420).
    public static func payload(paths: LampDPaths, state: RegistroState, now: Date, heartbeat: Date?) -> RegistroInboxJSON.Payload {
        var payload = RegistroInboxJSON.payload(inbox(paths: paths, state: state, now: now, heartbeat: heartbeat))
        let tidy = TidyDesk(paths: paths)
        payload.tidy = tidy.policy()
        payload.tidyRoles = tidy.roles()
        return payload
    }

    static func context(paths: LampDPaths, state: RegistroState, now: Date, heartbeat: Date?) -> RegistroInbox.Context {
        let config = LampDConfig.load(paths.configFile).config
        let reach = ItemReach(paths: paths, state: state, config: config)
        // What a start will meet in the Inbox's routes only: the courier's carry no settings read (row 41).
        let questions = StartQuestion.Look(configFile: MoveHere.configPath(environment: ProcessInfo.processInfo.environment, home: paths.home))
        let forms = RequestDesk(paths: paths).forms()
        let preparing = RequestDesk(paths: paths).preparing()
        let changed = (try? DecisionDesk(paths: paths).changed()) ?? [:]
        // The agents the pending requests are addressed to that can be woken now.
        let desk = RequestDesk(paths: paths)
        let awake = Set(Set(forms.values.filter { $0.state == .pending }.compactMap(\.addressee)).filter { desk.standing($0) == .active })
        let reviews = ReviewFacts.read(paths)
        var context = RegistroInbox.Context(now: now, heartbeat: heartbeat, runs: config.executor ? config.deadlines : [],
                                     stopped: RegistroSwitches(paths: paths).stopped, language: LanguageFile.chosen(paths),
                                     route: { questions.annotate(reach.route($0), project: reach.folder(project: $0.item.owner.project, chain: $0.item.owner.chain)) }, targets: { reach.targets(project: $0) }, holds: { reach.holds[$0.item.id] ?? 0 },
                                     request: { entry in forms[entry.item.id].map { RequestFacts.whole(RequestDesk.settled($0, as: entry), preparing: preparing.contains(entry.item.id), changed: changed[entry.item.id], creator: entry.item.owner.role ?? entry.item.author) } },
                                     proven: { [proof = CardProof(paths: paths)] in proof.holds($0) },
                                     withAgent: { entry in forms[entry.item.id].flatMap { $0.state == .pending ? $0.addressee : nil }.map { awake.contains($0) } ?? false })
        context.directors = reach.woken
        context.taskClosed = { [closed = reach.tasksClosed] in closed.contains($0.item.id) }
        context.task = { [waited = reach.waitedBy] in waited[$0.item.id] }
        context.held = { [held = reach.held] in held[$0.item.id] }
        context.review = { reviews[$0.item.id] }
        context.files = { [files = ItemFiles(paths: paths)] in files.kept(item: $0.item.id) }
        context.escalation = { [line = Escalations(paths: paths)] in line.place($0, now: now) }
        // Who watches a piece of work, the person's word kept by lampd (A-M15).
        let watches = Store.exists(paths) ? ((try? Store.open(paths).read { try WatchdogDesk.all($0) }) ?? []) : []
        var byItem: [String: (role: String, words: String?)] = [:]
        for watch in watches where byItem[watch.item] == nil { byItem[watch.item] = (watch.role, watch.instructions) }
        context.watch = { [byItem] in byItem[$0.item.id] }
        // The first conversations that wait on the person, questions or a proposal (J2): their rows open them.
        let waiting = InterviewDesk.waitingOnPerson(paths, state: state)
        context.interview = { [waiting] in waiting.contains($0.item.id) ? $0.item.id : nil }
        return context
    }

    /// A page of the done items.
    public static func done(paths: LampDPaths, _ query: DoneQuery, now: Date) -> DonePage {
        if query.view == RunLines.view { return runs(paths: paths, query) }
        let state = RegistroStore(paths: paths).state()
        return DonePage.of(query, state: state, context: context(paths: paths, state: state, now: now, heartbeat: nil))
    }

    /// Done › Runs: the runs that went wrong, why, and what came of it (A-A30).
    static func runs(paths: LampDPaths, _ query: DoneQuery) -> DonePage {
        guard Store.exists(paths), let store = try? Store.open(paths),
              let (runs, executions) = try? store.read({ tx in (try tx.all(Engine.Run.self), try tx.all(Engine.Execution.self)) }) else {
            return DonePage(rows: [], next: nil, total: 0)
        }
        let lines = runs.map { RunHistory.Run(id: $0.id, task: $0.execution, state: $0.state, errorFamily: $0.errorFamily, errorCode: $0.errorCode,
                                               at: $0.endedAt ?? $0.updatedAt) }
        var status: [String: String] = [:], titles: [String: String] = [:], projects: [String: String] = [:]
        for execution in executions {
            status[execution.id] = execution.status
            titles[execution.id] = PlainText.line(execution.spec.instructions.split(separator: "\n").first.map(String.init) ?? execution.id)
            projects[execution.id] = execution.project ?? ""
        }
        return RunLines.page(lines, tasks: status, titles: titles, projects: projects, query: query)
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
        return candidates.first { live($0) != nil } ?? named(project: project, role: role) ?? candidates.first
    }

    /// The conversation the person started for a role under its name, `claude --name
    /// <project>-<role>`, running now (G8, G3): the role's own when lampd knows no other.
    func named(project: String, role: String) -> String? {
        running.first { $0.name == "\(project)-\(role)" }?.id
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

    /// Whether this is a conversation of the project: one that runs there now, one that an
    /// item of it was filed from, one of its team's.
    func isConversation(_ session: String, project: String) -> Bool {
        if let running = live(session) {
            let home = teams.projects[project]?.folder
            if ProjectName.of(running.cwd) == project || home.map({ running.cwd == $0 || running.cwd.hasPrefix($0 + "/") }) == true { return true }
        }
        return role(of: session, project: project) != nil || state.all.contains { $0.item.owner.project == project && $0.item.owner.chain.contains(session) }
    }

    /// The role whose conversation this is, or was.
    func role(of session: String, project: String) -> String? {
        if let team = teams.projects[project], let director = team.director, let own = team.directorSession, own == session || current(own) == current(session) { return director }
        if let key = ran.first(where: { $0.key.hasPrefix(project + "/") && ($0.value == session || current($0.value) == current(session)) })?.key { return String(key.dropFirst(project.count + 1)) }
        return state.all.last { $0.item.owner.project == project && $0.item.owner.role != nil && $0.item.owner.chain.contains(session) }?.item.owner.role
    }

    /// Where the person's words about an item go now: its own conversation; with
    /// none, its role's; with neither, the project's director's. An owner that is
    /// gone passes to whoever its items passed to. With nobody to write to and the
    /// project's folder no longer here (a project taken away), that is said, and no
    /// folder is named to start in (Mac round, 04/12).
    public func route(_ entry: RegistroState.Entry) -> ItemRoute {
        var route = routed(entry)
        // At rest or woken, a conversation known does not make a folder that went away come back (row 50):
        // the words would wait «sent» for a start that cannot happen there.
        let resting = route.kind == .rest || route.kind == .wake
        guard route.kind == .none || resting,
              let folder = folder(project: entry.item.owner.project, chain: entry.item.owner.chain) ?? (resting ? route.folder : nil) else { return route }
        var directory: ObjCBool = false
        guard !FileManager.default.fileExists(atPath: folder, isDirectory: &directory) || !directory.boolValue else { return route }
        if resting {
            // Taken away, not a path of somewhere else: the folder it was in is still here.
            var parent: ObjCBool = false
            guard FileManager.default.fileExists(atPath: (folder as NSString).deletingLastPathComponent, isDirectory: &parent), parent.boolValue else { return route }
            route = ItemRoute(.none, name: route.name)
        }
        route.gone = true
        route.folder = nil
        route.why = "its folder \(folder) is no longer there"
        return route
    }

    private func routed(_ entry: RegistroState.Entry) -> ItemRoute {
        let owner = entry.item.owner
        let project = owner.project
        // Sent elsewhere by the person, when it did not arrive; given, to who has it.
        if let to = entry.redirect ?? (entry.closed?.reason == .given || entry.isOpen ? entry.givenTo.flatMap { $0 == "you" ? nil : $0 } : nil) {
            return reaching(conversation(of: to, project: project), key: to.contains("/") ? to : "\(project)/\(to)", name: GiveTarget.name(of: to), item: entry.item.id)
        }
        // A piece of work a role has: the person's words on it wake that role, whoever wrote it (J4).
        // theirs: server/src/services/issue-assignment-wakeup.ts#queueIssueAssignmentWakeup at dadbc495
        if let role = workRoles[entry.item.id] {
            return reaching(conversation(project: project, role: role), key: "\(project)/\(role)", name: role, item: entry.item.id)
        }
        if let to = entry.ownerGoneTo {
            guard to != "you" else { return ItemRoute(.none, name: project, why: "its agent is gone") }
            return reaching(conversation(of: to, project: project), key: "\(project)/\(to)", name: GiveTarget.name(of: to), item: entry.item.id)
        }
        if let own = owner.liveSession {
            return reaching(own, key: owner.role.map { "\(project)/\($0)" }, name: owner.role ?? project, item: entry.item.id)
        }
        if let role = owner.role {
            let route = reaching(conversation(project: project, role: role), key: "\(project)/\(role)", name: role, item: entry.item.id)
            guard route.kind == .none, teams.projects[project] == nil else { return route }
            return opened(project) ?? placed(route, entry)
        }
        if let director = teams.projects[project]?.director {
            return reaching(conversation(project: project, role: director), key: "\(project)/\(director)", name: director, item: entry.item.id)
        }
        // With no team, a conversation running in the project is its own, as «Give to…» offers it.
        if teams.projects[project] == nil, let open = opened(project) { return open }
        return placed(ItemRoute(.none, name: entry.item.author, why: "\(project) has no conversation"), entry)
    }

    /// The conversation running in a project's folder now, the latest started: the same that
    /// `targets` offers.
    func opened(_ project: String) -> ItemRoute? {
        guard let open = running.last(where: { ProjectName.of($0.cwd) == project }) else { return nil }
        return ItemRoute(.live, name: open.name ?? "conversation \(open.id.prefix(8))", session: open.id, folder: open.cwd)
    }

    /// Nobody to write to, with where one would start: «Start one» starts in the project's own
    /// folder, not in the last one used.
    private func placed(_ route: ItemRoute, _ entry: RegistroState.Entry) -> ItemRoute {
        var route = route
        route.folder = route.folder ?? folder(project: entry.item.owner.project, chain: entry.item.owner.chain)
        return route
    }

    /// Where a project is here: its team's folder, the one the person keeps in the list, or the
    /// one its item's conversation started in.
    func folder(project: String, chain: [String]) -> String? {
        if let folder = teams.projects[project]?.folder { return folder }
        if let kept = attached.first(where: { ProjectName.of($0) == project }) { return kept }
        return chain.reversed().lazy.compactMap { Self.folder(of: $0, claude: self.claude) }.first { ProjectName.of($0) == project }
    }

    /// Whether an item's words go to this role of its project.
    func answers(_ role: String, for entry: RegistroState.Entry) -> Bool {
        if let to = entry.ownerGoneTo { return AssignedWork.same(to, role, in: entry.item.owner.project) }
        return entry.item.owner.role.map { $0 == role } ?? (entry.item.owner.chain.isEmpty && teams.projects[entry.item.owner.project]?.director == role)
    }

    private func reaching(_ session: String?, key: String?, name: String, item: String) -> ItemRoute {
        let running = session.flatMap(live)
        let folder = running?.cwd ?? session.flatMap { Self.folder(of: $0, claude: claude) }
        // A role's conversation is said by the role, not by the name its terminal gave it (05/12, row 69:
        // «Write to prova-notte-dd…» for front-desk).
        if running != nil { return ItemRoute(.live, name: key.map { !$0.contains("#") } == true ? name : running?.name ?? name, session: session, folder: folder) }
        // A run of the role going: said running, its words kept for when it next starts.
        let busy = key.map(going.contains) == true
        func marked(_ route: ItemRoute) -> ItemRoute {
            var route = route
            route.running = busy ? true : nil
            return route
        }
        if awaited.contains(item) || chats.contains(item) || key.map(woken.contains) == true { return marked(ItemRoute(.wake, name: name, session: session, folder: folder)) }
        guard let session else { return ItemRoute(.none, name: name, why: "no conversation of \(name) is known here") }
        return marked(ItemRoute(.rest, name: name, session: session, folder: folder))
    }

    /// The conversation an item is filed from, when its writer did not say: the
    /// one Claude Code runs the command in, if it is of that project, and no other
    /// conversation answers for that role.
    public func filer(session: String?, project: String, role: String?) -> String? {
        guard let session, V1Validation.isSessionId(session),
              let cwd = live(session)?.cwd ?? Self.folder(of: session, claude: claude) else { return nil }
        let team = teams.projects[project]
        let inside = team?.folder.map { cwd == $0 || cwd.hasPrefix($0 + "/") } ?? false
        guard inside || ProjectName.of(cwd) == project else { return nil }
        guard let role else { return session }
        if role == team?.director, let own = team?.directorSession { return current(own) == session ? session : nil }
        guard let known = conversation(project: project, role: role), known != session else { return session }
        // The one known is over: the role writes from this one now.
        return live(known) == nil && live(session) != nil ? session : nil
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
                // One that takes no work is not offered it (T-C02).
                guard refused[key] == nil else { continue }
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

    /// Whether this is a role of the project's team, run or not: what is given to it is written
    /// given and waits for its first conversation, and ages as any other meanwhile (A-A06).
    func isTeamRole(_ target: String, project: String) -> Bool {
        guard let slash = target.lastIndex(of: "/"), !target.contains("#"), target[..<slash] == project,
              let team = teams.projects[project] else { return false }
        let role = String(target[target.index(after: slash)...])
        return team.director == role || team.roles?.contains(role) == true
    }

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
