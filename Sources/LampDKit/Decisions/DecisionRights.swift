import Foundation
import LampBoardCore

/// What a decision's proposer may touch, read again at the very moment an effect is done: the
/// person said yes to it, and it is still no more than its proposer may (A-D05, A-D07).
struct DecisionRights {
    let paths: LampDPaths
    let origin: Engine.Decision

    /// Why not, or nil. Fails closed: what cannot be read is a no.
    func refusal(_ items: [String], roles: [String], _ state: RegistroState, _ tx: StoreTransaction) throws -> String? {
        if RegistroSwitches(paths: paths).stopped(project: origin.project) { return "STOP is on" }
        if let role = origin.role {
            // What cannot be read, or is no more, is a no.
            guard let data = FileManager.default.contents(atPath: paths.teamsFile), let teams = try? JSONDecoder().decode([String: TeamsConfig.Team].self, from: data) else {
                return "the teams cannot be read: nothing a role proposed is done"
            }
            guard let team = teams[origin.project] else { return "\(origin.project) has no team any more" }
            guard (team.roles ?? []).contains(role) else { return "\(origin.project) has no role \(role) any more" }
        }
        if let role = origin.role, let row = try Self.role(origin.project, role, tx), ![.ready, .preparing, .verifying].contains(row.state) {
            return "\(origin.project)/\(role) is \(row.state.rawValue)"
        }
        let scope = RunScope(project: origin.project, role: origin.role)
        for id in items {
            guard state[id] != nil else { return "\(id) is not there" }
            if let why = scope.refusal(["item", "say", "--item", id, "--text", "x"], state: { state }, product: { _ in nil }) { return why }
        }
        for role in roles {
            let known = TeamsConfig.load(paths.teamsFile).projects[origin.project]?.roles ?? []
            guard known.contains(role) else { return "\(origin.project) has no role \(role)" }
            if let row = try Self.role(origin.project, role, tx), [.terminating, .cleaningUp, .terminated, .rejected].contains(row.state) { return "\(origin.project)/\(role) is \(row.state.rawValue)" }
        }
        return nil
    }

    private static func role(_ project: String, _ role: String, _ tx: StoreTransaction) throws -> Engine.Role? {
        try tx.all(Engine.Role.self, where: "project = ? AND role = ?", [.text(project), .text(role)]).first
    }
}
