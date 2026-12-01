import Foundation
import LampBoardCore

/// What a spec asks, held against who asks it (D263).
public enum SpecGate {
    public static func refusal(_ spec: TaskSpec, caller: Caller) -> String? {
        guard case .agent(let how) = caller, let why = AgentGrant.startableByAgents(spec) else { return nil }
        return "\(why) (\(how))"
    }

    /// An agent's spec, with its folder as it is on the disk, or why it is not one to run (E-C1,
    /// D370): what it asks, and where. The person's goes as it is.
    public static func checked(_ spec: TaskSpec, caller: Caller, paths: LampDPaths) -> Result<TaskSpec, LampDError> {
        guard case .agent(let how) = caller else { return .success(spec) }
        if let why = refusal(spec, caller: caller) { return .failure(.io(why)) }
        switch folder(spec.folder, paths: paths) {
        case .failure(let why): return .failure(.io("\(why) (\(how))"))
        case .success(let folder):
            var out = spec
            out.folder = folder
            return .success(out)
        }
    }

    /// The folder an agent's run may be in, as the disk has it now, or why not (D370): asked when it
    /// is handed in and again at every launch, so a link put in its place since is seen.
    public static func folder(_ path: String, paths: LampDPaths) -> Result<String, LampDError> {
        guard let folder = real(path) else { return .failure(.io("\(path) is not a folder here")) }
        let home = real(paths.home) ?? paths.home
        if let why = RunFolderRule.refusal(folder: folder, projects: projects(paths).compactMap(real), home: home,
                                           closed: (RunFolderRule.closed(home: home) + places(paths)).map { real($0) ?? $0 }) {
            return .failure(.io(why))
        }
        return .success(folder)
    }

    /// Why no run, anybody's, works in this folder as the disk has it now, or nil (E-C1): what lane
    /// D's gate asks at every launch, with lampd's own places among the closed ones.
    public static func protectedRefusal(_ path: String, paths: LampDPaths) -> String? {
        guard let folder = real(path) else { return "\(path) is not a folder here" }
        let home = real(paths.home) ?? paths.home
        return RunFolderRule.protectedRefusal(folder: folder, home: home, closed: (RunFolderRule.closed(home: home) + places(paths)).map { real($0) ?? $0 })
    }

    /// The same two rules, asked of a folder already opened, by the name the kernel gives it now:
    /// nothing is resolved again (the folder-race seam).
    public static func protectedRefusal(opened folder: String, paths: LampDPaths) -> String? {
        let home = real(paths.home) ?? paths.home
        return RunFolderRule.protectedRefusal(folder: folder, home: home, closed: (RunFolderRule.closed(home: home) + places(paths)).map { real($0) ?? $0 })
    }

    public static func agentRefusal(opened folder: String, paths: LampDPaths) -> String? {
        let home = real(paths.home) ?? paths.home
        return RunFolderRule.refusal(folder: folder, projects: projects(paths).compactMap(real), home: home,
                                     closed: (RunFolderRule.closed(home: home) + places(paths)).map { real($0) ?? $0 })
    }

    /// The folders the person registered: the projects' list and the teams'.
    static func projects(_ paths: LampDPaths) -> [String] {
        ProjectsStore(paths: paths).list().map(\.path) + TeamsConfig.load(paths.teamsFile).projects.values.compactMap(\.folder)
    }

    /// lampd's own, wherever its home puts them.
    static func places(_ paths: LampDPaths) -> [String] {
        [paths.stateDirectory, (paths.teamsFile as NSString).deletingLastPathComponent, AgentFolders.path(paths), paths.claudeDirectory]
    }

    /// The path with every link followed; nil for none, or no folder.
    static func real(_ path: String) -> String? {
        guard let resolved = realpath(path, nil) else { return nil }
        defer { free(resolved) }
        let out = String(cString: resolved)
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: out, isDirectory: &isDirectory) && isDirectory.boolValue ? out : nil
    }

    /// A spec's file, read, or why it is not one to run.
    public static func spec(_ file: String?, verb: String, caller: Caller, paths: LampDPaths, fail: (String, Int32) -> Never) -> TaskSpec {
        guard let file else { fail("task \(verb) --spec <file.json>", 2) }
        guard let data = FileManager.default.contents(atPath: file) else { fail("cannot read \(file)", 2) }
        switch TaskContract.spec(data) {
        case .success(let read):
            switch checked(read, caller: caller, paths: paths) {
            case .success(let spec): return spec
            case .failure(let why): fail("\(why)", 1)
            }
        case .failure(let error): fail(error.message, 2)
        }
    }
}

/// `lampd agents --runs`: the registry, as a person and a sheet read it.
public enum AgentsCommand {

    struct Row: Encodable {
        let type: String, label: String, installed: Bool, program: String?, folder: String?
        let capabilities: [String], settings: [AgentSetting], models: [String], efforts: [String]
        let session: AgentDescriptor.Session, sessionManagement: AgentDescriptor.SessionManagement?
        let manual: AgentDescriptor.Manual, test: AgentDescriptor.Test
    }

    /// What it runs is there: its program on the `PATH`, its folder's executable; one
    /// that the spec names is the spec's to find.
    static func isInstalled(_ agent: AgentDescriptor, environment: [String: String]) -> Bool {
        if let command = agent.command { return TaskRunner.isProgram(command) }
        guard let program = agent.program else { return true }
        return TaskRunner.locate(program, environment: environment) != nil
    }

    public static func runs(_ agents: Agents, environment: [String: String], json: Bool) -> String {
        let rows = agents.registry.all.map { agent in
            Row(type: agent.type.rawValue, label: agent.label, installed: isInstalled(agent, environment: environment), program: agent.program,
                folder: agent.folder, capabilities: agent.capabilities.map(\.rawValue), settings: agent.settings, models: agent.models, efforts: agent.efforts,
                session: agent.session, sessionManagement: agent.sessionManagement, manual: agent.manual, test: agent.test)
        }
        guard json else {
            let lines = rows.map { row in
                "\(row.type) (\(row.label))" + (row.installed ? "" : ": not installed") + (row.capabilities.isEmpty ? "" : ", takes \(row.capabilities.joined(separator: ", "))")
                    + (row.settings.isEmpty ? "" : "; settings \(row.settings.map(\.name).joined(separator: ", "))")
            }
            return (lines + agents.problems.map { "not read: \($0)" }).joined(separator: "\n")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        struct Wire: Encodable { let agents: [Row], problems: [String] }
        return (try? encoder.encode(Wire(agents: rows, problems: agents.problems))).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}

extension ProbeConfig {
    /// The executor's agent that a hello, or a look, is of.
    mutating func run(by adapter: TaskAdapter) {
        self.adapter = adapter
        switch adapter {
        case .claude: agent = .claude
        case .codex: agent = .codex
        case .gemini: agent = .gemini
        case .nous: agent = .nous
        default: agent = .command
        }
    }

    /// A spec's, as its run would be.
    init(_ spec: TaskSpec) {
        self.init(agent: .command, folder: spec.folder, model: spec.model ?? "", effort: spec.effort ?? "", maxTurns: spec.maxTurns, command: spec.command)
        run(by: spec.adapter)
        settings = spec.settings
        if let configDir = spec.configDir { environment[spec.adapter == .codex ? "CODEX_HOME" : "CLAUDE_CONFIG_DIR"] = configDir }
    }
}

extension AgentsCommand {
    /// `lampd agents test --spec f`: a spec's environment, before anybody uses it
    /// (E-N1). It spends as a role's test does.
    public static func test(_ spec: TaskSpec, paths: LampDPaths, hello: Bool, json: Bool, probe: RoleProbe, unsure: [String] = []) -> TeamCommand.Output {
        if hello, RegistroSwitches(paths: paths).stopped {
            return .init(text: "STOP is on: nothing is started (--no-hello tests without starting the agent)", code: 3)
        }
        var result = probe.test(ProbeConfig(spec), hello: hello)
        result.checks += unsure.map { EnvironmentCheck("run_environment_unsure", .warn, $0) }
        return .init(text: json ? RoleCommand.encoded(result) : RoleCommand.text(result, name: spec.id), code: RoleCommand.code(result))
    }
}
