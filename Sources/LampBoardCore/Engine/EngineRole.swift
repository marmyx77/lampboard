// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/modules/agent-lifecycle/domain/policy.ts at dadbc495, `transition`,
// `compatibilityStatus`, `isLifecycleWorkPending` and `assertAgentPurgeAllowed`.
// MIT, Copyright (c) 2025 Paperclip AI. Changed: the table written out, refusals
// returned and not thrown, «complete» from «resuming» told where to go by the
// caller. See Ported/PAPERCLIP.md.
import Foundation

/// A role's life (T-L01).
public enum RoleState: String, Codable, Hashable, Sendable, CaseIterable {
    case pendingApproval = "pending_approval"
    case preparing, verifying, ready, pausing, paused, resuming, terminating
    case cleaningUp = "cleaning_up"
    case terminated, rejected

    public enum Command: String, CaseIterable, Sendable {
        /// Not a move of its own: the store decides it from the holds (T-L02), and here it is refused.
        case reconcile
        case approve, reject, pause, resume, terminate, complete, retry
    }

    /// Work is pending: a worker has something to do for it.
    public static let pending: [RoleState] = [.preparing, .verifying, .pausing, .resuming, .terminating, .cleaningUp]
    public var isWorkPending: Bool { Self.pending.contains(self) }
    public var isTerminal: Bool { self == .terminated || self == .rejected }
    /// A role is deleted only after it is terminated or was never approved.
    public var mayBePurged: Bool { isTerminal }

    /// - Parameter resumeState: where `complete` takes a resuming role.
    public func after(_ command: Command, resumeState: RoleState = .ready) -> EngineMove<RoleState> {
        func go(_ next: RoleState) -> EngineMove<RoleState> { next == self ? .same : .to(next) }
        switch command {
        case .retry:
            if isWorkPending { return .same }
        case .terminate:
            switch self {
            case .terminated, .rejected, .terminating, .cleaningUp: return .same
            default: return .to(.terminating)
            }
        case .approve:
            if self == .pendingApproval { return .to(.preparing) }
        case .reject:
            if self == .pendingApproval { return .to(.rejected) }
            if self == .rejected { return .same }
        case .pause:
            if self == .paused || self == .pausing { return .same }
            if [.ready, .preparing, .verifying, .resuming].contains(self) { return .to(.pausing) }
        case .resume:
            if self == .ready || self == .resuming { return .same }
            if self == .paused { return .to(.resuming) }
        case .complete:
            switch self {
            case .preparing: return .to(.verifying)
            case .verifying: return .to(.ready)
            case .pausing: return .to(.paused)
            case .resuming: return go([.preparing, .verifying].contains(resumeState) ? resumeState : .ready)
            case .terminating: return .to(.cleaningUp)
            case .cleaningUp: return .to(.terminated)
            default: break
            }
        case .reconcile:
            break
        }
        return .refused("a \(rawValue) role does not take \(command.rawValue)")
    }

    /// What the person reads: idle, running, paused… (their `compatibilityStatus`).
    public func shown(execution: String = "idle") -> String {
        switch self {
        case .ready: return ["active", "idle", "running", "error"].contains(execution) ? execution : "idle"
        case .pendingApproval: return rawValue
        case .terminating, .cleaningUp, .terminated, .rejected: return Self.terminated.rawValue
        default: return Self.paused.rawValue
        }
    }
}

extension Engine {

    /// Why a role does not work (T-L02): several at once, each taken away by
    /// whoever put it. Their company holds are the STOP and the project's STOP.
    public enum RoleHold: String, Codable, Sendable, CaseIterable {
        case manual, budget, stop
        case projectStop = "project_stop"
        case setup

        /// The person's resume takes away every hold but these.
        public var outlivesResume: Bool { self == .budget || self == .stop || self == .projectStop }
    }

    /// What a worker is doing for a role, and who it is (T-L03, T-L04).
    public struct RoleOperation: Codable, Sendable, Equatable {
        public var id: String
        public var resumeState: RoleState?
        public var hostComplete: Bool?
        public var completedSteps: [String]?
        public var attempts: Int?
        public var leaseOwner: String?
        public var leaseUntil: Date?
        public var retryAt: Date?
        public var retryRequired: Bool?
        public var verificationFailures: Int?
        public var waitingForSignal: Bool?
        public var recheckRequested: Bool?
        /// The holds that started a pause.
        public var pauseCause: [RoleHold]?

        public init(id: String, resumeState: RoleState? = nil) {
            self.id = id; self.resumeState = resumeState
        }
    }

    public struct Role: EngineRow {
        public static let table = "roles"
        public static let key = ["id"]
        public static let columns: [String: Column] = [
            "version": .int, "holds": .json, "operation": .json, "pausedAt": .date, "createdAt": .date, "updatedAt": .date,
        ]

        /// `<project>/<role>`.
        public var id: String
        public var project: String
        public var role: String
        public var state: RoleState
        public var version: Int
        public var holds: [RoleHold]
        /// The first hold.
        public var pauseReason: RoleHold?
        public var operation: RoleOperation?
        public var error: String?
        public var pausedAt: Date?
        public var createdAt: Date
        public var updatedAt: Date

        public init(project: String, role: String, state: RoleState, at: Date) {
            id = "\(project)/\(role)"
            self.project = project; self.role = role; self.state = state
            version = 1; holds = []
            createdAt = at; updatedAt = at
        }
    }
}
