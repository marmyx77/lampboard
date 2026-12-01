import Foundation
import LampBoardCore
import LampDKit

/// `lampd task`: a run here and now, one of the executor's, and what they left.
func taskVerb() {
    func readSpec() -> TaskSpec {
        SpecGate.spec(option("spec"), verb: arguments.dropFirst().first ?? "", caller: Caller.current(environment: environment), paths: paths) { fail($0, code: $1) }
    }
    func executor() -> TaskExecutor {
        guard let executor = TaskExecutor.live(paths: paths, config: config, environment: environment) else {
            fail("no systemd-run on this machine: the executor needs systemd --user", code: 1)
        }
        return executor
    }
    switch arguments.dropFirst().first {
    case "run":
        // A task run headless (§13 step 7), here and now: the spec in, the
        // result out, both in the contract every adapter shares. Exit 0 pass,
        // 1 fail, 3 can't tell.
        RunSignals.shared.listen()
        let spec = readSpec()
        if let why = TaskRoads.runRefusal(spec, paths: paths, environment: environment) { fail(why, code: 1) }
        let result = TaskRunner.run(spec, process: SkilledProcess(LiveTaskProcess(signals: .shared, guardian: RunGuard.here), paths: paths, selfPath: selfPath), claude: TaskRunner.locateClaude(environment: environment),
                                    home: environment["HOME"] ?? paths.home, agents: AgentFolders.load(paths), origins: config.agentOrigins)
        print(TaskContract.json(result))
        exit(result.outcome.exitCode)
    case "start":
        // The task as a transient unit (D179): its row first, then systemd-run.
        let road = TaskRoads.start(paths: paths, environment: environment, scope: bound?.scope)
        if let why = road.refusal { fail(why, code: 1) }
        let caller = Caller.current(environment: environment)
        let startedBy: String? = caller == .person ? nil : road.team.map { "\($0.project)/\($0.role)" } ?? "agent"
        let outcome = executor().start(readSpec(), origin: arguments.contains("--auto") || caller != .person ? .auto : .person, team: road.team,
                                       startedBy: startedBy, now: Date())
        print(outcome.line)
        exit(outcome.exitCode)
    case "resume":
        guard let id = option("id") else { fail("task resume --id <task>") }
        let outcome = executor().resume(id: id, now: Date(), byPerson: Caller.current(environment: environment) == .person)
        print(outcome.line)
        exit(outcome.exitCode)
    case "stop":
        // Stop: written first, with who and why; done only when nothing of it is alive. Exit 0 done, 3 not proven yet.
        let runner = executor()
        guard let id = option("id") ?? option("project").flatMap({ project in option("role").flatMap { runner.openExecution(project: project, role: $0) } }) else {
            fail("task stop --id <task> | --project p --role r (with a run open)", code: 1)
        }
        let stopped = runner.stop(id: id, .asked(of: .current(environment: environment), session: environment["CLAUDE_CODE_SESSION_ID"], reason: option("reason"), at: Date()))
        print(stopped.line)
        exit(stopped.exitCode)
    case "exec":
        // What the unit runs; not for the person.
        guard let id = option("id"), let run = option("run").flatMap(Int.init) else { fail("task exec --id <task> --run <n>") }
        RunSignals.shared.listen()
        guard let result = executor().exec(id: id, run: run,
                                           process: SkilledProcess(LiveTaskProcess(signals: .shared, guardian: RunGuard.here), paths: paths, selfPath: selfPath,
                                                                   scope: RunScope.of(task: id, paths: paths)),
                                           claude: TaskRunner.locateClaude(environment: environment),
                                           home: environment["HOME"] ?? paths.home, interrupted: { RunSignals.shared.asked != nil }) else {
            fail("run \(run) of \(id) is not waiting to start", code: 1)
        }
        // What it made, on its item: by the executor, not by the agent's word.
        let folder = executor().ledger.snapshot().tasks[id]?.spec.folder ?? ""
        do { try ProductDesk(paths: paths).adopt(execution: id, run: run, result: result, folder: folder, now: Date()) } catch {
            FileHandle.standardError.write(Data("lampd: what the run made is not on its item: \(error)\n".utf8))
        }
        // One line for the unit's journal; the whole result is kept in the state directory.
        print("run \(run) of \(id): \(result.outcome.rawValue)\(result.failure.map { ", " + $0.detail } ?? ""), \(result.tokens.total) tokens")
        exit(result.outcome.exitCode)
    case "say":
        guard let id = option("id"), let text = option("text") else { fail("task say --id <task> --text <words> [--now]") }
        if let refusal = GrantCommand.refusal(Caller.current(environment: environment), "speaks to a run") { fail(refusal, code: 1) }
        let said = executor().say(text, to: id, now: arguments.contains("--now"), at: Date())
        if !said.hasPrefix("said ") { fail(said, code: 1) }
        print(said)
    case "acp":
        // A run's Claude Code over ACP, as its runner starts it; not for the person (E-E33).
        exit(AcpRun.main(Array(arguments.dropFirst(2)), environment: environment))
    case "cancel-turn":
        guard let id = option("id") else { fail("task cancel-turn --id <task>") }
        if let refusal = GrantCommand.refusal(Caller.current(environment: environment), "cancels a run's turn") { fail(refusal, code: 1) }
        let said = executor().cancelTurn(of: id, at: Date())
        if !said.hasPrefix("asked ") { fail(said, code: 1) }
        print(said)
    case "guard":
        // Beside a run, for when whoever runs it is killed outright; not for the person.
        guard let group = option("group").flatMap(pid_t.init), group > 1, let mark = option("mark"), !mark.isEmpty else { fail("task guard --group <n> --mark <word>") }
        RunGuard.watch(group: group, mark: mark, grace: option("grace").flatMap(Double.init) ?? RunLimits().grace)
        exit(0)
    case "history":
        // The runs that went wrong, a hundred a page (A-A30).
        let out = TaskHistoryCommand.run(paths: paths, before: option("before"), json: arguments.contains("--json"))
        print(out.text)
        exit(out.code)
    case "list":
        let executor = TaskExecutor(paths: paths, launcher: SystemdRunLauncher(tool: "/bin/false"), selfPath: "",
                                    settings: config.caps, windows: { _ in .unknown })
        print(executor.listLines().joined(separator: "\n"))
    case "retry", "cap": exit(RetryCommand(paths: paths, environment: environment).run(arguments[1], Array(arguments.dropFirst(2)), executor: executor))
    case "live", "log", "quiet":
        // A run followed, and the person's word on one that is quiet (E-E19, E-Q18, E-M2).
        signal(SIGPIPE, SIG_IGN)
        let output = RunCommand(paths: paths, environment: environment).run(arguments[1], Array(arguments.dropFirst(2))) { UnixSocket.sendAll(1, Array($0.utf8)) }
        if output.code != 0 { fail(output.text, code: output.code) }
        if !output.text.isEmpty { print(output.text) }
    default:
        fail("task run --spec f | start --spec f [--auto] | resume --id t | stop --id t | list | live | log --id t | quiet --id t")
    }
}
