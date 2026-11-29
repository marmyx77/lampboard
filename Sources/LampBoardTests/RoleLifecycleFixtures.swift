import Foundation
import LampBoardCore

/// A role's life in memory: a store, a driver that answers as told, a clock.
final class RoleBench {
    final class Memory: RoleStore {
        var rows: [String: RoleStanding] = [:]
        var failing: Error?
        func standing(_ id: String) throws -> RoleStanding? { rows[id] }
        func all() throws -> [RoleStanding] { rows.values.sorted { $0.id < $1.id } }
        func update(_ id: String, _ body: (RoleStanding?) -> RoleStanding?) throws -> RoleStanding? {
            if let failing { throw failing }
            guard let after = body(rows[id]) else { return nil }
            rows[id] = after
            return after
        }
    }

    final class Driver: RoleDriver {
        var onHost: (RoleStanding) throws -> RoleStep = { _ in .complete }
        var steps: [String] = []
        var onStep: (String) throws -> RoleStep = { _ in .complete }
        var onReady: (RoleStanding) throws -> Void = { _ in }
        private(set) var phases: [RoleLifecycle.State] = []
        private(set) var stepped: [String] = []
        private(set) var readied = 0
        private(set) var asked = 0
        func requiredSteps(_ role: RoleStanding) throws -> [String] { asked += 1; return steps }
        func host(_ role: RoleStanding) throws -> RoleStep { phases.append(role.state); return try onHost(role) }
        func step(_ name: String, _ role: RoleStanding) throws -> RoleStep { stepped.append(name); return try onStep(name) }
        func ready(_ role: RoleStanding) throws { readied += 1; try onReady(role) }
        func count(_ phase: RoleLifecycle.State) -> Int { phases.filter { $0 == phase }.count }
    }

    static let id = "example/qa"
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    let store = Memory()
    let driver = Driver()
    var now = t0
    var switches: Set<RoleHold> = []
    var reports: [(stage: RoleFailure.Stage, phase: RoleLifecycle.State?, error: Error)] = []
    var running = true
    private var serial = 0

    init(_ state: RoleLifecycle.State? = .preparing, holds: [RoleHold] = []) {
        guard let state else { return }
        store.rows[Self.id] = RoleStanding(id: Self.id, state: state, holds: holds, operation: RoleOperation(id: "op-0"), updatedAt: Self.t0)
    }

    func name() -> String { serial += 1; return "n-\(serial)" }

    var worker: RoleWorker {
        RoleWorker(store: store, driver: driver, switches: { _ in self.switches }, holder: .init(bootId: "boot", pid: 7),
                   report: { self.reports.append(($0.stage, $0.phase, $1)) }, canRun: { self.running }, now: { self.now }, newId: { self.name() })
    }

    var role: RoleStanding { store.rows[Self.id]! }
    func work() { try? worker.process(Self.id) }
    func sweep() { try? worker.sweep() }
    func later(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }

    @discardableResult
    func command(_ command: RoleLifecycle.Command, hold: RoleHold? = nil, version: Int? = nil, owner: String? = nil, policy: [RoleHold]? = nil) -> RoleStanding.Outcome {
        let outcome = role.changed(command, .init(version: version, owner: owner, hold: hold, operationId: name()), policy: policy, now: now)
        if let after = outcome.standing { store.rows[Self.id] = after }
        return outcome
    }
    func pause() { command(.pause, hold: .manual) }
    func resume() { command(.resume) }
    func budget(_ spent: Bool) {
        let without = role.holds.filter { $0 != .budget }
        command(.reconcile, policy: spent ? without + [.budget] : without)
    }

    func claim(_ owner: String, at: Date? = nil) -> RoleStanding? {
        guard let after = role.claimed(by: owner, holder: .init(bootId: "boot", pid: 7), switches: switches, operationId: name(), now: at ?? now) else { return nil }
        store.rows[Self.id] = after
        return after
    }
    @discardableResult
    func write(_ after: RoleStanding?) -> Bool {
        if let after { store.rows[Self.id] = after }
        return after != nil
    }

    /// A role whose test fails as told, as many times as it is tried alone.
    static func failed(_ failure: RoleFailure = .testFailed) -> RoleBench {
        let bench = RoleBench()
        bench.driver.onHost = { if $0.state == .verifying { throw failure }; return .complete }
        bench.work()
        if failure == .testFailed {
            for _ in 0..<2 { bench.later(61); bench.work() }
        }
        return bench
    }
}
