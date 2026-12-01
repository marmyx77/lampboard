import Foundation
import LampBoardCore

/// A role's model (E-N6): the person's word, kept in lampd's own store beside the role's
/// other switches, never in a file of the team's that an agent could write. Said, every run
/// of the role starts on it; none said, the run takes its team's or its agent's default.
public enum RoleModels {
    /// The switch's name in `roleSwitches`.
    static let name = "model"

    /// What the person said of a role; nil when nothing was.
    public static func said(paths: LampDPaths, project: String, role: String) -> String? {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return nil }
        let row = (try? store.read { try $0.get(RoleSwitches.self, "\(project)/\(role)", name) }) ?? nil
        return row?.value
    }

    /// The role's model, as lampd keeps it; what a picker offers is the Core's list for its agent.
    public static func selection(paths: LampDPaths, project: String, role: String) -> RoleModel {
        RoleModel(model: said(paths: paths, project: project, role: role))
    }

    /// A spec with its role's model, where the person said one: it wins over the team's.
    static func placed(_ spec: TaskSpec, paths: LampDPaths, team: (project: String, role: String)?) -> TaskSpec {
        guard [TaskAdapter.claude, .codex, .gemini, .nous].contains(spec.adapter), let team, let model = said(paths: paths, project: team.project, role: team.role) else { return spec }
        var out = spec
        out.model = model
        return out
    }

    /// `lampd role model`: read by anybody, changed by the person alone.
    /// - Parameter model: a model's name, or `default` to say nothing again; nil only reads.
    public static func run(paths: LampDPaths, project: String, role: String, model: String?, json: Bool, caller: Caller) -> TeamCommand.Output {
        let team = TeamsConfig.load(paths.teamsFile).projects[project]
        guard team?.roles?.contains(role) == true || team?.director == role else { return .init(text: "\(role) is not a role of \(project)", code: 2) }
        if let model {
            if case .agent(let why) = caller { return .init(text: "a role's model is the person's to say (\(why))", code: 2) }
            guard model == "default" || RoleModel.isName(model) else { return .init(text: "--model is a model's name, or default", code: 2) }
            do {
                try Store.open(paths).write { tx in
                    if model == "default" {
                        try tx.query("DELETE FROM roleSwitches WHERE id = ? AND name = ?", [.text("\(project)/\(role)"), .text(name)])
                    } else {
                        try tx.save(RoleSwitches(id: "\(project)/\(role)", name: name, value: model, by: "person", at: tx.at))
                    }
                }
            } catch { return .init(text: "\(error)", code: 1) }
        }
        let now = selection(paths: paths, project: project, role: role)
        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            return .init(text: String(decoding: (try? encoder.encode(now)) ?? Data(), as: UTF8.self), code: 0)
        }
        return .init(text: "\(project)/\(role) runs on " + (now.model ?? "its team's or its agent's default model"), code: 0)
    }
}
