import Foundation
import LampBoardCore

/// `lampd role`: a team's role, one at a time.
///
///   lampd role test --project p [--role r] [--no-hello] [--json]
///                  the role's environment tested as `RoleProbe` says: exit 0 when
///                  nothing failed, 3 when something is to be looked at, 1 when it failed
///   lampd role list --project p [--json]             each role as it stands, and what holds it
///   lampd role pause|resume|terminate --project p --role r   its runs stopped and proven gone; on again; over
///   lampd role retry --project p --role r            what is parked or failed is tried again, now; the test spends
public enum RoleCommand {

    /// The person's word on one role: asked, carried out as far as it goes now, and said.
    public static func ask(_ command: RoleLifecycle.Command, project: String, role: String, caller: Caller, keeper: RoleKeeper) -> TeamCommand.Output {
        do {
            let asked = try keeper.command(command, project: project, role: role, caller: caller)
            // An ended primary is nobody's primary any more; a paused one stays (T-O12).
            if command == .terminate { try ChatDesk.unprimary(project: project, role: role, paths: keeper.paths) }
            // Only a retry is a yes to the test, which spends.
            if asked.state.isPending { try keeper.pass(only: asked.id, trying: command == .retry) }
            let now = try keeper.standings(project).first { $0.role == role } ?? asked
            // A retry that made a hired role ready settles the one yes that asked for it, at once (T-H05).
            if command == .retry, now.state == .ready, Store.exists(keeper.paths) {
                try RoleHireDesk(paths: keeper.paths, keeper: keeper, now: keeper.now).settle(try Store.open(keeper.paths))
            }
            return .init(text: line(now, RoleGate(paths: keeper.paths)), code: now.state.isPending && command != .retry ? 3 : now.error == nil ? 0 : 1)
        } catch let refusal as RoleKeeper.Refusal {
            return .init(text: refusal.description, code: 2)
        } catch { return .init(text: "\(error)", code: 1) }
    }

    static func line(_ s: RoleStanding, _ gate: RoleGate) -> String {
        // T-L20: a role whose last run failed reads as its JSON shows it, as Paperclip's status does.
        var out = "\(s.id): \(s.status == .error ? RoleLifecycle.Status.error.rawValue : s.state.rawValue)"
        if !s.state.mayBePurged, let held = RoleHold.sentence(s.holds(with: gate.switches(s.project))) { out += ". " + held }
        if let why = s.operation?.pendingReason, s.state.isPending { out += ". Waiting: " + why }
        if let error = s.error { out += ". " + error }
        return out
    }

    public static func list(project: String, json: Bool, keeper: RoleKeeper) -> TeamCommand.Output {
        do {
            let gate = RoleGate(paths: keeper.paths)
            let all = try keeper.standings(project)
            guard !all.isEmpty else { return .init(text: "\(project) has no roles", code: 3) }
            guard json else {
                let waiting = keeper.proposed(project).map { "\(project)/\($0.role): proposed, waits for your yes (\($0.item))" }
                return .init(text: (all.map { line($0, gate) } + waiting).joined(separator: "\n"), code: 0)
            }
            struct Wire: Encodable {
                let role: String, state: RoleState, shown: RoleLifecycle.Status, holds: [RoleHold], version: Int, error: String?, startable: Bool
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let wire = all.map { s in
                Wire(role: s.role, state: s.state, shown: s.status, holds: s.holds(with: gate.switches(project)), version: s.version, error: s.error,
                     startable: gate.ask(project, s.role).goes)
            }
            return .init(text: String(decoding: try encoder.encode(wire), as: UTF8.self), code: 0)
        } catch { return .init(text: "\(error)", code: 1) }
    }

    /// How a role of a registered team would run, or why that cannot be told.
    public static func config(paths: LampDPaths, project: String, role: String?) -> Result<(role: String, config: ProbeConfig), LampDError> {
        func no(_ why: String) -> Result<(role: String, config: ProbeConfig), LampDError> { .failure(.io(why)) }
        guard let team = TeamsConfig.load(paths.teamsFile).projects[project] else { return no("\(project) has no team in teams.json") }
        guard let folder = team.folder else { return no("\(project) names no folder in teams.json") }
        guard let slug = role ?? team.director else { return no("\(project) has no director: say --role") }
        guard let package = TeamFolder.check(folder: folder).team else { return no("\(project)'s team folder has problems: lampd team check \(folder)") }
        guard let found = package.role(slug), team.roles?.contains(slug) ?? true else { return no("\(slug) is not a role of \(project)") }
        // The director runs by the adapter teams.json names, as the waker starts it.
        var config = base(team, agent: AgentChoice(found.settings.agent), folder: folder, paths: paths)
        if slug == team.director, let adapter = team.adapter { config.run(by: adapter) }
        if slug == team.director {
            config.model = team.model ?? ""
            config.effort = team.effort ?? ""
            config.settings = team.settings
        } else if config.agent == .nous {
            // Its program and its provider are the team's settings, as its runs are given them.
            config.settings = team.settings
        }
        if let configDir = team.configDir, let name = accountVariable(config.agent) { config.environment[name] = configDir }
        config.project = project
        config.role = slug
        return .success((slug, config))
    }

    /// What every role of a team runs with: its folder, its account, its turns.
    static func base(_ team: TeamsConfig.Team, agent: AgentChoice, folder: String, paths: LampDPaths) -> ProbeConfig {
        var config = ProbeConfig(agent: agent, folder: folder, maxTurns: team.maxTurns)
        if let configDir = team.configDir, let name = accountVariable(agent) { config.environment[name] = configDir }
        config.command = team.command
        return config
    }

    /// The variable an agent's account folder is given by; none for one that takes no folder.
    static func accountVariable(_ agent: AgentChoice) -> String? {
        switch agent {
        case .codex: return "CODEX_HOME"
        case .claude: return "CLAUDE_CONFIG_DIR"
        case .nous: return NousNames.home
        default: return nil
        }
    }

    public static func test(paths: LampDPaths, project: String, role: String?, hello: Bool, json: Bool, probe: RoleProbe,
                            unsure: [String] = []) -> TeamCommand.Output {
        // A test spends: STOP holds it as it holds everything else.
        if hello, RegistroSwitches(paths: paths).stopped(project: project) {
            return .init(text: "\(project) is stopped: nothing is started (--no-hello tests without starting the agent)", code: 3)
        }
        switch config(paths: paths, project: project, role: role) {
        case .failure(let error): return .init(text: "\(error)", code: 2)
        case .success(let (slug, config)):
            var result = probe.charged(to: paths).test(config, hello: hello)
            result.checks += unsure.map { EnvironmentCheck("run_environment_unsure", .warn, $0) }
            return .init(text: json ? encoded(result) : text(result, name: "\(project)/\(slug)"), code: code(result))
        }
    }

    static func code(_ test: EnvironmentTest) -> Int32 {
        switch test.status {
        case .pass: return 0
        case .warn: return 3
        case .fail: return 1
        }
    }

    static func encoded(_ test: EnvironmentTest) -> String {
        struct Wire: Encodable { let status: EnvironmentTest.Status, agent: String, ran: Bool, testedAt: Date, checks: [EnvironmentCheck] }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let wire = Wire(status: test.status, agent: test.agent, ran: test.ran, testedAt: test.testedAt, checks: test.checks)
        return (try? encoder.encode(wire)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    static func text(_ test: EnvironmentTest, name: String) -> String {
        var lines = ["\(name) (\(test.agent)): \(test.status.rawValue)\(test.ran ? "" : ", the agent was not started")"]
        for check in test.checks {
            let mark = check.level == .error ? "✗" : check.level == .warn ? "!" : "✓"
            lines.append("\(mark) \(check.message)" + (check.detail.map { " \($0)" } ?? ""))
            if let hint = check.hint, check.level != .info { lines.append("  \(hint)") }
        }
        return lines.joined(separator: "\n")
    }
}
