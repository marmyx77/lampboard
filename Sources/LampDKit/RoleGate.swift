import Foundation
import LampBoardCore

/// Whether a role may be started now (D230): asked by whatever starts one, and by
/// the budgets to put and take away their hold. STOP and the project's stop are
/// read first, from their own files, before the store is looked at: a store that
/// does not open cannot hide them.
public struct RoleGate {
    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    public func switches(_ project: String) -> Set<RoleHold> {
        let files = RegistroSwitches(paths: paths)
        var out: Set<RoleHold> = []
        if files.stopped { out.insert(.stop) }
        if files.projectStopped(project) { out.insert(.projectStop) }
        return out
    }

    public enum Answer: Equatable, Sendable {
        case go
        /// Kept still, and it goes on when the holds are gone.
        case held([RoleHold])
        /// Not standing yet, or not any more: in a person's words.
        case no(String)
        public var goes: Bool { self == .go }
        public var words: String {
            switch self {
            case .go: return "it may be started"
            case .held(let holds): return RoleHold.sentence(holds) ?? "Paused"
            case .no(let why): return why
            }
        }
    }

    /// Why not, or `go`. What cannot be read is not a yes.
    public func ask(_ project: String, _ role: String) -> Answer {
        let stops = switches(project)
        guard stops.isEmpty else { return .held(RoleHold.allCases.filter(stops.contains)) }
        // Nobody's role is nobody to start, whatever is in the folder; one with a life says its own.
        let known = TeamsConfig.load(paths.teamsFile).projects[project]?.roles?.contains(role) ?? true
        guard Store.exists(paths) else { return known ? .go : .no("\(role) is not a role of \(project)") }
        do {
            let store = EngineRoleStore(try Store.open(paths))
            let standing = try store.standing("\(project)/\(role)")
            guard known || standing != nil else { return .no("\(role) is not a role of \(project)") }
            let own = standing.map(Self.answer) ?? .go
            guard own.goes else { return own }
            // It stands, and answers to somebody who does (T-C03).
            let chain = RoleMembers.of(project, paths: paths, kept: try store.all())
            return Self.broken(role, chain).map { .no($0) } ?? .go
        } catch {
            return .no("the engine's store does not open: \(error)")
        }
    }

    /// Why a role that stands answers to one that does not (T-C03), or nil.
    static func broken(_ role: String, _ chain: [RoleChain.Member]) -> String? {
        guard chain.contains(where: { $0.slug == role }) else { return nil }
        return RoleChain.health(of: role, among: chain).repair
    }

    /// A wake of it may wait for it to go on: false for a role that is over, under one
    /// that is over (T-C03, the stricter of p-roles and p-work), or that cannot be read.
    public func mayWait(_ project: String, _ role: String) -> Bool {
        guard Store.exists(paths) else { return true }
        do {
            let store = EngineRoleStore(try Store.open(paths))
            if try store.standing("\(project)/\(role)")?.state.isEnding == true { return false }
            return Self.broken(role, RoleMembers.of(project, paths: paths, kept: try store.all())) == nil
        } catch { return false }
    }

    static func answer(_ s: RoleStanding) -> Answer {
        let holds = s.holds(with: [])
        switch s.state {
        case .ready: return holds.isEmpty ? .go : .held(holds)
        case .pausing, .paused, .resuming: return holds.isEmpty ? .no("\(s.role) is not standing again yet") : .held(holds)
        case .pendingApproval: return .no("\(s.role) waits for your yes")
        case .preparing, .verifying: return .no(s.error ?? "\(s.role) is not ready yet")
        case .terminating, .cleaningUp, .terminated, .rejected: return .no("\(s.role) is no longer a role")
        }
    }

    /// Why this change of a team may not be applied by who asks it, or nil (T-H02, T-L21):
    /// the files of a team that is there are the person's to change, whichever of them —
    /// a role's words, its permissions, its cap, who it answers to, who is in the team.
    /// Applied as it stands, by an agent, it registers nothing else. A team that is not
    /// registered yet is the person's to register: `isNew` says so, and it is proposed (G9).
    public static func applyRefusal(paths: LampDPaths, folder raw: String, files: [String: String]?, removing: [String] = [], caller: Caller) -> String? {
        guard case .agent(let why) = caller else { return nil }
        let folder = raw.count > 1 && raw.hasSuffix("/") ? String(raw.dropLast()) : raw
        let project = (folder as NSString).lastPathComponent
        let teams = TeamsConfig.load(paths.teamsFile)
        // By its name, and by its folder: the same team under another's path is that team.
        guard let known = teams.projects[project] ?? teams.projects.values.first(where: { $0.folder.map(Self.real) == Self.real(folder) }) else {
            // Its files are written by the person, or by the agent before it asks: proposed as the folder holds them.
            return files == nil && removing.isEmpty ? nil : "\(project) is not a team yet: write its files in \(folder), then apply it as it stands, and the person is asked to register it (\(why))"
        }
        let team = files.map { TeamFormat.check(files: $0, folder: project).team } ?? TeamFolder.check(folder: folder).team
        let new = (team?.roles.map(\.slug) ?? []).filter { !(known.roles ?? []).contains($0) }
        if !new.isEmpty {
            return "\(new.joined(separator: ", ")): a new role is the person's to add (\(why)): propose it (lampd item new --kind role_proposal)"
        }
        let no = "a team's files are the person's to change (\(why)): say what you would change in an item (lampd item new --kind question)"
        if !removing.isEmpty { return no }
        if let files {
            let there = TeamFolder.read(folder: folder).files
            if files.contains(where: { there[$0.key] != $0.value }) { return no }
        }
        if known.folder.map(Self.real) != Self.real(folder) { return no }
        guard let team else { return nil }
        let same = team.mode == known.mode && team.director == known.director && team.account == known.account ?? "default"
            && Set(team.roles.map(\.slug)) == Set(known.roles ?? [])
        guard same else { return no }
        // What was written by hand since the person's last word is not registered by an agent
        // either, not even as nothing: its settings and its words are the person's (D270).
        guard let home = known.folder else { return nil }
        do { return try TeamDesk(paths: paths, folder: home).unsaid().isEmpty ? nil : no } catch { return no }
    }

    /// An agent's apply of a team that is not registered here: proposed to the person, never applied (G9).
    public static func isNew(paths: LampDPaths, folder raw: String, caller: Caller) -> String? {
        guard case .agent(let why) = caller else { return nil }
        let folder = raw.count > 1 && raw.hasSuffix("/") ? String(raw.dropLast()) : raw
        let teams = TeamsConfig.load(paths.teamsFile)
        let known = teams.projects[(folder as NSString).lastPathComponent] ?? teams.projects.values.first(where: { $0.folder.map(Self.real) == Self.real(folder) })
        return known == nil ? why : nil
    }

    static func real(_ path: String) -> String { URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path }

    /// The budgets' hold, put or taken away in the transaction of the cost that spent
    /// it, or of the raise (T-L02). A role that keeps no life yet begins one with it.
    /// Nil when nothing changed.
    @discardableResult
    public static func budget(_ spent: Bool, project: String, role: String, in tx: StoreTransaction) throws -> RoleStanding? {
        let id = "\(project)/\(role)"
        return try EngineRoleStore.update(tx, id) { found in
            let standing = found ?? RoleStanding.legacy(id, at: tx.at)
            if found == nil, !spent { return nil }
            let others = standing.holds.filter { $0 != .budget }
            return standing.changed(.reconcile, .init(operationId: UUID().uuidString), policy: spent ? others + [.budget] : others, now: tx.at).standing
        }
    }
}
