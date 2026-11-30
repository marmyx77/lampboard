// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/agent-deletion.ts at dadbc495 (`deleteAgentDependencies`: refused
// while cost history names the agent or its runs). MIT, Copyright (c) 2025 Paperclip AI.
// Changed: what a role spent is never taken away, so neither are its runs. See
// Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A role taken off the books (T-L19): only one that is over, in no team, and that cost
/// nothing. Its folder, moved aside when it left, is not touched.
public enum RolePurge {

    public static func run(paths: LampDPaths, project: String, role: String, caller: Caller) -> TeamCommand.Output {
        if case .agent(let why) = caller { return .init(text: "removing a role for good is the person's to ask (\(why))", code: 2) }
        let id = "\(project)/\(role)"
        let inTeam = TeamsConfig.load(paths.teamsFile).projects[project]
        guard inTeam?.roles?.contains(role) != true, inTeam?.folder.map({ FileManager.default.fileExists(atPath: "\($0)/agents/\(role)/\(RoleBundle.entry)") }) != true else {
            return .init(text: "\(role) is still in \(project)'s team: take it out of the team first (Change team)", code: 2)
        }
        guard Store.exists(paths) else { return .init(text: "\(id) is not kept: there is nothing to remove", code: 2) }
        do {
            try Store.open(paths).write { tx in try purge(tx, id: id, project: project, role: role) }
            return .init(text: "\(id) is removed for good", code: 0)
        } catch let refusal as RoleKeeper.Refusal { return .init(text: refusal.description, code: 2) } catch { return .init(text: "\(error)", code: 1) }
    }

    // theirs: server/src/services/agent-deletion.ts#deleteAgentDependencies at dadbc495
    static func purge(_ tx: StoreTransaction, id: String, project: String, role: String) throws {
        guard let found = try tx.get(Engine.Role.self, id) else { throw RoleKeeper.Refusal("\(id) is not kept: there is nothing to remove") }
        if let conflict = RoleLifecycle.purgeRefusal(found.state) { throw RoleKeeper.Refusal("\(id): \(conflict)") }
        // What it spent, what was said of it, and what is held for it: by its name, or by a run of its.
        let runs = "SELECT id FROM runs WHERE project = ? AND role = ?", own: [SQLValue] = [.text(project), .text(role)]
        let kept = try [tx.query("SELECT 1 FROM costEvents WHERE (project = ? AND role = ?) OR run IN (\(runs)) LIMIT 1", own + own),
                        tx.query("SELECT 1 FROM costReceipts WHERE run IN (\(runs)) LIMIT 1", own),
                        tx.query("SELECT 1 FROM budgetReservations WHERE run IN (\(runs)) LIMIT 1", own)]
        guard kept.allSatisfy(\.isEmpty) else { throw RoleKeeper.Refusal("\(id) has a history of what it spent, and that is kept: it stays, ended") }
        for table in ["roles", "roleWork", "roleProofs", "roleMays", "roleSwitches"] { try tx.query("DELETE FROM \(table) WHERE id = ?", [.text(id)]) }
        try tx.query("DELETE FROM roleStops WHERE role = ?", [.text(id)])
        try tx.query("DELETE FROM roleHires WHERE project = ? AND role = ?", [.text(project), .text(role)])
    }
}
