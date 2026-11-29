// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/modules/agent-lifecycle/adapters/postgres.ts at dadbc495
// (`createLifecycleStore`'s claim, renew, completeHost, completePlugin, defer,
// pending; `lifecyclePendingRetryDelayMs`; `releaseAgentLifecycleLeaseOfHolder…`;
// `requestAgentLifecycleRecheck…`; `wakeStoppingAgentLifecycle…`). MIT, Copyright
// (c) 2025 Paperclip AI. Changed: values in place of conditional updates, plugins as
// required steps. See Ported/PAPERCLIP.md.
import Foundation

/// The work of a role's phases: one holder at a time, for a while, and what is kept
/// of it (T-L03, T-L04). Nil where the store must write nothing.
extension RoleStanding {

    public static let lease: TimeInterval = 120
    public static let renewal: TimeInterval = 30
    public static let pendingBase: TimeInterval = 2
    public static let pendingMax: TimeInterval = 60
    public static let errorDelay: TimeInterval = 60
    /// Phases one pass may take a role through.
    public static let phasesPerPass = 8
    public static let sweepLimit = 100

    // theirs: server/src/modules/agent-lifecycle/adapters/postgres.ts#lifecyclePendingRetryDelayMs at dadbc495
    /// 2 s doubling to 60.
    public static func pendingDelay(passes: Int) -> TimeInterval {
        min(pendingMax, pendingBase * pow(2, Double(min(max(0, passes - 1), 16))))
    }

    /// There is work, and it is nobody's to wait for.
    public var hasWork: Bool {
        guard state.isPending else { return false }
        if [.verifying, .resuming].contains(state), operation?.retryRequired == true { return false }
        return !(state == .verifying && operation?.waitingForSignal == true)
    }

    // theirs: server/src/modules/agent-lifecycle/adapters/postgres.ts#pendingLifecycleWork at dadbc495
    /// The work can be taken now: not held, not waiting for its time.
    public func isDue(_ now: Date) -> Bool {
        hasWork && (operation?.leaseUntil ?? .distantPast) <= now && (operation?.retryAt ?? .distantPast) <= now
    }

    // theirs: server/src/modules/agent-lifecycle/adapters/postgres.ts#createLifecycleStore at dadbc495
    /// Taken by `owner`. While a switch holds it only its stopping and its end go on.
    public func claimed(by owner: String, holder: RoleOperation.LeaseHolder? = nil, switches: Set<RoleHold> = [], operationId: String,
                        now: Date) -> RoleStanding? {
        guard isDue(now) else { return nil }
        guard switches.isEmpty || [.pausing, .terminating, .cleaningUp].contains(state) else { return nil }
        var out = self
        var op = operation ?? RoleOperation(id: operationId)
        op.recheckRequested = false
        op.leaseOwner = owner
        op.leaseUntil = now.addingTimeInterval(Self.lease)
        op.leaseHolder = holder
        op.attempts += 1
        out.operation = op
        return out
    }

    /// Whether `seen`, as its holder read it, is still what stands.
    func isHeld(_ seen: RoleStanding, by owner: String) -> Bool {
        id == seen.id && version == seen.version && operation?.leaseOwner == owner
    }

    func holding(_ seen: RoleStanding, _ owner: String, _ body: (inout RoleStanding) -> Void) -> RoleStanding? {
        guard isHeld(seen, by: owner) else { return nil }
        var out = self
        body(&out)
        return out
    }

    public func renewed(_ seen: RoleStanding, by owner: String, now: Date) -> RoleStanding? {
        holding(seen, owner) { $0.operation?.leaseUntil = now.addingTimeInterval(Self.lease) }
    }

    public func choosing(_ steps: [String], _ seen: RoleStanding, by owner: String) -> RoleStanding? {
        guard requiredSteps == seen.requiredSteps else { return nil }
        return holding(seen, owner) { $0.requiredSteps = steps }
    }

    public func hostCompleted(_ seen: RoleStanding, by owner: String) -> RoleStanding? {
        holding(seen, owner) { $0.operation?.hostComplete = true }
    }

    public func stepCompleted(_ step: String, _ seen: RoleStanding, by owner: String) -> RoleStanding? {
        guard requiredSteps?.contains(step) == true else { return nil }
        return holding(seen, owner) { $0.operation?.completedSteps.append(step) }
    }

    /// How a piece of work is put off.
    public struct Deferral: Equatable, Sendable {
        /// Fixed words.
        public var error: String?
        public var retryRequired = false
        public var verificationFailures: Int?
        public var waitForSignal = false
        public var pendingReason: String?
        public init(error: String? = nil, retryRequired: Bool = false, verificationFailures: Int? = nil, waitForSignal: Bool = false,
                    pendingReason: String? = nil) {
            self.error = error
            self.retryRequired = retryRequired
            self.verificationFailures = verificationFailures
            self.waitForSignal = waitForSignal
            self.pendingReason = pendingReason
        }
    }

    public func deferred(_ d: Deferral, _ seen: RoleStanding, by owner: String, now: Date) -> RoleStanding? {
        holding(seen, owner) { out in
            guard var op = out.operation else { return }
            // Asked to look again while it worked: nothing is parked over that.
            let recheck = op.recheckRequested
            out.updatedAt = now
            if d.waitForSignal, seen.state == .verifying {
                op = op.cleared(retry: true)
                op.waitingForSignal = !recheck
                out.error = nil
                out.operation = op
                return
            }
            let passes = d.pendingReason == nil ? 0 : op.pendingPasses + 1
            op = op.cleared(retry: true)
            op.retryRequired = false
            if recheck {
                op.verificationFailures = 0
            } else {
                if d.retryRequired, [.verifying, .resuming].contains(seen.state) {
                    op.retryRequired = true
                } else {
                    op.retryAt = now.addingTimeInterval(d.error != nil ? Self.errorDelay : passes > 0 ? Self.pendingDelay(passes: passes) : Self.pendingBase)
                }
                if let reason = d.pendingReason { op.pendingReason = reason; op.pendingPasses = passes }
                if let failures = d.verificationFailures, seen.state == .verifying { op.verificationFailures = failures }
            }
            out.error = recheck ? nil : d.error
            out.operation = op
        }
    }

    // theirs: server/src/modules/agent-lifecycle/adapters/postgres.ts#requestAgentLifecycleRecheckInTransaction at dadbc495
    /// Something it waited on has changed: look again.
    /// - Parameter repaired: its settings were changed, which is what a parked one waits for.
    public func rechecked(expecting wanted: Int? = nil, onlyIfWaiting: Bool = false, repaired: Bool = false, now: Date) -> RoleStanding? {
        guard [.preparing, .verifying, .resuming].contains(state) else { return nil }
        if operation?.retryRequired == true, !repaired { return nil }
        if let wanted, wanted != version { return nil }
        if onlyIfWaiting, operation?.waitingForSignal != true { return nil }
        var out = self
        out.error = nil
        out.updatedAt = now
        if operation?.leaseOwner != nil {
            out.operation?.recheckRequested = true
        } else {
            out.operation = operation?.cleared(retry: true, parking: repaired)
        }
        return out
    }

    // theirs: server/src/modules/agent-lifecycle/adapters/postgres.ts#wakeStoppingAgentLifecycleInTransaction at dadbc495
    /// A run it was stopping has ended: the stopping goes on at once.
    public func stoppingWoken() -> RoleStanding? {
        guard let op = operation, [.pausing, .terminating, .cleaningUp].contains(state), op.retryAt != nil || op.leaseOwner != nil else { return nil }
        var out = self
        out.operation?.retryAt = nil
        if op.leaseOwner != nil { out.operation?.recheckRequested = true }
        return out
    }

    // theirs: server/src/modules/agent-lifecycle/adapters/postgres.ts#releaseAgentLifecycleLeaseOfHolderInTransaction at dadbc495
    /// The process that held the work is proven gone: the work is anybody's again.
    public func released(holder: RoleOperation.LeaseHolder) -> RoleStanding? {
        guard let op = operation, op.leaseOwner != nil, op.leaseHolder == holder else { return nil }
        var out = self
        out.operation = op.cleared()
        return out
    }
}
