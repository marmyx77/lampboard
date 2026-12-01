import Foundation
import LampBoardCore

/// `lampd team roles --project p [on|off]`: whether a team's roles start by themselves (D404).
///
/// The person's gesture alone: refused to an agent's shell (`PersonOnly`) and to a run. On, it
/// is the team running: lampd's engine looks at the Registro (`registro`), runs (`executor`),
/// and runs this project (`teams`), and every role of the team is woken by what is its own —
/// its clock, the work given to it, a comment on it, an answer, what it waited for. Off, its
/// director alone, as in 3.0.
extension TeamCommand {

    public static func roles(paths: LampDPaths, project: String, word: String?, by: String, now: Date) -> Output {
        let teams = TeamsConfig.load(paths.teamsFile)
        guard let team = teams.projects[project] else { return Output(text: "\(project) has no team in teams.json", code: 2) }
        guard let word else { return Output(text: rolesState(paths, project: project, team: team), code: 0) }
        guard [RoleSwitch.on, RoleSwitch.off].contains(word) else { return Output(text: "team roles: on or off", code: 2) }
        do {
            try TaskLedger(paths: paths).transact(now: now) { tx in try tx.set(RoleSwitch.name(project: project), to: word, by: by) }
            if word == RoleSwitch.on { try LampDConfig.run(project: project, path: paths.configFile) }
        } catch { return Output(text: "nothing was changed: \(error)", code: 1) }
        return Output(text: rolesState(paths, project: project, team: team), code: 0)
    }

    /// What lampd does with the team now, in one sentence.
    static func rolesState(_ paths: LampDPaths, project: String, team: TeamsConfig.Team) -> String {
        let config = LampDConfig.load(paths.configFile).config
        let on = TeamWaker.runsRoles(paths, project: project)
        guard config.registro, config.executor, config.teams.contains(project) else {
            return "\(project): lampd's engine does not run it (lampd team roles on --project \(project) turns it on)"
        }
        return on ? "\(project): every role starts by itself, on its clock, the work given to it, a comment, an answer"
            : "\(project): its director alone starts by itself; the other roles' wakes wait (lampd team roles on --project \(project))"
    }
}

extension LampDConfig {

    /// The engine on for a project: `registro`, `executor`, and the project in `teams`, the
    /// rest of the file as it was. Written whole or not at all.
    static func run(project: String, path: String) throws {
        var object: [String: Any] = [:]
        if let data = FileManager.default.contents(atPath: path) {
            guard let read = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                throw ConfigRefused(description: "\(path) is not a JSON object: mend it first")
            }
            object = read
        }
        var teams = (object["teams"] as? [String]) ?? []
        if object["teams"] != nil, object["teams"] as? [String] == nil { throw ConfigRefused(description: "\(path): teams is not a list") }
        if !teams.contains(project) { teams.append(project) }
        object["teams"] = teams.sorted()
        object["registro"] = true
        object["executor"] = true
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        try LampDPaths.makeDirectory((path as NSString).deletingLastPathComponent)
        try (data + Data("\n".utf8)).write(to: URL(fileURLWithPath: path), options: .atomic)
    }

    struct ConfigRefused: Error, CustomStringConvertible { let description: String }
}
