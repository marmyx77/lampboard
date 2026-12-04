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
                out.token = try token(ask, folder)
            } catch let refusal as RoleFiles.Refusal { return no(ask, refusal.description) } catch { return no(ask, "\(error)") }
        case .history:
            guard let desk = TeamDesk(paths: paths, project: ask.project) else { return no(ask, "\(ask.project) has no team on this machine") }
            do { out.history = try history(desk, ask.role ?? "", before: ask.seq) } catch { return no(ask, "\(error)") }
        case .setup: out.setup = WorkspaceCommand.setup(ask.project, paths: paths)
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

    /// The file as it stands, by the token a save of it must name.
    private func token(_ ask: CrewAsk, _ folder: String) throws -> String? {
        let path = "agents/\(ask.role ?? "")/\(ask.path ?? "")"
        return try TeamDesk(paths: paths, folder: folder).disk()[path].map { TeamDesk.fileToken($0, path, try RoleProof.machineKey(paths)) }
    }

    static let historyShown = 30
    static let diffLines = 60

    private func history(_ desk: TeamDesk, _ role: String, before: Int?) throws -> [CrewRevision] {
        // The team's own file says its roles' settings: a change of it is every role's that it names.
        let (saves, _) = try desk.history(before: before, limit: 100)
        let open = RegistroStore(paths: paths).state()
        var out: [CrewRevision] = []
        for save in saves where out.count < Self.historyShown {
            let files = try desk.save(save.seq).files
            let mine = files.filter { $0.path.hasPrefix("agents/\(role)/") }
            let changes = save.changes.filter { $0.role == role }
            guard !mine.isEmpty || !changes.isEmpty else { continue }
            var lines: [String] = []
            for file in files where mine.contains(where: { $0.path == file.path }) || file.path == TeamFormat.sidecar && !changes.isEmpty {
                let (removed, added) = TeamRevision.diff(file.beforeText ?? "", file.afterText ?? "")
                lines += removed.map { "- " + $0 } + added.map { "+ " + $0 }
            }
            if lines.count > Self.diffLines { lines = Array(lines.prefix(Self.diffLines)) + ["  \(lines.count - Self.diffLines) more lines"] }
            out.append(CrewRevision(seq: save.seq, at: save.at, by: save.by, run: save.run,
                                    summary: TeamRevision.summary(changes: changes, files: mine.map { String($0.path.dropFirst("agents/\(role)/".count)) }, restored: save.restoredFrom != nil),
                                    lines: lines, item: save.item.flatMap { open[$0]?.isOpen == true ? $0 : nil },
                                    paths: mine.map(\.path) + (!changes.isEmpty && files.contains { $0.path == TeamFormat.sidecar } ? [TeamFormat.sidecar] : [])))
        }
        return out
    }

    // MARK: act

    private func act(_ ask: CrewAsk) -> CrewAnswer {
        switch ask.verb {
        case .pause, .resume, .terminate, .retry: return life(ask)
        case .setupLet:
            var answer = said(ask, WorkspaceCommand.output(["workspace", ask.on == true ? "allow" : "off", "--project", ask.project], paths: paths, caller: { caller }, now: now())
                ?? .init(text: "not done", code: 2), fine: [0, 1])
            answer.setup = WorkspaceCommand.setup(ask.project, paths: paths)
            return answer
        case .stop, .again, .takeOut, .putBack: return run(ask)
        case .quiet: return quiet(ask)
        case .discard: return discard(ask)
        case .wake: return wake(ask, text: nil)
        case .give:
            if let watch = ask.watch { return said(ask, GiveWatched.run(paths: paths, project: ask.project, role: ask.role ?? "", text: ask.text ?? "", watch: watch, now: now()), fine: [0]) }
            return wake(ask, text: ask.text)
        case .may: return may(ask)
        case .login: return no(ask, "a sign-in is held by the Mac's link: ask it there")
        case .model: return said(ask, RoleModels.run(paths: paths, project: ask.project, role: ask.role ?? "", model: ask.text, json: false, caller: caller), fine: [0])
        case .effort: return said(ask, RoleEffortKept.run(paths: paths, project: ask.project, role: ask.role ?? "", effort: ask.text, caller: caller), fine: [0])
        case .clear: return said(ask, RoleClear.run(paths: paths, project: ask.project, role: ask.role ?? "", caller: caller, executor: { executor() }), fine: [0])
        case .engine: return said(ask, RoleEngines.run(paths: paths, project: ask.project, role: ask.role ?? "", engine: ask.text, json: false, caller: caller), fine: [0])
        case .test: return test(ask)
        case .write: return files(ask, .write(ask.path ?? "", Data((ask.text ?? "").utf8), expect: ask.expect))
        case .remove: return files(ask, .remove(ask.path ?? "", expect: ask.expect))
        case .save: return save(ask)
        // As a new change, the person's alone; what roles may do or spend stays as it is (D270).
        case .restore:
            guard let seq = ask.seq else { return no(ask, "a restore names the change it goes back to") }
            return said(ask, TeamCommand.restore(paths: paths, project: ask.project, seq: seq, path: ask.path, expect: ask.expect, caller: caller, now: now()), fine: [0])
        case .duplicate: return said(ask, RoleCommand.duplicate(paths: paths, project: ask.project, role: ask.role ?? "", caller: caller, now: now), fine: [0])
        case .purge: return said(ask, RolePurge.run(paths: paths, project: ask.project, role: ask.role ?? "", caller: caller), fine: [0])
        case .revise: return said(ask, RoleHireDesk.live(paths, environment: environment).answer(project: ask.project, role: ask.role ?? "", yes: false, note: ask.text, caller: caller), fine: [0])
        case .draftNew, .draftSet, .draftTest, .draftFinish, .draftDrop: return draft(ask)
        case .roles: return said(ask, TeamCommand.roles(paths: paths, project: ask.project, word: ask.on == true ? RoleSwitch.on : RoleSwitch.off, by: Self.by, now: now()), fine: [0])
        case .clock: return clock(ask)
        case .watchdog:
            return said(ask, WatchdogCommand.run(paths: paths, item: ask.path, role: ask.role, instructions: ask.text, clear: ask.on == false, now: now()), fine: [0])
        case .team, .role, .log, .files, .file, .history, .setup: return no(ask, "not done")
        }
    }

    private func life(_ ask: CrewAsk) -> CrewAnswer {
        guard let output = RoleCommand.life(ask.verb.rawValue, paths: paths, project: ask.project, role: ask.role, json: false, environment: environment) else {
            return no(ask, "\(ask.verb.rawValue) names a role")
        }
        // 3 is asked and not finished yet: the page shows it stopping.
        return said(ask, output)
    }

    private func executor() -> TaskExecutor? { madeExecutor?() ?? TaskExecutor.live(paths: paths, config: LampDConfig.load(paths.configFile).config, environment: environment) }
    /// Another engine than this machine's, only in a check.
    package var madeExecutor: (() -> TaskExecutor?)?

    private func run(_ ask: CrewAsk) -> CrewAnswer {
        let task = ask.task ?? ""
        guard mine(task: task, ask) else { return no(ask, "\(task) is not a task of \(ask.project)") }
        guard let executor = executor() else { return no(ask, "no systemd-run on this machine: nothing is run from here") }
        // A retry that counts down, started now at the person's word (E-T14): the same gates as any start.
        if ask.verb == .again, ((try? Store.open(paths).read { try $0.openRuns(of: task).last?.state }) ?? nil) == .scheduled {
            let retried = executor.retry(.init(execution: task), now: now())
            return CrewAnswer(id: ask.id, ok: retried.exitCode == 0 || retried.exitCode == 3, words: retried.line)
        }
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
        let config = LampDConfig.load(paths.configFile).config
        guard TeamCommand.executorRuns(paths, scope) else {
            guard config.executor, config.teams.contains(ask.project) else { return no(ask, "lampd wakes \(scope.role) on its own trigger only") }
            // Kept for when the team's roles start (G1): the round holds it as roles_off, and says why.
            let out = TeamCommand.queueWake(paths: paths, project: ask.project, role: ask.role, text: text, now: now())
            let stoppedToo = out.code == 3 && out.text.contains("is kept")
            guard out.code == 0 || stoppedToo else { return said(ask, out) }
            return yes(ask, (stoppedToo ? out.text + ". " : "") + "Kept: \(scope.role) waits: \(RecoveryDesk.notRun(ask.project))")
        }
        return said(ask, TeamCommand.queueWake(paths: paths, project: ask.project, role: ask.role, text: text, now: now()))
    }

    /// A role's clock, the person's word (E-W21): kept by lampd, never in the team's folder.
    private func clock(_ ask: CrewAsk) -> CrewAnswer {
        let scope = WakeDesk.Scope(project: ask.project, role: ask.role ?? "")
        guard let team = TeamsConfig.load(paths.teamsFile).projects[ask.project], team.director == scope.role || team.roles?.contains(scope.role) == true else {
            return no(ask, "\(scope.role) is not a role of \(ask.project)")
        }
        guard let setting = ask.text.flatMap(CrewClock.Setting.read) else { return no(ask, "not a clock") }
        do { return yes(ask, try WorkCommand.setClock(paths, scope, TimerPolicy(setting), by: Self.by, now: now())) }
        catch let refused as CheckoutDesk.Refused { return no(ask, refused.description) } catch { return no(ask, "\(error)") }
    }

    private func may(_ ask: CrewAsk) -> CrewAnswer {
        let on = ask.on == true
        var patch = RoleSwitches.Patch()
        switch ask.text ?? "" {
        case "propose": patch.propose = on
        // Off is to nobody: a role that gives work gives it to the roles of its team.
        case "assign": patch = on ? .init(allow: [RoleInteraction.assignRoles.rawValue]) : .init(deny: [RoleInteraction.assignRoles.rawValue])
        case let name: patch = on ? .init(allow: [name]) : .init(deny: [name])
        }
        return said(ask, RoleSwitches.may(paths: paths, project: ask.project, role: ask.role ?? "", patch: patch, json: false, caller: caller), fine: [0])
    }

    private func test(_ ask: CrewAsk) -> CrewAnswer {
        let output = RoleCommand.test(paths: paths, project: ask.project, role: ask.role, hello: true, json: true, draft: ask.text.map { Data($0.utf8) }, environment: environment)
        return tested(ask, output)
    }

    /// A test's own words, read back: what failed is an answer, what could not be asked is a refusal.
    private func tested(_ ask: CrewAsk, _ output: TeamCommand.Output) -> CrewAnswer {
        struct Wire: Decodable { let agent: String, ran: Bool, testedAt: Date, checks: [EnvironmentCheck] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let wire = try? decoder.decode(Wire.self, from: Data(output.text.utf8)) else { return no(ask, output.text) }
        var out = yes(ask)
        out.test = EnvironmentTest(agent: wire.agent, checks: wire.checks, testedAt: wire.testedAt, ran: wire.ran)
        return out
    }

    private func files(_ ask: CrewAsk, _ what: RoleCommand.FileAsk) -> CrewAnswer {
        let output = RoleCommand.files(paths: paths, project: ask.project, role: ask.role ?? "", ask: what, caller: caller).output
        var out = said(ask, output, fine: [0])
        if output.code == 3 { out.stale = true }
        return out
    }

    /// Only what changed is written, and only while it is what was read: `TeamDesk` compares.
    private func save(_ ask: CrewAsk) -> CrewAnswer {
        guard let change = ask.change, let folder = TeamsConfig.load(paths.teamsFile).projects[ask.project]?.folder else { return no(ask, "\(ask.project) has no team on this machine") }
        let found = TeamFolder.read(folder: folder).files
        if let why = RoleGate.applyRefusal(paths: paths, folder: folder, files: found.merging(change.changed) { _, new in new }, caller: caller) { return no(ask, why) }
        let output = TeamCommand.apply(paths: paths, folder: folder, change: .init(files: change.changed, remove: change.removing ?? [], base: change.was), now: now())
        var out = said(ask, output, fine: [0])
        if output.code == 3 { out.stale = true }
        return out
    }

    private func draft(_ ask: CrewAsk) -> CrewAnswer {
        let verbs: [CrewAsk.Verb: String] = [.draftNew: "new", .draftSet: "set", .draftTest: "test", .draftFinish: "finish", .draftDrop: "drop"]
        // A draft is asked of its own project.
        if ask.verb != .draftNew, ((try? RoleDrafts(paths: paths).get(ask.draft ?? ""))?.project) != ask.project { return no(ask, "no such draft: \(ask.draft ?? "")") }
        let environment = self.environment, paths = self.paths
        let output = RoleCommand.draft(
            verbs[ask.verb] ?? "", paths: paths, project: ask.project, id: ask.draft, name: ask.verb == .draftNew ? ask.text : nil, expecting: ask.expect.flatMap(Int.init),
            data: { Data((ask.text ?? "").utf8) }, hello: true, json: true, caller: caller,
            probe: { RoleProbe(process: LiveTaskProcess(), trusted: RunSurroundings.live(paths: paths, environment: environment).environment) },
            hire: { RoleHireDesk.live(paths, environment: environment).run($0) }, now: now)
        if ask.verb == .draftTest { return tested(ask, output) }
        return said(ask, output)
    }
}
