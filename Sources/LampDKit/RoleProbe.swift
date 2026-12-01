// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/claude-local/src/server/test.ts, codex-local and
// opencode-local's at dadbc495 (`testEnvironment`: the order of the checks). MIT,
// Copyright (c) 2025 Paperclip AI. Changed: one probe for the local agents, the
// machine's work here and the reading of it in the Core; an error thrown by the
// start is a check, never its text. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A role's environment test on this machine (T-L07, T-L08, T-L10, T-L11): in the
/// environment, the folder and the account a run of it is given, with Claude Code's
/// own words of a run (`TaskRunner.invocation`). What it reads, all of it: the
/// environment a run gets (`RunSurroundings`), whether the role's folder is a folder
/// (made when it is absent and its path absolute), which folder of that `PATH` holds
/// the agent's program, the agent's `--version` (and `opencode models`), the **names**
/// of the sign-in variables the agent is given, whether Codex's sign-in file is there
/// and not empty. No credential file is opened. Then, unless told not to, the agent is
/// asked to say hello: the one step that spends, and the one proof of the account.
public struct RoleProbe {

    public static let helloDeadline: TimeInterval = 45
    static let openCodeDeadline: TimeInterval = 60
    /// Theirs: `helloProbeTimeoutSec`, 60 s.
    static let geminiDeadline: TimeInterval = 60
    static let versionDeadline: TimeInterval = 20

    public var process: TaskProcess
    /// The environment a run is given: the trusted side.
    public var trusted: [String: String]
    /// The program a run of this role would start, when it is not the one found here.
    public var runtime: (String) -> String?
    public var log: (ProbeDiagnostic) -> Void
    public var now: () -> Date
    /// The caps and the ledger its hello is looked at by and charged to.
    var spend: HelloCosts?
    /// The machine's agents, and how an address is asked.
    public var agents: Agents = .builtIn
    public var origins: Set<String> = []
    var curl: String? = CurlRelayTransport.find()
    /// A role's engine as lampd keeps it, and where the ACP engine is (E-N8).
    var engines: ((String, String) -> ClaudeEngine.Selection)?
    var acp: ([String: String]) -> Result<AcpLaunch, AcpUnavailable> = { AcpLaunch.find(lampd: AcpRun.here, environment: $0) }
    var resolve: (String) -> [String] = HTTPAgent.resolve
    /// Antigravity's pinned ACP server on this machine (T-L10).
    var antigravityServer: ([String: String]) -> Result<AntigravityServer, AntigravityClosure.Refusal> = { AntigravityServer.find(home: $0["HOME"]) }

    public init(process: TaskProcess, trusted: [String: String], runtime: ((String) -> String?)? = nil,
                log: @escaping (ProbeDiagnostic) -> Void = { _ in }, now: @escaping () -> Date = Date.init) {
        self.process = process
        self.trusted = trusted
        // As `lampd task exec` finds it, in the environment it runs in.
        self.runtime = runtime ?? { $0 == "claude" ? TaskRunner.locateClaude(environment: trusted)
            : ProbeEnvironment.executable($0, trusted: trusted, isExecutable: FileManager.default.isExecutableFile) }
        self.log = log
        self.now = now
    }

    /// - Parameter hello: false stops before the step that spends.
    public func test(_ config: ProbeConfig, hello: Bool = true) -> EnvironmentTest {
        if let adapter = config.adapter, let test = own(adapter, config) { return test }
        let name = config.agent.rawValue
        var checks = [EnvironmentCheck("\(name)_environment_target", .info, "Probing on this machine.")]
        let folder = folderCheck(config, name)
        checks.append(folder)
        // Its program may be the role's own (E-H8): it is looked for by its own test.
        if config.agent == .nous { return folder.level == .error ? finish(config, checks, ran: false) : nous(config, checks, hello: hello) }
        guard let program = config.agent.program else { return commandTest(config, checks: checks, hello: hello) }
        if config.agent == .opencode, folder.level == .error {
            checks.append(EnvironmentCheck("opencode_command_skipped", .warn, "Skipped command check because working directory validation failed.", detail: program))
            return finish(config, checks, ran: false)
        }
        let found = ProbeEnvironment.executable(program, trusted: trusted, isExecutable: FileManager.default.isExecutableFile)
        checks.append(found != nil
            ? EnvironmentCheck("\(name)_command_resolvable", .info, "Command is executable: \(program)")
            : EnvironmentCheck("\(name)_command_unresolvable", .error, "Command is not executable here: \(program)", detail: program,
                               hint: "Install \(config.agent.label) on this machine, then retry the test."))
        guard let found, folder.level != .error else { return finish(config, checks + auth(config), ran: false) }
        let tool = Tool(path: found, environment: ProbeEnvironment.child(role: config.environment, trusted: trusted))
        switch config.agent {
        case .claude: return claude(config, tool, checks, hello: hello)
        case .codex: return codex(config, tool, checks, hello: hello)
        case .opencode: return openCode(config, tool, checks, hello: hello)
        case .gemini: return gemini(config, tool, checks, hello: hello)
        case .antigravity: return antigravity(config, tool, checks, hello: hello)
        case .command: return commandTest(config, checks: checks, hello: hello)
        case .nous: return nous(config, checks, hello: hello)
        }
    }

    struct Tool { let path: String, environment: [String: String] }

    // theirs: packages/adapters/claude-local/src/server/acp.ts#testEnvironment at dadbc495
    /// Which engine its runs start on, and whether that one is here. The hello asks Claude
    /// Code's sign-in, which both engines share (theirs: «the ACP engine and the Claude CLI
    /// share the same stored Claude login»).
    func engineCheck(_ config: ProbeConfig, _ tool: Tool) -> EnvironmentCheck {
        var said: String?
        if case .string(let text)? = config.settings?[ClaudeEngine.setting] { said = text }
        let role = config.project.flatMap { project in config.role.flatMap { engines?(project, $0) } }
        let selection = said.map { ClaudeEngine.selection($0) } ?? role ?? ClaudeEngine.selection(nil)
        guard selection.engine == .acp else { return EnvironmentCheck("claude_engine_cli", .info, "Its runs start on the command line engine.") }
        switch acp(tool.environment) {
        case .success(let found): return EnvironmentCheck("claude_acp_ready", .info, "Its runs start on ACP: \(AcpBridge.program) \(AcpBridge.version), \(found.bridge).")
        case .failure(let unavailable):
            return EnvironmentCheck("claude_acp_unavailable", .error, "Its runs start on ACP, and ACP cannot start here: \(unavailable.why)",
                                    hint: "Install it (\(AcpBridge.install)), or choose the command line: lampd role engine --engine cli.")
        }
    }

    func finish(_ config: ProbeConfig, _ checks: [EnvironmentCheck], ran: Bool) -> EnvironmentTest {
        EnvironmentTest(agent: config.agent.rawValue, checks: checks, testedAt: now(), ran: ran)
    }

    // MARK: the agents

    // theirs: packages/adapters/claude-local/src/server/test.ts#testEnvironment at dadbc495
    func claude(_ config: ProbeConfig, _ tool: Tool, _ before: [EnvironmentCheck], hello: Bool) -> EnvironmentTest {
        var checks = before + auth(config) + [engineCheck(config, tool)]
        // What the agent is given, and nothing else.
        let bedrock = ClaudeEnvironmentTest.bedrock(role: [:], host: tool.environment)
        let model = ClaudeEnvironmentTest.model(config.model, environment: tool.environment)
        let minimum = !bedrock || ClaudeEnvironmentTest.isBedrockModel(model) ? ClaudeEnvironmentTest.minimumVersion(model: model) : nil
        // The run's own claude, or another: a hello of another says nothing of the run.
        guard runtime("claude") == tool.path else {
            checks.append(EnvironmentCheck("claude_cli_version_probe_mismatch", .warn,
                                           "Skipped \(model.isEmpty ? "Claude" : model) readiness probing because the runtime PATH selects a different Claude executable than the trusted local test probe.",
                                           hint: minimum.map { "Ensure the runtime-selected Claude Code is \($0) or newer. Execution will verify that exact executable before launch." }
                                               ?? "Give the runs a PATH whose first claude is the one found here."))
            return finish(config, checks, ran: false)
        }
        if let minimum {
            let version = run(tool, ["--version"], config, deadline: Self.versionDeadline).flatMap(Self.version)
            if let check = ClaudeEnvironmentTest.versionCheck(model: model, minimum: minimum, found: version) {
                return finish(config, checks + [check], ran: false)
            }
        }
        guard hello else { return finish(config, checks, ran: false) }
        // The run's command line, made by the run's own code; the role's model, when it has one, after it.
        let spec = TaskSpec(id: "hello", adapter: .claude, folder: (config.folder as NSString).standardizingPath, instructions: Probe.prompt,
                            maxTurns: config.maxTurns.flatMap { $0 > 0 ? $0 : nil }, configDir: config.environment["CLAUDE_CONFIG_DIR"])
        var call = TaskRunner.invocation(spec, claude: tool.path)
        call.arguments += ClaudeEnvironmentTest.extra(model: config.model.trimmed, effort: config.effort, bedrock: bedrock)
        let over = call.environment
        call.environment = ProbeEnvironment.overrides(tool.environment, inherited: ProcessInfo.processInfo.environment).merging(over) { $1 }
        return sayHello(config, checks, run(call, config, deadline: Self.helloDeadline)) { ClaudeEnvironmentTest.outcome($0, now: now()) }
    }

    // theirs: packages/adapters/codex-local/src/server/test.ts#testEnvironment at dadbc495
    func codex(_ config: ProbeConfig, _ tool: Tool, _ before: [EnvironmentCheck], hello: Bool) -> EnvironmentTest {
        var checks = before + auth(config)
        var version: String?
        if let minimum = CodexEnvironmentTest.minimumVersion(model: config.model) {
            version = run(tool, ["--version"], config, deadline: Self.versionDeadline).flatMap {
                $0.exitCode == 0 && !$0.timedOut ? CodexEnvironmentTest.version(in: $0.stdout + "\n" + $0.stderr) : nil
            }
            let check = CodexEnvironmentTest.versionCheck(model: config.model, minimum: minimum, found: version)
            checks.append(check)
            if check.level == .error {
                checks.append(EnvironmentCheck("codex_hello_probe_skipped_cli_version", .info,
                                               "Skipped hello probe because the installed Codex CLI cannot use the configured model."))
                return finish(config, checks, ran: false)
            }
        }
        guard hello else { return finish(config, checks, ran: false) }
        // The run's own words and variables, made by the run's code; small, over them.
        let spec = TaskSpec(id: "hello", adapter: .codex, folder: (config.folder as NSString).standardizingPath, instructions: Probe.prompt,
                            configDir: config.environment["CODEX_HOME"], model: config.model.trimmed.nilIfEmpty, effort: config.effort.trimmed.nilIfEmpty)
        if let problem = spec.problem {
            return finish(config, checks + [EnvironmentCheck("codex_configuration_invalid", .error, problem)], ran: false)
        }
        var call = CodexAgent.invocation(AgentCall(spec: spec, process: process, environment: tool.environment), codex: tool.path, more: CodexEnvironmentTest.small).invocation
        call.environment = ProbeEnvironment.overrides(tool.environment, inherited: ProcessInfo.processInfo.environment).merging(call.environment) { $1 }
        return sayHello(config, checks, run(call, config, deadline: Self.helloDeadline)) {
            CodexEnvironmentTest.outcome($0, version: version)
        }
    }

    // theirs: packages/adapters/opencode-local/src/server/test.ts#testEnvironment at dadbc495
    func openCode(_ config: ProbeConfig, _ found: Tool, _ before: [EnvironmentCheck], hello: Bool) -> EnvironmentTest {
        var checks = before + [OpenCodeEnvironmentTest.keyCheck(role: config.environment)].compactMap { $0 }
        var environment = found.environment
        // It writes no opencode.json in the role's folder.
        environment["OPENCODE_DISABLE_PROJECT_CONFIG"] = "true"
        let tool = Tool(path: found.path, environment: environment)
        let listed = run(tool, ["models"], config, deadline: Self.versionDeadline) ?? ProbeOutput(exitCode: -1)
        let models = OpenCodeEnvironmentTest.modelChecks(listed, model: config.model)
        checks += models
        let held = models.contains { $0.level == .error || $0.code == "opencode_hello_probe_model_unavailable" }
        guard hello, !held else { return finish(config, checks, ran: false) }
        return sayHello(config, checks, run(tool, OpenCodeEnvironmentTest.arguments(model: config.model), config, input: Probe.prompt,
                                            deadline: Self.openCodeDeadline)) { OpenCodeEnvironmentTest.outcome($0) }
    }

    // theirs: packages/adapters/gemini-local/src/server/test.ts#testEnvironment at dadbc495
    func gemini(_ config: ProbeConfig, _ tool: Tool, _ before: [EnvironmentCheck], hello: Bool) -> EnvironmentTest {
        let checks = before + auth(config)
        guard hello else { return finish(config, checks, ran: false) }
        var environment = tool.environment
        for (key, value) in GeminiInvocation.headless(tool.environment) { environment[key] = value }
        return sayHello(config, checks, run(Tool(path: tool.path, environment: environment), GeminiEnvironmentTest.arguments(model: config.model), config,
                                            deadline: Self.geminiDeadline)) { GeminiEnvironmentTest.outcome($0) }
    }

    // theirs: packages/paperclip-runner/src/live/runnerd-codex-transport.ts#probeNativeProviderHello at dadbc495
    /// Its hello is one ACP turn with its pinned server, as Paperclip asks it: what `agy`
    /// prints at a terminal is never read.
    func antigravity(_ config: ProbeConfig, _ tool: Tool, _ before: [EnvironmentCheck], hello: Bool) -> EnvironmentTest {
        var checks = before + [AntigravityEnvironmentTest.authCheck(role: config.environment, host: tool.environment)]
        let server: AntigravityServer
        switch antigravityServer(tool.environment) {
        case .failure(let why):
            checks.append(EnvironmentCheck("antigravity_acp_server_unavailable", .error, "Antigravity's ACP server cannot be started here: \(why).",
                                           hint: "Install its pinned \(AntigravityClosure.version) server where lampd looks: ~/\(AntigravityClosure.folder)/\(AntigravityClosure.platform)."))
            return finish(config, checks, ran: false)
        case .success(let found): server = found
        }
        checks.append(EnvironmentCheck("antigravity_acp_server_ready", .info, "Its ACP server is the pinned \(AntigravityClosure.version): \(server.executable)"))
        guard hello else { return finish(config, checks, ran: false) }
        let folder = (config.folder as NSString).standardizingPath
        return sayHello(config, checks, Self.output(AntigravityHello.ask(server, folder: folder, environment: tool.environment, deadline: Self.helloDeadline))) {
            AntigravityEnvironmentTest.outcome((try? JSONDecoder().decode(AcpHelloAnswer.self, from: Data($0.stdout.utf8))) ?? AcpHelloAnswer())
        }
    }

    /// An ACP turn's answer, carried as a process's would be.
    static func output(_ answer: AcpHelloAnswer) -> ProbeOutput {
        ProbeOutput(exitCode: answer.error == nil ? 0 : 1, stdout: (try? JSONEncoder().encode(answer)).map { String(decoding: $0, as: UTF8.self) } ?? "",
                    timedOut: answer.timedOut)
    }

    /// A command of the person's own: that it is there. It is not started: run
    /// with no task, a program that does not know the word would do its work. One that
    /// says it has a hello (`CommandHello`) is asked it, as a built-in agent is (T-L09).
    func commandTest(_ config: ProbeConfig, checks: [EnvironmentCheck], hello: Bool = true) -> EnvironmentTest {
        guard let command = config.command, command.hasPrefix("/"), TaskRunner.isProgram(command) else {
            return finish(config, checks + [EnvironmentCheck("command_command_unresolvable", .error, "Command is not executable here.",
                                                             detail: config.command)], ran: false)
        }
        let resolvable = EnvironmentCheck("command_command_resolvable", .info, "Command is executable: \((command as NSString).lastPathComponent)")
        guard let flag = CommandHello.declared(command) else {
            return finish(config, checks + [resolvable,
                EnvironmentCheck("command_not_started", .info, "The command is the person's own and says no hello: it is not started for a test.", detail: command,
                                 hint: "A command that answers a hello says so in its first lines: \(CommandHello.marker) --hello"),
            ], ran: false)
        }
        guard hello else { return finish(config, checks + [resolvable], ran: false) }
        let tool = Tool(path: command, environment: ProbeEnvironment.child(role: config.environment, trusted: trusted))
        return sayHello(config, checks + [resolvable], run(tool, [flag], config, input: Probe.prompt, deadline: Self.helloDeadline)) { CommandHello.outcome($0) }
    }

    // MARK: the machine

    /// - Parameter make: one that is not there is made, as a hello of a local agent's needs; a run of a
    ///   program never makes it.
    func folderCheck(_ config: ProbeConfig, _ name: String, make: Bool = true) -> EnvironmentCheck {
        let path = (config.folder as NSString).standardizingPath
        func invalid(_ why: String) -> EnvironmentCheck { EnvironmentCheck("\(name)_cwd_invalid", .error, why, detail: config.folder) }
        guard config.folder.hasPrefix("/") else { return invalid("The working directory must be an absolute path.") }
        // The runs' own rule: a role works in a folder of its own.
        guard path != "/", path != (trusted["HOME"].map { ($0 as NSString).standardizingPath } ?? "/") else {
            return invalid("The working directory is not a folder of its own to work in.")
        }
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue else { return invalid("The working directory is not a folder.") }
        } else {
            // opencode wants it there: making it would hide a wrong path.
            guard make, config.agent != .opencode else { return invalid("The working directory does not exist.") }
            do { try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) } catch {
                return invalid("The working directory could not be made.")
            }
        }
        return EnvironmentCheck("\(name)_cwd_valid", .info, "Working directory is valid: \(path)")
    }

    func auth(_ config: ProbeConfig) -> [EnvironmentCheck] {
        switch config.agent {
        case .claude:
            // Which side it came from, of what the agent is given: a key the role empties is nobody's.
            let given = ProbeEnvironment.child(role: config.environment, trusted: trusted)
            let own = config.environment.filter { given[$0.key] == $0.value }
            return [ClaudeEnvironmentTest.authCheck(role: own, host: given)]
        case .codex:
            let given = ProbeEnvironment.child(role: config.environment, trusted: trusted)
            let home = given["CODEX_HOME"] ?? (given["HOME"] ?? "") + "/.codex"
            let size = ((try? FileManager.default.attributesOfItem(atPath: home + "/auth.json"))?[.size] as? NSNumber)?.intValue ?? 0
            return [CodexEnvironmentTest.authCheck(role: config.environment, host: given, signInFile: size > 0)]
        case .gemini:
            return [GeminiEnvironmentTest.authCheck(role: config.environment, host: ProbeEnvironment.child(role: config.environment, trusted: trusted))]
        default: return []
        }
    }

    static func version(_ output: ProbeOutput) -> String? {
        output.exitCode == 0 && !output.timedOut ? Probe.version(in: output.stdout + "\n" + output.stderr) : nil
    }

    /// Nil when it could not be started; why is logged by the error's type alone.
    func run(_ tool: Tool, _ arguments: [String], _ config: ProbeConfig, input: String = "", deadline: TimeInterval) -> ProbeOutput? {
        var over = ProbeEnvironment.overrides(tool.environment, inherited: ProcessInfo.processInfo.environment)
        over["CLAUDECODE"] = .some(nil)
        return run(TaskInvocation(tool: tool.path, arguments: arguments, directory: (config.folder as NSString).standardizingPath,
                                  environment: over, input: Data(input.utf8)), config, deadline: deadline)
    }

    func run(_ call: TaskInvocation, _ config: ProbeConfig, deadline: TimeInterval) -> ProbeOutput? {
        do {
            let output = try process.run(call, deadline: deadline) { _ in false }
            return ProbeOutput(exitCode: output.status, stdout: output.stdout, stderr: output.stderr, timedOut: output.timedOut)
        } catch {
            log(ProbeDiagnostic("\(config.agent.label) probe could not be started", .spawnError, errorName: ProbeDiagnostic.errorName(error)))
            return nil
        }
    }

    static func capCode(_ config: ProbeConfig) -> String { "\(config.agent.rawValue)_cap_reached" }

    /// The same, spending what is kept in these paths.
    func charged(to paths: LampDPaths) -> RoleProbe {
        var out = self
        out.spend = spend ?? HelloCosts(paths: paths)
        out.engines = engines ?? { RoleEngines.selection(paths: paths, project: $0, role: $1) }
        return out
    }

    func sayHello(_ config: ProbeConfig, _ checks: [EnvironmentCheck], _ ask: @autoclosure () -> ProbeOutput?,
                  read: (ProbeOutput) -> (check: EnvironmentCheck, log: ProbeDiagnostic?)) -> EnvironmentTest {
        var id: String?
        switch spend?.begin(config) {
        case .refused(let why)?:
            return finish(config, checks + [EnvironmentCheck(Self.capCode(config), .warn, "The hello was not asked: \(why).", hint: "Raise the cap, or test again in its next window.", retryable: true)], ran: false)
        case .begun(let begun)?: id = begun
        case nil: break
        }
        let output = ask()
        if let id {
            do { try spend?.end(id, config, output) } catch {
                // It stays a spend nobody knows, and that is said where it is counted.
                log(ProbeDiagnostic("\(config.agent.label) hello's cost could not be written", .spawnError, errorName: ProbeDiagnostic.errorName(error)))
            }
        }
        guard let output else {
            return finish(config, checks + [EnvironmentCheck("\(config.agent.rawValue)_hello_probe_failed", .error, "\(config.agent.label) could not be started.",
                                                             hint: "Run it once in a terminal in this directory to see why.", retryable: true)], ran: false)
        }
        let (check, diagnostic) = read(output)
        if let diagnostic { log(diagnostic) }
        return finish(config, checks + [check], ran: true)
    }
}
