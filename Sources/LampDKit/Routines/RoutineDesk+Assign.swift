// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/agent-assignability.ts, `assertAssignableAgent`, at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a role of teams.json, its life in the engine's store. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

extension RoutineDesk {

    /// Why a role cannot be given work, or nil.
    public func unassignable(_ project: String, _ role: String?) throws -> String? {
        guard let role else { return "a routine with no role is a draft: it runs for nobody" }
        guard let team = TeamsConfig.load(paths.teamsFile).projects[project] else { return nil }
        guard team.roles?.contains(role) == true || team.director == role else { return "\(project) has no role \(role)" }
        let states = try store.read { tx in
            try tx.query("SELECT role, state FROM roles WHERE project = ?", [.text(project)]).reduce(into: [String: RoleState]()) { out, row in
                if let name = row["role"]?.text, let state = row["state"]?.text.flatMap(RoleState.init) { out[name] = state }
            }
        }
        let bosses = team.folder.flatMap { TeamFolder.check(folder: $0).team }?.roles.reduce(into: [String: String]()) { $0[$1.slug] = $1.reportsTo } ?? [:]
        var at: String? = role, seen: Set<String> = []
        while let name = at, seen.insert(name).inserted {
            if let state = states[name], state.isTerminal || state == .terminating || state == .cleaningUp || (name == role && state == .pendingApproval) {
                return name == role ? "\(role) is \(state.rawValue.replacingOccurrences(of: "_", with: " "))" : "\(role) is under \(name), who is \(state.rawValue.replacingOccurrences(of: "_", with: " "))"
            }
            at = bosses[name]
        }
        return nil
    }

    func assignable(_ project: String, _ role: String?) throws {
        if let why = try unassignable(project, role) { throw Problem("cannot be given to \(role ?? "nobody"): \(why)") }
    }
}
