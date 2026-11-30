import Foundation
import LampBoardCore

/// Every road that starts an agent passes the caps over it, or is refused (D258).
public enum TaskRoads {

    /// `lampd task start`: an agent's task is its own role's, under that role's caps and its
    /// project's; an agent that cannot say its role starts nothing.
    /// - Parameter scope: the run this process is in, as `lampd` read it once.
    public static func start(paths: LampDPaths, environment: [String: String], scope: RunScope?) -> (team: TaskRecord.TeamRef?, refusal: String?) {
        let actor = RoleAssignDesk.current(paths: paths, environment: environment, scope: scope)
        guard actor.isAgent else { return (nil, nil) }
        guard let role = actor.role, let slash = role.lastIndex(of: "/") else {
            return (nil, "an agent's task is its role's, and this one's role is not known: start it from a role's run, or ask the person")
        }
        return (TaskRecord.TeamRef(project: String(role[..<slash]), role: String(role[role.index(after: slash)...])), nil)
    }

    /// `lampd task run`: here and now, with no row of its own and no ledger, so nothing a
    /// cap may stop: never an agent's, and the person's only where no cap counts.
    public static func runRefusal(_ spec: TaskSpec, paths: LampDPaths, environment: [String: String]) -> String? {
        if case .agent(let why) = Caller.current(environment: environment) { return "an agent's run goes through lampd task start, under its caps (\(why))" }
        guard Store.exists(paths) else { return nil }
        // Run in a project's folder, it is that project's work, under its caps.
        let folder = (spec.folder as NSString).standardizingPath
        let project = TeamsConfig.load(paths.teamsFile).projects.first { _, team in
            team.folder.map { folder == ($0 as NSString).standardizingPath || folder.hasPrefix(($0 as NSString).standardizingPath + "/") } ?? false
        }?.key
        let work = BudgetWork(project: project, role: nil, account: TaskExecutor.accountKey(spec))
        do {
            let capped = try Store.open(paths).read { tx in try BudgetBook(tx).policies(over: work).contains { $0.isActive && $0.amount > 0 } }
            return capped ? "a cap counts on this machine: lampd task start runs it under its caps" : nil
        } catch { return "the caps cannot be read: \(error)" }
    }
}
