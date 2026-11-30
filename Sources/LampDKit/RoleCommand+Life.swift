import Foundation
import LampBoardCore

extension RoleHireDesk {

    /// `lampd role approve|reject|revise` on this machine.
    public static func answer(_ verb: String, paths: LampDPaths, project: String?, role: String?, note: String?, environment: [String: String]) -> TeamCommand.Output {
        guard let project, let role else { return .init(text: "role \(verb) --project p --role r", code: 2) }
        let words = note.map(LineBreaks.read)?.trimmed.nilIfEmpty
        guard (verb == "revise") == (words != nil) else { return .init(text: "role revise says what to change (--note)", code: 2) }
        return live(paths, environment: environment).answer(project: project, role: role, yes: verb == "approve", note: words, caller: .current(environment: environment))
    }
}

extension RoleCommand {

    /// `lampd role test` on this machine.
    /// - Parameter draft: settings that are not saved, on standard input.
    public static func test(paths: LampDPaths, project: String, role: String?, hello: Bool, json: Bool, draft: Data? = nil, environment: [String: String]) -> TeamCommand.Output {
        let surroundings = RunSurroundings.live(paths: paths, environment: environment)
        let probe = RoleProbe(process: LiveTaskProcess(), trusted: surroundings.environment,
                              log: { FileHandle.standardError.write(Data("lampd: \($0.line)\n".utf8)) })
        if let draft {
            return RoleTrial.test(paths: paths, project: project, role: role, data: draft, hello: hello, json: json, probe: probe, unsure: surroundings.unsure,
                                  caller: .current(environment: environment))
        }
        return test(paths: paths, project: project, role: role, hello: hello, json: json, probe: probe, unsure: surroundings.unsure)
    }

    /// `lampd role resume --project p --all`: every role of the team that the person paused —
    /// one added paused among them — goes on; a hold of its cap, STOP and the project's stop
    /// stay, and are said. The person's alone.
    public static func resumeAll(paths: LampDPaths, project: String, environment: [String: String], caller asking: Caller? = nil) -> TeamCommand.Output {
        let caller = asking ?? Caller.current(environment: environment)
        if case .agent(let why) = caller { return .init(text: "resuming a team's roles is the person's to ask (\(why))", code: 2) }
        guard TeamsConfig.load(paths.teamsFile).projects[project] != nil else { return .init(text: "\(project) has no team in teams.json", code: 2) }
        guard let runs = SystemdRoleRuns(paths: paths, environment: environment) else { return .init(text: "no systemctl on this machine", code: 1) }
        let keeper = RoleKeeper(paths: paths, runs: runs, log: { FileHandle.standardError.write(Data("lampd: \($0)\n".utf8)) })
        do {
            let mine = try keeper.standings(project).filter { $0.holds.contains(.manual) && ($0.state == .paused || $0.state == .pausing) }
            guard !mine.isEmpty else { return .init(text: "no role of \(project) is paused by you", code: 3) }
            var lines: [String] = [], failed = false
            for standing in mine {
                let out = ask(.resume, project: project, role: standing.role, caller: caller, keeper: keeper)
                failed = failed || out.code == 1 || out.code == 2
                lines.append(out.text)
            }
            return .init(text: lines.joined(separator: "\n"), code: failed ? 1 : 0)
        } catch { return .init(text: "\(error)", code: 1) }
    }

    /// `lampd role list|pause|resume|terminate|retry` on this machine; nil when the verb
    /// needs a role and has none.
    public static func life(_ verb: String, paths: LampDPaths, project: String, role: String?, json: Bool,
                            environment: [String: String], caller asking: Caller? = nil) -> TeamCommand.Output? {
        guard let runs = SystemdRoleRuns(paths: paths, environment: environment) else { return .init(text: "no systemctl on this machine", code: 1) }
        let log: (String) -> Void = { FileHandle.standardError.write(Data("lampd: \($0)\n".utf8)) }
        let probe = RoleProbe(process: LiveTaskProcess(), trusted: RunSurroundings.live(paths: paths, environment: environment).environment,
                              log: { log($0.line) })
        let keeper = RoleKeeper(paths: paths, runs: runs, probe: probe, log: log)
        if verb == "list" { return list(project: project, json: json, keeper: keeper) }
        if verb == "show" { return role.map { show(project: project, role: $0, json: json, keeper: keeper) } }
        guard let role, let command = RoleLifecycle.Command(rawValue: verb) else { return nil }
        let caller = asking ?? Caller.current(environment: environment)
        // A role proposed and not answered has nothing to end but its proposal.
        if command == .terminate, keeper.proposed(project).contains(where: { $0.role == role }),
           (try? keeper.standings(project))?.contains(where: { $0.role == role }) == false {
            return RoleHireDesk(paths: paths, keeper: keeper).answer(project: project, role: role, yes: false, caller: caller)
        }
        return ask(command, project: project, role: role, caller: caller, keeper: keeper)
    }
}
