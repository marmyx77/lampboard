import Foundation
import LampBoardCore

/// `lampd task run` (§13 step 7): a task run by Claude Code headless, or by a
/// command of the person's choosing, answered in the contract every adapter
/// shares (`TaskSpec`, `TaskResult`). Claude Code may read and edit files in the
/// task's folder and nothing more: edits are accepted, the tools are a short
/// list, and permissions are never skipped. A command gets the spec's JSON on
/// standard input, the folder as its working directory, and the same deadline.
public enum TaskRunner {

    /// The tools a task may use unless the plan says otherwise.
    public static let defaultTools = ["Read", "Write", "Edit", "Glob", "Grep"]
    public static let defaultDeadline: TimeInterval = 3600

    /// The command line. The instructions go on standard input, as Paperclip's
    /// adapter sends them: an instruction that starts with a dash is not read as
    /// an option, a long one meets no argument limit, and `ps` does not show it.
    public static func invocation(_ spec: TaskSpec, claude: String, tools: [String] = defaultTools) -> TaskInvocation {
        var arguments = ["-p", "--output-format", "stream-json", "--verbose",
                         "--permission-mode", "acceptEdits", "--allowedTools", tools.joined(separator: ",")]
        if let session = spec.session { arguments += ["--resume", session] }
        if let turns = spec.maxTurns { arguments += ["--max-turns", String(turns)] }
        var environment: [String: String?] = ["CLAUDECODE": nil]
        if let configDir = spec.configDir { environment["CLAUDE_CONFIG_DIR"] = configDir }
        return TaskInvocation(tool: claude, arguments: arguments, directory: spec.folder, environment: environment,
                              input: Data(spec.instructions.utf8))
    }

    /// The `command` adapter's command line: the executable alone, no words, the
    /// spec's JSON on standard input.
    public static func commandInvocation(_ spec: TaskSpec, command: String) -> TaskInvocation {
        let input = (try? TaskContract.encoder.encode(spec)) ?? Data()
        return TaskInvocation(tool: command, arguments: [], directory: spec.folder, environment: ["CLAUDECODE": nil],
                              input: input)
    }

    /// Where `claude` is: the `PATH`, then `~/.local/bin`.
    public static func locateClaude(environment: [String: String]) -> String? {
        let fm = FileManager.default
        let dirs = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
            + [environment["HOME"].map { $0 + "/.local/bin" }].compactMap { $0 }
        return dirs.map { ($0 as NSString).appendingPathComponent("claude") }.first { fm.isExecutableFile(atPath: $0) }
    }

    /// Whose items they are: the configuration folder's name, or the default account.
    static func account(_ spec: TaskSpec) -> String {
        spec.configDir.map { ($0 as NSString).lastPathComponent }.flatMap { $0.isEmpty ? nil : $0 } ?? "default"
    }

    final class Meter: @unchecked Sendable {
        let lock = NSLock()
        var meter = TaskTokenMeter()
        func over(_ line: String, budget: Int) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return meter.add(line).total > budget
        }
    }

    public static func run(_ spec: TaskSpec, process: TaskProcess, claude: String?, home: String,
                           deadline: TimeInterval = defaultDeadline, now: () -> Date = Date.init) -> TaskResult {
        let started = now()
        func unrun(_ why: String) -> TaskResult {
            ClaudeTaskRun.result(spec: spec, stdout: "", stderr: "", exitCode: -1, startedAt: started, endedAt: now(),
                                 interruption: .couldNotStart(why), account: account(spec))
        }
        if let problem = spec.problem { return unrun(problem) }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: spec.folder, isDirectory: &isDirectory), isDirectory.boolValue else {
            return unrun("\(spec.folder) is not a folder here")
        }
        // The same rule as the frozen acts': a task works in a folder of its own.
        let folder = (spec.folder as NSString).standardizingPath
        guard folder != "/", folder != (home as NSString).standardizingPath else {
            return unrun("\(spec.folder) is not a folder of its own to work in")
        }
        if spec.adapter == .command, let command = spec.command {
            return runCommand(spec, command: command, process: process, deadline: deadline, started: started, now: now)
        }
        guard let claude else { return unrun("no claude on this machine") }

        let meter = Meter()
        let budget = spec.tokenBudget
        let output: TaskProcessOutput
        do {
            output = try process.run(invocation(spec, claude: claude), deadline: deadline) { line in
                guard let budget else { return false }
                return meter.over(line, budget: budget)
            }
        } catch {
            return unrun("\(error)")
        }
        let interruption: ClaudeTaskRun.Interruption? = output.timedOut ? .timedOut(seconds: Int(deadline.rounded()))
            : output.stopped ? .overBudget : nil
        return ClaudeTaskRun.result(spec: spec, stdout: output.stdout, stderr: output.stderr, exitCode: output.status,
                                    startedAt: started, endedAt: now(), interruption: interruption, account: account(spec))
    }
}
