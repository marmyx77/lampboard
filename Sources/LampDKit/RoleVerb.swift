import Foundation
import LampBoardCore

/// The words of `lampd role`, read off the command line (`LampDArguments` has checked
/// them) and given to who answers.
public enum RoleVerb {

    static let usage = "role test|list|show|pause|resume|terminate|retry|clear|model|program|approve|reject|revise|proposals|may|engine|duplicate|purge|draft|chart|files|read|write|remove --project p [--role r] | template"

    /// - Returns: what is said, and a file's bytes when one was asked for.
    public static func run(_ arguments: [String], paths: LampDPaths, environment: [String: String]) -> (TeamCommand.Output, Data?) {
        func option(_ name: String) -> String? {
            arguments.firstIndex(of: "--" + name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        }
        func every(_ name: String) -> [String] { arguments.indices.filter { arguments[$0] == "--" + name && $0 + 1 < arguments.count }.map { arguments[$0 + 1] } }
        func flag(_ name: String) -> Bool { arguments.contains("--" + name) }
        func no(_ why: String) -> (TeamCommand.Output, Data?) { (.init(text: why, code: 2), nil) }
        func said(_ output: TeamCommand.Output) -> (TeamCommand.Output, Data?) { (output, nil) }
        let verb = arguments.dropFirst().first ?? ""
        let caller = Caller.current(environment: environment)
        // What does not come back is said twice.
        let twice = ["terminate": "role terminate ends the role, and it does not come back: say --yes", "purge": "role purge takes the role off the books: say --yes",
                     "remove": "role remove takes the file away: say --yes"]
        if let why = twice[verb], !flag("yes") { return no(why) }
        switch verb {
        case "draft": return draft(arguments, paths: paths, environment: environment, caller: caller, option: option)
        case "template": return said(RoleCommand.template(option("name"), as: option("as") ?? "", project: option("project") ?? "this project"))
        default: break
        }
        guard let project = option("project") else { return no(LampDArguments.verbs.contains { $0.path == ["role", verb] } ? "role \(verb) needs --project" : usage) }
        let role = option("role")
        switch verb {
        case "test":
            guard option("draft") == nil || option("draft") == "-" else { return no("role test --draft takes only -, the standard input") }
            let draft = option("draft") == nil ? nil : FileHandle.standardInput.readData(ofLength: 64 * 1024)
            return said(RoleCommand.test(paths: paths, project: project, role: role, hello: !flag("no-hello"), json: flag("json"), draft: draft, environment: environment))
        case "resume" where flag("all"):
            guard role == nil else { return no("role resume takes --role or --all, not both") }
            return said(RoleCommand.resumeAll(paths: paths, project: project, environment: environment))
        case "list", "show", "pause", "resume", "terminate", "retry":
            guard let out = RoleCommand.life(verb, paths: paths, project: project, role: role, json: flag("json"), environment: environment) else { return no("role \(verb) needs --role") }
            return said(out)
        case "approve", "reject", "revise": return said(RoleHireDesk.answer(verb, paths: paths, project: project, role: role, note: option("note"), environment: environment))
        case "proposals": return said(RoleCommand.proposals(paths: paths, project: project, all: flag("all"), json: flag("json")))
        case "chart": return said(RoleCommand.chart(paths: paths, project: project, role: role, json: flag("json")))
        default: break
        }
        guard let role else { return no("role \(verb) needs --project and --role") }
        switch verb {
        case "may":
            guard option("propose").map({ ["on", "off"].contains($0) }) ?? true else { return no("--propose is on or off") }
            let patch = RoleSwitches.Patch(allow: every("allow"), deny: every("deny"), reset: every("reset"), assign: option("assign"), propose: option("propose").map { $0 == "on" })
            return said(RoleSwitches.may(paths: paths, project: project, role: role, patch: patch, json: flag("json"), caller: caller))
        case "model": return said(RoleModels.run(paths: paths, project: project, role: role, model: option("model"), json: flag("json"), caller: caller))
        case "program": return said(RolePrograms.run(paths: paths, project: project, role: role, program: option("program"), json: flag("json"), caller: caller))
        case "clear": return said(RoleClear.run(paths: paths, project: project, role: role, caller: caller))
        case "engine": return said(RoleEngines.run(paths: paths, project: project, role: role, engine: option("engine"), json: flag("json"), caller: caller))
        case "duplicate": return said(RoleCommand.duplicate(paths: paths, project: project, role: role, caller: caller))
        case "purge": return said(RolePurge.run(paths: paths, project: project, role: role, caller: caller))
        case "files": return files(.list(json: flag("json")))
        case "read", "write", "remove":
            guard let path = option("path") else { return no("role \(verb) needs --path") }
            switch verb {
            case "read": return files(.read(path))
            case "remove": return files(.remove(path, expect: option("expect")))
            default: return files(.write(path, FileHandle.standardInput.readData(ofLength: RoleBundle.maxBytes + 1), expect: option("expect")))
            }
        default: return no(usage)
        }
        func files(_ ask: RoleCommand.FileAsk) -> (TeamCommand.Output, Data?) {
            let (output, data) = RoleCommand.files(paths: paths, project: project, role: role, ask: ask, caller: caller)
            return (output, data)
        }
    }

    static func draft(_ arguments: [String], paths: LampDPaths, environment: [String: String], caller: Caller, option: (String) -> String?) -> (TeamCommand.Output, Data?) {
        guard arguments.count > 2 else { return (.init(text: "role draft new|list|show|set|test|finish|drop", code: 2), nil) }
        return (RoleCommand.draft(
            arguments[2], paths: paths, project: option("project"), id: option("id"), name: option("name"), expecting: option("expect").flatMap(Int.init),
            data: { FileHandle.standardInput.readData(ofLength: RoleBundle.maxBytes + 1) }, hello: !arguments.contains("--no-hello"), json: arguments.contains("--json"), caller: caller,
            probe: { RoleProbe(process: LiveTaskProcess(), trusted: RunSurroundings.live(paths: paths, environment: environment).environment) },
            hire: { RoleHireDesk.live(paths, environment: environment).run($0) }), nil)
    }
}
