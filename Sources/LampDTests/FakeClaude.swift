import Foundation
import LampBoardCore
import LampDKit

/// A `claude` that is a shell script: it prints recorded stream-json shapes,
/// hangs, ignores signals, leaves children, dies. Never a real agent.
enum FakeClaude {

    static let session = "11111111-1111-4111-8111-111111111111"
    static let fresh = "22222222-2222-4222-8222-222222222222"

    static func opening(_ session: String = session) -> String {
        #"{"type":"system","subtype":"init","session_id":"\#(session)","model":"claude-opus-4-5"}"#
    }

    static func assistant(_ text: String, id: String = "m1", session: String = session, out: Int = 20) -> String {
        #"{"type":"assistant","session_id":"\#(session)","message":{"id":"\#(id)","content":[{"type":"text","text":"\#(text)"}],"usage":{"input_tokens":10,"cache_creation_input_tokens":100,"cache_read_input_tokens":1000,"output_tokens":\#(out)}}}"#
    }

    static func result(_ text: String, error: Bool = false, subtype: String = "success", session: String = session, more: String = "") -> String {
        #"{"type":"result","subtype":"\#(subtype)","is_error":\#(error),"result":"\#(text)","session_id":"\#(session)"\#(more)}"#
    }

    /// A folder of its own, with a work folder inside, removed by the caller.
    static func folder() -> String {
        let path = NSTemporaryDirectory() + "fake-claude-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: path + "/work", withIntermediateDirectories: true)
        return path
    }

    /// The script; `body` runs after the instructions are read. Each call adds
    /// its words to `calls`.
    static func write(in folder: String, _ body: String) -> String {
        TaskRunnerSuite.script(in: folder, "claude", "echo \"$@\" >> '\(folder)/calls'\ncat > '\(folder)/stdin'\n" + body)
    }

    /// The same, for one that reads its own input.
    static func write2(in folder: String, _ body: String) -> String {
        TaskRunnerSuite.script(in: folder, "claude", "echo \"$@\" >> '\(folder)/calls'\n" + body)
    }

    /// A line of the stream, as the script says it.
    static func say(_ line: String) -> String { "printf '%s\\n' '" + line.replacingOccurrences(of: "'", with: #"'\''"#) + "'" }

    static func calls(_ folder: String) -> [String] {
        ((try? String(contentsOfFile: folder + "/calls", encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    static func stdin(_ folder: String) -> String { (try? String(contentsOfFile: folder + "/stdin", encoding: .utf8)) ?? "" }

    static func pid(_ path: String, within: TimeInterval = 5) -> pid_t? {
        let until = Date().addingTimeInterval(within)
        repeat {
            if let text = try? String(contentsOfFile: path, encoding: .utf8), let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) { return pid }
            usleep(20_000)
        } while Date() < until
        return nil
    }

    static func alive(_ pid: pid_t) -> Bool {
        guard let stat = try? String(contentsOfFile: "/proc/\(pid)/stat", encoding: .utf8) else { return false }
        return !stat.contains(") Z ")
    }

    static func gone(_ pid: pid_t, within: TimeInterval) -> Bool {
        let until = Date().addingTimeInterval(within)
        repeat {
            if !alive(pid) { return true }
            usleep(20_000)
        } while Date() < until
        return false
    }

    static func run(_ folder: String, _ body: String, session: String? = nil, deadline: TimeInterval = 20, budget: Int? = nil,
                    limits: RunLimits = RunLimits(grace: 1, terminalGrace: 0.3)) -> TaskResult {
        let claude = write(in: folder, body)
        let spec = TaskSpec(id: "t1", adapter: .claude, folder: folder + "/work", instructions: "Write it.", session: session, tokenBudget: budget)
        return TaskRunner.run(spec, process: LiveTaskProcess(), claude: claude, home: "/home/dev", deadline: deadline, limits: limits)
    }
}
