import Foundation
import LampBoardCore

/// The items of the caps: one that asks, at the cap; one that tells, at the warning.
enum BudgetItems {
    static let keep = "keep"
    static let raisePrefix = "raise:"
    /// Budget items are the person's alone to answer: an agent's `item answer` is refused.
    static func isBudget(_ item: String) -> Bool { item.hasPrefix("budget-") && item.count == 43 }

    static func item(id: String, threshold: BudgetIncident.Threshold, policy: BudgetPolicy, observed: BudgetObserved, at: Date) -> RegistroItem? {
        let project = policy.scope.project.isEmpty ? (policy.scope.kind == .account ? policy.scope.account : "machine") : policy.scope.project
        let owner = ItemOwner(project: project, role: policy.scope.role.isEmpty ? nil : policy.scope.role)
        let spent = policy.said(observed.total)
        let key = "budget:\(policy.id):\(threshold.rawValue):\(id)"
        switch threshold {
        case .soft:
            return RegistroItem(id: id, kind: .decided, title: "\(policy.scope.words): \(spent) of \(policy.said(policy.amount)), past \(policy.warnPercent)%",
                                detail: "The cap is \(policy.words). Nothing was stopped.", owner: owner, account: policy.scope.account.isEmpty ? "default" : policy.scope.account,
                                author: "lampd", source: ItemSource(text: policy.words, via: "budget"), createdAt: at, identityKey: key)
        case .hard:
            let to = policy.suggested(observed)
            return RegistroItem(id: id, kind: .onlyYou, title: "\(policy.scope.words) reached its cap: \(spent) of \(policy.said(policy.amount))",
                                detail: "The cap is \(policy.words). What runs under it is stopped and nothing new starts; raised, what was stopped goes on once.",
                                owner: owner, account: policy.scope.account.isEmpty ? "default" : policy.scope.account, author: "lampd",
                                source: ItemSource(text: policy.words, via: "budget"), createdAt: at, identityKey: key,
                                options: [ItemOption(id: raisePrefix + "\(to)", label: "Raise it to \(policy.said(to)) and go on", onlyYou: true),
                                          ItemOption(id: keep, label: "Keep it stopped", recommended: true)],
                                waiting: .budget, gesture: true)
        }
    }
}
