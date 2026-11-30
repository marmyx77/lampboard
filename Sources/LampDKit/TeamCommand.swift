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

    // MARK: the brake

    /// The ledgers of the wakes, one per `project/role`, in `team-wakes.json`.
    public struct Ledgers {
        public let path: String
        public let lockPath: String
        public init(paths: LampDPaths) {
            path = paths.stateDirectory + "/team-wakes.json"
            lockPath = paths.stateDirectory + "/team-wakes.lock"
        }

        public func load() -> [String: WakeBrake.Ledger] {
            guard let data = FileManager.default.contents(atPath: path) else { return [:] }
            return (try? JSONDecoder().decode([String: WakeBrake.Ledger].self, from: data)) ?? [:]
        }

        /// Reads, changes and writes one ledger under the lock.
        public func update<T>(_ key: String, _ body: (inout WakeBrake.Ledger) -> T) throws -> T {
            try LampDPaths.makeDirectory(URL(fileURLWithPath: path).deletingLastPathComponent().path)
            return try FileLock.with(lockPath) {
                var all = load()
                var ledger = all[key] ?? WakeBrake.Ledger()
                let out = body(&ledger)
                all[key] = ledger
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys]
                try AtomicFile.write(try encoder.encode(all), to: path)
                return out
            }
        }
    }

    /// Who is woken: `--role`, or the project's director.
    enum Wakee { case role(String), refused(String) }

    static func wakee(project: String, role: String?, teams: TeamsConfig) -> Wakee {
        if let role { return .role(role) }
        guard let team = teams.projects[project] else { return .refused("\(project) has no team in teams.json: say --role") }
        guard team.mode == .org, let director = team.director else {
            return .refused("\(project) is a flat team: it has no director to wake (say --role)")
        }
        return .role(director)
    }

    /// The digest the next run would read: since the last run started.
    static func digest(_ state: RegistroState, project: String, ledger: WakeBrake.Ledger, now: Date, role: String? = nil) -> RegistroDigest.Digest {
        let since = ledger.running?.startedAt ?? ledger.runs.first?.startedAt
        return RegistroDigest.make(state, project: project, since: since, now: now, director: role)
    }

    public static func wake(paths: LampDPaths, project: String, role: String?, trigger: WakeBrake.Trigger?, now: Date) -> Output {
        let who: String
        switch wakee(project: project, role: role, teams: TeamsConfig.load(paths.teamsFile)) {
        case .role(let w): who = w
        case .refused(let why): return Output(text: why, code: 2)
        }
        // One that only checks wakes by the person's word, or a wake asked of it (D382): nothing else.
        if trigger != .message, RoleAssignDesk(paths: paths).checks("\(project)/\(who)") {
            return Output(text: "\(who) only checks: it is woken by the person (Run now), or by a wake asked of it, never by \(trigger?.rawValue ?? "a wake of its own")", code: 3)
        }
        let state = RegistroStore(paths: paths).state()
        // STOP, the project's stop, or a hold of the role's own: nothing new starts (D230).
        let stopped = !RoleGate(paths: paths).ask(project, who).goes
        do {
            let (verdict, d) = try Ledgers(paths: paths).update("\(project)/\(who)") { ledger -> (WakeBrake.Verdict, RegistroDigest.Digest) in
                let d = digest(state, project: project, ledger: ledger, now: now, role: who)
                let fresh = WakeBrake.newInput(state, project: project, since: ledger.runs.first?.finishedAt, wakee: who)
                let (after, verdict) = WakeBrake.request(ledger, trigger, .init(now: now, digest: d, newInput: fresh, stopped: stopped))
                ledger = after
                return (verdict, d)
            }
            guard verdict.runs else { return Output(text: verdict.line, code: 3) }
            return Output(text: ([verdict.line, "fingerprint \(d.fingerprint)"] + d.lines).joined(separator: "\n"), code: 0)
        } catch {
            return Output(text: "\(error)", code: 1)
        }
    }

    public static func done(paths: LampDPaths, project: String, role: String?, failed: Bool, progress: Bool?, now: Date) -> Output {
        let who: String
        switch wakee(project: project, role: role, teams: TeamsConfig.load(paths.teamsFile)) {
        case .role(let w): who = w
        case .refused(let why): return Output(text: why, code: 2)
        }
        let state = RegistroStore(paths: paths).state()
        do {
            let line = try Ledgers(paths: paths).update("\(project)/\(who)") { ledger -> String? in
                guard ledger.running != nil else { return nil }
                let left = digest(state, project: project, ledger: ledger, now: now, role: who)
                ledger = WakeBrake.finished(ledger, at: now, succeeded: !failed, progress: progress, fingerprint: left.fingerprint)
                return ledger.runs.first?.progress == true ? "ended, it moved something" : "ended, it moved nothing"
            }
            guard let line else { return Output(text: "no run of \(who) in \(project) is going", code: 1) }
            return Output(text: line, code: 0)
        } catch {
            return Output(text: "\(error)", code: 1)
        }
    }

    public static func log(paths: LampDPaths, project: String, role: String?) -> Output {
        let who: String
        switch wakee(project: project, role: role, teams: TeamsConfig.load(paths.teamsFile)) {
        case .role(let w): who = w
        case .refused(let why): return Output(text: why, code: 2)
        }
        let ledger = Ledgers(paths: paths).load()["\(project)/\(who)"] ?? WakeBrake.Ledger()
        let iso = ISO8601DateFormatter()
        var lines = ledger.skips.map { "\(iso.string(from: $0.at))  \($0.reason)  (\($0.wakes) wake\($0.wakes == 1 ? "" : "s"))" }
        if let run = ledger.running { lines.insert("running since \(iso.string(from: run.startedAt))", at: 0) }
        if lines.isEmpty { lines = ["nothing skipped"] }
        return Output(text: lines.joined(separator: "\n"), code: 0)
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
                try TeamDesk(paths: paths, folder: folder, now: { now }).commit(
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
                if only?.shape ?? true { entry.configDir = TeamAccount.folder(team.account, previous: old, paths: paths) }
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
            return Output(text: lines.joined(separator: "\n"), code: 0)
        } catch {
            return Output(text: "✗ teams.json not written: \(error)", code: 1)
        }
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
            var entry = previous ?? TeamsConfig.Team(mode: team.mode, director: team.director, account: team.account)
            let known = entry.roles ?? []
            let there = team.roles.map(\.slug)
            // In the team's order; one whose folder is gone stays until it is asked to leave.
            entry.roles = there.filter { known.contains($0) || joining.contains($0) } + known.filter { !there.contains($0) && !leaving.contains($0) }
            guard shape else { return entry }
            // A manager that is no role is nobody's word.
            let manager = team.director.flatMap { entry.roles?.contains($0) == true ? $0 : nil }
            if entry.director != manager || entry.mode != team.mode { entry.directorSession = nil }
            (entry.mode, entry.account) = (team.mode, team.account)
            if team.mode == .flat || manager != nil { entry.director = manager }
            return entry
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
    public static func live(paths: LampDPaths, now: Date, spend: TeamSpend = .shared) -> [TeamLive] {
        let teams = TeamsConfig.load(paths.teamsFile)
        let state = RegistroStore(paths: paths).state()
        let ledgers = Ledgers(paths: paths).load()
        let switches = RegistroSwitches(paths: paths)
        let tasks = TaskLedger(paths: paths).snapshot()
        return teams.projects.keys.sorted().compactMap { project in
            guard let folder = teams.projects[project]?.folder else { return nil }
            var live = TeamLive.make(folder: folder, check: TeamFolder.check(folder: folder), state: state, ledgers: ledgers,
                                     stopped: switches.stopped(project: project), now: now)
            // In the folder and not in teams.json, it is nobody's role.
            if let known = teams.projects[project]?.roles { live.roles.removeAll { !known.contains($0.slug) } }
            live.directorSession = teams.projects[project]?.directorSession
            live.roles = lives(live.roles, project: project, paths: paths)
            live.projectStopped = switches.projectStopped(project)
            live.filesLookedAt = TeamEdits.lookedAt(paths, project)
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
        case .rolesResume:
            return RoleCommand.resumeAll(paths: paths, project: action.project, environment: ProcessInfo.processInfo.environment, caller: .person)
        case .rolePause, .roleResume, .roleRetry, .roleEnd:
            // The Mac's gesture is the person's: its road is the Mac's alone (D232).
            let verbs: [TeamAction.Verb: String] = [.rolePause: "pause", .roleResume: "resume", .roleRetry: "retry", .roleEnd: "terminate"]
            return RoleCommand.life(verbs[action.verb]!, paths: paths, project: action.project, role: action.role, json: false,
                                    environment: ProcessInfo.processInfo.environment, caller: .person) ?? Output(text: "a role's action names its role", code: 2)
        }
    }

    /// «Run now» from the Mac: a wake left waiting in the role's ledger, as a
    /// message from the person; the round's waker takes it through the brake and
    /// the executor runs it, within the caps. Never a run marked here with no
    /// process behind it. Refused while STOP holds the project.
    public static func queueWake(paths: LampDPaths, project: String, role: String?, now: Date) -> Output {
        let who: String
        switch wakee(project: project, role: role, teams: TeamsConfig.load(paths.teamsFile)) {
        case .role(let w): who = w
        case .refused(let why): return Output(text: why, code: 2)
        }
        if RegistroSwitches(paths: paths).stopped(project: project) { return Output(text: "\(project) is stopped: nothing is woken", code: 3) }
        // A role kept still keeps its wake for when it goes on; one that is over takes none.
        var waits: String?
        switch RoleGate(paths: paths).ask(project, who) {
        case .go: break
        case .held(let holds): waits = RoleHold.sentence(holds)
        case .no(let why):
            guard RoleGate(paths: paths).mayWait(project, who) else { return Output(text: why, code: 3) }
            waits = why
        }
        do {
            try Ledgers(paths: paths).update("\(project)/\(who)") { ledger -> Void in
                ledger.pending.append(WakeBrake.Wake(.message, at: now))
            }
            return Output(text: waits.map { "a wake of \(who) waits until it goes on (\($0))" } ?? "a wake of \(who) waits for the next round", code: 0)
        } catch {
            return Output(text: "\(error)", code: 1)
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
