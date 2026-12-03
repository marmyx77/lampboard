import Foundation
import LampBoardCore

/// A role's program: the person's own wrapper of Claude Code, which a run of the role starts in
/// place of the `claude` lampd finds on its PATH. What it is for: a run with the environment the
/// person's own sessions of the role have, their files read and a key taken away, by the same
/// script lines, with no value of theirs in lampd's store or on a command line. The wrapper is
/// given lampd's words to Claude Code, whole, and starts it. The person's word, kept in lampd's
/// store beside the role's other switches, never in a file of the team's that an agent could write.
public enum RolePrograms {
    /// The switch's name in `roleSwitches`.
    static let name = "program"
    static let maxLength = 1024

    /// What the person said of a role; nil when nothing was.
    public static func said(paths: LampDPaths, project: String, role: String) -> String? {
        guard Store.exists(paths), let store = try? Store.open(paths) else { return nil }
        let row = (try? store.read { try $0.get(RoleSwitches.self, "\(project)/\(role)", name) }) ?? nil
        return row?.value
    }

    /// The Claude Code a run starts: its role's program where the person said one, else the one found.
    /// A program said and gone is still the one given: the run fails and says so, never the bare
    /// `claude` without what the program would have given it.
    static func program(_ found: String?, adapter: TaskAdapter, paths: LampDPaths, team: (project: String, role: String)?) -> String? {
        guard adapter == .claude, let team, let own = said(paths: paths, project: team.project, role: team.role) else { return found }
        return own
    }

    /// Why a path cannot be a role's program; nil when it can.
    static func refusal(_ path: String) -> String? {
        guard path.hasPrefix("/") else { return "--program is an absolute path" }
        guard path.count <= maxLength, !path.contains(where: { $0.isNewline || $0 == "\u{0}" }) else { return "--program is one path of at most \(maxLength) characters" }
        guard TaskRunner.isProgram(path) else { return "\(path) is not a file that can be run here" }
        return nil
    }

    /// `lampd role program`: read by anybody, changed by the person alone.
    /// - Parameter program: an absolute path, or `default` to say nothing again; nil only reads.
    public static func run(paths: LampDPaths, project: String, role: String, program: String?, json: Bool, caller: Caller) -> TeamCommand.Output {
        let team = TeamsConfig.load(paths.teamsFile).projects[project]
        guard team?.roles?.contains(role) == true || team?.director == role else { return .init(text: "\(role) is not a role of \(project)", code: 2) }
        if let program {
            if case .agent(let why) = caller { return .init(text: "a role's program is the person's to say (\(why))", code: 2) }
            if program != "default", let why = refusal(program) { return .init(text: why, code: 2) }
            do {
                try Store.open(paths).write { tx in
                    if program == "default" {
                        try tx.query("DELETE FROM roleSwitches WHERE id = ? AND name = ?", [.text("\(project)/\(role)"), .text(name)])
                    } else {
                        try tx.save(RoleSwitches(id: "\(project)/\(role)", name: name, value: program, by: "person", at: tx.at))
                    }
                }
            } catch { return .init(text: "\(error)", code: 1) }
        }
        let now = said(paths: paths, project: project, role: role)
        if json {
            struct Wire: Encodable {
                let program: String?
                func encode(to encoder: Encoder) throws {
                    var c = encoder.container(keyedBy: CodingKeys.self)
                    try c.encode(program, forKey: .program)
                }
                enum CodingKeys: String, CodingKey { case program }
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return .init(text: String(decoding: (try? encoder.encode(Wire(program: now))) ?? Data(), as: UTF8.self), code: 0)
        }
        return .init(text: "\(project)/\(role)'s runs start " + (now.map { "\($0), the person's program, in place of Claude Code" } ?? "the claude on lampd's PATH"), code: 0)
    }
}
