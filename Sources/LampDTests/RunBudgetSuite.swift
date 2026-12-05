import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// What the rehearsal on the alpha found of grants and brakes (R2, R3): a confined run reaches
/// lampd, and a run's token budget counts its sub-agents while it goes.
enum RunBudgetSuite {

    static let suite = TestSuite("lampd: a run's budget and its confinement, as the rehearsal found them", [

        // The rehearsal's R3: 910,026 tokens against a budget of 400,000, its sub-agents unseen.
        TestCase("R3: a run whose sub-agents spend past its budget is stopped while it goes, its stream far under it") { t in
            let p = RunHealSuite.home()
            let ex = RunHealSuite.executor(p)
            let account = p.home + "/account"
            for one in [account, p.home + "/account2"] { try? FileManager.default.createDirectory(atPath: one, withIntermediateDirectories: true) }
            let agents = "\(account)/projects/-work/\(FakeClaude.session)/subagents"
            let side = #"{"type":"assistant","isSidechain":true,"message":{"id":"s1","content":[],"usage":{"input_tokens":10,"cache_creation_input_tokens":5000,"cache_read_input_tokens":0,"output_tokens":10}}}"#
            let body = FakeClaude.say(FakeClaude.opening()) + "\n" + FakeClaude.say(FakeClaude.assistant("a")) + "\n"
                + "mkdir -p '\(agents)'\n" + "printf '%s\\n' '\(side)' > '\(agents)/agent-1.jsonl'\n" + "sleep 60"
            let spec = TaskSpec(id: "b1", adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "x", tokenBudget: 3000, configDir: account)
            _ = ex.start(spec, origin: .person, now: Date())
            let began = Date()
            let r = ex.exec(id: "b1", run: 1, process: LiveTaskProcess(), claude: FakeClaude.write(in: p.home, body), home: p.home)
            t.expectEqual(r?.failure?.code, .overBudget)
            t.expectEqual(r?.failure?.detail, "token budget of 3000 exceeded: 5150 spent, 5020 of them by its sub-agents")
            t.expect(Date().timeIntervalSince(began) < 20, "stopped while it went: \(Date().timeIntervalSince(began)) s")
            t.expectEqual((try? Store.open(p).read { try $0.get(Engine.Run.self, "b1#1")?.stopBy }) ?? nil, "budget")
            // Under it, its sub-agents and its stream together, it goes on to its end.
            let small = body.replacingOccurrences(of: "\"cache_creation_input_tokens\":5000", with: "\"cache_creation_input_tokens\":50")
                .replacingOccurrences(of: "sleep 60", with: "sleep 3\n" + FakeClaude.say(FakeClaude.result("Done.")))
            let under = TaskSpec(id: "b2", adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "x", tokenBudget: 3000, configDir: p.home + "/account2")
            _ = ex.start(under, origin: .person, now: Date())
            let ok = ex.exec(id: "b2", run: 1, process: LiveTaskProcess(), claude: FakeClaude.write(in: p.home, small.replacingOccurrences(of: account, with: p.home + "/account2")), home: p.home)
            t.expectEqual(ok?.outcome, .pass, "\(String(describing: ok?.failure))")
        },

        TestCase("R2, E-E31: a confined run has lampd: its binary and its link read only, its state to write in, its configuration read only, its secrets covered") { t in
            let p = RunHealSuite.home()
            try? FileManager.default.createDirectory(atPath: p.stateDirectory + "/secrets", withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: p.stateDirectory + "/push-key", contents: Data("k".utf8))
            try? FileManager.default.createDirectory(atPath: p.home + "/.local/lib/lampd/9", withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(atPath: p.home + "/.local/bin", withIntermediateDirectories: true)
            let binary = p.home + "/.local/lib/lampd/9/lampd"
            _ = FileManager.default.createFile(atPath: binary, contents: Data())
            try? FileManager.default.createSymbolicLink(atPath: p.home + "/.local/bin/lampd", withDestinationPath: binary)
            try? FileManager.default.createDirectory(atPath: p.configDirectory, withIntermediateDirectories: true)
            let lampd = GrantedProcess.Lampd.of(p, selfPath: p.home + "/.local/bin/lampd", home: p.home, environment: [:])
            final class Seen: TaskProcess, @unchecked Sendable {
                var args: [String] = []
                func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
                    args = invocation.arguments
                    return TaskProcessOutput(status: 0, stdout: "", stderr: "")
                }
            }
            let seen = Seen()
            let process = GrantedProcess(inner: seen, grant: RunGrant(confine: .folder), home: p.home, privateFolder: p.stateDirectory + "/run-private", lampd: lampd, bwrap: { "/usr/bin/bwrap" })
            let folder = ExecutorSuite.folder(p)
            #if os(Linux)
            do { _ = try process.run(TaskInvocation(tool: "/bin/sh", arguments: ["-c", "true"], directory: folder, environment: [:], input: Data()), deadline: 5) { _ in false } }
            catch { return t.fail("not run: \(error)") }
            let a = seen.args.joined(separator: " ")
            for bound in ["--ro-bind \(p.home)/.local/bin \(p.home)/.local/bin", "--ro-bind \(p.home)/.local/lib/lampd/9 \(p.home)/.local/lib/lampd/9",
                          "--bind \(p.stateDirectory) \(p.stateDirectory)", "--ro-bind \(p.configDirectory) \(p.configDirectory)",
                          "--tmpfs \(p.stateDirectory)/secrets", "--ro-bind /dev/null \(p.stateDirectory)/push-key"] {
                t.expect(a.contains(bound), "\(bound) in: \(a)")
            }
            // What covers comes after what it covers.
            t.expect((a.range(of: "--tmpfs \(p.stateDirectory)/secrets")?.lowerBound ?? a.startIndex) > (a.range(of: "--bind \(p.stateDirectory) ")?.lowerBound ?? a.endIndex), a)
            #endif
        },
    ])
}
