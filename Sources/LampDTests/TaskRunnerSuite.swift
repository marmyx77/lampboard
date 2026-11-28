import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// `lampd task run` with a fake process: the command line it would start, and
/// the budget's stop. `claude` itself never runs here.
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

    static let suite = TestSuite("lampd: a task run by Claude Code headless", [

        TestCase("task run: the command line, edits accepted and never permissions skipped; the result read from the stream") { t in
            let folder = NSTemporaryDirectory() + "lampd-task-\(UUID().uuidString)"
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(atPath: folder) }
            let spec = TaskSpec(id: "t1", adapter: .claude, folder: folder, instructions: "--write the summary",
                                session: "s-6", maxTurns: 8, configDir: "/home/dev/.claude-work")
            let fake = FakeProcess(lines: stream)
            let result = TaskRunner.run(spec, process: fake, claude: "/usr/local/bin/claude", home: "/home/dev")
            guard let call = fake.invocations.first else { return t.fail("nothing was started") }
            t.expectEqual(call.tool, "/usr/local/bin/claude")
            t.expectEqual(call.arguments, ["-p", "--output-format", "stream-json", "--verbose", "--permission-mode", "acceptEdits",
                                           "--allowedTools", "Read,Write,Edit,Glob,Grep", "--resume", "s-6", "--max-turns", "8"])
            t.expect(!call.arguments.contains { $0.contains("dangerously") }, "permissions are never skipped")
            t.expectEqual(String(decoding: call.input, as: UTF8.self), "--write the summary", "the instructions on stdin, never an option")
            t.expectEqual(call.directory, folder)
            t.expectEqual(call.environment["CLAUDE_CONFIG_DIR"], .some("/home/dev/.claude-work"))
            t.expectEqual(result.outcome, .pass)
            t.expectEqual(result.session, "s-7")
            t.expectEqual(result.products, [folder + "/out.md"])
            t.expectEqual(result.tokens.calls, 2)

            // Past the budget the run is stopped at the line that crossed it.
            var tight = spec
            tight.tokenBudget = 2000
            let stopped = TaskRunner.run(tight, process: FakeProcess(lines: stream), claude: "/usr/local/bin/claude", home: "/home/dev")
            t.expectEqual(stopped.outcome, .fail)
            t.expectEqual(stopped.failure?.detail, "token budget of 2000 exceeded: 3260 spent")

            // What cannot start is can't tell, and nothing is launched.
            let idle = FakeProcess(lines: stream)
            var hermes = spec
            hermes.adapter = .hermes
            t.expectEqual(TaskRunner.run(hermes, process: idle, claude: "/usr/local/bin/claude", home: "/home/dev").outcome, .cantTell)
            t.expectEqual(TaskRunner.run(spec, process: idle, claude: "/usr/local/bin/claude", home: folder).failure?.detail,
                          "the run could not start: \(folder) is not a folder of its own to work in")
            t.expectEqual(TaskRunner.run(spec, process: idle, claude: nil, home: "/home/dev").failure?.detail,
                          "the run could not start: no claude on this machine")
            t.expectEqual(idle.invocations.count, 0)
        },

        TestCase("A child Foundation has not reaped is seen exited from /proc: its status, 128 + a signal, alive is nil") { t in
            func stat(_ state: String, _ wait: Int) -> String {
                "4242 (claude (x)) \(state) " + (4...51).map { _ in "0" }.joined(separator: " ") + " \(wait)\n"
            }
            t.expectEqual(LiveTaskProcess.exitStatus(stat: stat("Z", 3 << 8)), 3)
            t.expectEqual(LiveTaskProcess.exitStatus(stat: stat("Z", 15)), 143)
            t.expectEqual(LiveTaskProcess.exitStatus(stat: stat("Z", 0)), 0)
            t.expectNil(LiveTaskProcess.exitStatus(stat: stat("S", 0)), "alive")
            t.expectNil(LiveTaskProcess.exitStatus(stat: "garbage"))
        },
    ])
}
