import Foundation
import LampBoardCore

/// One command the task runner starts: the tool, its words, its folder, the
/// variables set over the inherited ones (`nil` takes one away), and what goes
/// to its standard input.
public struct TaskInvocation: Equatable, Sendable {
    public var tool: String
    public var arguments: [String]
    public var directory: String
    public var environment: [String: String?]
    public var input: Data

    public init(tool: String, arguments: [String], directory: String, environment: [String: String?], input: Data) {
        self.tool = tool
        self.arguments = arguments
        self.directory = directory
        self.environment = environment
        self.input = input
    }
}

/// What a finished process left.
public struct TaskProcessOutput: Equatable, Sendable {
    public var status: Int32
    public var stdout: String
    public var stderr: String
    /// The watcher asked for it to stop (the budget), and it was stopped.
    public var stopped: Bool
    /// The deadline passed and it was stopped.
    public var timedOut: Bool

    public init(status: Int32, stdout: String, stderr: String, stopped: Bool = false, timedOut: Bool = false) {
        self.status = status
        self.stdout = stdout
        self.stderr = stderr
        self.stopped = stopped
        self.timedOut = timedOut
    }
}

/// Starts the agent. Injected, so that a test never launches `claude`.
public protocol TaskProcess {
    /// - Parameter line: told each line of standard output as it arrives; the
    ///   process is stopped when it answers true.
    /// - Throws: when the tool cannot be started.
    func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput
}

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

extension TaskRunner {
    static func runCommand(_ spec: TaskSpec, command: String, process: TaskProcess, deadline: TimeInterval,
                           started: Date, now: () -> Date) -> TaskResult {
        func unrun(_ why: String) -> TaskResult {
            CommandTaskRun.result(spec: spec, stdout: "", stderr: "", exitCode: -1, startedAt: started, endedAt: now(),
                                  interruption: .couldNotStart(why), account: account(spec))
        }
        guard FileManager.default.isExecutableFile(atPath: command) else { return unrun("\(command) is not an executable here") }
        let output: TaskProcessOutput
        do {
            output = try process.run(commandInvocation(spec, command: command), deadline: deadline) { _ in false }
        } catch {
            return unrun("\(error)")
        }
        let interruption: ClaudeTaskRun.Interruption? = output.timedOut ? .timedOut(seconds: Int(deadline.rounded())) : nil
        return CommandTaskRun.result(spec: spec, stdout: output.stdout, stderr: output.stderr, exitCode: output.status,
                                     startedAt: started, endedAt: now(), interruption: interruption, account: account(spec))
    }
}

/// The real process: standard output and standard error apart — the stream is
/// parsed, and a warning interleaved into a record would break it — each read on
/// its own thread so that neither pipe fills, a deadline, and a stop asked for
/// line by line.
public struct LiveTaskProcess: TaskProcess {

    static let grace: TimeInterval = 2

    final class Box: @unchecked Sendable {
        let lock = NSLock()
        var out = Data()
        var err = Data()
        var stopped = false
    }

    public init() {}

    public func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: invocation.tool)
        process.arguments = invocation.arguments
        process.currentDirectoryURL = URL(fileURLWithPath: invocation.directory, isDirectory: true)
        var merged = ProcessInfo.processInfo.environment
        invocation.environment.forEach { merged[$0.key] = $0.value }
        process.environment = merged
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        let box = Box()
        let readers = DispatchGroup()
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in exited.signal() }

        readers.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let data = errors.fileHandleForReading.readDataToEndOfFile()
            try? errors.fileHandleForReading.close()
            box.lock.lock(); box.err = data; box.lock.unlock()
            readers.leave()
        }
        readers.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let handle = output.fileHandleForReading
            var pending = Data()
            while true {
                let chunk = handle.availableData
                if chunk.isEmpty { break }
                box.lock.lock(); box.out.append(chunk); box.lock.unlock()
                pending.append(chunk)
                while let newline = pending.firstIndex(of: 0x0A) {
                    let text = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
                    pending.removeSubrange(pending.startIndex...newline)
                    if line(text) {
                        box.lock.lock()
                        let first = !box.stopped
                        box.stopped = true
                        box.lock.unlock()
                        if first { process.terminate() }
                    }
                }
            }
            try? handle.close()
            readers.leave()
        }

        do {
            try process.run()
        } catch {
            try? output.fileHandleForWriting.close()
            try? errors.fileHandleForWriting.close()
            try? input.fileHandleForReading.close()
            try? input.fileHandleForWriting.close()
            throw Command.Failure.couldNotStart(tool: invocation.tool, reason: error.localizedDescription)
        }
        let writer = input.fileHandleForWriting
        DispatchQueue.global(qos: .userInitiated).async {
            try? writer.write(contentsOf: invocation.input)
            try? writer.close()
        }

        // The exit is what is waited for, not the pipes' end: a child the agent
        // left running (a tool's background job, the shell of a stopped run)
        // keeps the pipes open. On Linux it keeps Foundation from seeing the
        // exit too — the child stays a zombie, its termination handler silent
        // (seen on a stopped run: 30 s for a `sleep` the shell had started) —
        // so the process table is read as well.
        let pid = process.processIdentifier
        func awaitExit(_ seconds: TimeInterval) -> Int32? {
            let until = Date().addingTimeInterval(seconds)
            repeat {
                if exited.wait(timeout: .now() + 0.2) == .success { return process.terminationStatus }
                if let status = Self.zombieStatus(pid) { return status }
            } while Date() < until
            return nil
        }
        var timedOut = false
        var status = awaitExit(deadline)
        if status == nil {
            timedOut = true
            process.terminate()
            status = awaitExit(Self.grace)
            if status == nil {
                kill(pid, SIGKILL)
                status = awaitExit(Self.grace)
            }
        }
        // What is still in the pipes, within the grace; then what was read.
        _ = readers.wait(timeout: .now() + Self.grace)
        box.lock.lock()
        defer { box.lock.unlock() }
        return TaskProcessOutput(status: status ?? -1,
                                 stdout: String(decoding: box.out, as: UTF8.self), stderr: String(decoding: box.err, as: UTF8.self),
                                 stopped: box.stopped, timedOut: timedOut)
    }

    /// A process that has exited and not been reaped, and its status as a shell
    /// says it (128 + the signal for one killed), from `/proc/<pid>/stat`:
    /// state `Z`, and the wait status in its 52nd field. Nil elsewhere, or alive.
    static func zombieStatus(_ pid: pid_t) -> Int32? {
        guard let text = try? String(contentsOfFile: "/proc/\(pid)/stat", encoding: .utf8) else { return nil }
        return exitStatus(stat: text)
    }

    public static func exitStatus(stat text: String) -> Int32? {
        // The command's name may hold spaces and parentheses: fields count from the last «)».
        guard let close = text.lastIndex(of: ")") else { return nil }
        let fields = text[text.index(after: close)...].split(separator: " ")
        // fields[0] is the state (field 3); field 52 is fields[49].
        guard fields.first == "Z", fields.count >= 50, let wait = Int32(fields[49].trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        return wait & 0x7f == 0 ? (wait >> 8) & 0xff : 128 + (wait & 0x7f)
    }
}
