import Foundation
import LampBoardCore

/// What a run's life leaves the person to look at, kept true at each look (lane 8, A-A16,
/// A-A19, A-A21): a failed run's card goes when a newer run of the same work starts; a role
/// in error has one card, with its reason, and it goes when the error does.
struct AttentionDesk {
    let paths: LampDPaths

    static let failedPrefix = "executor:failed:"
    static let rolePrefix = "attention:role-error:"
    /// Who closed a failure card: a problem closes only by a rule's recovery (the fold's rule).
    static let newerRun = "lampd: a newer run of the same work"

    static func retryStep(_ execution: String) -> String { "lampd task retry --id \(execution)" }

    func look(_ store: Store, now: Date) {
        let registro = RegistroStore(paths: paths)
        let state = registro.state()
        var events: [RegistroEvent] = []
        events += superseded(store, state, now: now)
        events += roleErrors(store, state, now: now)
        events += blockers(store, state, now: now)
        events += orphaned(state, now: now)
        guard !events.isEmpty else { return }
        try? registro.append(events)
    }

    /// A failure card whose work has a run started after it: that run is the answer now (A-A16, A-A19).
    // theirs: server/src/services/attention-source-eligibility.ts#listFailedRunsWithNewerRun at dadbc495
    func superseded(_ store: Store, _ state: RegistroState, now: Date) -> [RegistroEvent] {
        let open = state.all.filter { $0.isOpen && $0.item.source.via == ItemSource.executor && ($0.item.identityKey?.hasPrefix(Self.failedPrefix) ?? false) }
        guard !open.isEmpty else { return [] }
        return open.compactMap { entry -> RegistroEvent? in
            guard let key = entry.item.identityKey?.dropFirst(Self.failedPrefix.count) else { return nil }
            // Kept to the second, the card's moment is its whole second: a run begun in it is the run that made it,
            // never a newer one (red 9's rule, RegistroState.atOrAfter): newer is from the next second on.
            let since: SQLValue = .text(EngineRowCodec.stamp(Date(timeIntervalSince1970: entry.openedAt.timeIntervalSince1970.rounded(.down) + 1)))
            let newer = (try? store.read { tx -> Bool in
                // A role's card of one piece of work, `project/role:item`, is answered by its newer run on that piece;
                // its card of no piece, by any newer run of its; a task of no team, by its own runs (theirs: per agent).
                let (condition, values) = Self.newerRun(of: String(key))
                return try !tx.query("SELECT 1 FROM runs WHERE \(condition) AND startedAt >= ? LIMIT 1", values + [since]).isEmpty
            }) ?? false
            return newer ? RegistroEvent(at: now, .closed(item: entry.item.id, reason: .recovered, by: Self.newerRun)) : nil
        }
    }

    /// The runs that answer a failure card, by the card's key (`TaskExecutor.failedKey`).
    static func newerRun(of key: String) -> (String, [SQLValue]) {
        let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return ("execution = ?", [.text(key)]) }
        let rest = parts[1].split(separator: ":", maxSplits: 1).map(String.init)
        guard rest.count == 2 else { return ("project = ? AND role = ?", [.text(parts[0]), .text(parts[1])]) }
        return ("project = ? AND role = ? AND execution IN (SELECT id FROM executions WHERE item = ?)", [.text(parts[0]), .text(rest[0]), .text(rest[1])])
    }

    /// The cards lampd wrote of a team's work, once that team is out of teams.json (its project
    /// forgotten, or removed before Remove forgot it): no role is left to start or answer them, and
    /// they leave. Real use, 4 December 2026 (item 56): a deleted project's ~100 «cannot start»
    /// rows stayed under Waiting. A teams.json that cannot be read closes nothing.
    func orphaned(_ state: RegistroState, now: Date) -> [RegistroEvent] {
        guard let data = FileManager.default.contents(atPath: paths.teamsFile),
              let teams = try? JSONDecoder().decode([String: TeamsConfig.Team].self, from: data) else { return [] }
        return state.all.filter { entry in
            entry.isOpen && entry.item.source.via == ItemSource.executor && entry.item.owner.role != nil && teams[entry.item.owner.project] == nil
        }.map { RegistroEvent(at: now, .closed(item: $0.item.id, reason: .archived, by: "lampd")) }
    }

    /// The step of a role's error card: Paperclip's clear-error, the person's word that puts it back to
    /// idle (T-L20). Its test stays on its page; a card's hello would be spent by nobody's cap.
    // theirs: server/src/routes/agents.ts (`POST /agents/:id/clear-error`) at dadbc495
    static func roleErrorStep(project: String, role: String) -> String { "lampd role clear --project \(project) --role \(role)" }

    /// A role whose life stopped on an error: one card, the reason its words; gone with the error (A-A21).
    // theirs: server/src/services/attention.ts#agent_error_alert at dadbc495
    func roleErrors(_ store: Store, _ state: RegistroState, now: Date) -> [RegistroEvent] {
        let roles = (try? store.read { try $0.all(Engine.Role.self) }) ?? []
        // A role whose setup card is open has that card: «Try again» there goes on (E-F13), one card for one cause.
        let setup = "executor:setup:"
        let held = Set(state.all.compactMap { $0.isOpen ? $0.item.identityKey : nil }.filter { $0.hasPrefix(setup) }.map { Self.rolePrefix + $0.dropFirst(setup.count) })
        let erring = Dictionary(uniqueKeysWithValues: roles.compactMap { role in role.error.map { (Self.rolePrefix + role.id, (role, $0)) } }.filter { !held.contains($0.0) })
        var out: [RegistroEvent] = []
        let open = state.all.filter { $0.isOpen && ($0.item.identityKey?.hasPrefix(Self.rolePrefix) ?? false) }
        for entry in open {
            guard let key = entry.item.identityKey else { continue }
            // Its error gone, or another: the card says what is true, or goes.
            if let still = erring[key], entry.item.detail == still.1 { continue }
            out.append(RegistroEvent(at: now, .closed(item: entry.item.id, reason: .recovered, by: "lampd")))
        }
        for (key, (role, error)) in erring.sorted(by: { $0.key < $1.key }) where !open.contains(where: { $0.item.identityKey == key && $0.item.detail == error }) {
            var item = RegistroItem(id: "role-error-\(TaskExecutor.slug(role.id))-\(Int(now.timeIntervalSince1970))", kind: .problem,
                                    title: "\(role.role) of \(role.project) is in error", detail: error, owner: ItemOwner(project: role.project, role: role.role),
                                    account: "-", author: "lampd", source: ItemSource(text: error, via: ItemSource.executor), createdAt: now, identityKey: key)
            item.step = Self.roleErrorStep(project: role.project, role: role.role)
            out.append(RegistroEvent(at: now, .created(CardProof(paths: paths).seal(item))))
        }
        return out
    }
}
