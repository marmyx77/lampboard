import Foundation
import LampBoardCore

/// `lampd team`: a team folder checked, and the brake on a director's wakes.
///
///   lampd team check <folder>               the folder's format; exit 1 with each problem
///   lampd team wake --project p [--trigger message|blocked|digest|timer] [--role r]
///                                           run, skip or hold, and why; exit 0 to run, 3 not to
///   lampd team done --project p [--role r] [--failed] [--progress|--no-progress]
///                                           the run that `wake` let go has ended
///   lampd team log --project p [--role r]   the skips and holds, newest first
///   lampd team apply --folder f [--files -] the team's files written (JSON on stdin), checked, and
///                                           registered in teams.json; a role that left passes its items on
///   lampd team roles --project p [on|off]   whether the team's roles start by themselves (the person's word, D404)
///   lampd team live                         every team in teams.json as it runs, as JSON
///   lampd team files --folder f             the folder's team files, as JSON
///
/// lampd launches nothing (D179): whatever wakes the director asks `team wake`
/// first, starts the director only on `run`, with the digest it prints, and says
/// `team done` when the director's turn ends.
public enum TeamCommand {

    public struct Output: Equatable {
        public var text: String
        public var code: Int32
        public init(text: String, code: Int32) {
            self.text = text
            self.code = code
        }
    }

    // MARK: check

    /// The folder's team files, read as `TeamFormat` wants them (`TeamFolder.read`):
    /// TEAM.md, the sidecar, and what sits under agents/, skills/ and projects/.
    /// The rest of the project is not the team's.
    public static func read(folder: String) -> (files: [String: String], problems: [TeamProblem]) {
        TeamFolder.read(folder: folder)
    }

    public static func check(folder: String, skills: Set<String> = CarriedSkills.slugs) -> Output {
        let trimmed = folder.hasSuffix("/") && folder.count > 1 ? String(folder.dropLast()) : folder
        let (files, disk) = read(folder: trimmed)
        let name = URL(fileURLWithPath: trimmed).lastPathComponent
        let result = TeamFormat.check(files: files, folder: name, skills: skills, audited: TeamFolder.skillBytes(folder: trimmed))
        let problems = disk + result.problems
        var lines = problems.map { "✗ \($0)" } + result.notes.map { "· \($0)" }
        if problems.isEmpty, let team = result.team {
            let chart = team.mode == .org ? "org chart, director \(team.director ?? "?")" : "flat"
            lines.insert("✓ \(team.name) (\(team.slug)): \(team.roles.count) role\(team.roles.count == 1 ? "" : "s"), \(chart), account \(team.account)", at: 0)
            for role in team.roles {
                let boss = role.reportsTo.map { " → \($0)" } ?? ""
                lines.append("  \(role.slug)\(boss): \(role.settings.agent.rawValue), wakes by \(role.settings.wake.rawValue), "
                             + "runs as \(role.settings.runs.rawValue), permissions \(role.settings.permissions.rawValue)"
                             + (role.settings.tokens.map { ", \($0) tokens a week" } ?? ""))
            }
            lines.append("  Checked and kept, not active yet: agent, wake, every, runs, permissions, tokens, host, account and budget. "
                         + "A role's clock is the person's (lampd work timer, or the role's Settings): wake and every here are what the team suggests. "
                         + "lampd wakes an org chart's director, and every role once the person says so (lampd team roles on --project <p>).")
            return Output(text: lines.joined(separator: "\n"), code: 0)
        }
        lines.append("\(problems.count) problem\(problems.count == 1 ? "" : "s") in \(trimmed)")
        return Output(text: lines.joined(separator: "\n"), code: 1)
    }
}

extension TeamCommand {

    /// What `apply --files -` reads on standard input: the team's files, and
    /// the roles whose folders leave.
    public struct Change: Codable, Equatable, Sendable {
        public var files: [String: String]
        public var remove: [String]
        /// A conversation of the person's made the manager (I21): no second one is born.
        public var directorSession: String?
        /// The files as they were read, for those that are changed: one that is another by
        /// now is not written over. One that is not in it was not there.
        public var base: [String: String]?
        /// The whole team as it was read (`lampd team files --token`).
        public var expect: String?
        public init(files: [String: String], remove: [String] = [], directorSession: String? = nil, base: [String: String]? = nil, expect: String? = nil) {
            self.files = files
            self.remove = remove
            self.directorSession = directorSession
            self.base = base
            self.expect = expect
        }

        enum CodingKeys: String, CodingKey, CaseIterable { case files, remove, directorSession, base, expect }
        private struct AnyKey: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        /// A field it does not know may narrow what is asked: without knowing it, nothing is done.
        public init(from decoder: Decoder) throws {
            let known = Set(CodingKeys.allCases.map(\.rawValue))
            if let odd = try decoder.container(keyedBy: AnyKey.self).allKeys.first(where: { !known.contains($0.stringValue) }) {
                throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "a team's change does not know \(odd.stringValue)"))
            }
            let c = try decoder.container(keyedBy: CodingKeys.self)
            files = try c.decode([String: String].self, forKey: .files)
            remove = try c.decodeIfPresent([String].self, forKey: .remove) ?? []
            directorSession = try c.decodeIfPresent(String.self, forKey: .directorSession)
            base = try c.decodeIfPresent([String: String].self, forKey: .base)
            expect = try c.decodeIfPresent(String.self, forKey: .expect)
        }
    }

    /// Where a change came from, as it is kept.
    public struct Author: Equatable, Sendable {
        public var by: String
        public var source: String
        public var restoredFrom: Int?
        public init(_ by: String = "person", source: String = "apply", restoredFrom: Int? = nil) {
            self.by = by
            self.source = source
            self.restoredFrom = restoredFrom
        }
    }

    /// `lampd team apply`: a team made or changed from the Hub (§4.7). The new
    /// files are checked before anything is written; written by the one door
    /// (`TeamDesk`), the folder is checked from the disk; then teams.json says the
    /// team as the Registro routes it, and each role that left passes its open items
    /// on — to the director in an org chart, to the person otherwise (`TeamDiff.heir`, P14).
    /// - Parameter only: what of the folder is registered; nil for all of it, as it stands.
    public static func apply(paths: LampDPaths, folder raw: String, change: Change?, author: Author = Author(), only: Registering? = nil, now: Date) -> Output {
        let folder = raw.count > 1 && raw.hasSuffix("/") ? String(raw.dropLast()) : raw
        guard folder.hasPrefix("/"), !folder.split(separator: "/").contains("..") else {
            return Output(text: "\(raw) is not an absolute folder", code: 2)
        }
        let project = (folder as NSString).lastPathComponent
        // A save left half written is mended before the team is read.
        if TeamsConfig.load(paths.teamsFile).projects[project]?.folder == folder { _ = try? TeamDesk(paths: paths, folder: folder, now: { now }).adopted() }
        // Before anything is written: what the caps are told of is what changed.
        let was = TeamFolder.check(folder: folder).team
        if let change {
            do {
                var desk = TeamDesk(paths: paths, folder: folder, now: { now })
                desk.skills = SkillStore(paths: paths).known()
                try desk.commit(
                    .init(write: change.files, retire: change.remove.filter { TeamFormat.isSlug($0) }, expect: change.expect, base: change.base),
                    by: author.by, source: author.source, restoredFrom: author.restoredFrom)
            } catch let refusal as TeamDesk.Refusal {
                let why = refusal.problems.isEmpty ? [refusal.description] : refusal.problems
                return Output(text: (why.map { "✗ \($0)" } + ["nothing written in \(folder)"]).joined(separator: "\n"), code: refusal.stale ? 3 : 1)
            } catch { return Output(text: "✗ \(error)\nnothing written in \(folder)", code: 1) }
        }
        let checked = TeamFolder.check(folder: folder)
        guard let team = checked.team else {
            return Output(text: (checked.problems.map { "✗ \($0)" } + ["\(checked.problems.count) problems in \(folder)"]).joined(separator: "\n"), code: 1)
        }
        do {
            let previous = try updateTeams(paths) { config -> TeamsConfig.Team? in
                let old = config.projects[project]
                var entry = only.map { $0.entry(team, previous: old) } ?? TeamsConfig.entry(team, folder: folder, previous: old)
                if only?.shape ?? true { entry = entry.on(configDir: TeamAccount.folder(team.account, previous: old, paths: paths)) }
                if let session = change?.directorSession, team.mode == .org { entry.directorSession = session }
                config.projects[project] = entry
                return old
            }
            let teams = TeamsConfig.load(paths.teamsFile)
            let leaving = (previous?.roles ?? []).filter { teams.projects[project]?.roles?.contains($0) != true }
            var lines = [TeamFolder.summary(team, project: project)]
            let strangers = team.roles.map(\.slug).filter { teams.projects[project]?.roles?.contains($0) != true }
            if !strangers.isEmpty { lines.append("· \(strangers.joined(separator: ", ")): in the folder, and not a role: nobody said yes to it") }
            var events: [RegistroEvent] = []
            for role in leaving {
                if case .wrote(let wrote, let echo) = RegistroCommand.voce(["gone", "--owner", "\(project)/\(role)"], now: now, teams: teams) {
                    events += wrote
                    lines.append("passed on: \(echo)")
                }
            }
            if !events.isEmpty { try RegistroStore(paths: paths).append(events) }
            // Looked at from here on: what is written by hand after this is told apart from it.
            _ = try? TeamDesk(paths: paths, folder: folder, now: { now }).adopted()
            lines += Self.ended(leaving, project: project, paths: paths, now: now)
            if change != nil, let was { lines += RoleCaps.follow(from: was, to: team, project: project, by: author.by, paths: paths) }
            lines += checked.notes.map { "· \($0.description)" }
            if let note = teams.projects[project].flatMap({ TeamAccount.note($0, paths: paths) }) { lines.append("· " + note) }
            // An apply turns nothing on or off (J7): the person's word for its roles stays, and is said.
            if let entry = teams.projects[project] { lines.append("· roles as they were, apply changes nothing of them: " + rolesState(paths, project: project, team: entry)) }
            if previous == nil, let goal = seedGoal(project: project, folder: folder, paths: paths, now: now) { lines.append(goal) }
            return Output(text: lines.joined(separator: "\n"), code: 0)
        } catch {
            return Output(text: "✗ teams.json not written: \(error)", code: 1)
        }
    }

    /// A project's first team brings its goal (J2, T-G05): the `- Goal:` line New project wrote in
    /// its CLAUDE.md becomes lampd's goal, which the Hub shows and every role reads, as upstream's
    /// onboarding seeds a company goal (O11). A goal lampd keeps already is the person's: left alone.
    /// The team of `project` put on the account `name`, in its file and in teams.json, as the
    /// person's own change (J7): its runs sign in from that account's folder from then on.
    static func account(paths: LampDPaths, project: String, name: String, now: Date) -> Output {
        guard let folder = TeamsConfig.load(paths.teamsFile).projects[project]?.folder else { return Output(text: "\(project) has no team in teams.json", code: 1) }
        let read = TeamFolder.read(folder: folder).files
        guard let team = TeamFormat.check(files: read, folder: project).team else { return Output(text: "\(project)'s team files could not be read", code: 1) }
        var draft = TeamDraft(team, files: read)
        draft.account = name
        return apply(paths: paths, folder: folder, change: .init(files: draft.files(slug: project), base: read), now: now)
    }

    static func seedGoal(project: String, folder: String, paths: LampDPaths, now: Date) -> String? {
        let store = GoalStore(paths: paths)
        guard let goals = store.load(), goals[project] == nil,
              let data = FileManager.default.contents(atPath: folder + "/CLAUDE.md"), data.count < 256 * 1024,
              let text = ProjectPage.charter(claudeMD: String(decoding: data, as: UTF8.self)).goal else { return nil }
        guard case .goal(let goal)? = try? store.edit(project, ProjectGoal.Edit(text: text), roles: nil, now: now) else { return nil }
        return "goal: \(goal.line) (from CLAUDE.md)"
    }

    /// What of a team's folder is registered: what was asked, and nothing else that is there.
    public struct Registering: Equatable, Sendable {
        public var joining: Set<String> = []
        public var leaving: Set<String> = []
        /// The team's own: its shape, its manager, its account.
        public var shape = false
        public init(joining: Set<String> = [], leaving: Set<String> = [], shape: Bool = false) {
            self.joining = joining
            self.leaving = leaving
            self.shape = shape
        }

        /// What an edit of the files does to who is in the team. A role comes back when it
        /// was one by the person's word: hired, or in the team by Change team.
        static func of(_ edit: TeamDesk.Edit, _ desk: TeamDesk) -> Registering {
            func roles(_ paths: [String]) -> Set<String> {
                Set(paths.compactMap { path in
                    let parts = path.components(separatedBy: "/")
                    return parts.count == 3 && parts[0] == "agents" && parts[2] == RoleBundle.entry ? parts[1] : nil
                })
            }
            let written = Array(edit.write.keys) + Array(edit.copy.keys)
            return Registering(joining: roles(written).filter(desk.wasRole), leaving: roles(edit.delete),
                               shape: written.contains { [TeamFormat.entry, TeamFormat.sidecar].contains($0) })
        }

        func entry(_ team: TeamPackage, previous: TeamsConfig.Team?) -> TeamsConfig.Team {
            TeamsConfig.registered(team, previous: previous, joining: joining, leaving: leaving, shape: shape)
        }
    }

    /// The roles that left are ended: their runs stopped, and said while one is not.
    static func ended(_ roles: [String], project: String, paths: LampDPaths, now: Date) -> [String] {
        guard !roles.isEmpty, let runs = SystemdRoleRuns(paths: paths, environment: ProcessInfo.processInfo.environment) else { return [] }
        let keeper = RoleKeeper(paths: paths, runs: runs, now: { now })
        return roles.compactMap { role in
            do {
                guard let left = try keeper.end(project: project, role: role) else { return nil }
                return left.state == .terminated ? "\(role) ended" : "\(role) is ending: \(left.operation?.pendingReason ?? left.state.rawValue)"
            } catch { return "\(role) could not be ended: \(error)" }
        }
    }

    /// `lampd team files --folder f`: the team's files, as JSON, for the Mac's
    /// «Change team…» to start from the team as it is.
    /// - Parameter token: with what they are, for `apply` to find them the same.
    public static func files(paths: LampDPaths? = nil, folder: String, token: Bool = false) -> Output {
        if token, let paths {
            do {
                let (found, token) = try TeamDesk(paths: paths, folder: folder).read()
                struct Wire: Encodable { let token: String, files: [String: String] }
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                return Output(text: String(decoding: try encoder.encode(Wire(token: token, files: found.compactMapValues(\.text))), as: UTF8.self), code: 0)
            } catch { return Output(text: "\(error)", code: 1) }
        }
        let (files, problems) = TeamFolder.read(folder: folder)
        guard problems.isEmpty || !files.isEmpty else { return Output(text: problems.map(\.description).joined(separator: "\n"), code: 1) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(files) else { return Output(text: "{}", code: 1) }
        return Output(text: String(decoding: data, as: UTF8.self), code: 0)
    }

    /// Reads, changes and writes teams.json under its lock.
    static func updateTeams<T>(_ paths: LampDPaths, _ body: (inout TeamsConfig) -> T) throws -> T {
        try LampDPaths.makeDirectory(paths.configDirectory)
        return try FileLock.with(paths.teamsFile + ".lock") {
            var config = TeamsConfig.load(paths.teamsFile)
            let out = body(&config)
            try AtomicFile.write(try config.encoded(), to: paths.teamsFile)
            return out
        }
    }

    /// Every team of teams.json with a folder, as it runs now (`TeamLive`).
    public static func live(paths: LampDPaths, now: Date) -> [TeamLive] {
        let teams = TeamsConfig.load(paths.teamsFile)
        let state = RegistroStore(paths: paths).state()
        let ledgers = WakeDesk(paths: paths).ledgers()
        let switches = RegistroSwitches(paths: paths)
        let tasks = TaskLedger(paths: paths).snapshot()
        return teams.projects.keys.sorted().compactMap { project in
            guard let folder = teams.projects[project]?.folder else { return nil }
            var live = TeamLive.make(folder: folder, check: TeamFolder.check(folder: folder), state: state, ledgers: ledgers,
                                     work: RecoveryDesk(paths: paths).facts(project: project, team: teams.projects[project], state: state, stopped: switches.stopped(project: project), now: now), now: now)
            // In the folder and not in teams.json, it is nobody's role.
            if let known = teams.projects[project]?.roles { live.roles.removeAll { !known.contains($0.slug) } }
            live.directorSession = teams.projects[project]?.directorSession
            // Whom «Talk to …» opens the chat with: the one `lampd team chat` opens it with (J4).
            live.primary = teams.projects[project]?.primaryRole
            live.roles = lives(live.roles, project: project, paths: paths)
            live.projectStopped = switches.projectStopped(project)
            // What starts its roles, as lampd runs them: the column reads it, never a guess (J3).
            live.startsByItself = CrewRead.startsByItself(paths, project)
            live.filesLookedAt = TeamEdits.lookedAt(paths, project)
            // What each role spent, where this machine can count it, and where it ran.
            if let team = teams.projects[project] {
                let measures = TeamSpend.measures(paths: paths, project: project, now: now)
                let sessions = TeamSpend.sessions(tasks, project: project)
                let troubles = RecoveryDesk(paths: paths).troubles(project: project)
                live.measuredSince = TeamSpend.range(now: now).from
                live.roles = live.roles.map { role in
                    var role = role
                    // What its runs start on: teams.json's adapter over the file's agent (T-L29).
                    if let adapter = team.adapter { role.agent = adapter.rawValue }
                    role.measure = measures[role.slug]
                    role.trouble = troubles[role.slug]
                    role.weekTokens = role.measure.flatMap { $0.calls > 0 || $0.tokens > 0 ? $0.tokens : nil }
                    role.session = role.slug == team.director ? team.directorSession ?? sessions[role.slug] : sessions[role.slug]
                    // What wakes it is lampd's clock, not the file's (G4): what is shown is what rings.
                    role.how = ([clockWords(paths, .init(project: project, role: role.slug))] + role.how.components(separatedBy: " · ").dropFirst()).joined(separator: " · ")
                    return role
                }
                live.directorSession = live.directorSession ?? (team.director.flatMap { sessions[$0] })
            }
            return live
        }
    }

    /// The roles with their lives: what each is doing of it, and what may be done with it.
    static func lives(_ roles: [TeamLive.Role], project: String, paths: LampDPaths) -> [TeamLive.Role] {
        let members = RoleMembers.live(project, paths: paths)
        let gate = RoleGate(paths: paths)
        let switches = gate.switches(project)
        let kept = Store.exists(paths) ? (try? EngineRoleStore(Store.open(paths)).all())?.filter { $0.project == project } ?? [] : []
        return roles.map { role in
            var out = role
            let standing = kept.first { $0.role == role.slug } ?? .legacy("\(project)/\(role.slug)", at: Date())
            let holds = standing.holds(with: switches), answer = gate.ask(project, role.slug)
            out.life = standing.state.rawValue
            out.badge = RoleBadge.of(standing.state, holds: holds, error: standing.error, waiting: standing.operation?.pendingReason)
            out.actions = RoleRoster.actions(state: standing.state, holds: holds, error: standing.error, gate: answer.goes ? nil : answer.words)
            out.warning = RoleEligibility.of(role.slug, among: members).health.warning
            return out
        }
    }

    /// A team action from the Mac (the project page): as `lampd stop|resume
    /// --project p` and `lampd team wake --project p --role r` do.
    public static func act(paths: LampDPaths, _ action: TeamAction, now: Date) -> Output {
        if let problem = action.problem { return Output(text: problem, code: 2) }
        switch action.verb {
        case .stop: return stop(paths: paths, project: action.project, now: now)
        case .resume: return resume(paths: paths, project: action.project, now: now)
        case .wake: return queueWake(paths: paths, project: action.project, role: action.role, now: now)
        case .forget: return forget(paths: paths, project: action.project, now: now, folder: action.folder)
        case .rolesResume:
            return RoleCommand.resumeAll(paths: paths, project: action.project, environment: ProcessInfo.processInfo.environment, caller: .person)
        case .rolePause, .roleResume, .roleRetry, .roleEnd:
            // The Mac's road is the person's while no agent is above it (D232): read where it runs, as the caps' are.
            let verbs: [TeamAction.Verb: String] = [.rolePause: "pause", .roleResume: "resume", .roleRetry: "retry", .roleEnd: "terminate"]
            return RoleCommand.life(verbs[action.verb]!, paths: paths, project: action.project, role: action.role, json: false,
                                    environment: ProcessInfo.processInfo.environment, caller: .current()) ?? Output(text: "a role's action names its role", code: 2)
        }
    }

    /// `lampd stop --project p`: nothing new starts in `p`; the other projects go on.
    public static func stop(paths: LampDPaths, project: String, now: Date) -> Output {
        do { try RegistroSwitches(paths: paths).setStopped(project: project, true) } catch { return Output(text: "\(error)", code: 1) }
        return Output(text: "\(project) is stopped: nothing new starts there; a turn already running is not interrupted. lampd resume --project \(project) to go on.", code: 0)
    }

    /// The project removed from the person's projects, from the Mac (real use, 4 December 2026: it took three gestures
    /// and left the stopped team and its cards): its team stopped and forgotten in teams.json, its open items closed as
    /// put away by the person, and it leaves this machine's list. Its folder and what is in it stay.
    ///
    /// Remove means LampBoard forgets the project (the person's decision, 5 December 2026, rows 74–75): its sessions on this machine stop
    /// too — the ones the app named for the folder, and any Claude Code in tmux working there: one held on Claude Code's trust
    /// question, one running from its folder in the Trash — or they bring it back to the Mac's column. A shell in the folder is
    /// the person's and stays.
    /// - Parameter folder: the project's folder as the Mac names it (item 93): a project with no team is known here by
    ///   no other, and what runs in it, below it or in its copy in the Trash would stay.
    public static func forget(paths: LampDPaths, project: String, now: Date, folder named: String? = nil) -> Output {
        forget(paths: paths, project: project, now: now, folder: named, tmux: .live)
    }

    static func forget(paths: LampDPaths, project: String, now: Date, tmux: ProjectTmux) -> Output {
        forget(paths: paths, project: project, now: now, folder: nil, tmux: tmux)
    }

    static func forget(paths: LampDPaths, project: String, now: Date, folder named: String?, tmux: ProjectTmux) -> Output {
        do {
            try RegistroSwitches(paths: paths).setStopped(project: project, true)
            let folder = try updateTeams(paths) { $0.projects.removeValue(forKey: project)?.folder }
            let store = RegistroStore(paths: paths)
            let open = store.state().all.filter { ($0.isOpen || $0.isPending) && $0.item.owner.project == project }
            // The person's word, from the app: «cleared by you», never «from the command line» (item 59).
            try store.append(open.map { RegistroEvent(at: now, .closed(item: $0.item.id, reason: .archived, by: "you, removing \(project)")) })
            // Its routines go too (item 106), put away rather than deleted, so their history stays.
            let routines = putAwayRoutines(paths: paths, project: project, now: now)
            let projects = ProjectsStore(paths: paths)
            let named = named.map { PathNormalizer.normalize($0) }
            var places = [folder, named].compactMap { $0 }.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            for kept in projects.list() where kept.path == folder || (kept.path as NSString).lastPathComponent == project {
                _ = try projects.detach(kept.path)
                if !places.contains(kept.path) { places.append(kept.path) }
            }
            // Its sessions in tmux go with it (item 58): nothing of it stays alive, asking. The ones the app named first,
            // then any Claude Code left working there, in the Trash too (rows 74–75): its team's folder when it has one,
            // as another folder of the same name is another project's.
            var closed = places.flatMap { tmux.close(folder: $0) }
            let roots = folder != nil || named != nil ? [folder, named].compactMap { $0 } : places
            for name in stopSessions(folders: Array(Set(roots)).sorted(), paths: paths, tmux: tmux.run) where !closed.contains(name) {
                closed.append(name)
            }
            let sessions = closed.isEmpty ? "" : ", \(closed.count) session\(closed.count == 1 ? "" : "s") closed"
            let put = routines == 0 ? "" : ", \(routines) routine\(routines == 1 ? "" : "s") put away"
            return Output(text: "\(project) removed: its team stopped and forgotten, \(open.count) open item\(open.count == 1 ? "" : "s") closed\(sessions)\(put); its folder stays", code: 0)
        } catch {
            return Output(text: "\(error)", code: 1)
        }
    }

    /// A forgotten project's routines put away (item 106): out of Routines on every device, their runs kept.
    /// A machine whose store was never made has none.
    static func putAwayRoutines(paths: LampDPaths, project: String, now: Date) -> Int {
        guard Store.exists(paths), let desk = try? RoutineDesk(paths: paths, now: { now }),
              let mine = try? desk.list(project: project) else { return 0 }
        return mine.filter { $0.state != .archived }.filter { (try? desk.move($0.id, .archive, by: "you, removing \(project)")) != nil }.count
    }

    /// The project's sessions on this machine stopped through tmux (`ProjectSessions.stop`): in its folders, and in their
    /// copies in the Trash. tmux not here, or no server: nothing to stop.
    static func stopSessions(folders: [String], paths: LampDPaths, tmux: @escaping ([String]) -> String?) -> [String] {
        let trashes = ProjectSessions.trashes(home: paths.home)
        let everywhere = folders + folders.flatMap { ProjectSessions.trashedCopies(of: $0, trashes: trashes) }
        return ProjectSessions.stop(folders: everywhere, tmux: tmux)
    }

    /// `lampd resume --project p`: its passed deadlines get a new one first, then its STOP goes.
    public static func resume(paths: LampDPaths, project: String, now: Date) -> Output {
        let store = RegistroStore(paths: paths)
        do {
            let state = store.state()
            let back = RegistroDeadline.afterStop(state, resumedAt: now).filter { state[$0.key]?.item.owner.project == project }
            try store.append(back.sorted { $0.key < $1.key }.map { RegistroEvent(at: now, .rescheduled(item: $0.key, deadline: $0.value)) })
            try RegistroSwitches(paths: paths).setStopped(project: project, false)
            return Output(text: "\(project) resumed: \(back.count) passed deadline\(back.count == 1 ? "" : "s") back with a new one", code: 0)
        } catch {
            return Output(text: "\(error)", code: 1)
        }
    }

    /// «every 15 min», «no clock», «clock kept: roles do not start»: the role's clock as lampd runs it.
    static func clockWords(_ paths: LampDPaths, _ scope: WakeDesk.Scope) -> String {
        guard Store.exists(paths), let store = try? Store.open(paths),
              let (timer, runs) = (try? store.read { tx in try tx.roleTimer(scope).map { ($0, try tx.runsByItself(paths, scope)) } }) ?? nil,
              timer.policy.enabled, timer.policy.every > 0 else { return "no clock" }
        let every = CrewClock.every(max(1, timer.policy.every / 60))
        return runs ? every : "\(every), kept: its team's roles do not start"
    }

    public static func liveJSON(paths: LampDPaths, now: Date) -> Output {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(TeamsWire(live(paths: paths, now: now))) else { return Output(text: "{}", code: 1) }
        return Output(text: String(decoding: data, as: UTF8.self), code: 0)
    }
}
