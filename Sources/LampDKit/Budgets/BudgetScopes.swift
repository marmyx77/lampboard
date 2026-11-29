import Foundation
import LampBoardCore

/// What a cap may be over: what this machine knows. A cap over nothing would be
/// said in force and hold nobody.
enum BudgetScopes {

    static func refusal(_ scope: BudgetScope, _ tx: StoreTransaction, paths: LampDPaths) throws -> String? {
        let teams = TeamsConfig.load(paths.teamsFile)
        func some(_ sql: String, _ values: [String]) throws -> Bool { try !tx.query(sql + " LIMIT 1", values.map(SQLValue.text)).isEmpty }
        switch scope.kind {
        case .machine: return nil
        case .project:
            let p = scope.project
            if teams.projects[p] != nil { return nil }
            for table in ["runs", "costEvents", "roles"] where try some("SELECT 1 FROM \(table) WHERE project = ?", [p]) { return nil }
            return "no project \(p) here" + known(teams.projects.keys.sorted())
        case .role:
            let (p, r) = (scope.project, scope.role)
            let team = teams.projects[p]
            let roles = Set(team?.roles ?? []).union(team?.director.map { [$0] } ?? [])
            if roles.contains(r) { return nil }
            for table in ["runs", "costEvents", "roles"] where try some("SELECT 1 FROM \(table) WHERE project = ? AND role = ?", [p, r]) { return nil }
            return "no role \(r) of \(p) here" + known(roles.sorted().map { "\(p)/\($0)" })
        case .account:
            let accounts = Set(teams.projects.values.map { CostAccounts.claude($0.configDir) }).union(["claude:default"])
            if accounts.contains(scope.account) { return nil }
            for table in ["costAccounts", "runs", "costEvents"] where try some("SELECT 1 FROM \(table) WHERE account = ?", [scope.account]) { return nil }
            return "no account \(scope.account) here" + known(accounts.sorted())
        }
    }

    private static func known(_ names: [String]) -> String { names.isEmpty ? "" : ": there is " + names.prefix(12).joined(separator: ", ") }
}
