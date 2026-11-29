import Foundation
import LampBoardCore

/// `lampd role`: a team's role, one at a time.
///
///   lampd role test --project p [--role r] [--no-hello] [--json]
///                  the role's environment tested as `RoleProbe` says: exit 0 when
///                  nothing failed, 3 when something is to be looked at, 1 when it failed
public enum RoleCommand {

    /// How a role of a registered team would run, or why that cannot be told.
    public static func config(paths: LampDPaths, project: String, role: String?) -> Result<(role: String, config: ProbeConfig), LampDError> {
        func no(_ why: String) -> Result<(role: String, config: ProbeConfig), LampDError> { .failure(.io(why)) }
        guard let team = TeamsConfig.load(paths.teamsFile).projects[project] else { return no("\(project) has no team in teams.json") }
        guard let folder = team.folder else { return no("\(project) names no folder in teams.json") }
        guard let slug = role ?? team.director else { return no("\(project) has no director: say --role") }
        guard let package = TeamFolder.check(folder: folder).team else { return no("\(project)'s team folder has problems: lampd team check \(folder)") }
        guard let found = package.role(slug) else { return no("\(slug) is not a role of \(project)") }
        // The director runs by the adapter teams.json names, as the waker starts it.
        let byCommand = slug == team.director && team.adapter == .command
        var config = ProbeConfig(agent: byCommand ? .command : AgentChoice(found.settings.agent), folder: folder, maxTurns: team.maxTurns)
        if let configDir = team.configDir { config.environment["CLAUDE_CONFIG_DIR"] = configDir }
        config.command = team.command
        return .success((slug, config))
    }

    public static func test(paths: LampDPaths, project: String, role: String?, hello: Bool, json: Bool, probe: RoleProbe) -> TeamCommand.Output {
        // A test spends: STOP holds it as it holds everything else.
        if hello, RegistroSwitches(paths: paths).stopped(project: project) {
            return .init(text: "\(project) is stopped: nothing is started (--no-hello tests without starting the agent)", code: 3)
        }
        switch config(paths: paths, project: project, role: role) {
        case .failure(let error): return .init(text: "\(error)", code: 2)
        case .success(let (slug, config)):
            let result = probe.test(config, hello: hello)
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
