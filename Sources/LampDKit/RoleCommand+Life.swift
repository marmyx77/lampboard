import Foundation
import LampBoardCore

extension RoleHireDesk {

    /// `lampd role approve|reject` on this machine.
    public static func answer(_ verb: String, paths: LampDPaths, project: String?, role: String?, environment: [String: String]) -> TeamCommand.Output {
        guard let project, let role else { return .init(text: "role \(verb) --project p --role r", code: 2) }
        return live(paths, environment: environment).answer(project: project, role: role, yes: verb == "approve", caller: .current(environment: environment))
    }
}

extension RoleCommand {

    /// `lampd role test` on this machine.
    public static func test(paths: LampDPaths, project: String, role: String?, hello: Bool, json: Bool, environment: [String: String]) -> TeamCommand.Output {
        let surroundings = RunSurroundings.live(paths: paths, environment: environment)
        let probe = RoleProbe(process: LiveTaskProcess(), trusted: surroundings.environment,
                              log: { FileHandle.standardError.write(Data("lampd: \($0.line)\n".utf8)) })
        return test(paths: paths, project: project, role: role, hello: hello, json: json, probe: probe, unsure: surroundings.unsure)
    }

    /// `lampd role list|pause|resume|terminate|retry` on this machine; nil when the verb
    /// needs a role and has none.
    public static func life(_ verb: String, paths: LampDPaths, project: String, role: String?, json: Bool,
                            environment: [String: String]) -> TeamCommand.Output? {
        guard let runs = SystemdRoleRuns(paths: paths, environment: environment) else { return .init(text: "no systemctl on this machine", code: 1) }
        let log: (String) -> Void = { FileHandle.standardError.write(Data("lampd: \($0)\n".utf8)) }
        let probe = RoleProbe(process: LiveTaskProcess(), trusted: RunSurroundings.live(paths: paths, environment: environment).environment,
                              log: { log($0.line) })
        let keeper = RoleKeeper(paths: paths, runs: runs, probe: probe, log: log)
        if verb == "list" { return list(project: project, json: json, keeper: keeper) }
        guard let role, let command = RoleLifecycle.Command(rawValue: verb) else { return nil }
        let caller = Caller.current(environment: environment)
        // A role proposed and not answered has nothing to end but its proposal.
        if command == .terminate, keeper.proposed(project).contains(where: { $0.role == role }),
           (try? keeper.standings(project))?.contains(where: { $0.role == role }) == false {
            return RoleHireDesk(paths: paths, keeper: keeper).answer(project: project, role: role, yes: false, caller: caller)
        }
        return ask(command, project: project, role: role, caller: caller, keeper: keeper)
    }
}
