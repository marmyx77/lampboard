// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/routines.ts, `createRoutineDispatchFingerprint` and the concurrency of
// `dispatchRoutineRun`, and ui/src/lib/cron-fires.ts, `previewFirePolicies`, at dadbc495.
// MIT, Copyright (c) 2025 Paperclip AI.
// Changed: what is live is handed in; an environment is its names. See Ported/PAPERCLIP.md.
import Foundation
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// What a firing comes to when the one before it still runs.
public enum RoutineConcurrency {

    public enum Outcome: String, Sendable, Codable, Equatable { case queued, coalesced, skipped }

    /// - Parameter live: the same work — by its fingerprint — has a live run.
    public static func outcome(_ policy: Engine.Routine.Concurrency, live: Bool) -> Outcome {
        guard live else { return .queued }
        switch policy {
        case .alwaysEnqueue: return .queued
        case .skipIfActive: return .skipped
        case .coalesceIfActive: return .coalesced
        }
    }

    /// The next moments with what each would come to, when the one before still
    /// runs: a policy nobody knows joins.
    // theirs: ui/src/lib/cron-fires.ts#previewFirePolicies at dadbc495
    public static func preview(_ count: Int, policy: String) -> [Outcome] {
        let known = Engine.Routine.Concurrency(rawValue: policy) ?? .coalesceIfActive
        return (0..<max(0, count)).map { outcome(known, live: $0 > 0) }
    }

    /// The states of a run of the engine that is still to end.
    public static let live: Set<RunState> = Set(RunState.allCases.filter { !$0.isEnded })

    /// What makes two firings the same work: all of it, in an order of its own.
    // theirs: server/src/services/routines.ts#createRoutineDispatchFingerprint at dadbc495
    public struct Work: Codable, Sendable, Equatable {
        public var project: String
        public var role: String?
        public var title: String
        public var text: String?
        public var variables: [String: RoutineValue]
        public var env: [String]
        public var revision: Int
        public var causedBy: String?

        public init(project: String, role: String?, order: RoutineOrder, revision: Int, causedBy: String? = nil) {
            self.project = project
            self.role = role
            title = order.title
            text = order.text
            variables = order.variables
            env = order.env.sorted()
            self.revision = revision
            self.causedBy = causedBy
        }

        public var fingerprint: String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return CatalogInventory.sha256((try? encoder.encode(self)) ?? Data())
        }
    }
}
