import Foundation
import LampBoardCore

/// A role's effort (T-L29), as Paperclip keeps an agent's `effort` in its adapter's settings: the
/// person's word in lampd's own store beside the role's model, never in a file an agent could
/// write. Said, every Claude Code run of the role starts with it; none said, the team's.
public enum RoleEffortKept {
    /// The switch's name in `roleSwitches`.
    static let name = "effort"

    public static func said(paths: LampDPaths, project: String, role: String) -> String? {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return nil }
        let row = (try? store.read { try $0.get(RoleSwitches.self, "\(project)/\(role)", name) }) ?? nil
        return row?.value
    }

    public static func selection(paths: LampDPaths, project: String, role: String) -> RoleEffort {
        RoleEffort(effort: said(paths: paths, project: project, role: role))
    }

    /// A spec with its role's effort, where the person said one: it wins over the team's.
    static func placed(_ spec: TaskSpec, paths: LampDPaths, team: (project: String, role: String)?) -> TaskSpec {
        guard spec.adapter == .claude, let team, let effort = said(paths: paths, project: team.project, role: team.role) else { return spec }
        var out = spec
        out.effort = effort
        return out
    }

    /// `effort` from the Mac: read by anybody, changed by the person alone.
    /// - Parameter effort: one of the model's efforts, or `default` to say nothing again; nil only reads.
    public static func run(paths: LampDPaths, project: String, role: String, effort: String?, caller: Caller) -> TeamCommand.Output {
        let team = TeamsConfig.load(paths.teamsFile).projects[project]
        guard team?.roles?.contains(role) == true || team?.director == role else { return .init(text: "\(role) is not a role of \(project)", code: 2) }
        if let effort {
            if case .agent(let why) = caller { return .init(text: "a role's effort is the person's to say (\(why))", code: 2) }
            // The efforts of the model it runs: its own, else its team's.
            let model = RoleModels.said(paths: paths, project: project, role: role) ?? team?.model ?? ""
            let known = RoleEfforts.choices(agent: "claude", model: model)
            guard effort == "default" || known.contains(effort) else {
                return .init(text: known.isEmpty ? "\(model) takes no effort" : "\(effort) is not an effort of \(model.isEmpty ? "Claude Code" : model): \(known.joined(separator: ", "))", code: 2)
            }
            do {
                try Store.open(paths).write { tx in
                    if effort == "default" {
                        try tx.query("DELETE FROM roleSwitches WHERE id = ? AND name = ?", [.text("\(project)/\(role)"), .text(name)])
                    } else {
                        try tx.save(RoleSwitches(id: "\(project)/\(role)", name: name, value: effort, by: "person", at: tx.at))
                    }
                }
            } catch { return .init(text: "\(error)", code: 1) }
        }
        let now = said(paths: paths, project: project, role: role)
        return .init(text: "\(project)/\(role) thinks with " + (now.map { "effort \($0)" } ?? "its team's effort"), code: 0)
    }
}
