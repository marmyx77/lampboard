import Foundation
import LampBoardCore
import LampDKit

/// `lampd team`: a team's folder checked, applied or proposed, its wakes, its log and its files.
func teamVerb() -> Never {
    let rest = Array(arguments.dropFirst())
    let output: TeamCommand.Output
    switch rest.first {
    case "check":
        guard rest.count >= 2, !rest[1].hasPrefix("--") else { fail("team check <folder>") }
        output = TeamCommand.check(folder: rest[1], skills: SkillStore(paths: paths).known())
    case "wake":
        guard let project = option("project") else { fail("team wake needs --project") }
        let trigger = option("trigger").map { WakeBrake.Trigger(rawValue: $0) }
        if let trigger, trigger == nil { fail("team wake: --trigger is one of \(WakeBrake.Trigger.allCases.map(\.rawValue).joined(separator: ", "))") }
        output = TeamCommand.wake(paths: paths, project: project, role: option("role"), trigger: trigger ?? nil, by: .current(environment: environment, paths: paths), now: Date())
    case "done":
        guard let project = option("project") else { fail("team done needs --project") }
        let progress: Bool? = arguments.contains("--progress") ? true : (arguments.contains("--no-progress") ? false : nil)
        output = TeamCommand.done(paths: paths, project: project, role: option("role"), failed: arguments.contains("--failed"),
                                  progress: progress, now: Date())
    case "log":
        guard let project = option("project") else { fail("team log needs --project") }
        output = TeamCommand.log(paths: paths, project: project, role: option("role"))
    case "apply":
        guard let folder = option("folder") else { fail("team apply needs --folder") }
        var change: TeamCommand.Change?
        if option("files") == "-" {
            let data = FileHandle.standardInput.readDataToEndOfFile()
            guard let read = try? JSONDecoder().decode(TeamCommand.Change.self, from: data) else {
                fail("team apply --files -: standard input is not {\"files\": {path: text}, \"remove\": [role]}")
            }
            change = read
        }
        if let expect = option("expect") {
            guard change != nil else { fail("team apply --expect goes with --files -") }
            change?.expect = expect
        }
        if let why = RoleGate.applyRefusal(paths: paths, folder: folder, files: change?.files, removing: change?.remove ?? [], caller: .current(environment: environment)) { fail(why, code: 1) }
        if let why = RoleGate.isNew(paths: paths, folder: folder, caller: .current(environment: environment)) {
            output = TeamRegistration(paths: paths).propose(folder: folder, why: why)
        } else {
            output = TeamCommand.apply(paths: paths, folder: folder, change: change, now: Date())
        }
    case "live":
        output = TeamCommand.liveJSON(paths: paths, now: Date())
    case "files":
        guard let folder = option("folder") else { fail("team files needs --folder") }
        output = TeamCommand.files(paths: paths, folder: folder, token: arguments.contains("--token"))
    case "history", "diff", "restore", "account", "roles": output = TeamCommand.said(arguments, paths: paths, environment: environment)
    case "inputs", "export", "install", "preview", "catalog", "inspect", "chat", "primary":
        if let why = RoutineAsker.current(paths: paths).refusal(arguments) { fail(why, code: 1) }
        output = TeamFolderCommand.run(arguments, paths: paths, input: { FileHandle.standardInput.readDataToEndOfFile() }, asker: .current(paths: paths))
            ?? TeamCommand.Output(text: "no such verb", code: 2)
    default:
        fail("team check <folder> | wake --project p [--trigger t] [--role r] | done --project p | log --project p"
             + " | apply --folder f [--files -] | roles --project p [on|off] | live | files --folder f | history|diff|restore --project p | account")
    }
    if output.code == 2 { fail(output.text) }
    print(output.text)
    exit(output.code)
}
