import Foundation
import LampBoardCore
import LampDKit

/// `lampd role`: a team's role, one at a time.
func roleVerb() {
    let output: TeamCommand.Output
    switch arguments.dropFirst().first {
    case "test":
        guard let project = option("project") else { fail("role test --project p [--role r] [--no-hello] [--json]") }
        let (probe, unsure) = RoleProbe.live(paths: paths, config: config, environment: environment)
        output = RoleCommand.test(paths: paths, project: project, role: option("role"), hello: !arguments.contains("--no-hello"),
                                  json: arguments.contains("--json"), probe: probe, unsure: unsure)
    case "list", "pause", "resume", "terminate", "retry":
        let verb = arguments[1]
        guard let project = option("project") else { fail("role \(verb) needs --project") }
        guard let runs = SystemdRoleRuns(paths: paths, environment: environment) else { fail("no systemctl on this machine", code: 1) }
        let log: (String) -> Void = { FileHandle.standardError.write(Data("lampd: \($0)\n".utf8)) }
        let keeper = RoleKeeper(paths: paths, runs: runs, probe: RoleProbe.live(paths: paths, config: config, environment: environment).probe, log: log)
        if verb == "list" {
            output = RoleCommand.list(project: project, json: arguments.contains("--json"), keeper: keeper)
        } else {
            guard let role = option("role"), let command = RoleLifecycle.Command(rawValue: verb) else { fail("role \(verb) needs --role") }
            output = RoleCommand.ask(command, project: project, role: role, caller: .current(environment: environment), keeper: keeper)
        }
    case "chart":
        guard let project = option("project") else { fail("role chart needs --project") }
        output = RoleCommand.chart(paths: paths, project: project, role: option("role"), json: arguments.contains("--json"))
    case "files", "read", "write", "remove":
        let verb = arguments[1]
        guard let project = option("project"), let role = option("role"), verb == "files" || option("path") != nil else {
            fail("role \(verb) needs --project and --role\(verb == "files" ? "" : " and --path")")
        }
        let path = option("path") ?? ""
        let ask: RoleCommand.FileAsk = verb == "files" ? .list(json: arguments.contains("--json")) : verb == "read" ? .read(path) : verb == "remove" ? .remove(path)
            : .write(path, FileHandle.standardInput.readData(ofLength: RoleBundle.maxBytes + 1))
        let (said, data) = RoleCommand.files(paths: paths, project: project, role: role, ask: ask, caller: .current(environment: environment))
        if let data {
            FileHandle.standardOutput.write(data)
            exit(0)
        }
        output = said
    default:
        fail("role test|list|pause|resume|terminate|retry|chart|files|read|write|remove --project p [--role r]")
    }
    if output.code == 2 { fail(output.text) }
    print(output.text)
    exit(output.code)
}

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
        let spec = SpecGate.spec(option("spec"), verb: "test", caller: caller) { fail($0, code: $1) }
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
