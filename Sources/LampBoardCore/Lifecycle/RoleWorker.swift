// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/modules/agent-lifecycle/application/worker.ts and ports.ts at dadbc495
// (`createLifecycleWorker`). MIT, Copyright (c) 2025 Paperclip AI. Changed: one
// caller at a time in this process (the round's lock), a pass in place of a running
// service, which phases a pass may take said by the caller. See Ported/PAPERCLIP.md.
import Foundation

// theirs: server/src/modules/agent-lifecycle/application/ports.ts#LifecycleStore at dadbc495
/// Where the roles' standings are kept. Each `update` is one transaction: what it
/// reads is what it writes over.
public protocol RoleStore {
    func standing(_ id: String) throws -> RoleStanding?
    func all() throws -> [RoleStanding]
    /// - Parameter body: the standing after, or nil to write nothing.
    /// - Returns: what was written.
    @discardableResult
    func update(_ id: String, _ body: (RoleStanding?) -> RoleStanding?) throws -> RoleStanding?
}

/// What a phase's work is.
public enum RoleStep: Equatable, Sendable {
    case complete
    /// Not yet, and why, in fixed words.
    case pending(String)
    /// A healthy check that something outside will end (verifying only).
    case waiting
}

// theirs: server/src/modules/agent-lifecycle/application/ports.ts#LifecycleDriver at dadbc495
public protocol RoleDriver {
    func requiredSteps(_ role: RoleStanding) throws -> [String]
    func host(_ role: RoleStanding) throws -> RoleStep
    func step(_ name: String, _ role: RoleStanding) throws -> RoleStep
    /// Only after readiness is written.
    func ready(_ role: RoleStanding) throws
}

extension RoleDriver {
    public func requiredSteps(_ role: RoleStanding) throws -> [String] { [] }
    public func step(_ name: String, _ role: RoleStanding) throws -> RoleStep { .complete }
    public func ready(_ role: RoleStanding) throws {}
}

// theirs: server/src/modules/agent-lifecycle/application/worker.ts#createLifecycleWorker at dadbc495
/// Takes roles through their phases (T-L03): each phase claimed for two minutes by
/// a name of its own, what is done of it kept, so that a restart repeats nothing.
public struct RoleWorker {

    public var store: RoleStore
    public var driver: RoleDriver
    /// What holds a role now beside its own holds: STOP, its project's stop.
    public var switches: (RoleStanding) -> Set<RoleHold>
    public var holder: RoleOperation.LeaseHolder?
    public var report: (RoleFailure.Context, Error) -> Void
    /// Whether to go on: asked before anything new is begun.
    public var canRun: () -> Bool
    public var now: () -> Date
    public var newId: () -> String
    /// Whether a pass may take this phase at all.
    public var takes: (RoleLifecycle.State) -> Bool
    /// How often the lease is renewed while a step runs.
    public var renewal: TimeInterval

    public init(store: RoleStore, driver: RoleDriver, switches: @escaping (RoleStanding) -> Set<RoleHold> = { _ in [] },
                holder: RoleOperation.LeaseHolder? = nil, report: @escaping (RoleFailure.Context, Error) -> Void = { _, _ in },
                canRun: @escaping () -> Bool = { true }, now: @escaping () -> Date = Date.init,
                newId: @escaping () -> String = { UUID().uuidString }, takes: @escaping (RoleLifecycle.State) -> Bool = { _ in true },
                renewal: TimeInterval = RoleStanding.renewal) {
        self.store = store
        self.driver = driver
        self.switches = switches
        self.holder = holder
        self.report = report
        self.canRun = canRun
        self.now = now
        self.newId = newId
        self.takes = takes
        self.renewal = renewal
    }

    /// The oldest due, a hundred at most, in order.
    public func due() throws -> [String] {
        try store.all().filter { $0.isDue(now()) && takes($0.state) }
            .sorted { ($0.updatedAt, $0.id) < ($1.updatedAt, $1.id) }.prefix(RoleStanding.sweepLimit).map(\.id)
    }

    public func sweep() throws {
        for id in try due() {
            guard canRun() else { return }
            try process(id)
        }
    }

    private struct Stop: Error { let stage: RoleFailure.Stage, cause: Error }

    /// Runs one step, its failure told where it happened.
    private func at<T>(_ stage: RoleFailure.Stage, _ phase: RoleLifecycle.State?, _ body: () throws -> T) throws -> T {
        do { return try body() } catch {
            report(.init(stage: stage, phase: phase), error)
            throw Stop(stage: stage, cause: error)
        }
    }

    /// One role, through as many phases as are ready to be done.
    public func process(_ id: String) throws {
        for _ in 0..<RoleStanding.phasesPerPass {
            guard canRun(), try store.standing(id).map({ takes($0.state) }) ?? false else { return }
            let owner = newId()
            let claimed: RoleStanding?
            do {
                claimed = try at(.claim, nil) {
                    try store.update(id) { $0?.claimed(by: owner, holder: holder, switches: $0.map(switches) ?? [], operationId: newId(), now: now()) }
                }
            } catch let stop as Stop { throw stop.cause }
            guard let claimed, claimed.state.isPending else { return }
            do {
                guard try phase(claimed, owner: owner) else { return }
            } catch let stop as Stop {
                guard try putOff(claimed, owner: owner, stop) else { return }
            }
        }
    }

    /// - Returns: whether to look at the role again.
    private func phase(_ role: RoleStanding, owner: String) throws -> Bool {
        let phase = role.state
        guard let operation = role.operation else { return false }
        func write(_ stage: RoleFailure.Stage, _ body: (RoleStanding) -> RoleStanding?) throws -> Bool {
            try at(stage, phase) { try store.update(role.id) { $0.flatMap(body) } } != nil
        }
        func later(_ d: RoleStanding.Deferral) throws -> Bool { !(try write(.deferral) { $0.deferred(d, role, by: owner, now: now()) }) }

        let saved = role.requiredSteps
        let choosing = saved == nil || ([.preparing, .resuming].contains(phase) && !operation.hostComplete && operation.completedSteps.isEmpty)
        var steps = saved ?? []
        if choosing {
            for step in try at(.chooseSteps, phase, { try driver.requiredSteps(role) }) where !steps.contains(step) { steps.append(step) }
        }
        if saved != steps, !(try write(.saveSteps) { $0.choosing(steps, role, by: owner) }) { return true }
        guard canRun() else { return try later(.init()) && false }
        if !operation.hostComplete {
            guard try write(.renew, { $0.renewed(role, by: owner, now: now()) }) else { return true }
            switch try at(.host, phase, { try renewing(role, owner) { try driver.host(role) } }) {
            case .waiting:
                guard phase == .verifying else {
                    report(.init(stage: .host, phase: phase), RoleFailure.environmentUnavailable)
                    throw Stop(stage: .host, cause: RoleFailure.environmentUnavailable)
                }
                return try later(.init(waitForSignal: true))
            case .pending(let why): return try later(.init(pendingReason: why))
            case .complete: break
            }
            guard try write(.completeHost, { $0.hostCompleted(role, by: owner) }) else { return true }
        }
        for step in steps where !operation.completedSteps.contains(step) {
            guard canRun() else { return try later(.init()) && false }
            guard try write(.renew, { $0.renewed(role, by: owner, now: now()) }) else { return true }
            if try at(.step, phase, { try renewing(role, owner) { try driver.step(step, role) } }) != .complete {
                return try later(.init(pendingReason: "step_pending"))
            }
            guard try write(.completeStep, { $0.stepCompleted(step, role, by: owner) }) else { return true }
        }
        let changed = try at(.transition, phase) {
            try store.update(role.id) { $0?.changed(.complete, .init(version: role.version, owner: owner, operationId: newId()), now: now()).standing }
        }
        guard let changed else { return true }
        if changed.state == .ready, canRun() {
            // Readiness is written: a failure to hand work over does not undo it.
            do { try driver.ready(changed) } catch { report(.init(stage: .ready, phase: .ready), error) }
        }
        return changed.state.isPending
    }

    private func putOff(_ role: RoleStanding, owner: String, _ stop: Stop) throws -> Bool {
        let test = stop.stage == .host && role.state == .verifying && (stop.cause as? RoleFailure) == .testFailed
        let failures = test ? (role.operation?.verificationFailures ?? 0) + 1 : nil
        let context = RoleFailure.Context(stage: stop.stage, phase: role.state, failures: failures)
        let d = RoleStanding.Deferral(error: RoleFailure.message(context, stop.cause), retryRequired: RoleFailure.parks(context, stop.cause),
                                      verificationFailures: failures)
        do {
            return try at(.deferral, role.state) { try store.update(role.id) { $0?.deferred(d, role, by: owner, now: now()) } } == nil
        } catch let stop as Stop { throw stop.cause }
    }

    /// The lease kept while a step of the machine's runs.
    private func renewing<T>(_ role: RoleStanding, _ owner: String, _ body: () throws -> T) rethrows -> T {
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        let store = Sendbox(self.store), now = Sendbox(self.now)
        timer.schedule(deadline: .now() + renewal, repeating: renewal)
        timer.setEventHandler { _ = try? store.value.update(role.id) { $0?.renewed(role, by: owner, now: now.value()) } }
        timer.resume()
        defer { timer.cancel() }
        return try body()
    }

    private struct Sendbox<T>: @unchecked Sendable {
        let value: T
        init(_ value: T) { self.value = value }
    }
}
