import Foundation
import LampBoardCore

/// A role's engine (E-E33): the person's word, kept in lampd's own store beside the role's
/// other switches, never in a file of the team's that an agent could write. None said is
/// ACP; a word said is the engine its runs start on, every time.
public enum RoleEngines {
    /// The switch's name in `roleSwitches`.
    static let name = "engine"

    /// What the person said of a role; nil when nothing was.
    public static func said(paths: LampDPaths, project: String, role: String) -> ClaudeEngine? {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return nil }
        let row = (try? store.read { try $0.get(RoleSwitches.self, "\(project)/\(role)", name) }) ?? nil
        return row.flatMap { ClaudeEngine(rawValue: $0.value) }
    }

    /// The engine a role's runs start on, and whether it was said.
    public static func selection(paths: LampDPaths, project: String, role: String) -> ClaudeEngine.Selection {
        said(paths: paths, project: project, role: role).map { .init($0, explicit: true) } ?? .init(ClaudeEngine.fallback, explicit: false)
    }

    /// A spec with its role's engine, where the spec says none: what a run starts on is
    /// written on it, and its result says it.
    static func placed(_ spec: TaskSpec, paths: LampDPaths, team: (project: String, role: String)?) -> TaskSpec {
        guard spec.adapter == .claude, spec.text(ClaudeEngine.setting) == nil, let team,
              let engine = said(paths: paths, project: team.project, role: team.role) else { return spec }
        var out = spec
        out.settings = (out.settings ?? [:]).merging([ClaudeEngine.setting: .string(engine.rawValue)]) { $1 }
        return out
    }

    /// `lampd role engine`: read by anybody, changed by the person alone.
    /// - Parameter engine: `acp`, `cli`, or `default` to say nothing again; nil only reads.
    public static func run(paths: LampDPaths, project: String, role: String, engine: String?, json: Bool, caller: Caller) -> TeamCommand.Output {
        guard TeamsConfig.load(paths.teamsFile).projects[project]?.roles?.contains(role) == true else { return .init(text: "\(role) is not a role of \(project)", code: 2) }
        if let engine {
            if case .agent(let why) = caller { return .init(text: "a role's engine is the person's to say (\(why))", code: 2) }
            guard engine == "default" || ClaudeEngine(rawValue: engine) != nil else { return .init(text: "--engine is acp, cli or default", code: 2) }
            do {
                try Store.open(paths).write { tx in
                    if engine == "default" {
                        try tx.query("DELETE FROM roleSwitches WHERE id = ? AND name = ?", [.text("\(project)/\(role)"), .text(name)])
                    } else {
                        try tx.save(RoleSwitches(id: "\(project)/\(role)", name: name, value: engine, by: "person", at: tx.at))
                    }
                }
            } catch { return .init(text: "\(error)", code: 1) }
        }
        let now = selection(paths: paths, project: project, role: role)
        if json {
            return .init(text: #"{"engine":"\#(now.engine.rawValue)","explicit":\#(now.explicit)}"#, code: 0)
        }
        return .init(text: "\(project)/\(role) runs Claude Code on \(now.engine == .acp ? "ACP" : "the command line")" + (now.explicit ? "" : ", the default"), code: 0)
    }
}
