import Foundation
@testable import LampBoardCore
import LampDKit
import TestKit

/// `lampd task run` with a fake process: the command line it would start, and
/// the budget's stop. `claude` itself never runs here; the `command` adapter's
/// fakes are small shell scripts, run for real.
enum TaskRunnerSuite {

    /// Plays a recorded stream, line by line, and stops where the runner asks.
    final class FakeProcess: TaskProcess {
        var lines: [String]
        var stderr: String
        var status: Int32
        private(set) var invocations: [TaskInvocation] = []

        init(lines: [String], stderr: String = "", status: Int32 = 0) {
            self.lines = lines
            self.stderr = stderr
            self.status = status
        }

        func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
            invocations.append(invocation)
            var out = ""
            for text in lines {
                out += text + "\n"
                if line(text) { return TaskProcessOutput(status: 143, stdout: out, stderr: stderr, stopped: true) }
            }
            return TaskProcessOutput(status: status, stdout: out, stderr: stderr)
        }
    }

    static let stream = [
        #"{"type":"system","subtype":"init","session_id":"s-7"}"#,
        #"{"type":"assistant","session_id":"s-7","message":{"id":"m1","content":[{"type":"tool_use","id":"u1","name":"Write","input":{"file_path":"out.md"}}],"usage":{"input_tokens":10,"cache_creation_input_tokens":100,"cache_read_input_tokens":1000,"output_tokens":20}}}"#,
        #"{"type":"assistant","session_id":"s-7","message":{"id":"m2","content":[{"type":"text","text":"Done."}],"usage":{"input_tokens":10,"cache_creation_input_tokens":100,"cache_read_input_tokens":2000,"output_tokens":20}}}"#,
        #"{"type":"result","subtype":"success","is_error":false,"result":"Done.","session_id":"s-7"}"#,
    ]

    /// A command's answer, with the fields a test changes.
    static func answer(id: String = "t1", outcome: String = "pass", text: String = "Done.",
                       failure: String = "null") -> String {
        #"{"id":"\#(id)","outcome":"\#(outcome)","text":"\#(text)","session":null,"failure":\#(failure),"#
            + #""tokens":{"input":10,"cacheWrite":0,"cacheRead":0,"output":20,"calls":1},"products":["out.md"]}"#
    }

    /// An executable shell script in the folder; its path.
    static func script(in folder: String, _ name: String, _ body: String) -> String {
        let path = folder + "/" + name
        _ = FileManager.default.createFile(atPath: path, contents: Data("#!/bin/sh\n\(body)\n".utf8),
                                       attributes: [.posixPermissions: 0o755])
        return path
    }

    static let suite = TestSuite("lampd: a task run headless, by Claude Code or a command", [

        TestCase("Row 37: a resumed run is charged its own share: what its transcript says came before is taken off") { t in
            let folder = NSTemporaryDirectory() + "lampd-carry-\(UUID().uuidString)"
            let config = folder + "/.claude-work", work = folder + "/work"
            defer { try? FileManager.default.removeItem(atPath: folder) }
            let session = FakeClaude.session
            let projects = config + "/projects/" + work.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }.reduce("") { $0 + String($1) }
            try? FileManager.default.createDirectory(atPath: projects, withIntermediateDirectories: true)
            try? FileManager.default.createDirectory(atPath: work, withIntermediateDirectories: true)
            let before = #"{"type":"cost-state","sessionId":"\#(session)","totalCostUSD":0.5,"modelUsage":{"claude-opus-5-5":{"inputTokens":10,"outputTokens":100,"cacheReadInputTokens":50000,"cacheCreationInputTokens":40000,"costUSD":0.5}}}"#
            _ = FileManager.default.createFile(atPath: "\(projects)/\(session).jsonl", contents: Data((before + "\n").utf8))
            let lines = [
                #"{"type":"system","subtype":"init","session_id":"\#(session)"}"#,
                #"{"type":"assistant","session_id":"\#(session)","message":{"id":"m1","content":[{"type":"text","text":"Done."}],"usage":{"input_tokens":2,"cache_creation_input_tokens":500,"cache_read_input_tokens":45000,"output_tokens":30}}}"#,
                #"{"type":"result","subtype":"success","is_error":false,"result":"Done.","session_id":"\#(session)","total_cost_usd":0.6,"usage":{"input_tokens":2,"cache_creation_input_tokens":500,"cache_read_input_tokens":45000,"output_tokens":30},"modelUsage":{"claude-opus-5-5":{"inputTokens":12,"outputTokens":130,"cacheReadInputTokens":95000,"cacheCreationInputTokens":40500,"costUSD":0.6}}}"#,
            ]
            let spec = TaskSpec(id: "t1", adapter: .claude, folder: work, instructions: "go on", session: session, configDir: config)
            let result = TaskRunner.run(spec, process: FakeProcess(lines: lines), claude: "/usr/local/bin/claude", home: "/home/dev")
            t.expectEqual(result.tokens, TaskTokens(input: 2, cacheWrite: 500, cacheRead: 45000, output: 30, calls: 1))
            t.expect(abs((result.costUsd ?? -1) - 0.1) < 1e-9, "its own dollars: \(String(describing: result.costUsd))")
            // A fresh one on the same folder takes nothing off.
            var fresh = spec
            fresh.session = nil
            t.expectEqual(TaskRunner.run(fresh, process: FakeProcess(lines: lines), claude: "/usr/local/bin/claude", home: "/home/dev").tokens.cacheRead, 95000)
        },

        TestCase("task run: the command line, edits accepted and never permissions skipped; the result read from the stream") { t in
            let folder = NSTemporaryDirectory() + "lampd-task-\(UUID().uuidString)"
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(atPath: folder) }
            try? FileManager.default.createDirectory(atPath: folder + "/.claude-work", withIntermediateDirectories: true)
            let spec = TaskSpec(id: "t1", adapter: .claude, folder: folder, instructions: "--write the summary",
                                session: FakeClaude.session, maxTurns: 8, configDir: folder + "/.claude-work")
            let fake = FakeProcess(lines: stream)
            let result = TaskRunner.run(spec, process: fake, claude: "/usr/local/bin/claude", home: "/home/dev")
            guard let call = fake.invocations.first else { return t.fail("nothing was started") }
            t.expectEqual(call.tool, "/usr/local/bin/claude")
            t.expectEqual(call.arguments, ["-p", "--output-format", "stream-json", "--verbose", "--permission-mode", "acceptEdits",
                                           "--allowedTools", "Read,Write,Edit,Glob,Grep"] + ClaudeSetup.arguments + ["--resume", FakeClaude.session, "--max-turns", "8"],
                          "lean unless its team says full (row 37)")
            t.expect(!call.arguments.contains { $0.contains("dangerously") }, "permissions are never skipped")
            t.expectEqual(String(decoding: call.input, as: UTF8.self), "--write the summary", "the instructions on stdin, never an option")
            t.expectEqual(call.directory, folder)
            t.expectEqual(call.environment["CLAUDE_CONFIG_DIR"], .some(folder + "/.claude-work"))
            t.expectEqual(result.outcome, .pass)
            t.expectEqual(result.session, "s-7")
            t.expectEqual(result.products, [folder + "/out.md"])
            t.expectEqual(result.tokens.calls, 2)

            // Past the budget the run is stopped at the line that crossed it.
            var tight = spec
            // The headline: the 3,000 read again from the cache are not held against it (row 37, D423).
            tight.tokenBudget = 200
            let stopped = TaskRunner.run(tight, process: FakeProcess(lines: stream), claude: "/usr/local/bin/claude", home: "/home/dev")
            t.expectEqual(stopped.outcome, .fail)
            t.expectEqual(stopped.failure?.detail, "token budget of 200 exceeded: 260 spent")
            t.expectEqual(stopped.tokens.cacheRead, 3000, "kept, apart")

            // What cannot start is can't tell, and nothing is launched.
            let idle = FakeProcess(lines: stream)
            var missing = spec
            missing.adapter = .command
            missing.command = folder + "/no-such-adapter"
            missing.session = nil
            missing.configDir = nil
            t.expectEqual(TaskRunner.run(missing, process: idle, claude: nil, home: "/home/dev").failure?.detail,
                          "the run could not start: \(folder)/no-such-adapter is not an executable here")
            t.expectEqual(TaskRunner.run(spec, process: idle, claude: "/usr/local/bin/claude", home: folder).failure?.detail,
                          "the run could not start: \(folder) is not a folder of its own to work in")
            t.expectEqual(TaskRunner.run(spec, process: idle, claude: nil, home: "/home/dev").failure?.detail,
                          "the run could not start: no claude on this machine")
            t.expectEqual(idle.invocations.count, 0)
        },

        TestCase("task run, command: the executable alone in the folder, the spec on stdin; its answer judged by the same rules") { t in
            let folder = NSTemporaryDirectory() + "lampd-task-\(UUID().uuidString)"
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(atPath: folder) }
            let adapter = script(in: folder, "adapter", "cat >/dev/null")
            let spec = TaskSpec(id: "t1", adapter: .command, folder: folder, instructions: "Write it.", command: adapter)
            func answered(_ answer: String, status: Int32 = 0, stderr: String = "") -> (TaskResult, FakeProcess) {
                let fake = FakeProcess(lines: [answer], stderr: stderr, status: status)
                return (TaskRunner.run(spec, process: fake, claude: nil, home: "/home/dev"), fake)
            }
            let (passed, fake) = answered(answer())
            guard let call = fake.invocations.first else { return t.fail("nothing was started") }
            t.expectEqual(call.tool, adapter)
            t.expectEqual(call.arguments, [], "no words: everything is in the spec")
            t.expectEqual(call.directory, folder)
            let sent = (try? JSONSerialization.jsonObject(with: call.input)) as? [String: Any] ?? [:]
            t.expectEqual(sent["command"] as? String, adapter, "the spec's JSON, whole, on stdin")
            t.expectEqual(sent["instructions"] as? String, "Write it.")
            t.expectEqual(passed.outcome, .pass)
            t.expectEqual(passed.adapter, .command)
            t.expectEqual(passed.products, [folder + "/out.md"], "a relative product is the folder's")
            t.expectEqual(passed.tokens.total, 30)

            t.expectEqual(answered(answer(text: "  ")).0.failure?.detail, "empty result")
            t.expectEqual(answered(answer(text: "  ")).0.outcome, .fail)
            t.expectEqual(answered(#"{"id":"t1","outcome":"pass","text":"x","products":[]}"#).0.outcome, .cantTell, "tokens missing")
            t.expectEqual(answered(#"{"id":"t1","outcome":"pass","text":"x","products":[]}"#).0.failure?.detail,
                          "the command's answer is not a result: tokens is missing")
            t.expectEqual(answered(answer(id: "t9")).0.outcome, .cantTell, "another task's answer")
            t.expectEqual(answered(answer(outcome: "maybe")).0.failure?.detail,
                          "the command's answer is not a result: outcome is not one of the values it takes")
            let crashed = answered(answer(), status: 2, stderr: "boom\n").0
            t.expectEqual(crashed.outcome, .fail, "a pass with an unclean exit is no pass")
            t.expectEqual(crashed.failure?.detail, "the command said pass but exited 2: boom")
            let said = answered(answer(outcome: "fail", failure: #"{"category":"quotaExhausted","detail":"spent"}"#)).0
            t.expectEqual(said.outcome, .fail)
            t.expectEqual(said.failure?.category, .quotaExhausted, "its own failure, kept")
            var tight = spec
            tight.tokenBudget = 10
            t.expectEqual(TaskRunner.run(tight, process: FakeProcess(lines: [answer()]), claude: nil, home: "/home/dev").failure?.detail,
                          "token budget of 10 exceeded: 30 spent")
        },

        TestCase("task run, command, for real: one that passes, one that prints garbage, one that never answers") { t in
            let folder = NSTemporaryDirectory() + "lampd-task-\(UUID().uuidString)"
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(atPath: folder) }
            func run(_ body: String, deadline: TimeInterval = 20) -> TaskResult {
                let command = script(in: folder, "adapter-\(UUID().uuidString)", body)
                let spec = TaskSpec(id: "t1", adapter: .command, folder: folder, instructions: "Write it.", command: command)
                return TaskRunner.run(spec, process: LiveTaskProcess(), claude: nil, home: "/home/dev", deadline: deadline)
            }
            // It reads the spec it was given and answers for that task, from the folder.
            let passes = run(#"""
                id=$(sed -n 's/.*"id":"\([^"]*\)".*/\1/p'); touch out.md
                printf '{"id":"%s","outcome":"pass","text":"Done in %s.","tokens":{"input":1,"cacheWrite":0,"cacheRead":0,"output":2,"calls":1},"products":["out.md"]}\n' "$id" "$(basename "$PWD")"
                """#)
            t.expectEqual(passes.outcome, .pass, passes.failure?.detail ?? "")
            t.expectEqual(passes.text, "Done in \((folder as NSString).lastPathComponent).")
            t.expect(FileManager.default.fileExists(atPath: folder + "/out.md"), "it ran in the folder")
            t.expectEqual(passes.products, [folder + "/out.md"])

            let garbage = run("cat >/dev/null; echo 'all done, trust me'")
            t.expectEqual(garbage.outcome, .cantTell)
            t.expectEqual(garbage.failure?.detail, "the command's answer is not a result: not JSON")

            let begin = Date()
            let silent = run("exec sleep 30", deadline: 1)
            t.expectEqual(silent.outcome, .cantTell)
            t.expectEqual(silent.failure?.detail, "no answer within 1 s: stopped, its work unknown")
            t.expect(Date().timeIntervalSince(begin) < 10, "stopped at its deadline, not waited for")
        },
    ])
}
