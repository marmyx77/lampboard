import Foundation
import LampBoardCore

/// What of a role's standing the contract's row has no place for.
struct RoleWorkRow: EngineRow {
    static let table = "roleWork"
    static let key = ["id"]
    static let columns: [String: Engine.Column] = ["requiredSteps": .json, "holderPid": .int, "pendingPasses": .int]
    var id: String
    var work: String
    var requiredSteps: [String]?
    var holderBoot: String?
    var holderPid: Int?
    var pendingReason: String?
    var pendingPasses: Int
}

/// Why a run of a role was stopped, for whoever reads the run afterwards (T-L16).
public struct RoleStop: EngineRow {
    public static let table = "roleStops"
    public static let key = ["run", "role"]
    public static let columns: [String: Engine.Column] = ["holds": .json, "at": .date]
    public var run: String
    public var role: String
    /// `pausing` or `terminating`.
    public var phase: String
    /// The holds the pause began with; none for an end.
    public var holds: [Engine.RoleHold]
    public var at: Date
}

/// The roles' standings in the engine's store: a state moves by compare-and-set,
/// the rest is written in the same transaction.
public struct EngineRoleStore: RoleStore {
    public let store: Store
    public init(_ store: Store) { self.store = store }

    public func standing(_ id: String) throws -> RoleStanding? { try store.read { try Self.read($0, id) } }

    public func all() throws -> [RoleStanding] {
        try store.read { tx in try tx.all(Engine.Role.self, order: "id").map { Self.standing($0, try tx.get(RoleWorkRow.self, $0.id)) } }
    }

    static func read(_ tx: StoreTransaction, _ id: String) throws -> RoleStanding? {
        guard let row = try tx.get(Engine.Role.self, id) else { return nil }
        return standing(row, try tx.get(RoleWorkRow.self, id))
    }

    @discardableResult
    public func update(_ id: String, _ body: (RoleStanding?) -> RoleStanding?) throws -> RoleStanding? {
        try store.write { try Self.update($0, id, body) }
    }

    /// A role's life begun: where there is none, or where the one there was is over.
    /// What its name proved and was stopped for before is not its own.
    /// - Parameter also: what else is so from then, in the same write.
    func begin(_ standing: RoleStanding, also: (StoreTransaction) throws -> Void = { _ in }) throws {
        try store.write { tx in
            if let found = try tx.get(Engine.Role.self, standing.id) {
                guard found.state.mayBePurged else { return }
                for table in ["roles", "roleWork", "roleProofs"] { try tx.query("DELETE FROM \(table) WHERE id = ?", [.text(standing.id)]) }
                try BudgetBook(tx).reopen(.role(found.project, found.role), by: "lampd")
            }
            guard try tx.get(Engine.Role.self, standing.id) == nil else { return }
            _ = try Self.update(tx, standing.id) { $0 == nil ? standing : nil }
            try also(tx)
        }
    }

    /// The same, in a transaction of the caller's: a budget's hold is written with
    /// the cost that spent it.
    static func update(_ tx: StoreTransaction, _ id: String, _ body: (RoleStanding?) -> RoleStanding?) throws -> RoleStanding? {
        let before = try read(tx, id)
        guard let after = body(before) else { return nil }
        guard after.id == id else { throw LampDError.invalid("a role's name does not change") }
        guard let before else {
            try tx.insert(row(after, over: Engine.Role(project: after.project, role: after.role, state: after.state, at: tx.at)))
            try tx.save(work(after))
            return try read(tx, id)
        }
        guard let path = RoleLifecycle.path(from: before.state, to: after.state) else {
            throw LampDError.invalid("a role does not go from \(before.state.rawValue) to \(after.state.rawValue)")
        }
        var state = before.state, version = before.version
        for step in path {
            switch try tx.move(role: id, seen: state, version: version, command: step.command, resumeState: step.back, by: "roles") {
            case .moved(let moved): (state, version) = (moved.state, moved.version)
            case .same, .refused, .lost: throw LampDError.invalid("a role's state moved under its own transaction")
            }
        }
        guard let moved = try tx.get(Engine.Role.self, id) else { return nil }
        try tx.save(row(after, over: moved))
        try tx.save(work(after))
        // A role that ended has caps over nothing (T-L18), in the write that ends it.
        if after.state == .terminated, before.state != .terminated { try BudgetBook(tx).close(.role(after.project, after.role), by: "lampd") }
        return try read(tx, id)
    }

    // theirs: server/src/modules/agent-lifecycle/adapters/configuration.ts#updateAgentConfiguration at dadbc495
    /// What its runs are changed while it was being prepared, tried or started again: the
    /// word of who was at it is not heard, and the phase is done again from its beginning.
    /// One that stands, or stands still, goes on as it is.
    static func invalidate(_ tx: StoreTransaction, _ id: String) throws {
        guard let found = try tx.get(Engine.Role.self, id), [.preparing, .verifying, .resuming].contains(found.state), let was = found.operation else { return }
        var op = Engine.RoleOperation(id: UUID().uuidString, resumeState: was.resumeState)
        op.pauseCause = was.pauseCause
        let text = String(decoding: try EngineRowCodec.encoder.encode(op), as: UTF8.self)
        guard try tx.claim(Engine.Role.self, id, column: "version", seen: .int(Int64(found.version)), set: ["operation": .text(text), "error": .null], by: "team files") else { return }
        guard var work = try tx.get(RoleWorkRow.self, id) else { return }
        work.holderBoot = nil
        work.holderPid = nil
        work.pendingReason = nil
        work.pendingPasses = 0
        try tx.save(work)
    }

    /// Everything but the state and the version, which only a move changes.
    static func row(_ s: RoleStanding, over row: Engine.Role) -> Engine.Role {
        var out = row
        out.holds = s.holds
        out.pauseReason = s.holds.first
        out.error = s.error
        out.pausedAt = s.pausedAt
        out.updatedAt = s.updatedAt
        out.operation = s.operation.map { op in
            var o = Engine.RoleOperation(id: op.id, resumeState: op.resumeState)
            o.hostComplete = op.hostComplete
            o.completedSteps = op.completedSteps
            o.attempts = op.attempts
            o.leaseOwner = op.leaseOwner
            o.leaseUntil = op.leaseUntil
            o.retryAt = op.retryAt
            o.retryRequired = op.retryRequired
            o.verificationFailures = op.verificationFailures
            o.waitingForSignal = op.waitingForSignal
            o.recheckRequested = op.recheckRequested
            o.pauseCause = op.pauseCause
            return o
        }
        return out
    }

    static func work(_ s: RoleStanding) -> RoleWorkRow {
        RoleWorkRow(id: s.id, work: s.work.rawValue, requiredSteps: s.requiredSteps, holderBoot: s.operation?.leaseHolder?.bootId,
                    holderPid: s.operation?.leaseHolder.map { Int($0.pid) }, pendingReason: s.operation?.pendingReason,
                    pendingPasses: s.operation?.pendingPasses ?? 0)
    }

    static func standing(_ row: Engine.Role, _ work: RoleWorkRow?) -> RoleStanding {
        var s = RoleStanding(id: row.id, state: row.state, work: work.flatMap { .init(rawValue: $0.work) } ?? .idle, holds: row.holds,
                             version: row.version, updatedAt: row.updatedAt)
        s.requiredSteps = work?.requiredSteps
        s.error = row.error
        s.pausedAt = row.pausedAt
        s.operation = row.operation.map { o in
            var op = RoleOperation(id: o.id, resumeState: o.resumeState, pauseCause: o.pauseCause)
            op.hostComplete = o.hostComplete ?? false
            op.completedSteps = o.completedSteps ?? []
            op.attempts = o.attempts ?? 0
            op.leaseOwner = o.leaseOwner
            op.leaseUntil = o.leaseUntil
            if let boot = work?.holderBoot, let pid = work?.holderPid { op.leaseHolder = .init(bootId: boot, pid: Int32(clamping: pid)) }
            op.retryAt = o.retryAt
            op.retryRequired = o.retryRequired ?? false
            op.verificationFailures = o.verificationFailures ?? 0
            op.waitingForSignal = o.waitingForSignal ?? false
            op.recheckRequested = o.recheckRequested ?? false
            op.pendingReason = work?.pendingReason
            op.pendingPasses = work?.pendingPasses ?? 0
            return op
        }
        return s
    }
}
