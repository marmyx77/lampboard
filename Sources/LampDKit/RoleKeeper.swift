import Foundation
import LampBoardCore

/// A project's roles, kept (T-L01…T-L05, T-L15…T-L18): what the person asks of one,
/// and the passes that carry it out.
public struct RoleKeeper {
    public let paths: LampDPaths
    public let runs: RoleRuns
    public var probe: RoleProbe?
    public var now: () -> Date
    public var newId: () -> String
    /// Told a failure's stage and type, never its words.
    public var log: (String) -> Void

    public init(paths: LampDPaths, runs: RoleRuns, probe: RoleProbe? = nil, now: @escaping () -> Date = Date.init,
                newId: @escaping () -> String = { UUID().uuidString }, log: @escaping (String) -> Void = { _ in }) {
        self.paths = paths
        self.runs = runs
        self.probe = probe
        self.now = now
        self.newId = newId
        self.log = log
    }

    public struct Refusal: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    func roles(_ project: String) -> [TeamRole]? {
        TeamsConfig.load(paths.teamsFile).projects[project]?.folder.flatMap { TeamFolder.check(folder: $0).team?.roles }
    }

    /// The roles of a project as they stand: those the team was applied with that
    /// keep no life yet are ready, as they were before there was one.
    public func standings(_ project: String) throws -> [RoleStanding] {
        let kept = Store.exists(paths) ? try EngineRoleStore(Store.open(paths)).all().filter { $0.project == project } : []
        let known = Set(kept.map(\.role))
        let legacy = (TeamsConfig.load(paths.teamsFile).projects[project]?.roles ?? []).filter { !known.contains($0) }
        return (kept + legacy.map { .legacy("\(project)/\($0)", at: now()) }).sorted { $0.id < $1.id }
    }

    /// The roles proposed and not answered: inert, nothing of them written (T-H02).
    public func proposed(_ project: String) -> [(role: String, item: String)] {
        RegistroStore(paths: paths).state().all.filter { RoleProposal.stage(of: $0) == .proposed && $0.item.owner.project == project }
            .compactMap { entry in entry.item.proposal.map { ($0.role, entry.item.id) } }.sorted { $0.0 < $1.0 }
    }

    func standing(_ project: String, _ role: String, in store: EngineRoleStore) throws -> RoleStanding {
        if let found = try store.standing("\(project)/\(role)") { return found }
        guard TeamsConfig.load(paths.teamsFile).projects[project]?.roles?.contains(role) == true else {
            throw Refusal("\(role) is not a role of \(project)")
        }
        return .legacy("\(project)/\(role)", at: now())
    }

    // MARK: what the person asks

    /// Every one of these is the person's (D232): an agent does not pause, resume,
    /// end, try or approve a role, its own least of all.
    public func command(_ command: RoleLifecycle.Command, project: String, role: String, caller: Caller) throws -> RoleStanding {
        if case .agent(let why) = caller { throw Refusal("\(command.rawValue) is the person's to ask (\(why))") }
        guard [.pause, .resume, .terminate, .retry, .approve, .reject].contains(command) else { throw Refusal("\(command.rawValue) is not asked by hand") }
        let store = EngineRoleStore(try Store.open(paths))
        if command == .resume {
            let health = try chain(project, role, in: store)
            if let repair = health.repair { throw Refusal(repair) }
        }
        let first = try standing(project, role, in: store)
        var refusal: Refusal?
        let written = try store.update(first.id) { found in
            let standing = found ?? first
            switch standing.changed(command, .init(hold: command == .pause ? .manual : nil, operationId: newId()), now: now()) {
            case .changed(let after): return after
            case .unchanged: return found == nil ? standing : nil
            case .stale: refusal = Refusal("\(role) was changed meanwhile")
            case .refused(let why): refusal = Refusal(why.description)
            }
            return nil
        }
        if let refusal { throw refusal }
        return try written ?? standing(project, role, in: store)
    }

    // theirs: server/src/modules/agent-lifecycle/index.ts#requestAgentHireInTransaction at dadbc495
    /// A role that comes to the team by the person's yes: it waited for one, and is
    /// prepared. One that ended, under the same name, begins again as another; one that
    /// stands is not begun again.
    /// - Parameter cap: tokens a week it was approved with, put in the write that begins its life.
    @discardableResult
    public func hire(project: String, role: String, cap: Int? = nil, by: String = "person") throws -> RoleStanding {
        let id = "\(project)/\(role)"
        let store = EngineRoleStore(try Store.open(paths))
        let begun = RoleStanding(id: id, state: .pendingApproval, operation: RoleOperation(id: newId()), updatedAt: now())
        try store.begin(begun) { tx in
            guard let cap else { return }
            try RoleCaps.hired(project, role, cap, by: by, in: tx)
        }
        try Store.open(paths).write { tx in
            let approved = try EngineRoleStore.update(tx, id) { found in
                guard let found, found.state == .pendingApproval else { return nil }
                return found.changed(.approve, .init(operationId: newId()), now: now()).standing
            }
            // A cap it begins under is told to it here: before its yes it takes no hold.
            if approved != nil { try BudgetBook(tx).tellSpent(.role(project, role)) }
        }
        guard let standing = try store.standing(id) else { throw Refusal("\(role) could not be kept") }
        return standing
    }

    /// A role that left its team: its end begun and taken as far as it goes now. Nil
    /// when there was nothing to end.
    public func end(project: String, role: String) throws -> RoleStanding? {
        let id = "\(project)/\(role)"
        let busy = runs.live(project: project).contains { $0.role == role && runs.alive($0) != false }
        guard busy || Store.exists(paths) else { return nil }
        let store = EngineRoleStore(try Store.open(paths))
        guard try busy || store.standing(id) != nil else { return nil }
        try store.update(id) { found in
            let standing = found ?? .legacy(id, at: now())
            return standing.changed(.terminate, .init(operationId: newId()), now: now()).standing
        }
        try pass(only: id)
        return try store.standing(id)
    }

    func chain(_ project: String, _ role: String, in store: EngineRoleStore) throws -> RoleChain.Health {
        guard let roles = roles(project) else { throw Refusal("\(project)'s team folder cannot be read") }
        let kept = try store.all().filter { $0.project == project }
        return RoleChain.health(of: role, in: roles, over: Set(kept.filter(\.state.isEnding).map(\.role)),
                                paused: Set(kept.filter { $0.status == .paused }.map(\.role)))
    }

    // MARK: the passes

    /// One pass over what is due. The round's own takes every phase but the one that
    /// spends: a role is tried only by a pass a person asked for (D230).
    /// - Parameter only: one role, taken whatever its place.
    public func pass(only: String? = nil, trying: Bool = false) throws {
        guard Store.exists(paths) else { return }
        let store = try Store.open(paths)
        let kept = EngineRoleStore(store)
        let gate = RoleGate(paths: paths)
        let probe = self.probe?.charged(to: paths)
        let paths = self.paths
        let driver = RoleDriverLive(
            store: store, runs: runs, team: { roles($0) },
            trial: { project, role in
                guard let probe, case .success(let found) = RoleCommand.config(paths: paths, project: project, role: role) else { return nil }
                let config = found.config
                return Trial(capped: { probe.spend?.refusal(config) }, capCode: RoleProbe.capCode(config), test: { probe.test(config) }, proof: {
                    guard let key = try? RoleProof.machineKey(paths) else { return nil }
                    return RoleProof.digest(config, trusted: probe.trusted, key: key,
                                            instructions: RoleFiles.fingerprint(folder: config.folder, role: role), program: probe.runtime("claude"))
                })
            },
            over: { project in Set(try kept.all().filter { $0.project == project && $0.state.isEnding }.map(\.role)) })
        try releaseDead(kept)
        let worker = RoleWorker(
            store: kept, driver: driver, switches: { gate.switches($0.project) }, holder: Self.me,
            report: { log("role \($0.phase?.rawValue ?? "?"), \($0.stage.rawValue): \(ProbeDiagnostic.errorName($1) ?? "?")") },
            now: now, newId: newId, takes: { $0 != .verifying || trying })
        if let only { try worker.process(only) } else { try worker.sweep() }
    }

    /// The round's pass: what a pause, an end or a hold has left to do. A failure is
    /// the next round's to try.
    public static func round(paths: LampDPaths, now: Date, environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard Store.exists(paths), let runs = SystemdRoleRuns(paths: paths, environment: environment) else { return }
        try? RoleKeeper(paths: paths, runs: runs, now: { now }).pass()
    }

    /// The work a process took and did not live to finish.
    func releaseDead(_ store: EngineRoleStore) throws {
        for standing in try store.all() {
            guard let holder = standing.operation?.leaseHolder, standing.operation?.leaseOwner != nil, Self.isGone(holder) else { continue }
            try store.update(standing.id) { $0?.released(holder: holder) }
        }
    }

    static var bootId: String {
        (try? String(contentsOfFile: "/proc/sys/kernel/random/boot_id", encoding: .utf8))?.trimmed ?? ""
    }
    /// The boot with the process's own start, so that its number taken again is another process.
    static func boot(of pid: Int32) -> String? {
        guard let stat = try? String(contentsOfFile: "/proc/\(pid)/stat", encoding: .utf8), let close = stat.lastIndex(of: ")") else { return nil }
        let fields = stat[stat.index(after: close)...].split(separator: " ")
        // Field 22 is the start; a zombie has none of its work left.
        guard fields.count > 19, fields[0] != "Z" else { return nil }
        return bootId + ":" + fields[19]
    }
    static let me: RoleOperation.LeaseHolder? = boot(of: ProcessInfo.processInfo.processIdentifier)
        .map { .init(bootId: $0, pid: ProcessInfo.processInfo.processIdentifier) }
    /// Proven: this boot is another, or the process with that start is not there.
    static func isGone(_ holder: RoleOperation.LeaseHolder) -> Bool {
        guard FileManager.default.fileExists(atPath: "/proc/self/stat") else { return false }
        return boot(of: holder.pid) != holder.bootId
    }
}
