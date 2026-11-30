import Foundation
import LampBoardCore
@testable import LampDKit

/// A `codex` that is a shell script: it prints the shapes of `codex exec --json` that
/// Paperclip's fixtures have at dadbc495. Never a real agent, never a credential.
enum FakeCodex {
    static let session = "019c775d-967c-7ef1-acc7-e396dc2c87cc"
    static let fresh = "019c775d-967c-7ef1-acc7-e396dc2c87dd"

    static func thread(_ id: String = session) -> String { #"{"type":"thread.started","thread_id":"\#(id)"}"# }
    static func message(_ text: String) -> String { #"{"type":"item.completed","item":{"id":"item_1","type":"agent_message","text":"\#(text)"}}"# }
    static let completed = #"{"type":"turn.completed","usage":{"input_tokens":10,"cached_input_tokens":2,"output_tokens":4}}"#
    static func failed(_ why: String) -> String { #"{"type":"turn.failed","error":{"message":"\#(why)"}}"# }
    static func passes(_ text: String = "Done.", _ id: String = session) -> String {
        [thread(id), message(text), completed].map(FakeClaude.say).joined(separator: "\n")
    }

    /// A folder with `bin/codex` and a work folder in it.
    static func folder(_ body: String) -> String {
        let path = NSTemporaryDirectory() + "fake-codex-\(UUID().uuidString)"
        for sub in ["/work", "/bin"] { try? FileManager.default.createDirectory(atPath: path + sub, withIntermediateDirectories: true) }
        write(path, body)
        return path
    }

    static func write(_ folder: String, _ body: String) {
        let script = "for a in \"$@\"; do printf '%s\\n' \"$a\"; done > '\(folder)/args'\necho \"$*\" >> '\(folder)/calls'\nenv | sort > '\(folder)/env'\npwd > '\(folder)/pwd'\ncat > '\(folder)/stdin'\n"
        _ = TaskRunnerSuite.script(in: folder + "/bin", "codex", script + body)
    }

    static func read(_ folder: String, _ name: String) -> String { (try? String(contentsOfFile: "\(folder)/\(name)", encoding: .utf8)) ?? "" }
    static func args(_ folder: String) -> [String] { read(folder, "args").split(separator: "\n").map(String.init) }
    static func environment(_ folder: String) -> [String: String] { ["PATH": folder + "/bin:/usr/bin:/bin", "HOME": folder + "/home", "OPENAI_API_KEY": ""] }

    static func run(_ folder: String, session: String? = nil, deadline: TimeInterval = 20, limits: RunLimits = RunLimits(grace: 1, terminalGrace: 0.3),
                    change: (inout TaskSpec) -> Void = { _ in }) -> TaskResult {
        var spec = TaskSpec(id: "t1", adapter: .codex, folder: folder + "/work", instructions: "Write it.", session: session)
        change(&spec)
        return TaskRunner.run(spec, process: LiveTaskProcess(), claude: nil, home: "/home/dev", deadline: deadline, limits: limits, environment: environment(folder))
    }
}
