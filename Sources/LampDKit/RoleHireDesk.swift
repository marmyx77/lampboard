// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/modules/agent-lifecycle/adapters/approvals.ts and services/approvals.ts at
// dadbc495 (approving performs the hire, once; its failure is the approval's). MIT,
// Copyright (c) 2025 Paperclip AI. Changed: the approval is the Registro's answer, the
// hire a row of its own, carried on by whoever finds it; a failure opens the item again
// with the reason. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A yes in the Inbox that makes a role (T-H05): from any device, once, as the proposal
/// was when it was said yes to; its files written, its life begun, tested, and only then
/// ready.
public struct RoleHireDesk {

    /// One hire, by its item.
    public struct Hire: EngineRow {
        public static let table = "roleHires"
        public static let key = ["item"]
        public static let columns: [String: Engine.Column] = ["answeredAt": .date, "proposal": .json, "tries": .int, "updatedAt": .date]
        public enum State: String, Codable, Sendable {
            /// The yes is taken; its files may be written or not.
            case approved
            /// In the team; not tried yet.
            case written
            /// Its test has begun: cut short, it is the person's to begin again.
            case trying
            case ready
            /// Said to the person, with why.
            case failed
        }
        public var item: String
        public var role: String
        public var project: String
        public var answeredAt: Date
        public var proposal: RoleProposal
        /// Which yes this is: one more each time the item is said yes to again.
        public var tries: Int
        public var state: State
        /// What its failure is said under, once.
        var messageId: String { "hire-\(item)-\(tries)" }
        public var reason: String?
        public var updatedAt: Date
        /// Whether the person's program was told that the role is ready (T-H14).
        public var hook: HookState?
        public enum HookState: String, Codable, Sendable {
            /// Begun: if nobody is at it, what came of it is not known.
            case telling
            case done
        }
    }

    public let paths: LampDPaths
    public var keeper: RoleKeeper
    public var now: () -> Date
    /// Between the reading of the team's files and their writing.
    var planned: () -> Void = {}
    /// Between the word that the program is told and its telling.
    var told: () -> Void = {}

    public init(paths: LampDPaths, keeper: RoleKeeper, now: @escaping () -> Date = Date.init) {
        self.paths = paths
        self.keeper = keeper
        self.now = now
    }

    /// This machine's.
    public static func live(_ paths: LampDPaths, environment: [String: String] = ProcessInfo.processInfo.environment) -> RoleHireDesk {
        let probe = RoleProbe(process: LiveTaskProcess(), trusted: RunSurroundings.live(paths: paths, environment: environment).environment)
        let runs: RoleRuns = SystemdRoleRuns(paths: paths, environment: environment) ?? NoRoleRuns()
        return RoleHireDesk(paths: paths, keeper: RoleKeeper(paths: paths, runs: runs, probe: probe, log: {
            FileHandle.standardError.write(Data("lampd: \($0)\n".utf8))
        }))
    }

    // MARK: who may

    /// Why `lampd item` may not do this, or nil: an agent does not answer a proposal, its
    /// own least of all (D232); a role the person said may not propose does not (T-H12).
    public static func refusal(_ arguments: [String], paths: LampDPaths, caller: Caller, actor: RoleAssignment.Actor = .person, session: String? = nil) -> String? {
        func option(_ name: String) -> String? {
            arguments.firstIndex(of: "--" + name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        }
        let verb = arguments.dropFirst().first.map { $0.hasPrefix("--") ? "new" : $0 } ?? ""
        if verb == "new" {
            guard option("kind") == ItemKind.roleProposal.rawValue, let project = option("project") else { return nil }
            if actor == .stranger { return "who proposes it is not known: \(RoleAssignDesk.unknown)" }
            // The role it says it is, and the one it is known to be.
            let said = option("role"), known = actor.role.flatMap { $0.hasPrefix(project + "/") ? String($0.dropFirst(project.count + 1)) : nil }
            return [said, known].compactMap { $0 }.lazy.compactMap { RoleMay.refusal(paths: paths, project: project, role: $0) }.first
        }
        // Every verb that closes an item or opens it again is an answer of a kind.
        let answers = ["answer", "close", "settle", "did", "done", "accept_unverified", "clear", "undo", "change", "reopen", "resolve"]
        guard case .agent(let why) = caller, let item = option("item"), let entry = RegistroStore(paths: paths).state()[item] else { return nil }
        // What a run changed of its team is not a run's to keep.
        if entry.item.source.via == TeamEdits.via {
            return (answers + ["withdraw"]).contains(verb) ? "a change of the team's files is the person's to answer for (\(why))" : nil
        }
        if entry.item.source.via == TeamRegistration.via {
            return (answers + ["withdraw"]).contains(verb) ? "a new team is the person's to register (\(why))" : nil
        }
        guard entry.item.proposal != nil || entry.item.kind == .roleProposal else { return nil }
        // Another's is another's to take back; put off or marked read, it is the person who has not seen it.
        if verb == "withdraw", actor.isAgent, !Self.wrote(entry, actor: actor, session: session) { return "\(item) was proposed by another: its proposer takes it back (\(why))" }
        if entry.item.kind == .roleProposal, ["seen", "snooze", "give"].contains(verb) { return "a role proposal waits for the person, who reads it, puts it off and gives it (\(why))" }
        // A role's proposal on its way to the director is the director's to settle, and nobody's to say yes to.
        let mine = entry.item.kind == .roleProposal ? answers : RoleProposal.isRouted(entry.item) ? ["answer", "change", "undo", "reopen"] : []
        return mine.contains(verb) ? "a role proposal is the person's to answer (\(why))" : nil
    }

    /// Whether this one wrote the item: as the role it is, or from the conversation it is filed from.
    static func wrote(_ entry: RegistroState.Entry, actor: RoleAssignment.Actor, session: String?) -> Bool {
        if let role = actor.role { return entry.item.owner.role.map { "\(entry.item.owner.project)/\($0)" == role } ?? false }
        if let session, entry.item.owner.chain.contains(session) { return true }
        return entry.item.owner.role == nil && entry.item.owner.chain.isEmpty
    }

    // MARK: from the role

    // theirs: server/src/modules/agent-lifecycle/index.ts#decideHire at dadbc495
    /// The person's yes or no said to the role instead of to its item: the same answer,
    /// to the one proposal open for it.
    /// - Parameter note: what to change of it: neither, yet (T-H08).
    public func answer(project: String, role: String, yes: Bool, note: String? = nil, caller: Caller) -> TeamCommand.Output {
        if case .agent(let why) = caller { return .init(text: "a role proposal is the person's to answer (\(why))", code: 2) }
        guard let found = keeper.proposed(project).first(where: { $0.role == role }) else {
            return .init(text: "no proposal of \(role) waits for your yes in \(project)", code: 2)
        }
        let action = RegistroAction(item: found.item, verb: .answer, option: note == nil ? (yes ? RoleProposal.add : RoleProposal.notNow) : nil, text: note)
        var desk = ItemDesk(paths: paths)
        desk.hire = { _ in }
        if let why = desk.refusal(action, now: now()) { return .init(text: why, code: 1) }
        do { _ = try desk.write(action, device: "lampd role", now: now()) } catch { return .init(text: "\(error)", code: 1) }
        desk.follow(action, device: "lampd role", now: now())
        if note != nil { return .init(text: "changes asked for: its proposer is told, and proposes \(role) again", code: 0) }
        guard yes else { return .init(text: "not now: \(role) is not added", code: 0) }
        guard let hire = run(found.item) else { return .init(text: "\(role): the yes is kept; it could not be carried out now", code: 3) }
        switch hire.state {
        case .ready: return .init(text: "\(project)/\(role) is in the team, tested and ready", code: 0)
        case .failed: return .init(text: hire.reason ?? "it could not be made", code: 1)
        default: return .init(text: "\(project)/\(role): \(hire.state.rawValue). " + RoleGate(paths: paths).ask(project, role).words, code: 3)
        }
    }

    // MARK: the yes

    // theirs: server/src/modules/agent-lifecycle/adapters/approvals.ts#hireApprovalService at dadbc495
    /// The answered yes of this item carried as far as it goes now. Nil when there is
    /// none, or it is done.
    @discardableResult
    public func run(_ item: String) -> Hire? {
        let store = RegistroStore(paths: paths)
        guard let entry = store.state()[item], RoleProposal.stage(of: entry) == .preparing, let answeredAt = entry.closed?.at,
              entry.settledAt == nil, let proposal = entry.item.proposal else { return nil }
        do {
            return try FileLock.with(paths.stateDirectory + "/role-hire.lock") {
                let engine = try Store.open(paths)
                guard var hire = try take(entry, proposal: proposal, answeredAt: answeredAt, in: engine) else { return nil }
                // STOP holds a hire as it holds everything that begins something.
                guard RoleGate(paths: paths).switches(hire.project).isEmpty else { return hire }
                if hire.state == .approved { hire = try write(hire, engine) }
                if hire.state == .written { hire = try attempt(hire, engine) }
                // Cut short between the role's being ready and its being said: it is ready.
                if hire.state == .trying, try EngineRoleStore(engine).standing("\(hire.project)/\(hire.role)")?.state == .ready { hire = try set(hire, .ready, engine) }
                if hire.state == .trying { hire = try fail(hire, "its test was cut short: add it again, or lampd role retry --project \(hire.project) --role \(hire.role)", engine) }
                try say(hire, engine)
                return hire
            }
        } catch {
            keeper.log("hire: \(ProbeDiagnostic.errorName(error) ?? "?")")
            return nil
        }
    }

    /// What was said of a hire and is so no more: said not ready, and ready since by the
    /// person's retry; its program not told, or told by nobody knows what.
    func settle(_ engine: Store) throws {
        try FileLock.with(paths.stateDirectory + "/role-hire.lock") {
            let state = RegistroStore(paths: paths).state()
            for hire in try engine.read({ try $0.all(Hire.self, where: "state = 'ready' AND (hook IS NULL OR hook != 'done')", order: "updatedAt, item") }) {
                guard state[hire.item]?.settledAt != nil else { continue }
                try tell(hire, engine)
            }
            for hire in try engine.read({ try $0.all(Hire.self, where: "state = 'failed'", order: "updatedAt, item") }) {
                guard let entry = state[hire.item], entry.isOpen, try made(hire, entry, engine) else { continue }
                try say(try set(hire, .ready, engine), engine)
            }
        }
    }

    /// Whether the role stands, ready, and it was this item's yes that wrote it.
    func made(_ hire: Hire, _ entry: RegistroState.Entry, _ engine: Store) throws -> Bool {
        guard entry.ticks[RoleProposal.Step.written.rawValue] != nil else { return false }
        return try EngineRoleStore(engine).standing("\(hire.project)/\(hire.role)")?.state == .ready
    }

    /// Every yes that nobody carried to its end. Those said before this machine knew
    /// how are not touched: they were the Mac's.
    public func round() {
        guard let engine = try? Store.open(paths), let since = try? since(engine) else { return }
        for entry in RegistroStore(paths: paths).state().all {
            guard RoleProposal.stage(of: entry) == .preparing, let at = entry.closed?.at, entry.settledAt == nil,
                  // Begun here it is this machine's, whenever its yes was said.
                  at >= since || (try? engine.read({ try $0.get(Hire.self, entry.item.id) != nil })) == true else { continue }
            run(entry.item.id)
        }
        do { try settle(engine) } catch { keeper.log("hire: \(ProbeDiagnostic.errorName(error) ?? "?")") }
    }

    /// The round's, where there is anything to carry.
    public static func round(paths: LampDPaths, now: Date) {
        let waiting = RegistroStore(paths: paths).state().all.contains { RoleProposal.stage(of: $0) == .preparing && $0.settledAt == nil }
        guard waiting || (Store.exists(paths) && (try? Store.open(paths).read({ try $0.query("SELECT 1 FROM roleHires WHERE state = 'failed' OR (state = 'ready' AND (hook IS NULL OR hook != 'done')) LIMIT 1") }))?.isEmpty == false) else { return }
        var desk = live(paths)
        desk.now = { now }
        desk.round()
    }

    /// From when a yes is this machine's to carry: kept the first time it is asked.
    func since(_ engine: Store) throws -> Date {
        try engine.write { tx in
            if let text = try tx.query("SELECT at FROM roleHiresSince WHERE one = 1").first?["at"]?.text, let date = EngineRowCodec.date(text) { return date }
            // A yes a moment old, said while the service was starting, is its own.
            let at = now().addingTimeInterval(-60)
            try tx.query("INSERT INTO roleHiresSince (one, at) VALUES (1, ?)", [.text(EngineRowCodec.stamp(at))])
            return at
        }
    }

    /// The hire of this yes: taken now, frozen as it was asked; or the one already begun.
    /// One that failed and whose words were lost is what it was, to be said.
    func take(_ entry: RegistroState.Entry, proposal: RoleProposal, answeredAt: Date, in engine: Store) throws -> Hire? {
        try engine.write { tx in
            if var found = try tx.get(Hire.self, entry.item.id) {
                switch found.state {
                case .ready, .failed:
                    // Its failure said, and the item a yes all the same: the yes is another. A
                    // date does not tell them apart, two yeses may come in one second.
                    let said = entry.thread.contains { $0.message.id == found.messageId }
                    guard found.state == .failed ? said : answeredAt > found.answeredAt else { return found }
                    found.answeredAt = answeredAt
                    found.proposal = proposal
                    found.tries += 1
                    found.state = .approved
                    found.reason = nil
                    found.hook = nil
                    found.updatedAt = tx.at
                    try tx.save(found)
                    return found
                case .approved, .written, .trying: return found
                }
            }
            let hire = Hire(item: entry.item.id, role: proposal.role, project: entry.item.owner.project, answeredAt: answeredAt, proposal: proposal, tries: 1,
                            state: .approved, reason: nil, updatedAt: tx.at)
            try tx.insert(hire)
            return hire
        }
    }

    func set(_ hire: Hire, _ state: Hire.State, reason: String? = nil, _ engine: Store) throws -> Hire {
        var out = hire
        out.state = state
        out.reason = reason
        try engine.write { tx in
            out.updatedAt = tx.at
            try tx.save(out)
        }
        return out
    }

    func fail(_ hire: Hire, _ why: String, _ engine: Store) throws -> Hire { try set(hire, .failed, reason: why, engine) }

    /// Its files in the team, checked whole before a byte is written; then its name in
    /// teams.json and its life begun. Found there already as this hire would make it, it
    /// was this hire that wrote it.
    func write(_ hire: Hire, _ engine: Store) throws -> Hire {
        guard let folder = TeamsConfig.load(paths.teamsFile).projects[hire.project]?.folder else {
            return try fail(hire, "\(hire.project) has no team here: make one first, then add it again", engine)
        }
        // A save that another left half written is mended before the team is read.
        try TeamDesk(paths: paths, folder: folder, now: now).adopted()
        let (files, disk) = TeamFolder.read(folder: folder)
        guard disk.isEmpty else { return try fail(hire, "the team's folder has problems: \(disk.map(\.description).joined(separator: "; "))", engine) }
        let known = TeamsConfig.load(paths.teamsFile).projects[hire.project]?.roles ?? []
        let life = try EngineRoleStore(engine).standing("\(hire.project)/\(hire.role)")?.state
        switch RoleHire.plan(hire.proposal, files: files, folder: (folder as NSString).lastPathComponent) {
        case .refused(let why): return try fail(hire, why.joined(separator: "; "), engine)
        // Made by this item's yes before, and ready since.
        case .there where try RegistroStore(paths: paths).state()[hire.item].map({ try made(hire, $0, engine) }) == true:
            return try set(hire, .ready, engine)
        case .there where (life == nil && known.contains(hire.role)) || life.map({ ![.pendingApproval, .preparing, .verifying].contains($0) }) == true:
            // A role that was there before this yes, word for word.
            return try fail(hire, "\(hire.role) is already a role of \(hire.project)", engine)
        case .there: break
        case .files(let new):
            planned()
            do {
                // The files of the plan's own reading: changed since, they are read again.
                try TeamDesk(paths: paths, folder: folder, now: now).commit(.init(write: new, base: files), by: "person", source: "hire")
            } catch let refusal as TeamDesk.Refusal {
                guard !refusal.stale else { return hire }
                return try fail(hire, "the role's files could not be written: \((refusal.problems.isEmpty ? [refusal.description] : refusal.problems).joined(separator: "; "))", engine)
            }
        }
        // Before the name is in teams.json: a role that nobody has tried never stands as one of old.
        // Its cap with its life, credited to who said yes.
        do {
            try keeper.hire(project: hire.project, role: hire.role, cap: hire.proposal.tokens, by: "person")
        } catch let refusal as BudgetBook.Refusal { return try fail(hire, "its cap could not be set: \(refusal)", engine) }
        // The role that was asked, and nothing else that is in the folder (D270).
        let applied = TeamCommand.apply(paths: paths, folder: folder, change: nil, only: .init(joining: [hire.role]), now: now())
        guard applied.code == 0 else { return try fail(hire, applied.text, engine) }
        let written = try set(hire, .written, engine)
        tick(written, .written)
        return written
    }

    /// A step of the yes done, on its item; once.
    func tick(_ hire: Hire, _ step: RoleProposal.Step) {
        let store = RegistroStore(paths: paths)
        guard let entry = store.state()[hire.item], entry.item.steps?.indices.contains(step.rawValue) == true, entry.ticks[step.rawValue] == nil else { return }
        try? store.append(RegistroEvent(at: max(now(), hire.updatedAt), .ticked(item: hire.item, step: step.rawValue, on: true, by: RoleProposal.maker)))
    }

    /// Prepared and tested: the yes was also to the one hello. Ready, or why not.
    func attempt(_ hire: Hire, _ engine: Store) throws -> Hire {
        let id = "\(hire.project)/\(hire.role)"
        let trying = try set(hire, .trying, engine)
        // What failed before is tried again on this word.
        try EngineRoleStore(engine).update(id) { found in
            guard let found, found.error != nil || found.operation?.retryRequired == true || found.operation?.retryAt != nil else { return nil }
            return found.changed(.retry, .init(operationId: keeper.newId()), now: now()).standing
        }
        try keeper.pass(only: id, trying: true)
        guard let standing = try EngineRoleStore(engine).standing(id) else { return try fail(trying, "\(hire.role) has no life: its row is gone", engine) }
        if standing.state == .ready { return try set(trying, .ready, engine) }
        // Held or stopped on the way: it goes on when the hold is gone.
        if standing.error == nil, standing.state.isPending || standing.state == .paused {
            if let why = standing.holds.contains(.budget) ? "its cap is reached" : standing.state == .verifying ? standing.operation?.pendingReason : nil { waits(trying, why) }
            return try set(trying, .written, engine)
        }
        return try fail(trying, standing.error ?? "\(hire.role) is \(standing.state.rawValue)", engine)
    }

    /// Why it is not ready yet, when it is the person's to do something about; once.
    func waits(_ hire: Hire, _ why: String) {
        let store = RegistroStore(paths: paths), id = hire.messageId + "-waits"
        guard store.state()[hire.item]?.thread.contains(where: { $0.message.id == id }) == false else { return }
        let at = max(now(), hire.updatedAt)
        try? store.append(RegistroEvent(at: at, .said(item: hire.item, message: ItemMessage(id: id, by: "agent", name: RoleProposal.maker,
            text: "\(hire.proposal.name) is in the team and not tested yet: \(why). It is tested when that is over.", at: at), back: nil)))
    }

    /// What came of it, on the item: settled when the role is ready, the person's again
    /// when it is not. Said once.
    func say(_ hire: Hire, _ engine: Store) throws {
        let store = RegistroStore(paths: paths)
        guard let entry = store.state()[hire.item] else { return }
        let at = max(now(), hire.updatedAt)
        switch hire.state {
        case .ready:
            guard entry.settledAt == nil else { return try tell(hire, engine) }
            tick(hire, .written); tick(hire, .tested); tick(hire, .ready)
            var events = [RegistroEvent(at: at, .resolved(item: hire.item, by: RoleProposal.maker, result: "\(hire.proposal.name) is in the team, tested and ready"))]
            // The same words asked in another item — a role's own, on its way to the director —
            // ask for what is there.
            events += store.state().all.filter { other in
                other.isOpen && other.item.id != hire.item && other.item.owner.project == hire.project && other.item.proposal == hire.proposal
            }.map { RegistroEvent(at: at, .withdrawn(item: $0.item.id, by: RoleProposal.maker)) }
            try store.append(events)
            try tell(hire, engine)
        case .failed:
            guard !entry.thread.contains(where: { $0.message.id == hire.messageId }) else { return }
            let words = "\(hire.proposal.name) is not ready: \(hire.reason ?? "it could not be made")"
            try store.append([RegistroEvent(at: at, .said(item: hire.item, message: ItemMessage(id: hire.messageId, by: "agent", name: "lampd", text: words, at: at), back: true))])
        case .approved, .written, .trying: break
        }
    }
}

extension RoleHireDesk {

    /// The person's program told of a role that became ready: once; begun and cut short, that
    /// what came of it is not known is said, and it is not told again (T-H14).
    func tell(_ hire: Hire, _ engine: Store) throws {
        guard hire.hook != .done else { return }
        let hook = RoleHiredHook(paths: paths, now: now)
        func set(_ state: Hire.HookState) throws {
            try engine.write { try $0.query("UPDATE roleHires SET hook = ? WHERE item = ?", [.text(state.rawValue), .text(hire.item)]) }
        }
        if hire.hook == .telling { hook.unknown(hire) } else {
            try set(.telling)
            told()
            hook.call(hire, log: keeper.log)
        }
        try set(.done)
    }
}

/// A machine with nothing to stop.
struct NoRoleRuns: RoleRuns {
    func live(project: String) -> [RoleRun] { [] }
    func stop(_ run: RoleRun) throws {}
    func alive(_ run: RoleRun) -> Bool? { false }
}

/// Whether a role may propose another (T-H12): yes, until the person says no. Kept in
/// the node's own store, so that no file of the team's, and no change of it, brings it back.
public struct RoleMay: EngineRow {
    public static let table = "roleMays"
    public static let key = ["id"]
    public static let columns: [String: Engine.Column] = ["proposes": .bool, "at": .date]
    public var id: String
    public var proposes: Bool
    public var by: String
    public var at: Date

    public static func said(paths: LampDPaths, project: String, role: String) throws -> RoleMay? {
        guard Store.exists(paths) else { return nil }
        return try Store.open(paths).read { try $0.get(RoleMay.self, "\(project)/\(role)") }
    }

    /// Why this role may not propose one, as it is told; nil when it may.
    public static func refusal(paths: LampDPaths, project: String, role: String) -> String? {
        do {
            guard let said = try said(paths: paths, project: project, role: role), !said.proposes else { return nil }
            let day = ISO8601DateFormatter().string(from: said.at).prefix(10)
            return "\(role) may not propose a role: the person said so on \(day), and that is final. Only they change it "
                + "(lampd role may --project \(project) --role \(role) --propose on). Do not ask for it in another way: say in your report what is not getting done."
        } catch { return "whether \(role) may propose a role cannot be read: \(error)" }
    }

    public static func set(paths: LampDPaths, project: String, role: String, proposes: Bool, caller: Caller) -> TeamCommand.Output {
        if case .agent(let why) = caller { return .init(text: "who may propose a role is the person's to say (\(why))", code: 2) }
        guard TeamsConfig.load(paths.teamsFile).projects[project]?.roles?.contains(role) == true else { return .init(text: "\(role) is not a role of \(project)", code: 2) }
        do {
            try Store.open(paths).write { tx in try tx.save(RoleMay(id: "\(project)/\(role)", proposes: proposes, by: "person", at: tx.at)) }
            return .init(text: "\(role) \(proposes ? "may propose a role: each comes to you" : "may not propose a role")", code: 0)
        } catch { return .init(text: "\(error)", code: 1) }
    }
}
