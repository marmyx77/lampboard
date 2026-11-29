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

    public static func check(folder: String) -> Output {
        let trimmed = folder.hasSuffix("/") && folder.count > 1 ? String(folder.dropLast()) : folder
        let (files, disk) = read(folder: trimmed)
        let name = URL(fileURLWithPath: trimmed).lastPathComponent
        let result = TeamFormat.check(files: files, folder: name)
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
        public init(files: [String: String], remove: [String] = [], directorSession: String? = nil) {
            self.files = files
            self.remove = remove
            self.directorSession = directorSession
        }

        enum CodingKeys: String, CodingKey { case files, remove, directorSession }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            files = try c.decode([String: String].self, forKey: .files)
            remove = try c.decodeIfPresent([String].self, forKey: .remove) ?? []
            directorSession = try c.decodeIfPresent(String.self, forKey: .directorSession)
        }
    }

    /// `lampd team apply`: a team made or changed from the Hub (§4.7). The new
    /// files are checked before anything is written; written, the folder is
    /// checked from the disk; then teams.json says the team as the Registro
    /// routes it, and each role that left passes its open items on — to the
    /// director in an org chart, to the person otherwise (`TeamDiff.heir`, P14).
    public static func apply(paths: LampDPaths, folder raw: String, change: Change?, now: Date) -> Output {
        let folder = raw.count > 1 && raw.hasSuffix("/") ? String(raw.dropLast()) : raw
        guard folder.hasPrefix("/"), !folder.split(separator: "/").contains("..") else {
            return Output(text: "\(raw) is not an absolute folder", code: 2)
        }
        let name = (folder as NSString).lastPathComponent
        // What was there, kept before it is written over; then what this wrote, as the person's.
        let history = RoleHistory(paths: paths)
        if change != nil { history.look(name, folder: folder, now: now) }
        let applied = TeamFolder.apply(folder: folder, files: change?.files, removing: change?.remove ?? [],
                                       keep: paths.stateDirectory + "/removed-roles", now: now)
        guard let team = applied.team else {
            let tail = change != nil && !applied.wrote ? "nothing written in \(folder)" : "\(applied.problems.count) problems in \(folder)"
            return Output(text: (applied.problems.map { "✗ \($0)" } + [tail]).joined(separator: "\n"), code: 1)
        }
        let project = name
        history.look(project, folder: folder, by: Caller.current() == .person ? CrewRevision.you : CrewRevision.agent, now: now)
        do {
            let previous = try updateTeams(paths) { config -> TeamsConfig.Team? in
                let old = config.projects[project]
                var entry = TeamsConfig.entry(team, folder: folder, previous: old)
                if let session = change?.directorSession, team.mode == .org { entry.directorSession = session }
                config.projects[project] = entry
                return old
            }
            let leaving = (previous?.roles ?? []).filter { team.role($0) == nil }
            let teams = TeamsConfig.load(paths.teamsFile)
            var lines = [TeamFolder.summary(team, project: project)]
            var events: [RegistroEvent] = []
            for role in leaving {
                if case .wrote(let wrote, let echo) = RegistroCommand.voce(["gone", "--owner", "\(project)/\(role)"], now: now, teams: teams) {
                    events += wrote
                    lines.append("passed on: \(echo)")
                }
            }
            if !events.isEmpty { try RegistroStore(paths: paths).append(events) }
            lines += Self.ended(leaving, project: project, paths: paths, now: now)
            lines += applied.notes.map { "· \($0)" }
            return Output(text: lines.joined(separator: "\n"), code: 0)
        } catch {
            return Output(text: "✗ teams.json not written: \(error)", code: 1)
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
    public static func files(folder: String) -> Output {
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
    public static func live(paths: LampDPaths, now: Date, spend: TeamSpend = .shared) -> [TeamLive] {
        let teams = TeamsConfig.load(paths.teamsFile)
        let state = RegistroStore(paths: paths).state()
        let ledgers = WakeDesk(paths: paths).ledgers()
        let switches = RegistroSwitches(paths: paths)
        let tasks = TaskLedger(paths: paths).snapshot()
        return teams.projects.keys.sorted().compactMap { project in
            guard let folder = teams.projects[project]?.folder else { return nil }
            var live = TeamLive.make(folder: folder, check: TeamFolder.check(folder: folder), state: state, ledgers: ledgers,
                                     stopped: switches.stopped(project: project), now: now)
            live.directorSession = teams.projects[project]?.directorSession
            live.projectStopped = switches.projectStopped(project)
            // What each role spent, where this machine can count it, and where it ran.
            if let team = teams.projects[project] {
                let measures = spend.measures(paths: paths, project: project, team: team, now: now)
                let sessions = TeamSpend.sessions(tasks, project: project)
                live.measuredSince = now.addingTimeInterval(-TeamSpend.span)
                live.roles = live.roles.map { role in
                    var role = role
                    role.measure = measures[role.slug]
                    role.weekTokens = role.measure.flatMap { $0.calls > 0 || $0.tokens > 0 ? $0.tokens : nil }
                    role.session = role.slug == team.director ? team.directorSession ?? sessions[role.slug] : sessions[role.slug]
                    return role
                }
                live.directorSession = live.directorSession ?? (team.director.flatMap { sessions[$0] })
            }
            return live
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
        }
    }

    /// `lampd stop --project p`: nothing new starts in `p`; the other projects go on.
    public static func stop(paths: LampDPaths, project: String, now: Date) -> Output {
        do { try RegistroSwitches(paths: paths).setStopped(project: project, true) } catch { return Output(text: "\(error)", code: 1) }
        return Output(text: "\(project) is stopped: nothing new starts there; a turn already running is not interrupted. lampd resume --project \(project) to go on.", code: 0)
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

    public static func liveJSON(paths: LampDPaths, now: Date) -> Output {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(TeamsWire(live(paths: paths, now: now))) else { return Output(text: "{}", code: 1) }
        return Output(text: String(decoding: data, as: UTF8.self), code: 0)
    }
}
