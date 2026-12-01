// E-K7: Paperclip's cases from server/src/__tests__/workspace-runtime.test.ts,
// server/src/services/task-interruption-presentation.test.ts and the lease settlement
// (server/src/services/workspace-runtime-lease-settlement.ts) at dadbc495; and the faults D411 shows red.
import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

enum WorkspacePartsSuite {

    static let t0 = WorkF.t0

    /// A setup's run by itself, its commands started as they are, in the shop's folder.
    static func session(_ p: LampDPaths, _ json: String, run: String = "w1#1") throws -> WorkspaceRun {
        let setup = try WorkspaceSetup.parse(Data(json.utf8))
        let r = WorkspaceRun(paths: p, project: "shop", role: "ceo", run: run, folder: ExecutorSuite.folder(p), setup: setup, wrap: { $0 })
        r.grace = 1
        return r
    }

    static func faults(_ p: LampDPaths) -> [String] { WorkspaceSuite.faults(p) }

    static let pieces = TestSuite("lampd: a project's setup, its pieces (E-K7)", [

        // theirs: server/src/__tests__/workspace-runtime.test.ts › sanitizeRuntimeServiceBaseEnv › removes inherited Paperclip and pnpm auth flags before spawning runtime services
        TestCase("what a command and a service get of lampd's environment: never lampd's own names, nor the parent's credentials") { t in
            let out = WorkspaceSetup.sanitized(["PATH": "/usr/bin", "DATABASE_URL": "postgres://example.test/x", "LAMPBOARD_HOME": "/tmp/h",
                                                "LAMPD_SYSTEMD_RUN": "/x", "LAMPBOARD_RUN_TOKEN": "t", "BETTER_AUTH_URL": "https://parent.example.test",
                                                "BETTER_AUTH_BASE_URL": "https://legacy.example.test", "npm_config_tailscale_auth": "true",
                                                "npm_config_authenticated_private": "true", "CLAUDE_CODE_SESSION_ID": "s", "HOST": "0.0.0.0"])
            t.expectEqual(out.keys.sorted(), ["HOST", "PATH"])
            t.expectEqual(out["HOST"], "0.0.0.0")
        },

        // theirs: server/src/__tests__/workspace-runtime.test.ts › buildWorkspaceRuntimeDesiredStatePatch › derives service entries from command-first runtime config
        TestCase("the file read whole: services from their commands, auto ports, readiness; anything it does not know refuses it whole") { t in
            let s = try? WorkspaceSetup.parse(Data(#"{"provision": "npm ci", "services": [{"name": "web", "command": "pnpm dev", "port": {"type": "auto"}, "readiness": {"type": "http", "path": "/health"}}, {"name": "db", "command": "sleep 9", "port": 5544}]}"#.utf8))
            t.expectEqual(s?.provision, ["npm ci"])
            t.expectEqual(s?.services.map(\.name), ["web", "db"])
            t.expectEqual(s?.services.map(\.port), [nil, 5544])
            t.expectEqual(s?.services.first?.readiness.path, "/health")
            for (bad, why) in [(#"{"provision": ["ok"], "postInstall": "x"}"#, "does not know «postInstall»"),
                               (#"{"services": [{"name": "Web", "command": "x"}]}"#, "small letters"),
                               (#"{"services": [{"name": "a", "command": "x", "port": 80}]}"#, "between 1024"),
                               (#"{"services": [{"name": "a", "command": "x", "env": {"LAMPBOARD_RUN_TOKEN": "x"}}]}"#, "cannot set"),
                               (#"{"services": [{"name": "a", "command": "x"}, {"name": "a", "command": "y"}]}"#, "two services"),
                               ("{}", "no command")] {
                do { _ = try WorkspaceSetup.parse(Data(bad.utf8)); t.fail("taken: \(bad)") } catch { t.expect("\(error)".contains(why), "\(error)") }
            }
        },

        // theirs: server/src/services/workspace-runtime.ts#resolveWorkspaceRuntimeReadinessTimeoutSec at dadbc495 (no case of theirs: its rule)
        TestCase("a service is waited for what it says, else 90 seconds for a dev server and 30 for the rest") { t in
            func s(_ command: String, _ timeout: Int? = nil) -> WorkspaceSetup.Service { .init(name: "a", command: command, port: nil, readiness: .init(type: "http", timeoutSec: timeout), env: [:]) }
            t.expectEqual(WorkspaceSetup.readinessTimeout(s("pnpm dev")), 90)
            t.expectEqual(WorkspaceSetup.readinessTimeout(s("npm run dev --port 3")), 90)
            t.expectEqual(WorkspaceSetup.readinessTimeout(s("python3 -m http.server")), 30)
            t.expectEqual(WorkspaceSetup.readinessTimeout(s("pnpm dev", 7)), 7)
            t.expectEqual(WorkspaceSetup.render("x {{ port }} {{workspace.cwd}} {{nobody}}.", .init(folder: "/w", project: "p", role: "r", run: "x#1", port: 41)), "x 41 /w .")
        },

        // theirs: server/src/services/task-interruption-presentation.test.ts › setup command failure presentation (CF1) › bounds the output tail and strips credentials from the command
        TestCase("a setup's failure: the command without its credentials, the output's tail bounded, its last line kept") { t in
            let output = String(repeating: "x", count: 5_000) + "\nfinal line"
            let words = WorkspaceRun.failure("The project's workspace provision command", command: "GITHUB_TOKEN=ghp_abcdefghijklmnopqrstuvwxyz0123456789 ./setup.sh --password hunter22",
                                             "failed with exit code 1" + WorkspaceRun.tail(output, secrets: []))
            t.expect(!words.contains("ghp_abcdefghijklmnopqrstuvwxyz0123456789"), words)
            t.expect(!words.contains("hunter22"), words)
            t.expect(words.hasSuffix("final line"), words)
            t.expect(WorkspaceRun.tail(output, secrets: []).count <= WorkspaceRun.outputChars + 2)
        },

        // theirs: server/src/services/task-interruption-presentation.test.ts › setup command failure evidence › removes a registered secret that crosses the output cut before shortening
        TestCase("a secret the output cut lands inside is taken out before the cut: no piece of it is kept") { t in
            let secret = "registered-private-value-0123456789"
            let text = WorkspaceRun.tail(secret + String(repeating: "y", count: 299 - 10), secrets: [secret])
            for i in 0...(secret.count - 8) {
                let piece = String(secret.dropFirst(i).prefix(8))
                t.expect(!text.contains(piece), "kept «\(piece)»")
            }
        },

        // theirs: server/src/__tests__/workspace-runtime.test.ts › ensureRuntimeServicesForRun › does not create a runtime provision operation when the command is absent
        TestCase("no provision command, no provision operation; the teardown and the service are each one, recorded") { t in
            WorkF.with(t) { p in
                let r = try session(p, #"{"teardown": ["true"], "services": [{"name": "nap", "command": "exec sleep 30", "readiness": {"type": "none"}}]}"#)
                guard case .ready = r.begin() else { return t.fail("not ready") }
                r.end()
                t.expectEqual(WorkspaceLog(paths: p).ops(project: "shop").map { "\($0.kind) \($0.name) \($0.state)" }, ["service nap stopped", "teardown teardown-1 ok"])
            }
        },

        // theirs: server/src/__tests__/workspace-runtime.test.ts › realizeExecutionWorkspace › truncates oversized provision command output before storing it in memory
        TestCase("a noisy provision: only the tail of what it said is kept") { t in
            WorkF.with(t) { p in
                let r = try session(p, #"{"provision": ["head -c 400000 /dev/zero | tr '\\0' x; echo; echo last"]}"#)
                guard case .ready = r.begin() else { return t.fail("not ready") }
                let op = WorkspaceLog(paths: p).ops(project: "shop").first
                t.expect((op?.output?.count ?? 0) <= WorkspaceLog.outputTail, "\(op?.output?.count ?? 0)")
                t.expect(op?.output?.hasSuffix("last\n") == true)
                r.end()
            }
        },

        // theirs: server/src/__tests__/workspace-runtime.test.ts › ensureRuntimeServicesForRun › does not leak parent Paperclip instance env into runtime service commands
        TestCase("a service is told its port, and nothing of who lampd or its run is") { t in
            WorkF.with(t) { p in
                setenv("LAMPBOARD_RUN_TOKEN", "parent-token", 1)
                setenv("DATABASE_URL", "postgres://example.test/parent", 1)
                defer { unsetenv("LAMPBOARD_RUN_TOKEN"); unsetenv("DATABASE_URL") }
                let r = try session(p, #"{"provision": ["env > seen-env.txt"], "services": [{"name": "nap", "command": "env > service-env.txt; exec sleep 30", "readiness": {"type": "none"}}]}"#)
                guard case .ready = r.begin() else { return t.fail("not ready") }
                usleep(300_000)
                r.end()
                for file in ["seen-env.txt", "service-env.txt"] {
                    let seen = (try? String(contentsOfFile: ExecutorSuite.folder(p) + "/" + file, encoding: .utf8)) ?? ""
                    t.expect(!seen.isEmpty, file)
                    t.expect(!seen.contains("parent-token") && !seen.contains("example.test/parent"), "\(file) leaked the parent's")
                    if file == "service-env.txt" { t.expect(seen.contains("PORT="), "told its port") }
                }
            }
        },
    ])

    static let faultsSuite = TestSuite("lampd: what a project's setup leaves, shown red (E-K7, D411)", [

        // theirs (adapted): server/src/services/workspace-runtime-lease-settlement.ts#settleExecutionWorkspaceRuntimeLease at dadbc495
        TestCase("a crash: the run is gone and its service still runs; the sweep stops it, gives the port back, and says both red") { t in
            WorkF.with(t) { p in
                let r = try session(p, #"{"services": [{"name": "web", "command": "exec python3 -m http.server {{port}} --bind 127.0.0.1", "readiness": {"type": "http", "timeoutSec": 20}}]}"#)
                guard case .ready = r.begin() else { return t.fail("not ready") }
                // Its process died here: nobody ends it.
                guard let lease = WorkspaceLog(paths: p).open().first, let pid = lease.pid else { return t.fail("no lease") }
                t.expect(WorkspacePorts.answers(lease.port))
                t.expectEqual(WorkspaceSweep.sweep(p, live: { $0 == "w1#1" }, now: t0).count, 0, "a live run's lease is its own")
                let said = WorkspaceSweep.sweep(p, live: { _ in false }, now: t0)
                t.expectEqual(said.count, 2, "\(said)")
                _ = r.child(of: "web")?.child.reap()
                t.expect(kill(pid_t(pid), 0) != 0, "stopped")
                t.expect(WorkspaceRun.settles(lease.port), "the port is free")
                t.expectEqual(WorkspaceLog(paths: p).open().count, 0)
                t.expectEqual(faults(p), ["left-running", "port-leaked"])
                t.expectEqual(WorkspaceCommand.output(["workspace", "show", "--project", "shop"], paths: p, caller: { .person })?.code, 3)
            }
        },

        TestCase("a service that slips out of its group and its mark: still answering after its run, it is said red, and nothing not the run's is killed") { t in
            WorkF.with(t) { p in
                // Planted: it starts its server in a session of its own, with no mark, and leaves.
                let r = try session(p, #"{"services": [{"name": "web", "command": "setsid env -u LAMPBOARD_RUN_MARK python3 -m http.server {{port}} --bind 127.0.0.1 >/dev/null 2>&1 & sleep 30", "readiness": {"type": "http", "timeoutSec": 20}}]}"#)
                guard case .ready = r.begin() else { return t.fail("not ready") }
                guard let port = WorkspaceLog(paths: p).open().first?.port else { return t.fail("no lease") }
                let escaped = WorkspacePorts.holders(port)
                let red = r.end()
                defer { escaped.forEach { kill($0, SIGKILL) } }
                t.expect(red.contains { $0.contains("still answered on port \(port)") }, "\(red)")
                t.expect(faults(p).contains("left-running"), "\(faults(p))")
                t.expect(faults(p).contains("port-leaked"), "\(faults(p))")
            }
        },

        TestCase("a command that leaves a process behind: it is stopped with it, and said red") { t in
            WorkF.with(t) { p in
                let r = try session(p, #"{"provision": ["sleep 60 & echo started"]}"#)
                guard case .ready = r.begin() else { return t.fail("not ready") }
                r.end()
                t.expectEqual(faults(p), ["left-running"])
            }
        },
    ])
}

extension WorkspaceRun {
    func child(of service: String) -> WorkspaceProcess? { running.first { $0.service.name == service }?.process }
}
