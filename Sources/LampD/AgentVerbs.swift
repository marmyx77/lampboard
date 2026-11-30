import Foundation
import LampBoardCore
import LampDKit

/// `lampd agents`: what a session and the executor can run here, a spec tried, and what the
/// person lets a role be run by.
func agentsVerb() {
    let caller = Caller.current(environment: environment)
    let json = arguments.contains("--json")
    func finish(_ output: TeamCommand.Output) -> Never {
        if output.code == 2 { fail(output.text) }
        print(output.text)
        exit(output.code)
    }
    switch arguments.dropFirst().first {
    case "test":
        let (probe, unsure) = RoleProbe.live(paths: paths, config: config, environment: environment)
        let spec = SpecGate.spec(option("spec"), verb: "test", caller: caller, paths: paths) { fail($0, code: $1) }
        finish(AgentsCommand.test(spec, paths: paths, hello: !arguments.contains("--no-hello"), json: json, probe: probe, unsure: unsure))
    case "allow", "disallow":
        finish(AgentsCommand.grant(allow: arguments[1] == "allow", agent: option("agent"), project: option("project"), role: option("role"), paths: paths,
                                   caller: bound?.scope == nil ? caller : .agent("run inside a role's run"), now: Date()))
    default: break
    }
    // What the Mac and the phone ask before a session starts here (r5.3 §21):
    // one JSON line. A configuration with an agent written wrong says so on
    // standard error, and the rest still answer.
    if let configProblem { FileHandle.standardError.write(Data("lampd: \(configProblem)\n".utf8)) }
    print(arguments.contains("--runs") ? AgentsCommand.runs(AgentFolders.load(paths), environment: environment, json: json)
        : AgentRoster.json(config.offeredAgents(path: environment["PATH"], home: paths.home)))
}
