// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/adapters/process/test.ts and server/src/adapters/http/test.ts at
// dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: the run's own rules look
// for the program and the address; what an endpoint answered is never in a check.
// See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// The environment test of the executor's other agents (E-P3): a program, an address,
/// a folder's. Nothing of theirs is started: run with no task it would do its work.
extension RoleProbe {

    static let headDeadline = 3

    /// Nil for an agent that says hello.
    func own(_ adapter: TaskAdapter, _ config: ProbeConfig) -> EnvironmentTest? {
        switch adapter {
        case .claude, .codex, .command: return nil
        case .process: return ended(adapter, program(config))
        case .http: return ended(adapter, address(config))
        default: return ended(adapter, folderAgent(adapter, config))
        }
    }

    private func ended(_ adapter: TaskAdapter, _ checks: [EnvironmentCheck]) -> EnvironmentTest {
        EnvironmentTest(agent: adapter.rawValue, checks: checks, testedAt: now(), ran: false)
    }

    // theirs: server/src/adapters/process/test.ts#testEnvironment at dadbc495
    private func program(_ config: ProbeConfig) -> [EnvironmentCheck] {
        var checks = [config.command.map { EnvironmentCheck("process_command_present", .info, "Configured command: \($0)") }
            ?? EnvironmentCheck("process_command_missing", .error, "A program needs a command.", hint: "Name an executable by its absolute path.")]
        checks.append(folderCheck(config, "process"))
        if let command = config.command {
            checks.append(command.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: command)
                ? EnvironmentCheck("process_command_resolvable", .info, "Command is executable: \(command)")
                : EnvironmentCheck("process_command_unresolvable", .error, "Command is not executable here.", detail: command))
        }
        return checks + settings(.process, config)
    }

    // theirs: server/src/adapters/http/test.ts#testEnvironment at dadbc495
    private func address(_ config: ProbeConfig) -> [EnvironmentCheck] {
        let spec = TaskSpec(id: "test", adapter: .http, folder: config.folder, instructions: Probe.prompt, settings: config.settings)
        guard let url = spec.text("url"), !url.trimmed.isEmpty else {
            return [EnvironmentCheck("http_url_missing", .error, "An address is needed.", hint: "Set settings.url to an http or https address.")]
        }
        guard case .success(let endpoint) = AgentAddress.endpoint(url) else {
            return [EnvironmentCheck("http_url_invalid", .error, "The address is no http or https address.")]
        }
        var checks = [EnvironmentCheck("http_url_valid", .info, "Configured endpoint: \(endpoint.origin)"),
                      EnvironmentCheck("http_method_configured", .info, "Configured method: \(HTTPTaskRun.method(spec))")]
        checks += settings(.http, config)
        guard !checks.contains(where: { $0.level == .error }) else { return checks }
        return checks + [head(endpoint, spec)]
    }

    /// Whether somebody is there, by the run's own rules of who may be asked.
    private func head(_ endpoint: AgentAddress.Endpoint, _ spec: TaskSpec) -> EnvironmentCheck {
        func failed(_ why: String) -> EnvironmentCheck {
            EnvironmentCheck("http_endpoint_probe_failed", .warn, why, hint: "Look that it is reachable from this machine.", retryable: true)
        }
        let approved: [String]
        switch AgentAddress.approved(endpoint, allowed: origins, resolve: resolve) {
        case .failure(let refusal): return EnvironmentCheck("http_endpoint_refused", .error, refusal.rawValue, hint: "Name its origin in agentOrigins, if it is yours.")
        case .success(let all): approved = all
        }
        guard let curl else { return failed("There is no curl on this machine.") }
        let words = HTTPAgent.arguments(endpoint, approved: approved, method: nil, headers: nil, timeout: Self.headDeadline * 1000)
        guard let output = try? process.run(TaskInvocation(tool: curl, arguments: words, directory: "/", environment: [:], input: Data()),
                                            deadline: TimeInterval(Self.headDeadline + 2), line: { _ in false }),
              !output.timedOut, case .answer(let answer) = HTTPAgent.read(output, approved: approved, timeout: Self.headDeadline * 1000) else {
            return failed("The endpoint did not answer.")
        }
        if (200...299).contains(answer.status) || [405, 501].contains(answer.status) {
            return EnvironmentCheck("http_endpoint_probe_ok", .info, "Endpoint responded to a HEAD probe.")
        }
        return EnvironmentCheck("http_endpoint_probe_unexpected_status", .warn, "Endpoint probe returned HTTP \(answer.status).",
                                hint: "Verify the endpoint is reachable from this machine.")
    }

    private func folderAgent(_ adapter: TaskAdapter, _ config: ProbeConfig) -> [EnvironmentCheck] {
        guard let agent = agents.registry.find(adapter) else {
            return [EnvironmentCheck("agent_unknown", .error, "There is no agent by that name here.", detail: adapter.rawValue,
                                     hint: "lampd agents --runs says which there are.")]
        }
        let command = agent.command ?? ""
        return [folderCheck(config, adapter.rawValue),
                FileManager.default.isExecutableFile(atPath: command)
                    ? EnvironmentCheck("\(adapter.rawValue)_command_resolvable", .info, "Command is executable: \((command as NSString).lastPathComponent)")
                    : EnvironmentCheck("\(adapter.rawValue)_command_unresolvable", .error, "\(agent.label) is not installed.", detail: command)] + settings(adapter, config)
    }

    /// The registry's word on the settings, when it has one.
    private func settings(_ adapter: TaskAdapter, _ config: ProbeConfig) -> [EnvironmentCheck] {
        let spec = TaskSpec(id: "test", adapter: adapter, folder: config.folder, instructions: Probe.prompt,
                            command: adapter == .process ? config.command ?? "/" : nil, settings: config.settings)
        guard let problem = agents.problem(spec), config.folder.hasPrefix("/"), adapter != .process || config.command?.hasPrefix("/") == true else { return [] }
        return [EnvironmentCheck("\(adapter.rawValue)_settings_invalid", .error, problem)]
    }
}

extension RoleProbe {
    /// This machine's: the environment a run is given, its agents, the origins the
    /// person named; and what of it is not known to be a run's.
    public static func live(paths: LampDPaths, config: LampDConfig, environment: [String: String]) -> (probe: RoleProbe, unsure: [String]) {
        let surroundings = RunSurroundings.live(paths: paths, environment: environment)
        var probe = RoleProbe(process: LiveTaskProcess(), trusted: surroundings.environment,
                              log: { FileHandle.standardError.write(Data("lampd: \($0.line)\n".utf8)) })
        probe.agents = AgentFolders.load(paths)
        probe.origins = config.agentOrigins
        return (probe, surroundings.unsure)
    }
}
