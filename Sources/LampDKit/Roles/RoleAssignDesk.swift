import Foundation
import LampBoardCore

/// Whether who asks may do this with an item, by the roles there are and what the person
/// allows each (T-C02, T-C07…T-C10).
public struct RoleAssignDesk {
    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    // MARK: who asks

    /// The role a command is run by: of the run it is in, by its unit; of the conversation
    /// it is in, by what is known of it. Nil for an agent that is no role.
    /// - Parameter scope: the run this process is in, as `RunScope` reads it (D239): a run the
    ///   executor told its role is that role's, as its unit would say. Asked only where no proof
    ///   is given: with lane agents' proof (`proved`, D381) the proof is the one reading.
    public static func actor(paths: LampDPaths, caller: Caller, cgroup: String, session: String?, scope: RunScope? = nil,
                             proved: ProvedRun? = RoleAssignDesk.provedRun) -> RoleAssignment.Actor {
        guard case .agent = caller else { return .person }
        // A run is proved by its own processes, not by its cgroup's name, which a run can make
        // (verifier seven): with the proof here, a unit it does not prove is nobody's.
        if let proved {
            if let run = proved() { return run.role.map { .agent(role: "\(run.project)/\($0)") } ?? .stranger }
            if unit(in: cgroup) != nil { return .stranger }
        } else if let scope, !scope.project.isEmpty, let role = scope.role {
            return .agent(role: "\(scope.project)/\(role)")
        } else if let unit = unit(in: cgroup) {
            for record in TaskLedger(paths: paths).snapshot().all where TaskExecutor.unitName(record.id) == unit || unit.hasPrefix(TaskExecutor.unitName(record.id) + "-") {
                if let team = record.team { return .agent(role: "\(team.project)/\(team.role)") }
            }
        }
        // In no run and in no conversation: an agent's, and nobody knows whose.
        guard let session, V1Validation.isSessionId(session) else { return .stranger }
        for (project, team) in TeamsConfig.load(paths.teamsFile).projects {
            if let director = team.director, team.directorSession == session { return .agent(role: "\(project)/\(director)") }
        }
        let ledger = TaskLedger(paths: paths).snapshot()
        for record in ledger.all {
            guard let team = record.team, ledger.runs[record.id]?.contains(where: { $0.session == session }) == true else { continue }
            return .agent(role: "\(team.project)/\(team.role)")
        }
        return .agent(role: nil)
    }

    /// The run this process is proved to be in: its project and role. Nil when it cannot be proved.
    public typealias ProvedRun = () -> (project: String, role: String?)?

    /// Lane agents' proof (`RunScope.proved`, p-codex 3f6badf3), given once by lampd's main
    /// before any verb. Where it is not given (cases of the desk alone) a unit is read by its
    /// name, which is a fence (D381).
    nonisolated(unsafe) public static var provedRun: ProvedRun?

    static func unit(in cgroup: String) -> String? {
        guard let from = cgroup.range(of: TaskExecutor.unitPrefix) else { return nil }
        let rest = cgroup[from.lowerBound...].prefix { !"/\n".contains($0) }
        return rest.hasSuffix(".service") ? String(rest.dropLast(".service".count)) : String(rest)
    }

    /// This process's.
    /// - Parameter scope: the run this process is in, as `lampd` read it once (its token's binding).
    public static func current(paths: LampDPaths, environment: [String: String], scope: RunScope?) -> RoleAssignment.Actor {
        actor(paths: paths, caller: .current(environment: environment), cgroup: (try? String(contentsOfFile: "/proc/self/cgroup", encoding: .utf8)) ?? "",
              session: Caller.session(environment: environment), scope: scope)
    }

    // MARK: what is asked

    /// Whom a gift is to, read once (T-C07, T-C10).
    enum Target: Equatable {
        case person
        /// A role of the item's project, as `project/role`.
        case role(String)
        /// A conversation of the item's project that is no role's, as `project#session`.
        case conversation(String)
        case refused(String)
    }

    /// - Parameter to: as a gift names it: `project/role`, a role of its project, `project#session`, `you`.
    func target(_ to: String, of entry: RegistroState.Entry, reach: ItemReach) -> Target {
        let project = entry.item.owner.project
        guard to == to.trimmed, let read = GiveSuggestion(to, project: project) else { return .refused("\(to) is nobody: a role, project/role, project#session or you") }
        switch read {
        case .person: return .person
        case .role(let key):
            let parts = key.components(separatedBy: "/")
            return role(parts[0], parts[1], of: project)
        case .conversation(let key):
            let parts = key.components(separatedBy: "#")
            guard parts.count == 2, !parts[0].contains("/") else { return .refused("\(to) is nobody: a role is project/role, a conversation project#session") }
            guard parts[0] == project else { return .refused("\(parts[0]) is another project: \(entry.item.id) is \(project)'s") }
            guard V1Validation.isSessionId(parts[1]), reach.isConversation(parts[1], project: project) else { return .refused("no conversation \(parts[1].prefix(8)) of \(project) is known on this machine") }
            // A role's own conversation is the role: what holds it holds its conversation.
            return reach.role(of: parts[1], project: project).map { role(project, $0, of: project) } ?? .conversation(key)
        }
    }

    private func role(_ project: String, _ role: String, of own: String) -> Target {
        guard project == own else { return .refused("\(project) is another project: the item is \(own)'s") }
        guard let known = TeamsConfig.load(paths.teamsFile).projects[project]?.roles, !known.contains(role) else { return .role("\(project)/\(role)") }
        // One that ended says so; one that never was is no role.
        let over = RoleMembers.live(project, paths: paths).contains { $0.slug == role }
        return over ? .role("\(project)/\(role)") : .refused("\(role) is not a role of the team")
    }

    /// Why the item may not be given to this one, or nil.
    public func refusal(give entry: RegistroState.Entry, to: String, by actor: RoleAssignment.Actor, in state: RegistroState, reach: ItemReach? = nil) -> String? {
        if actor == .stranger, let owner = Self.owner(entry) { return "\(entry.item.id) is \(owner)'s, and whose you are is not known: \(Self.unknown)." }
        let target = target(to, of: entry, reach: reach ?? ItemReach(paths: paths, state: state))
        var role: String?
        switch target {
        case .refused(let why): return why
        case .person: break
        case .role(let key): role = key
        case .conversation:
            // Nobody's rules hold a conversation that is no role's: a role that gives by rule gives to roles.
            do {
                if actor.role != nil, try RoleSwitches.scope(paths, actor.role) != .project { return "\(actor.role ?? "it") gives work to roles, and \(to) is none. Only the person changes it (lampd role may --assign project)." }
            } catch { return "whom \(actor.role ?? "it") may give work to cannot be read: \(error)" }
        }
        // Back to who wrote the item itself is an answer; back to who wrote what is above it is a loop.
        if let role, let why = assign(role, by: actor, ancestors: Array(RoleAssignment.ancestors(of: entry.item.id, in: state).dropFirst())) { return why }
        return interaction(.init(actor: actor.role, operation: .assign, owner: Self.owner(entry), hasItem: true, target: role, toPerson: target == .person))
    }

    /// Why this role may not be given work, or nil. A role of a project with no team here
    /// is nobody's to judge.
    public func assign(_ key: String, kind: RoleEligibility.Kind = .work, by actor: RoleAssignment.Actor, ancestors: [RoleAssignment.Ancestor] = []) -> String? {
        let parts = key.components(separatedBy: "/")
        guard parts.count == 2, let team = TeamsConfig.load(paths.teamsFile).projects[parts[0]], team.roles != nil else { return nil }
        let scope: RoleAssignment.Scope
        do { scope = try RoleSwitches.scope(paths, actor.role) } catch { return "whom \(actor.role ?? "it") may give work to cannot be read: \(error)" }
        return RoleAssignment.refusal(.init(actor: actor, project: parts[0], role: parts[1], kind: kind, members: RoleMembers.live(parts[0], paths: paths),
                                            mode: team.mode, ancestors: ancestors, scope: scope))
    }

    // MARK: what it does

    /// What giving it did, for whom it was given to; nil when that is no role of a team here.
    /// The seam with the waker (T-C12): it wakes by `AssignmentWake.wake`'s key, once, and
    /// what `waits` is looked at again when the role goes on.
    public func given(_ entry: RegistroState.Entry) -> AssignmentWake? {
        guard let to = entry.givenTo, case .role(let key)? = GiveSuggestion(to, project: entry.item.owner.project) else { return nil }
        let parts = key.components(separatedBy: "/")
        guard parts.count == 2, parts[0] == entry.item.owner.project, TeamsConfig.load(paths.teamsFile).projects[parts[0]]?.roles != nil else { return nil }
        let members = RoleMembers.live(parts[0], paths: paths), gate = RoleGate(paths: paths)
        let kept = (Store.exists(paths) ? try? EngineRoleStore(Store.open(paths)).standing(key) : nil) ?? RoleStanding.legacy(key, at: Date(timeIntervalSince1970: 0))
        return AssignmentWake.of(entry, role: parts[1], name: members.first { $0.slug == parts[1] }?.name ?? parts[1], eligibility: .of(parts[1], among: members),
                                 holds: kept.holds(with: gate.switches(parts[0])))
    }

    func interaction(_ ask: RoleInteraction.Ask) -> String? {
        guard ask.actor != nil else { return nil }
        do {
            let off = try RoleSwitches.off(paths)
            return RoleInteraction.denial(ask) { off.contains($0 + " " + $1.rawValue) }?.words
        } catch { return "what it may do to another's cannot be read: \(error)" }
    }

    /// Who has an item now, as `project/role`; nil for the person, a conversation, nobody.
    static func owner(_ entry: RegistroState.Entry) -> String? {
        if let given = entry.givenTo {
            guard case .role(let key)? = GiveSuggestion(given, project: entry.item.owner.project) else { return nil }
            return key
        }
        if let gone = entry.ownerGoneTo { return gone == "you" ? nil : "\(entry.item.owner.project)/\(gone)" }
        return entry.item.owner.role.map { "\(entry.item.owner.project)/\($0)" }
    }

    /// What says a role or a conversation is over, or is another: an agent does not take its items by it.
    func over(_ verb: String, owner: String?, from: String?, to: String?, by actor: RoleAssignment.Actor, reach: ItemReach) -> String? {
        let teams = TeamsConfig.load(paths.teamsFile)
        if verb == "gone" {
            guard let owner else { return nil }
            let parts = owner.components(separatedBy: "#"), role = owner.components(separatedBy: "/")
            if parts.count > 1 {
                guard let session = parts.last, reach.live(session) != nil || teams.projects[parts[0]].map({ $0.directorSession == session || reach.role(of: session, project: parts[0]) != nil }) == true else { return nil }
                return "\(owner) is there: its items are not another's. Only the person says it is gone."
            }
            guard role.count == 2, teams.projects[role[0]]?.roles?.contains(role[1]) == true else { return nil }
            return "\(role[1]) is a role of \(role[0]): its items are not another's. Only the person says it is gone."
        }
        guard let from, let to else { return nil }
        for project in teams.projects.keys.sorted() {
            guard let was = reach.role(of: from, project: project), actor.role != "\(project)/\(was)" || (reach.role(of: to, project: project).map { $0 != was } ?? false) else { continue }
            return "\(from.prefix(8)) is a conversation of \(was)'s: its items follow that role alone."
        }
        return actor == .stranger ? "whose conversation this is is not known: \(Self.unknown)" : nil
    }

    static let unknown = "run it from a conversation or from a role's run, or tell the person"

    static let comments: Set<String> = ["say", "note"]
    static let edits: Set<String> = ["resolve", "withdraw", "close", "settle", "did", "done", "snooze", "tick", "join", "reopen", "undo", "change", "retry", "wake", "seen", "split", "run", "answer", "accept_unverified", "clear"]

    /// Whether this role, as `project/role`, only checks (D380): its team's files say so, and
    /// it is a role of teams.json.
    public func checks(_ key: String?) -> Bool {
        guard let parts = key?.components(separatedBy: "/"), parts.count == 2, let team = TeamsConfig.load(paths.teamsFile).projects[parts[0]],
              team.roles?.contains(parts[1]) == true, let folder = team.folder else { return false }
        if TeamFolder.check(folder: folder).team?.role(parts[1])?.settings.check == true { return true }
        // Made to work on the disk: it still only checks until the person keeps that (D383).
        return (try? TeamDesk(paths: paths, folder: folder).heldSidecar()).flatMap { held in
            var files = TeamFolder.read(folder: folder).files
            files[TeamFormat.sidecar] = held
            return TeamFormat.check(files: files, folder: (folder as NSString).lastPathComponent).team?.role(parts[1])?.settings.check
        } == true
    }

    /// What a role that only checks may do with `lampd item`: say, and ask (D381).
    /// Not `note`: a director's note takes an item out of the director's digest, which is settling it.
    static let checking: Set<String> = ["say", "show", "list", "seen", "inbox", "today", "file", "revision", "wait", "digest", "prior", "done"]

    public func checkRefusal(_ verb: String, _ arguments: [String], by actor: RoleAssignment.Actor) -> String? {
        guard checks(actor.role) else { return nil }
        func option(_ name: String) -> String? { arguments.firstIndex(of: "--" + name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil } }
        let name = actor.role?.components(separatedBy: "/").last ?? "it"
        if Self.checking.contains(verb) { return nil }
        // Asking is an item of its own, to the person: a question or what blocks it, under its own name.
        if verb == "new", ["question", "blocked"].contains(option("kind") ?? "question"),
           option("role").map({ actor.role == "\(option("project") ?? "")/\($0)" }) ?? true, option("cause") == nil { return nil }
        return "\(name) only checks: it says what it found (lampd item say) and asks the person (lampd item new --kind question); it does not \(verb) work"
    }

    /// Why `lampd item` may not do this, or nil: an agent that is a role, on another's item;
    /// an item it writes for another role, which is giving it work.
    public func refusal(_ arguments: [String], by actor: RoleAssignment.Actor) -> String? {
        guard actor.isAgent else { return nil }
        func option(_ name: String) -> String? {
            arguments.firstIndex(of: "--" + name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        }
        let verb = arguments.dropFirst().first.map { $0.hasPrefix("--") ? "new" : $0 } ?? ""
        if let why = checkRefusal(verb, arguments, by: actor) { return why }
        let state = RegistroStore(paths: paths).state()
        if verb == "gone" || verb == "relink" {
            return over(verb, owner: option("owner"), from: option("from"), to: option("to"), by: actor, reach: ItemReach(paths: paths, state: state))
        }
        if verb == "new" {
            if actor == .stranger, let role = option("role") { return "whose role this is is not known: an item of \(role)'s is written by it. \(Self.unknown.prefix(1).uppercased() + Self.unknown.dropFirst())." }
            // Its own, or a role's nobody is known to be: what it writes is what it says it is.
            guard let own = actor.role, let project = option("project"), let role = option("role"), own != "\(project)/\(role)" else { return nil }
            let key = "\(project)/\(role)"
            let parent = option("cause").flatMap { state[$0] }
            if let why = assign(key, by: actor, ancestors: parent.map { RoleAssignment.ancestors(of: $0.item.id, in: state) } ?? []) { return why }
            return interaction(.init(actor: own, operation: .assign, parentOwner: parent.flatMap(Self.owner), hasParent: parent != nil, target: key))
        }
        guard let item = option("item"), let entry = state[item] else { return nil }
        if actor == .stranger, Self.comments.contains(verb) || Self.edits.contains(verb) || verb == "give", let owner = Self.owner(entry) {
            return "\(item) is \(owner)'s, and whose you are is not known: \(Self.unknown)."
        }
        if Self.comments.contains(verb) { return interaction(.init(actor: actor.role, operation: .comment, owner: Self.owner(entry), hasItem: true)) }
        guard Self.edits.contains(verb) else { return nil }
        let into = verb == "join" ? option("to").flatMap { state[$0] } : nil
        return interaction(.init(actor: actor.role, operation: .edit, owner: Self.owner(entry), hasItem: true, parentOwner: into.flatMap(Self.owner), hasParent: into != nil))
    }
}

/// What the person allows a role, beside proposing (T-C09, T-C10): only what they changed
/// is kept. In the node's own store, so that no file of the team's, and no restore of
/// one, changes it.
public struct RoleSwitches: EngineRow {
    public static let table = "roleSwitches"
    public static let key = ["id", "name"]
    public static let columns: [String: Engine.Column] = ["at": .date]
    public var id: String
    /// A `RoleInteraction`, or `assign`: whom it may give work to.
    public var name: String
    public var value: String
    public var by: String
    public var at: Date

    static let scopeName = "assign"

    /// Every switch that is off, as `project/role setting`.
    static func off(_ paths: LampDPaths) throws -> Set<String> {
        guard Store.exists(paths) else { return [] }
        return try Store.open(paths).read { tx in Set(try tx.all(RoleSwitches.self, where: "value = 'off'").map { $0.id + " " + $0.name }) }
    }

    static func scope(_ paths: LampDPaths, _ role: String?) throws -> RoleAssignment.Scope {
        guard let role, Store.exists(paths), let row = try Store.open(paths).read({ try $0.get(RoleSwitches.self, role, scopeName) }) else { return .team }
        guard let scope = RoleAssignment.Scope(row.value) else { throw LampDError.invalid("\(row.value) is not whom a role may give work to") }
        return scope
    }

    public struct State: Encodable, Equatable {
        public var role: String
        public var proposes: Bool
        public var assign: String
        /// What the person changed.
        public var overrides: [String: Bool]
        /// What holds, every one.
        public var effective: [String: Bool]
    }

    // theirs: packages/shared/src/agent-interaction-permissions.ts#resolveAgentInteractionPermissions at dadbc495
    public static func state(paths: LampDPaths, project: String, role: String) throws -> State {
        let id = "\(project)/\(role)"
        let rows = Store.exists(paths) ? try Store.open(paths).read { try $0.all(RoleSwitches.self, where: "id = ?", [.text(id)]) } : []
        let said = Dictionary(uniqueKeysWithValues: rows.filter { $0.name != scopeName && $0.name != RoleEngines.name }.map { ($0.name, $0.value != "off") })
        return State(role: id, proposes: try RoleMay.said(paths: paths, project: project, role: role)?.proposes ?? true,
                     assign: rows.first { $0.name == scopeName }?.value ?? RoleAssignment.Scope.team.text, overrides: said,
                     effective: Dictionary(uniqueKeysWithValues: RoleInteraction.allCases.map { ($0.rawValue, said[$0.rawValue] ?? true) }))
    }

    /// What is asked of a role's switches: only what is named changes.
    public struct Patch: Equatable {
        public var allow: [String] = []
        public var deny: [String] = []
        public var reset: [String] = []
        public var assign: String?
        public var propose: Bool?
        public init(allow: [String] = [], deny: [String] = [], reset: [String] = [], assign: String? = nil, propose: Bool? = nil) {
            self.allow = allow
            self.deny = deny
            self.reset = reset
            self.assign = assign
            self.propose = propose
        }
        var isEmpty: Bool { allow.isEmpty && deny.isEmpty && reset.isEmpty && assign == nil && propose == nil }
    }

    /// `lampd role may`: what a role may do, read by anybody and changed by the person; all
    /// of what is asked, or none of it.
    public static func may(paths: LampDPaths, project: String, role: String, patch: Patch, json: Bool, caller: Caller) -> TeamCommand.Output {
        if !patch.isEmpty, case .agent(let why) = caller { return .init(text: "what a role may do is the person's to say (\(why))", code: 2) }
        if patch.assign != nil, RoleAssignDesk(paths: paths).checks("\(project)/\(role)") {
            return .init(text: "\(role) only checks: it gives no work, so there is nobody it may give work to", code: 2)
        }
        guard TeamsConfig.load(paths.teamsFile).projects[project]?.roles?.contains(role) == true else { return .init(text: "\(role) is not a role of \(project)", code: 2) }
        let names = patch.allow + patch.deny + patch.reset
        if let odd = names.first(where: { RoleInteraction(rawValue: $0) == nil }) {
            return .init(text: "\(odd) is not a setting: \(RoleInteraction.allCases.map(\.rawValue).joined(separator: ", "))", code: 2)
        }
        if Set(names).count != names.count { return .init(text: "a setting is named twice", code: 2) }
        if let text = patch.assign {
            guard let scope = RoleAssignment.Scope(text) else { return .init(text: "--assign is team, project, or roles joined by commas", code: 2) }
            let known = TeamsConfig.load(paths.teamsFile).projects[project]?.roles ?? []
            if case .roles(let slugs) = scope, let odd = slugs.first(where: { !known.contains($0) }) { return .init(text: "\(odd) is not a role of \(project)", code: 2) }
        }
        let id = "\(project)/\(role)"
        do {
            if !patch.isEmpty {
                try Store.open(paths).write { tx in
                    func put(_ name: String, _ value: String) throws { try tx.save(RoleSwitches(id: id, name: name, value: value, by: "person", at: tx.at)) }
                    for name in patch.allow { try put(name, "on") }
                    for name in patch.deny { try put(name, "off") }
                    for name in patch.reset { try tx.query("DELETE FROM roleSwitches WHERE id = ? AND name = ?", [.text(id), .text(name)]) }
                    if let assign = patch.assign { try put(scopeName, assign) }
                    if let proposes = patch.propose { try tx.save(RoleMay(id: id, proposes: proposes, by: "person", at: tx.at)) }
                }
            }
            let state = try state(paths: paths, project: project, role: role)
            if json {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                return .init(text: String(decoding: try encoder.encode(state), as: UTF8.self), code: 0)
            }
            let off = RoleInteraction.allCases.filter { state.effective[$0.rawValue] == false }.map(\.rawValue)
            return .init(text: "\(role) \(state.proposes ? "may propose a role: each comes to you" : "may not propose a role"); gives work to: \(state.assign)"
                + (off.isEmpty ? "" : "; off: \(off.joined(separator: ", "))"), code: 0)
        } catch { return .init(text: "\(error)", code: 1) }
    }
}
