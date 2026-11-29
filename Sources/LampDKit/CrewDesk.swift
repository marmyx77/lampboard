import Foundation
import LampBoardCore

/// What a team page of the Hub asks of this machine, answered (D290): the reads
/// by `CrewRead`, the acts by the engine's own verbs. Every act is the person's:
/// asked from an agent's shell or inside a run (`Caller`) it is refused, whatever
/// the line says of itself.
public struct CrewDesk {
    public let paths: LampDPaths
    let environment: [String: String]
    /// Who runs this process, read where it runs.
    var caller: Caller
    var now: () -> Date
    static let by = "mac"

    public init(paths: LampDPaths, environment: [String: String] = ProcessInfo.processInfo.environment, caller: Caller? = nil, now: @escaping () -> Date = Date.init) {
        self.paths = paths
        self.environment = environment
        self.caller = caller ?? .current(environment: environment)
        self.now = now
    }

    public func answer(_ ask: CrewAsk) -> CrewAnswer {
        if let problem = ask.problem { return no(ask, problem) }
        if ask.verb.isRead { return read(ask) }
        if let why = PersonOnly.refusal(caller, to: "\(ask.verb.rawValue.replacingOccurrences(of: "_", with: " ")) here") { return no(ask, why) }
        return act(ask)
    }

    func no(_ ask: CrewAsk, _ why: String) -> CrewAnswer { CrewAnswer(id: ask.id, ok: false, words: why) }
    func yes(_ ask: CrewAsk, _ words: String? = nil) -> CrewAnswer { CrewAnswer(id: ask.id, ok: true, words: words) }
    private func said(_ ask: CrewAsk, _ output: TeamCommand.Output, fine: Set<Int32> = [0, 3]) -> CrewAnswer {
        CrewAnswer(id: ask.id, ok: fine.contains(output.code), words: output.text)
    }

    // MARK: read

    private func read(_ ask: CrewAsk) -> CrewAnswer {
        var out = yes(ask)
        let read = CrewRead(paths: paths, now: now())
        switch ask.verb {
        case .team:
            guard let team = read.team(ask.project) else { return no(ask, "\(ask.project) has no team on this machine") }
            out.team = team
        case .role:
            guard let page = read.page(ask.project, ask.role ?? "") else { return no(ask, "\(ask.role ?? "") is not a role of \(ask.project)") }
            out.role = page
        case .log:
            guard let query = ask.log else { return no(ask, "which log") }
            guard mine(run: query.run, ask) else { return no(ask, "\(query.run) is not a run of \(ask.project)") }
            switch RunLogReader(paths: paths).page(query, now: now()) {
            case .success(let page): out.log = page
            case .failure(let failure): return no(ask, failure.message)
            }
        case .files, .file:
            guard let folder = TeamsConfig.load(paths.teamsFile).projects[ask.project]?.folder, let files = RoleFiles(folder: folder, role: ask.role ?? ""),
                  FileManager.default.fileExists(atPath: files.root) else { return no(ask, "\(ask.role ?? "") is not a role of \(ask.project)") }
            do {
                if ask.verb == .files { out.files = try files.list(); return out }
                let data = try files.read(ask.path ?? "")
                guard let text = String(data: data, encoding: .utf8), !data.contains(0) else { return no(ask, "\(ask.path ?? "") is not text") }
                out.text = text
            } catch let refusal as RoleFiles.Refusal { return no(ask, refusal.description) } catch { return no(ask, "\(error)") }
        case .history:
            guard let folder = TeamsConfig.load(paths.teamsFile).projects[ask.project]?.folder else { return no(ask, "\(ask.project) has no team on this machine") }
            let kept = RoleHistory(paths: paths)
            kept.look(ask.project, folder: folder, now: now())
            out.history = kept.read(ask.project, ask.role ?? "")
        default: return no(ask, "not read")
        }
        return out
    }

    /// A run is asked of the project it belongs to, and of no other.
    private func mine(run: String, _ ask: CrewAsk) -> Bool {
        guard Store.exists(paths), let row = (try? Store.open(paths).read { try $0.get(Engine.Run.self, run) }) ?? nil else { return false }
        return row.project == ask.project && (ask.role == nil || row.role == ask.role)
    }

    private func mine(task: String, _ ask: CrewAsk) -> Bool {
        guard Store.exists(paths), let row = (try? Store.open(paths).read { try $0.get(Engine.Execution.self, task) }) ?? nil else { return false }
        return row.project == ask.project && (ask.role == nil || row.role == ask.role)
    }

    // MARK: act

    private func act(_ ask: CrewAsk) -> CrewAnswer {
        switch ask.verb {
        case .pause, .resume, .terminate, .retry: return life(ask)
        case .stop, .again, .takeOut, .putBack: return run(ask)
        case .quiet: return quiet(ask)
        case .discard: return discard(ask)
        case .wake: return wake(ask, text: nil)
        case .give: return wake(ask, text: ask.text)
        case .may:
            return said(ask, RoleMay.set(paths: paths, project: ask.project, role: ask.role ?? "", proposes: ask.on == true, caller: caller), fine: [0])
        case .test, .draft: return test(ask)
        case .write: return files(ask, .write(ask.path ?? "", Data((ask.text ?? "").utf8)))
        case .remove: return files(ask, .remove(ask.path ?? ""))
        case .save: return save(ask)
        case .add: return add(ask)
        case .keep:
            do { try RoleHistory(paths: paths).keep(ask.project, ask.role ?? ""); return yes(ask) } catch { return no(ask, "\(error)") }
        case .team, .role, .log, .files, .file, .history: return no(ask, "not done")
        }
    }

    private func life(_ ask: CrewAsk) -> CrewAnswer {
        guard let output = RoleCommand.life(ask.verb.rawValue, paths: paths, project: ask.project, role: ask.role, json: false, environment: environment) else {
            return no(ask, "\(ask.verb.rawValue) names a role")
        }
        // 3 is asked and not finished yet: the page shows it stopping.
        return said(ask, output)
    }

    private func executor() -> TaskExecutor? { TaskExecutor.live(paths: paths, config: LampDConfig.load(paths.configFile).config, environment: environment) }

    private func run(_ ask: CrewAsk) -> CrewAnswer {
        let task = ask.task ?? ""
        guard mine(task: task, ask) else { return no(ask, "\(task) is not a task of \(ask.project)") }
        guard let executor = executor() else { return no(ask, "no systemd-run on this machine: nothing is run from here") }
        if ask.verb == .again || ask.verb == .putBack {
            let outcome = executor.resume(id: task, now: now())
            return CrewAnswer(id: ask.id, ok: outcome.exitCode == 0 || outcome.exitCode == 3, words: outcome.line)
        }
        let last: RunState? = (try? Store.open(paths).read { tx in try tx.openRuns(of: task).last?.state }) ?? nil
        if ask.verb == .takeOut, last != .queued, last != .scheduled { return no(ask, "it is not in line any more") }
        let stopped = executor.stop(id: task, .requested(by: .user, id: Self.by, reason: ask.verb == .takeOut ? "Taken out of line" : "Stop", at: now()))
        return CrewAnswer(id: ask.id, ok: stopped.exitCode == 0 || stopped.exitCode == 3, words: stopped.line)
    }

    private func quiet(_ ask: CrewAsk) -> CrewAnswer {
        guard let run = ask.run, mine(run: run, ask) else { return no(ask, "not a run of \(ask.project)") }
        let said = ask.minutes.map { RunQuiet(run: run, decision: .goOn, until: now().addingTimeInterval(Double($0) * 60)) } ?? RunQuiet(run: run, decision: .dismissed)
        if let failure = RunBoard(paths: paths).decide(said, by: Self.by, now: now()) { return no(ask, failure.message) }
        return yes(ask)
    }

    /// A message nobody has read yet, taken back by who wrote it.
    private func discard(_ ask: CrewAsk) -> CrewAnswer {
        do {
            var why: String?
            try TaskLedger(paths: paths).transact(now: now()) { tx in
                guard let wake = try tx.get(Engine.Wake.self, ask.wake ?? ""), wake.project == ask.project, wake.role == ask.role else { why = "no such message"; return }
                guard wake.actorKind == "person" else { why = "only who wrote it takes it back"; return }
                guard WakeDesk.waiting.contains(wake.state) else { why = "a run has it already"; return }
                try WakeDesk.cancel(tx, wake, "the person took it back")
            }
            return why.map { no(ask, $0) } ?? yes(ask, "Message discarded")
        } catch { return no(ask, "\(error)") }
    }

    private func wake(_ ask: CrewAsk, text: String?) -> CrewAnswer {
        let scope = WakeDesk.Scope(project: ask.project, role: ask.role ?? "")
        guard TeamsConfig.load(paths.teamsFile).projects[ask.project]?.roles?.contains(scope.role) == true || WakeDesk.isDirector(paths, scope) else {
            return no(ask, "\(scope.role) is not a role of \(ask.project)")
        }
        // Nothing here would ever pick it up: no word is kept for nobody.
        guard TeamCommand.executorRuns(paths, scope) else { return no(ask, "lampd wakes \(scope.role) on its own trigger only") }
        return said(ask, TeamCommand.queueWake(paths: paths, project: ask.project, role: ask.role, text: text, now: now()))
    }

    private func test(_ ask: CrewAsk) -> CrewAnswer {
        if RegistroSwitches(paths: paths).stopped(project: ask.project) { return no(ask, "\(ask.project) is stopped: nothing is started") }
        let config: ProbeConfig
        if ask.verb == .test {
            switch RoleCommand.config(paths: paths, project: ask.project, role: ask.role) {
            case .failure(let error): return no(ask, "\(error)")
            case .success(let found): config = found.config
            }
        } else {
            guard let team = TeamsConfig.load(paths.teamsFile).projects[ask.project], let folder = team.folder else { return no(ask, "\(ask.project) has no team on this machine") }
            var draft = ProbeConfig(agent: AgentChoice(RoleSettings.Agent(rawValue: ask.agent ?? "") ?? .claude), folder: folder, maxTurns: team.maxTurns)
            if let configDir = team.configDir { draft.environment["CLAUDE_CONFIG_DIR"] = configDir }
            draft.command = team.command
            config = draft
        }
        let surroundings = RunSurroundings.live(paths: paths, environment: environment)
        let probe = RoleProbe(process: LiveTaskProcess(), trusted: surroundings.environment)
        var result = probe.test(config)
        result.checks += surroundings.unsure.map { EnvironmentCheck("run_environment_unsure", .warn, $0) }
        var out = CrewAnswer(id: ask.id, ok: true)
        out.test = result
        return out
    }

    private func files(_ ask: CrewAsk, _ what: RoleCommand.FileAsk) -> CrewAnswer {
        // The words the page read: somebody's since are not written over (T-I02).
        if case .write(let path, _) = what, let change = ask.change,
           let folder = TeamsConfig.load(paths.teamsFile).projects[ask.project]?.folder, let files = RoleFiles(folder: folder, role: ask.role ?? "") {
            let found = (try? files.read(path)).map { String(decoding: $0, as: UTF8.self) }
            if found != change.was[path] {
                var out = no(ask, "Changed while you were editing")
                out.now = found.map { [path: $0] } ?? [:]
                return out
            }
        }
        return said(ask, RoleCommand.files(paths: paths, project: ask.project, role: ask.role ?? "", ask: what, caller: caller).output, fine: [0])
    }

    // MARK: the team's files

    private func save(_ ask: CrewAsk) -> CrewAnswer {
        guard let change = ask.change, let folder = TeamsConfig.load(paths.teamsFile).projects[ask.project]?.folder else { return no(ask, "\(ask.project) has no team on this machine") }
        do {
            try LampDPaths.makeDirectory(paths.stateDirectory)
            return try FileLock.with(paths.stateDirectory + "/team-save.lock") {
                let found = TeamFolder.read(folder: folder).files
                let stale = change.stale(now: found)
                guard stale.isEmpty else {
                    var out = no(ask, "Changed while you were editing: " + stale.joined(separator: ", "))
                    out.now = found.filter { stale.contains($0.key) }
                    return out
                }
                let leaving = change.removing ?? []
                let kept = found.filter { file in !leaving.contains { file.key.hasPrefix("agents/\($0)/") } }
                let files = kept.merging(change.changed) { _, new in new }
                if let why = RoleGate.applyRefusal(paths: paths, folder: folder, files: files, caller: caller) { return no(ask, why) }
                let output = TeamCommand.apply(paths: paths, folder: folder, change: .init(files: files, remove: leaving), now: now())
                return said(ask, output, fine: [0])
            }
        } catch { return no(ask, "\(error)") }
    }

    /// Written as a change is, and then begun: prepared, and tested before it works.
    private func add(_ ask: CrewAsk) -> CrewAnswer {
        let role = ask.role ?? ""
        if TeamsConfig.load(paths.teamsFile).projects[ask.project]?.roles?.contains(role) == true { return no(ask, "\(role) is already in the team") }
        let written = save(ask)
        guard written.ok else { return written }
        guard TeamsConfig.load(paths.teamsFile).projects[ask.project]?.roles?.contains(role) == true else { return no(ask, "\(role) was not written into the team") }
        do {
            _ = try RoleKeeper(paths: paths, runs: SystemdRoleRuns(paths: paths, environment: environment) ?? NoRoleRuns()).hire(project: ask.project, role: role)
        } catch { return no(ask, "\(role) is written; it could not be begun: \(error)") }
        // The person's hand is the yes to its test.
        _ = RoleCommand.life("retry", paths: paths, project: ask.project, role: role, json: false, environment: environment)
        return yes(ask, written.words)
    }
}
