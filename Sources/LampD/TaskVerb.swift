import Foundation
import LampBoardCore
import LampDKit

/// `lampd task`: a run here and now, one of the executor's, and what they left.
func taskVerb() {
    func readSpec() -> TaskSpec {
        SpecGate.spec(option("spec"), verb: arguments.dropFirst().first ?? "", caller: Caller.current(environment: environment)) { fail($0, code: $1) }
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
        let result = TaskRunner.run(readSpec(), process: SkilledProcess(LiveTaskProcess(stopsOnSignals: true), paths: paths, selfPath: selfPath), claude: TaskRunner.locateClaude(environment: environment),
                                    home: environment["HOME"] ?? paths.home, agents: AgentFolders.load(paths), origins: config.agentOrigins)
        print(TaskContract.json(result))
        exit(result.outcome.exitCode)
    case "start":
        // The task as a transient unit (D179): its row first, then systemd-run.
        let outcome = executor().start(readSpec(), origin: arguments.contains("--auto") ? .auto : .person, now: Date())
        print(outcome.line)
        exit(outcome.exitCode)
    case "resume":
        guard let id = option("id") else { fail("task resume --id <task>") }
        let outcome = executor().resume(id: id, now: Date())
        print(outcome.line)
        exit(outcome.exitCode)
    case "exec":
        // What the unit runs; not for the person.
        guard let id = option("id"), let run = option("run").flatMap(Int.init) else { fail("task exec --id <task> --run <n>") }
        guard let result = executor().exec(id: id, run: run,
                                           process: SkilledProcess(LiveTaskProcess(stopsOnSignals: true), paths: paths, selfPath: selfPath,
                                                                   scope: RunScope.of(task: id, paths: paths)),
                                           claude: TaskRunner.locateClaude(environment: environment),
                                           home: environment["HOME"] ?? paths.home) else {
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
    case "list":
        let executor = TaskExecutor(paths: paths, launcher: SystemdRunLauncher(tool: "/bin/false"), selfPath: "",
                                    settings: config.caps, windows: { _ in .unknown })
        executor.reap(now: Date())
        print(executor.listLines().joined(separator: "\n"))
    case "live", "log", "quiet":
        // A run followed, and the person's word on one that is quiet (E-E19, E-Q18, E-M2).
        signal(SIGPIPE, SIG_IGN)
        let command = RunCommand(paths: paths, environment: environment)
        let rest = Array(arguments.dropFirst(2))
        let output: RunCommand.Output
        switch arguments[1] {
        case "live": output = command.live(rest, now: Date())
        case "quiet": output = command.quiet(rest, now: Date())
        default: output = command.log(rest) { UnixSocket.sendAll(1, Array($0.utf8)) }
        }
        if output.code != 0 { fail(output.text, code: output.code) }
        if !output.text.isEmpty { print(output.text) }
    default:
        fail("task run --spec f | start --spec f [--auto] | resume --id t | list | live | log --id t | quiet --id t")
    }
}
