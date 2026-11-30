import Foundation

/// What was paid for: the work of a run, a conversation of the person's, or the
/// machinery itself, counted apart (T-K16).
public enum CostKind: String, Codable, Sendable, CaseIterable {
    case work
    /// A team's conversation the person had themselves.
    case conversation
    /// A headless run that no run of `lampd`'s explains.
    case headless
    case lampmaster, hello, interview

    /// The system's own cost, not the project's.
    public var isSystem: Bool { self == .lampmaster || self == .hello || self == .interview }
}

extension Engine.BillingType {
    /// Dollars somebody is owed: everything but what a plan or a fee includes.
    /// Unknown billing is owed until somebody says otherwise: never free.
    public var isOwed: Bool { self != .subscriptionIncluded && self != .fixed }
}
