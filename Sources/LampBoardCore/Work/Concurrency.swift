// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495,
// server/src/modules/execution-admission/domain/policy.ts whole; domain/admission.ts
// `decideSettlement`; server/src/services/heartbeat/timer-policy.ts
// `normalizeMaxConcurrentRuns`. MIT, Copyright (c) 2025 Paperclip AI. Changed: scopes are
// the machine, a project, an account and a role; a run has one project. See
// Ported/PAPERCLIP.md.
import Foundation

/// How many runs go at once (E-Q3).
public enum Concurrency {

    /// The machine's, when nobody said.
    public static let machineDefault = 20
    public static let clamp = 1...50
    static let largest = 2_147_483_647

    /// Never said is not «as many as they like»: a later default may still be given it.
    public enum Policy: Equatable, Sendable {
        case absent
        /// Nil is no limit, said.
        case configured(Int?)
        public var maximum: Int? { if case .configured(let n) = self { return n }; return nil }
    }

    public enum Patch: Equatable, Sendable {
        case keep
        case set(Int?)
    }

    public struct Invalid: Error, Equatable, Sendable {
        public var field: String
        public var reason: String
    }

    // theirs: server/src/modules/execution-admission/domain/policy.ts#parseTaskExecutionPolicyPatch at dadbc495
    /// - Parameter input: nil for an omitted policy; `.null` clears it.
    public static func patch(_ input: Engine.JSON?) -> Result<Patch, Invalid> {
        guard let input else { return .success(.keep) }
        if case .null = input { return .success(.set(nil)) }
        guard case .object(let fields) = input else { return .failure(Invalid(field: "policy", reason: "a policy is an object or null")) }
        if let unknown = fields.keys.sorted().first(where: { $0 != "maxConcurrentTasks" }) { return .failure(Invalid(field: "policy", reason: "unknown field \(unknown)")) }
        guard let value = fields["maxConcurrentTasks"] else { return .success(.keep) }
        switch value {
        case .null: return .success(.set(nil))
        case .number(let n) where n.isFinite && n == n.rounded() && n >= 1 && n <= Double(largest): return .success(.set(Int(n)))
        default: return .failure(Invalid(field: "maxConcurrentTasks", reason: "a maximum is a positive whole number"))
        }
    }

    // theirs: server/src/modules/execution-admission/domain/policy.ts#applyTaskExecutionPolicyPatch at dadbc495
    public static func apply(_ patch: Patch, to current: Policy) -> Policy {
        guard case .set(let maximum) = patch else { return current }
        return .configured(maximum)
    }

    /// One scope a run counts in: how many are going, and how many may.
    public struct Count: Equatable, Sendable {
        public var scope: String
        public var going: Int
        public var maximum: Int?
        public init(scope: String, going: Int, maximum: Int?) { self.scope = scope; self.going = going; self.maximum = maximum }
    }

    /// Why one more does not start now: the first scope that is full.
    public static func full(_ counts: [Count]) -> String? {
        counts.first { count in count.maximum.map { count.going >= $0 } ?? false }
            .map { "\($0.going) of \($0.maximum ?? 0) runs of \($0.scope) are going" }
    }
}
