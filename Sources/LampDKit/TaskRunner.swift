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
    /// A session that is no Claude Code id is never resumed (S4).
    public static func invocation(_ spec: TaskSpec, claude: String, tools: [String] = defaultTools, limits: RunLimits = RunLimits(),
                                  environment inherited: [String: String] = [:]) -> TaskInvocation {
        var arguments = ["-p", "--output-format", "stream-json", "--verbose",
                         "--permission-mode", "acceptEdits", "--allowedTools", tools.joined(separator: ",")]
        // Not the person's whole Claude Code on every call (row 37, `ClaudeSetup`): right after
        // what every run is asked, before what this one says.
        if ClaudeSetup.of(spec) == .lean { arguments += ClaudeSetup.arguments }
        let resumed = SessionId.resumable(spec.session, adapter: .claude)
        if let resumed { arguments += ["--resume", resumed] }
        if let model = ClaudeModelGate.model(spec.model, environment: inherited) { arguments += ["--model", model] }
        if let effort = spec.effort { arguments += ["--effort", effort] }
        // A fresh session only (E-E1, A-M03): a resumed one holds them already, and they would
        // cost their length again on every wake. Which text it holds is on the run (its fingerprint).
        // theirs: packages/adapters/claude-local/src/server/execute.ts#buildClaudeArgs at dadbc495
        if resumed == nil, let prompt = spec.appendSystemPrompt { arguments += ["--append-system-prompt", prompt] }
        if let turns = spec.maxTurns { arguments += ["--max-turns", String(turns)] }
        var environment: [String: String?] = [:]
        if let configDir = spec.configDir { environment["CLAUDE_CONFIG_DIR"] = configDir }
        var limits = limits
        limits.endsWithResult = true
        var input = Data(spec.instructions.utf8)
        if spec.steer == true {
            arguments += RunMail.arguments
            input = RunMail.line(spec.instructions, id: UUID().uuidString.lowercased())
        }
        return TaskInvocation(tool: claude, arguments: arguments, directory: spec.folder, environment: environment, input: input, limits: limits, adapter: .claude)
    }

    /// The `command` adapter's command line: the executable alone, no words, the
    /// spec's JSON on standard input.
    public static func commandInvocation(_ spec: TaskSpec, command: String, limits: RunLimits = RunLimits()) -> TaskInvocation {
        let input = (try? TaskContract.encoder.encode(spec)) ?? Data()
        return TaskInvocation(tool: command, arguments: [], directory: spec.folder, environment: [:], input: input, limits: limits, adapter: .command)
    }

    /// Where `claude` is: the `PATH`, then `~/.local/bin`.
    public static func locateClaude(environment: [String: String]) -> String? { locate("claude", environment: environment) }

    /// A file that can be run: a folder can be «executed» too, and is no program.
    static func isProgram(_ path: String) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && !isDirectory.boolValue && FileManager.default.isExecutableFile(atPath: path)
    }

    static func locate(_ program: String, environment: [String: String]) -> String? {
        let dirs = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
            + [environment["HOME"].map { $0 + "/.local/bin" }].compactMap { $0 }
        return dirs.map { ($0 as NSString).appendingPathComponent(program) }.first(where: isProgram)
    }

    /// Whose items they are: the configuration folder's name, or the default account.
    static func account(_ spec: TaskSpec) -> String {
        spec.configDir.map { ($0 as NSString).lastPathComponent }.flatMap { $0.isEmpty ? nil : $0 } ?? "default"
    }

    static let versionDeadline: TimeInterval = 20

    /// What `claude --version` says: asked each time, since the person may have
    /// updated it since.
    public static func installedVersion(_ claude: String) -> String? {
        guard let said = try? Command.run(claude, ["--version"], deadline: versionDeadline), said.succeeded else { return nil }
        return ClaudeModelGate.version(in: said.output)
    }

    /// How long the spec's run may take, when it says so; seconds, 0 for no end.
    public static func deadline(_ spec: TaskSpec, else fallback: TimeInterval) -> TimeInterval {
        spec.timeoutSeconds.map { TimeInterval($0) } ?? fallback
    }

    /// How long it may stand still, when the spec says so.
    static func limits(_ spec: TaskSpec, else limits: RunLimits) -> RunLimits {
        guard let seconds = spec.inactivitySeconds else { return limits }
        var out = limits
        out.inactivity = seconds == 0 ? nil : TimeInterval(seconds)
        return out
    }

    /// The answer of a run that could not start: nothing was done.
    static func unrun(_ spec: TaskSpec, _ why: String, cause: String? = nil, started: Date, now: Date) -> TaskResult {
        ClaudeTaskRun.result(spec: spec, stdout: "", stderr: "", exitCode: -1, startedAt: started, endedAt: now,
                             interruption: .couldNotStart(why, cause: cause), account: account(spec))
    }

    /// - Parameter agents: the machine's; `lampd`'s own unless it says its folders'.
    public static func run(_ spec: TaskSpec, process: TaskProcess, claude: String?, home: String, deadline: TimeInterval = defaultDeadline,
                           limits: RunLimits = RunLimits(), checkpoint: ((UsageCheckpoint) throws -> Void)? = nil, poisoned: String? = nil, mailbox: RunMailbox? = nil, history: ((String) -> String?)? = nil,
                           installed: @escaping (String) -> String? = TaskRunner.installedVersion, agents: Agents = .builtIn,
                           environment: [String: String] = ProcessInfo.processInfo.environment, run: String? = nil, role: String? = nil,
                           origins: Set<String> = [], lampd: String? = AcpRun.here, now: @escaping () -> Date = Date.init) -> TaskResult {
        let started = now()
        let deadline = Self.deadline(spec, else: deadline)
        let limits = Self.limits(spec, else: limits)
        func unrun(_ why: String, cause: String? = nil) -> TaskResult { Self.unrun(spec, why, cause: cause, started: started, now: now()) }
        if let problem = spec.problem ?? agents.problem(spec) { return unrun(problem) }
        guard let agent = agents.find(spec.adapter) else { return unrun("no agent called «\(spec.adapter.rawValue)» here", cause: "agent_missing") }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: spec.folder, isDirectory: &isDirectory), isDirectory.boolValue else {
            return unrun("\(spec.folder) is not a folder here", cause: "folder_missing")
        }
        // The same rule as the frozen acts': a task works in a folder of its own.
        let folder = (spec.folder as NSString).standardizingPath
        guard folder != "/", folder != (home as NSString).standardizingPath else {
            return unrun("\(spec.folder) is not a folder of its own to work in")
        }
        // The account's folder not there is a setting, not a sign-in: Claude Code
        // would make an empty one and ask to sign in to nobody. Codex's home is its own
        // to make (p-codex's adapter says what comes of it).
        if let config = spec.configDir, spec.adapter != .codex {
            guard FileManager.default.fileExists(atPath: config, isDirectory: &isDirectory), isDirectory.boolValue else {
                return unrun("the account's folder \(config) is not there", cause: "config_dir_missing")
            }
        }
        var call = AgentCall(spec: spec, process: process, deadline: deadline, limits: limits, started: started, now: now, checkpoint: checkpoint,
                             claude: claude, installed: installed, environment: environment, run: run, role: role, origins: origins)
        (call.poisoned, call.mailbox, call.history, call.lampd) = (poisoned, mailbox, history, lampd)
        return agent.run(call)
    }
}
