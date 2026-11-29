// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/shared/src/agent-eligibility.ts (`getAgentWorkEligibility`),
// server/src/services/agent-assignability.ts and services/agent-invokability.ts at
// dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: over a team's roles; a
// status that cannot be read is the unknown one. See Ported/PAPERCLIP.md.
import Foundation

/// Whether a role may be given work, and whether it may be started (T-C02, T-C03): its
/// own life, and the managers above it.
public struct RoleEligibility: Equatable, Sendable {

    public enum Reason: String, Codable, Sendable, CaseIterable {
        case eligible, terminated
        case pendingApproval = "pending_approval"
        case paused
        case invalidChain = "invalid_org_chain"
        case unknown = "unknown_status"
        /// No role of that name.
        case missing
    }

    /// What is asked for: a piece of work, or one that comes again.
    public enum Kind: String, Codable, Sendable { case work, routine }

    public var assigning: Reason
    public var waking: Reason
    public var health: RoleChain.Health
    public var name: String

    public var mayBeAssigned: Bool { assigning == .eligible }
    public var mayBeWoken: Bool { waking == .eligible }
    /// Its runs going are stopped: it is over, or it answers to nobody.
    public var endsRuns: Bool { waking == .terminated || waking == .invalidChain }

    // theirs: packages/shared/src/agent-eligibility.ts#isAgentStatusAssignableToWork at dadbc495
    /// Paused keeps what it was given.
    public static func mayBeAssigned(_ status: RoleLifecycle.Status?) -> Bool {
        switch status {
        case .idle, .running, .error, .paused: return true
        case .pendingApproval, .terminated, nil: return false
        }
    }

    // theirs: packages/shared/src/agent-eligibility.ts#isAgentStatusInvokable at dadbc495
    public static func mayBeWoken(_ status: RoleLifecycle.Status?) -> Bool { mayBeAssigned(status) && status != .paused }

    // theirs: packages/shared/src/agent-eligibility.ts#getAgentWorkEligibility at dadbc495
    public static func of(_ role: String, among members: [RoleChain.Member]) -> RoleEligibility {
        let health = RoleChain.health(of: role, among: members)
        guard let own = members.first(where: { $0.slug == role }) else {
            return RoleEligibility(assigning: .missing, waking: .missing, health: health, name: role)
        }
        func reason(_ allowed: Bool) -> Reason {
            guard !allowed else { return health.isHealthy ? .eligible : .invalidChain }
            switch own.status {
            case .terminated: return .terminated
            case .pendingApproval: return .pendingApproval
            case .paused: return .paused
            default: return .unknown
            }
        }
        return RoleEligibility(assigning: reason(mayBeAssigned(own.status)), waking: reason(mayBeWoken(own.status)), health: health, name: own.name)
    }

    // theirs: server/src/services/agent-assignability.ts#assignmentMessage at dadbc495
    /// Why it may not be given this, in a person's words; nil when it may.
    public func assignmentRefusal(_ kind: Kind = .work) -> String? {
        let what = kind == .routine ? "a routine" : "work"
        switch assigning {
        case .eligible: return nil
        case .missing: return "\(name) is not a role of the team"
        case .terminated: return "\(name) is no longer a role: it cannot be given \(what)"
        case .pendingApproval: return "\(name) waits for your yes: it cannot be given \(what) yet"
        case .unknown, .paused: return "how \(name) stands cannot be read: it cannot be given \(what) now"
        case .invalidChain: return "\(name) cannot be given \(what): \(health.repair ?? "its chain is broken")"
        }
    }

    // theirs: server/src/services/agent-invokability.ts#evaluateAgentInvokability at dadbc495
    /// Why it may not be started; nil when it may.
    public var wakeRefusal: String? {
        switch waking {
        case .eligible: return nil
        case .missing: return "\(name) is not a role of the team"
        case .terminated: return "\(name) is no longer a role"
        case .pendingApproval: return "\(name) waits for your yes"
        case .paused: return "\(name) is paused"
        case .unknown: return "how \(name) stands cannot be read"
        case .invalidChain: return health.repair ?? "its chain is broken"
        }
    }
}
