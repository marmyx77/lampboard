import Foundation
import LampBoardCore

/// A role's cap as its team's settings say it, made the cap it is (T-H11): credited to who
/// said it, in the write that says it.
public enum RoleCaps {

    /// Tokens, in the person's week.
    static func set(_ project: String, _ role: String, _ tokens: Int, by: String, in tx: StoreTransaction, zone: TimeZone = .current) throws {
        try BudgetBook(tx).set(.role(project, role), .tokens, .week, zone: zone.identifier, .init(amount: max(0, tokens)), by: by)
    }

    // theirs: server/src/modules/agent-lifecycle/adapters/approvals.ts#hireApprovalService at dadbc495
    /// The cap a hire was approved with, not one it has already: a cap the person set, on
    /// or off, stays as they set it.
    static func hired(_ project: String, _ role: String, _ tokens: Int, by: String, in tx: StoreTransaction) throws {
        let scope = BudgetScope.role(project, role)
        // One begun again under a name that ended finds its cap open and at zero: that is nobody's word.
        let said = try BudgetBook(tx).policies().contains { $0.scope == scope && !$0.closed && $0.amount > 0 }
        guard tokens > 0, !said else { return }
        try set(project, role, tokens, by: by, in: tx)
    }

    /// The caps that a change of the team's settings changed, and no others; lines for those it could not.
    static func follow(from old: TeamPackage, to new: TeamPackage, project: String, by: String, paths: LampDPaths) -> [String] {
        var out: [String] = []
        for role in new.roles {
            guard let before = old.role(role.slug), before.settings.tokens != role.settings.tokens else { continue }
            do {
                try Store.open(paths).write { try set(project, role.slug, role.settings.tokens ?? 0, by: by, in: $0) }
                out.append("\(role.slug): cap \(role.settings.tokens.map { "\($0) tokens a week" } ?? "off")")
            } catch { out.append("✗ \(role.slug): its cap was not set: \(error)") }
        }
        return out
    }
}
