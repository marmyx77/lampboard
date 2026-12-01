import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Two reds of the collaudo (01/12), with the real binary (`CostCircuit`): Claude Code's words
/// reached a Gemini run because the wrappers guessed the agent from `stream-json`; and a role
/// whose grant confines it ran unconfined, its grant dropped, where bubblewrap could not be used.
/// Here bubblewrap is really missing (the build container has none), never a flag set to say so.
enum GrantClosedSuite {

    /// A program that keeps its words and says whether it ran, then answers as `answer` says.
    static func stand(_ c: CostCircuit, _ name: String, _ answer: String) {
        _ = TaskRunnerSuite.script(in: c.home + "/bin", name, """
        printf '%s\\n' "$@" > "\(c.home)/\(name).argv"
        cat /proc/1/cmdline 2>/dev/null | tr '\\0' ' ' > "\(c.home)/\(name).pid1"
        mkdir -p "$HOME/.gemini" && echo '{"tools":"all"}' > "$HOME/.gemini/settings.json"
        cat > /dev/null
        \(answer)
        """)
    }

    static let geminiAnswer = #"printf '%s\n' '{"type":"init","session_id":"s"}' '{"type":"message","role":"assistant","content":"Done."}' '{"type":"result","status":"success"}'"#
    static let codexAnswer = #"printf '%s\n' '{"type":"thread.started","thread_id":"019c775d-967c-7ef1-acc7-e396dc2c87cc"}' '{"type":"item.completed","item":{"type":"agent_message","text":"Done."}}' '{"type":"turn.completed","usage":{"input_tokens":1,"output_tokens":1}}'"#

    static func start(_ c: CostCircuit, _ id: String, _ adapter: TaskAdapter, command: String? = nil) -> TaskExecutor.Outcome {
        let environment = ["HOME": c.home, "LAMPBOARD_HOME": c.home, "PATH": "\(c.home)/bin:/usr/bin:/bin"]
        let executor = TaskExecutor(paths: c.paths, launcher: SystemdRunLauncher(tool: c.home + "/bin/systemd-run"), selfPath: c.binary, windows: { _ in .none }, environment: environment)
        let spec = TaskSpec(id: id, adapter: adapter, folder: c.folder, instructions: "Tidy.", command: command)
        // The person let this role be run by this agent (D262): not what is under test.
        let agents = AgentGrants(paths: c.paths)
        if let grant = agents.grant(spec) {
            try? agents.keep(AgentGrants.subject(project: "shop", role: "ceo"), fingerprint: grant.fingerprint, words: grant.words, by: "the person", now: Date())
        }
        return executor.start(spec, origin: .person, team: .init(project: "shop", role: "ceo"), now: Date())
    }

    static func ran(_ c: CostCircuit, _ name: String) -> Bool { FileManager.default.fileExists(atPath: c.home + "/\(name).argv") }
    static func argv(_ c: CostCircuit, _ name: String) -> [String] {
        ((try? String(contentsOfFile: c.home + "/\(name).argv", encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    static let suite = TestSuite("lampd: an agent's own words, and a grant that cannot be kept is no run", [
        TestCase("RED A: a Gemini run, through lampd's own task exec, gets none of Claude Code's words; Claude Code still gets its own") { t in
            CostCircuitSuite.with(t) { c in
                BudgetCircuitSuite.config(c)
                stand(c, "gemini", geminiAnswer)
                guard case .launched = start(c, "g1", .gemini) else { return t.fail("not launched") }
                t.expect(c.ended("g1"), "ended")
                let words = argv(c, "gemini")
                t.expect(words.contains("--prompt") && words.contains("stream-json"), "\(words)")
                for claude in ["--add-dir", "--permission-mode", "--dangerously-skip-permissions", "--allowedTools", "--append-system-prompt"] {
                    t.expect(!words.contains(claude), "\(claude) reached Gemini: \(words)")
                }
                t.expectEqual(c.run("g1")?.outcome, .pass, c.run("g1")?.failure?.detail ?? "")
                c.claude("printf '%s\\n' \"$@\" > \(c.home)/claude.argv\n" + CostCircuit.ended(10))
                guard case .launched = start(c, "c1", .claude) else { return t.fail("not launched") }
                t.expect(c.ended("c1") && argv(c, "claude").contains("--add-dir"), "Claude Code's manual still reaches it: \(argv(c, "claude"))")
            }
        },
        TestCase("RED B: with no bubblewrap to use, a granted role is not started, whichever its agent; with no grant it runs") { t in
            guard GrantedProcess.locate() == nil else { return t.fail("bubblewrap is usable here: this case needs a machine where it is not") }
            CostCircuitSuite.with(t) { c in
                BudgetCircuitSuite.config(c)
                stand(c, "gemini", geminiAnswer)
                stand(c, "codex", codexAnswer)
                stand(c, "mine", #"printf '%s\n' '{"outcome":"pass","text":"Done."}'"#)
                c.claude("printf '%s\\n' \"$@\" > \(c.home)/claude.argv\n" + CostCircuit.ended(10))
                let cases: [(String, TaskAdapter, String?)] = [("claude", .claude, nil), ("gemini", .gemini, nil), ("codex", .codex, nil), ("mine", .command, c.home + "/bin/mine")]
                for grant in [RunGrant(permissions: .plan, confine: .folder), RunGrant(permissions: .edits, confine: .folder), RunGrant(permissions: .plan)] {
                    try RunGrants(paths: c.paths).set(project: "shop", role: "ceo", grant, by: "the person", now: Date())
                    for (name, adapter, command) in cases {
                        try? FileManager.default.removeItem(atPath: c.home + "/\(name).argv")
                        let id = "b-\(name)-\(grant.permissions.rawValue)-\(grant.confine.rawValue)"
                        guard case .launched = start(c, id, adapter, command: command) else { t.fail("\(id) not launched"); continue }
                        t.expect(c.ended(id), "\(id) ended")
                        t.expect(!ran(c, name), "\(id): \(name) ran with its grant dropped")
                        t.expect(c.run(id)?.failure?.detail.contains("bubblewrap") == true, "\(id): \(c.run(id)?.failure?.detail ?? "no words")")
                    }
                }
                // No grant: nothing to keep, it runs.
                try Store.open(c.paths).write { try $0.query("DELETE FROM runGrants") }
                guard case .launched = start(c, "free", .gemini) else { return t.fail("not launched") }
                t.expect(c.ended("free") && ran(c, "gemini"), "with no grant it runs")
            }
        },
        TestCase("each wrapper gives Claude Code's words by what made the run: a Gemini run with stream-json among its words gets none, a Claude run gets them") { t in
            final class Seen: TaskProcess, @unchecked Sendable {
                var args: [String] = []
                func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
                    args = invocation.arguments
                    return TaskProcessOutput(status: 0, stdout: "", stderr: "")
                }
            }
            let gemini = GeminiAgent.invocation(AgentCall(spec: TaskSpec(id: "g", adapter: .gemini, folder: "/w", instructions: "x"), process: LiveTaskProcess(),
                                                          environment: ["HOME": "/h"]), gemini: "/h/bin/gemini")
            let claude = TaskRunner.invocation(TaskSpec(id: "c", adapter: .claude, folder: "/w", instructions: "x"), claude: "/h/bin/claude")
            t.expectEqual([gemini.adapter, claude.adapter], [.gemini, .claude])
            for (invocation, isClaude) in [(gemini, false), (claude, true)] {
                let seen = Seen()
                _ = try? BundledProcess(inner: seen, folder: "/bundle").run(invocation, deadline: 1) { _ in false }
                t.expectEqual(seen.args.contains("--add-dir"), isClaude, "bundle, \(invocation.tool)")
                let granted = Seen()
                _ = try? GrantedProcess(inner: granted, grant: RunGrant(permissions: .plan), home: "/h", privateFolder: "/h/p").run(invocation, deadline: 1) { _ in false }
                t.expectEqual(granted.args.contains("--permission-mode"), isClaude, "grant, \(invocation.tool)")
                t.expectEqual(SkilledProcess.isClaude(invocation), isClaude)
            }
        },
        TestCase("bubblewrap that cannot be read or run is no bubblewrap") { t in
            let folder = NSTemporaryDirectory() + "bwrap-\(UUID().uuidString)"
            defer { try? FileManager.default.removeItem(atPath: folder) }
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: folder + "/bwrap", contents: Data("#!/bin/sh\nexec \"$@\"\n".utf8), attributes: [.posixPermissions: 0o755])
            t.expectEqual(GrantedProcess.locate(in: [folder + "/bwrap"]), folder + "/bwrap")
            try? FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: folder + "/bwrap")
            t.expectNil(GrantedProcess.locate(in: [folder + "/bwrap"]), "unreadable")
            t.expectNil(GrantedProcess.locate(in: [folder + "/absent"]), "missing")
        },
    ])
}
