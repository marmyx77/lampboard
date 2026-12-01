import Foundation
import LampBoardCore

/// A run of a role that is going, as far as anybody knows.
public struct RoleRun: Equatable, Sendable {
    /// `<task>#<n>`.
    public var id: String
    public var role: String
    public var unit: String
    public init(id: String, role: String, unit: String) {
        self.id = id
        self.role = role
        self.unit = unit
    }
}

/// The runs of the roles: which go, whether one still has a process, and an end asked.
public protocol RoleRuns {
    func live(project: String) -> [RoleRun]
    /// Asked, not waited for.
    func stop(_ run: RoleRun) throws
    /// Whether a process of it is still there; nil when that cannot be told.
    func alive(_ run: RoleRun) -> Bool?
}

/// The executor's, by its ledger and by systemd.
public struct SystemdRoleRuns: RoleRuns {
    public let paths: LampDPaths
    public let systemctl: String

    public init?(paths: LampDPaths, environment: [String: String]) {
        let named = environment["LAMPD_SYSTEMCTL"].flatMap { $0.isEmpty ? nil : $0 }
        guard let tool = named ?? ["/usr/bin/systemctl", "/bin/systemctl"].first(where: FileManager.default.isExecutableFile) else { return nil }
        self.paths = paths
        systemctl = tool
    }

    public func live(project: String) -> [RoleRun] {
        let snapshot = TaskLedger(paths: paths).snapshot()
        return snapshot.all.compactMap { record in
            guard let team = record.team, team.project == project, let run = snapshot.lastRun(record.id) else { return nil }
            // A start that timed out, or a run given up for lost, may still have its unit.
            guard run.phase.isLive || run.phase == .launchTimedOut || run.phase == .lost else { return nil }
            return RoleRun(id: "\(record.id)#\(run.run)", role: team.role, unit: run.unit)
        }
    }

    public func stop(_ run: RoleRun) throws {
        let result = try Command.run(systemctl, ["--user", "stop", "--no-block", run.unit + ".service"], deadline: 15)
        // 5: there is no such unit, and nothing to stop.
        guard result.succeeded || result.status == 5 else { throw LampDError.io("systemctl exited \(result.status)") }
    }

    public func alive(_ run: RoleRun) -> Bool? {
        guard let result = try? Command.run(systemctl, ["--user", "show", "--property=ActiveState", "--value", run.unit + ".service"], deadline: 15),
              result.succeeded else { return nil }
        switch result.output.trimmed {
        case "inactive", "failed": return false
        case "active", "activating", "deactivating", "reloading": return true
        default: return nil
        }
    }
}

/// A role's test, and what a pass of it would be of, now: nil when a pass proves nothing
/// afterwards.
struct Trial {
    /// The cap that holds its hello now, in words.
    var capped: () -> String?
    /// The check of a test that a cap stopped between the two looks.
    var capCode: String
    var test: () -> EnvironmentTest
    var proof: () -> String?
}

/// What each phase of a role's life does on this machine.
struct RoleDriverLive: RoleDriver {
    let store: Store
    let runs: RoleRuns
    /// The roles of a project and what each answers to; nil when its folder cannot be read.
    let team: (String) -> [TeamRole]?
    /// The role's test and what a pass of it would prove, both of one reading of its
    /// settings: a change of them meanwhile is another test's. Nil when it cannot be read.
    let trial: (String, String) -> Trial?
    let over: (String) throws -> Set<String>
    var readied: (RoleStanding) throws -> Void = { _ in }

    /// Who a run was stopped by, for its role's pause or its end.
    static let stopBy = "role"
    /// How long a stopped run's unit is waited for before the role is said to wait for it.
    static let stopWait: TimeInterval = 5

    func host(_ role: RoleStanding) throws -> RoleStep {
        switch role.state {
        case .preparing:
            guard let roles = team(role.project), roles.contains(where: { $0.slug == role.role }) else { throw RoleFailure.folderInvalid }
            return .complete
        case .verifying:
            guard let trial = trial(role.project, role.role) else { throw RoleFailure.environmentUnavailable }
            let before = trial.proof()
            // Passed already, with everything as it is now: not paid for twice.
            if let before, try store.read({ try $0.get(RoleProof.self, role.id)?.digest }) == before { return .complete }
            // Not its failure: it waits for the cap as it waits for STOP.
            if let why = trial.capped() { return .pending(why) }
            let test = trial.test()
            if test.has(trial.capCode) { return .pending("a cap was reached before the hello") }
            if let failure = test.verdict { throw failure }
            // Something the test used changed while it ran: what passed is not known.
            if let before, trial.proof() == before {
                try store.write { tx in
                    guard try EngineRoleStore.read(tx, role.id)?.version == role.version else { return }
                    try tx.save(RoleProof(id: role.id, digest: before, at: tx.at))
                }
            }
            return .complete
        case .pausing: return try stopped(role, others: [])
        case .terminating, .cleaningUp:
            return try stopped(role, others: RoleChain.orphans(of: role.role, in: team(role.project) ?? [], over: over(role.project)))
        default: return .complete
        }
    }

    func ready(_ role: RoleStanding) throws { try readied(role) }

    /// Every run of the role, and of those its end leaves alone, is asked to stop and
    /// proven gone: its unit has no process. What cannot be told is not gone.
    func stopped(_ role: RoleStanding, others: [String]) throws -> RoleStep {
        let mine = runs.live(project: role.project).filter { $0.role == role.role || others.contains($0.role) }
        var waiting: String?, stopping: [RoleRun] = []
        for run in mine {
            guard runs.alive(run) != false else { continue }
            try store.write { tx in
                // Written as a Stop first, with whose it is: its own exec ends it as one.
                if let row = try tx.get(Engine.Run.self, run.id), row.state.isLive, row.stopRequestedAt == nil {
                    let cap = role.state == .pausing && (role.operation?.pauseCause ?? role.holds) == [.budget]
                    _ = try TaskExecutor.askStop(tx, run: row, .init(source: .controlPlane, expected: true, initiator: .system, by: cap ? BudgetBook.stopBy : Self.stopBy,
                                                                     reason: role.state == .pausing ? "the role is paused" : "the role is over", at: tx.at))
                }
                if try tx.get(RoleStop.self, run.id, role.id) == nil {
                    try tx.insert(RoleStop(run: run.id, role: role.id, phase: role.state.rawValue,
                                           holds: role.state == .pausing ? role.operation?.pauseCause ?? role.holds : [], at: tx.at))
                }
            }
            try runs.stop(run)
            stopping.append(run)
        }
        // Its unit is gone a second or two after the stop (the rehearsal's R4): looked at again for a
        // few seconds before the role is said to wait for it, and its next look put off.
        let until = Date().addingTimeInterval(runs is SystemdRoleRuns ? Self.stopWait : 0)
        while stopping.contains(where: { runs.alive($0) != false }), Date() < until { usleep(250_000) }
        if stopping.contains(where: { runs.alive($0) != false }) { waiting = "a run is still stopping" }
        return waiting.map(RoleStep.pending) ?? .complete
    }
}
