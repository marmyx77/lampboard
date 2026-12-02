import Foundation
import LampBoardCore

/// A run takes its wakes up: what it will read is made now, from what they name.
extension WakeDesk {

    /// What the run starts on: its session, or the note a fresh one starts from.
    struct Footing {
        var session: String?
        var note: String?
        /// The conversation the note is of.
        var leaving: String?
        var instructionsAtStart: String?
        /// What its role reads first: in its system prompt, or before everything else
        /// where there is none.
        var preamble: String?
        /// The project's goal, in a line.
        var goal: String?
        /// What a director reads, as it stood just before the claim.
        var entries: [RegistroDigest.Entry] = []
        /// The answers among them that are its own to hear.
        var hears: Set<String> = []
        /// Begun fresh after a run that was cut: what that run did whose outcome nobody knows (E-R22).
        var cut: String?
    }

    /// The prompt of a run and its wakes claimed, in the claim's own transaction.
    /// Digest and answers are read as they are now; every wake whose cause is among
    /// them is this run's, and one whose cause is gone is nobody's.
    func read(_ tx: StoreTransaction, _ run: Engine.Run, _ record: inout TaskRecord, footing: Footing, state: RegistroState) throws {
        var footing = footing
        // A fresh session that follows another is told why, and where the work stands, where
        // there is no transcript to say it from (E-S8).
        if footing.session == nil, footing.note == nil, let (why, left) = try tx.sessionWhy(run.id), let left {
            let last = try tx.all(Engine.Run.self, where: "session = ?", [.text(left)], order: "createdAt DESC, n DESC LIMIT 1").first
            let said = last.flatMap { FileManager.default.contents(atPath: TaskExecutor.resultFile(paths, $0.execution, $0.n)) }.flatMap { try? TaskContract.decoder.decode(TaskResult.self, from: $0) }?.text
            footing.note = SessionRules.note(previous: left, item: record.item, why: why, lastRun: said.map { Untrusted.line(String($0.prefix(1_200))) }, summary: try record.item.flatMap { try tx.summary($0) })
            footing.leaving = left
        }
        if record.team != nil {
            try readRole(tx, run, &record, footing: footing, state: state)
        } else {
            try readTask(tx, run, &record, footing: footing, state: state)
        }
    }

    private func readRole(_ tx: StoreTransaction, _ run: Engine.Run, _ record: inout TaskRecord, footing: Footing, state: RegistroState) throws {
        guard let team = record.team else { return }
        let scope = Scope.of(record)
        let before = try Self.wakes(tx, of: run.id, [.queued])
        // A run started by hand, with no wake of its own, keeps the words it was given; begun fresh after
        // another session (the person's task resume past its runs), it is written them, told what it follows
        // (E-S7; the live box on 32d5c643 read only the contract).
        guard !before.isEmpty || (footing.session == nil && footing.note != nil) else { return }
        let isDirector = Self.isDirector(paths, scope)
        // A run about one piece of work reads that: the digest waits for its own.
        var footing = footing
        // Its retry after a run that was cut (killed, lost, the machine's shutdown): told what that run did whose
        // outcome nobody knows, as the recovery's own continuation is (E-R22). Taken up again on the same session
        // too: an agent killed mid-call may keep no trace of it in its conversation (the live box on b17a0c1e).
        if let before = try run.predecessor.flatMap({ try tx.get(Engine.Run.self, $0) }),
           Self.wasCut(before) {
            footing.cut = try RecoveryDesk(paths: paths).cutNote(tx, run: before.id, state: state)
        }
        if !isDirector {
            footing.entries = self.entries(state, scope, since: try Self.lastRead(tx, scope), now: tx.at)
            footing.hears = Set(footing.entries.filter { $0.reason == .personAnswered }.map(\.item))
        }
        // About a piece of work, it reads that, and the answers that are its own to hear (G8, E-W14).
        let entries = record.item == nil ? footing.entries : footing.entries.filter { $0.reason == .personAnswered && footing.hears.contains($0.item) }
        let keys = Set(entries.map(\.key))
        try Self.derive(tx, scope, entries, since: nil)
        // What the person stopped is read again at their word.
        let lifted = before.contains(where: Self.isPersons)
        for wake in try Self.wakes(tx, scope, Self.waiting) where Self.reason(wake).isDerived && wake.idempotencyKey.map(keys.contains) == true
            && (lifted || Self.hold(wake) != .stoppedByPerson) {
            try Self.attach(tx, wake, to: run.id)
        }
        var claimed: [Engine.Wake] = []
        for wake in try Self.wakes(tx, of: run.id, [.queued]) {
            if ChatDesk.supersedes(wake, state) {
                // T-O09: a welcome not begun is let go when the person wrote first.
                try Self.cancel(tx, wake, "the person wrote first")
            } else if Self.reason(wake).isDerived, record.item == nil, let key = wake.idempotencyKey, !keys.contains(key) {
                try Self.cancel(tx, wake, "its cause is gone")
            } else if footing.hears.contains(wake.item ?? ""), let entry = wake.item.flatMap({ state[$0] }), Self.reason(wake) == .personAnswered,
                      try !DeliveryDesk.handOver(tx, wake, run: run, entry: entry) {
                try Self.cancel(tx, wake, "its conversation has it")
            } else if let won = try tx.move(Engine.Wake.self, wake.id, seen: .queued, event: .claim, by: "exec", change: { $0.claimedAt = tx.at }).won {
                claimed.append(won)
            }
        }
        // What woke it, as data, is what this run took up and nothing else (E-E3, part C: after the
        // loop above, which leaves out what was settled or handed to its conversation).
        if var wake = record.spec.wake {
            let mine = Set(claimed.compactMap(\.item))
            wake.items = wake.items.filter { mine.contains($0.id) }
            record.spec.wake = wake
        }
        record.spec.session = footing.session
        record.rotatedFrom = footing.leaving
        record.instructionsAtStart = footing.instructionsAtStart ?? record.instructionsAtStart
        let preamble = TaskExecutor.preambleIsSystem(record.spec.adapter) ? nil : footing.preamble
        if isDirector, record.item == nil {
            record.spec.instructions = TeamWaker.instructions(project: team.project, director: team.role, wakes: claimed,
                                                              digest: RegistroDigest.lines(entries), handoff: footing.note, preamble: preamble, goal: footing.goal,
                                                              fresh: footing.session == nil, standing: try Self.standing(tx, scope, claimed))
        } else {
            record.spec.instructions = try Self.words(tx, scope, run: run, item: record.item.flatMap { state[$0] }, wakes: claimed,
                                                      lines: entries.map(\.line), footing: footing, preamble: preamble, registro: state)
        }
        // A director going on after an end: the instruction of its cause too (A-M17).
        if isDirector, record.item == nil, let recovery = try Self.recoveryWords(tx, run: run, wakes: claimed, role: team.role) { record.spec.instructions += "\n\n" + recovery }
        if isDirector, record.item == nil, let cut = footing.cut { record.spec.instructions += "\n\n" + cut }
        if let plain = Self.plain(paths) { record.spec.instructions += "\n\n" + plain }
        // A role's deferred tasks, ended: this run carries what they waited for.
        for other in try tx.all(Engine.Execution.self, where: "project = ? AND role = ? AND status = 'deferred' AND id <> ?",
                                [.text(team.project), .text(team.role), .text(record.id)]) {
            guard var ended = TaskRecord(other) else { continue }
            ended.status = .done
            ended.reason = "carried by the wake \(record.id)"
            ended.at = tx.at
            try tx.put(ended)
        }
    }

    /// The same for a run that something else runs: it is handed the digest, and has the
    /// wakes it was queued with.
    func readExternal(_ tx: StoreTransaction, _ run: Engine.Run) throws {
        for wake in try Self.wakes(tx, of: run.id, [.queued]) {
            _ = try tx.move(Engine.Wake.self, wake.id, seen: .queued, event: .claim, by: "team wake") { $0.claimedAt = tx.at }
        }
    }

    private func readTask(_ tx: StoreTransaction, _ run: Engine.Run, _ record: inout TaskRecord, footing: Footing, state: RegistroState) throws {
        var claimed: [Engine.Wake] = []
        for wake in try Self.wakes(tx, of: run.id, [.queued]) {
            if Self.reason(wake) == .personAnswered, let entry = wake.item.flatMap({ state[$0] }), try !DeliveryDesk.handOver(tx, wake, run: run, entry: entry) {
                try Self.cancel(tx, wake, "its conversation has it")
            } else if let won = try tx.move(Engine.Wake.self, wake.id, seen: .queued, event: .claim, by: "exec", change: { $0.claimedAt = tx.at }).won { claimed.append(won) }
        }
        guard run.n > 1 || !claimed.isEmpty else { return }
        record.spec.session = footing.session
        record.spec.instructions = (TeamWaker.freshParts(footing.session == nil, handoff: footing.note, read: "lampd item list --open")
                                    + [TaskExecutor.resumedInstructions(record, items: claimed.compactMap(\.item), state: state)]).joined(separator: "\n\n")
        record.rotatedFrom = footing.leaving
    }

    static func isDirector(_ paths: LampDPaths, _ scope: Scope) -> Bool {
        let config = TeamsConfig.load(paths.teamsFile).projects[scope.project]
        return config?.mode == .org && config?.director == scope.role
    }

    static func road(_ run: Engine.Run) -> String { "run:\(run.id)" }

    /// Cut from outside while it worked: lost, interrupted, its agent's process killed (a signal, exit 137)
    /// or dead under its protocol. What it began then has an outcome nobody knows (E-R22).
    static func wasCut(_ run: Engine.Run) -> Bool {
        run.state == .interrupted || [RunErrorClass.killed.rawValue, RunErrorClass.harnessCrash.rawValue, "process_lost"].contains(run.errorCode ?? "")
    }

    /// The run has wakes of its own and every one of them went before it read them.
    static func hasNothing(_ tx: StoreTransaction, _ run: Engine.Run) throws -> Bool {
        let all = try tx.query("SELECT state FROM wakes WHERE run = ?", [.text(run.id)]).compactMap { $0["state"]?.text }
        return !all.isEmpty && all.allSatisfy { $0 == WakeState.cancelled.rawValue }
    }

    /// What a director reads. An answer its own conversation has already, or is
    /// being given, is not said to it a second time.
    func entries(_ state: RegistroState, _ scope: Scope, since: Date?, now: Date) -> [RegistroDigest.Entry] {
        var all = RegistroDigest.entries(state, project: scope.project, since: since, now: now, director: scope.role)
        // A role's block goes up its reporting line (T-C15): each blocked item is read by the manager it is with
        // now, under a key of that manager's, and by nobody once it is the person's.
        let line = Escalations(paths: paths)
        let director = Self.isDirector(paths, scope)
        let passedUp = all.filter { $0.reason == .itemBlocked && state[$0.item].map { line.isFor(scope.role, $0, now: now) } == true }
            .map { one -> RegistroDigest.Entry in var one = one; if !director { one.key += "@" + scope.role }; return one }
        all = all.filter { $0.reason != .itemBlocked }
        if director { all = passedUp + all }
        if director, TeamWaker.runsRoles(paths, project: scope.project) {
            // The answer to a role's own question is that role's to hear when lampd runs it: the
            // director reading it would take its wake's key, and the role would never hear it (G8).
            let reach = ItemReach(paths: paths, state: state)
            let roles = Set(TeamsConfig.load(paths.teamsFile).projects[scope.project]?.roles ?? [])
            all = all.filter { one in
                guard one.reason == .personAnswered, let entry = state[one.item], let owner = Self.hearer(entry, reach: reach, roles: roles) else { return true }
                return owner == scope.role
            }
        } else if !Self.isDirector(paths, scope) {
            // What is of class in the project is its director's to read; a role has what is its own.
            let reach = ItemReach(paths: paths, state: state)
            all = passedUp + all.filter { one in
                one.reason == .personAnswered && state[one.item].map { reach.answers(scope.role, for: $0) } == true
            }
        }
        guard all.contains(where: { $0.reason == .personAnswered }) else { return all }
        let reach = ItemReach(paths: paths, state: state)
        return all.filter { one in
            guard one.reason == .personAnswered, let entry = state[one.item] else { return true }
            return !((entry.delivery.delivered || entry.delivery.unknown) && reach.answers(scope.role, for: entry))
        }
    }

    /// The role of the team an answer is for, when it is one lampd runs.
    static func hearer(_ entry: RegistroState.Entry, reach: ItemReach, roles: Set<String>) -> String? {
        let role = entry.ownerGoneTo ?? entry.item.owner.role
        return role.flatMap { roles.contains($0) && reach.answers($0, for: entry) ? $0 : nil }
    }

    /// The answer is this role's to hear, and nothing has carried it.
    private func hears(_ scope: Scope, _ entry: RegistroState.Entry, _ reach: ItemReach) -> Bool {
        !entry.delivery.delivered && !entry.delivery.unknown && (scope.task != nil || reach.answers(scope.role, for: entry))
    }

    /// What the end of a run says of the answers and gifts it read: arrived when it
    /// ended well, given back otherwise, with why.
    func endings(_ tx: StoreTransaction, run: Engine.Run, session: String?, well: Bool, why: String?, now: Date) throws -> [RegistroEvent] {
        let claimed = try Self.wakes(tx, of: run.id, [.claimed]).filter { $0.item != nil }
        guard let first = claimed.first else { return [] }
        let state = RegistroStore(paths: paths).state()
        let reach = ItemReach(paths: paths, state: state)
        let scope = Scope(project: first.project, role: first.role)
        let outcome: DeliveryOutcome = well ? .delivered : .failed
        let detail = well ? nil : "The run that read it did not end well\(why.map { " (\($0.prefix(200)))" } ?? ""): it goes with the next one."
        return claimed.compactMap { wake in
            guard let item = wake.item, let entry = state[item] else { return nil }
            switch Self.reason(wake) {
            // A continuation is the answer's own road: read, it is delivered (A-I23).
            case .interactionResolved, .decisionResolved:
                guard let asked = Self.request(of: wake), let one = state[asked], hears(scope, one, reach) else { return nil }
                return RegistroEvent(at: now, .delivery(item: asked, session: session ?? Self.road(run), outcome: outcome, detail: detail))
            case .personAnswered where hears(scope, entry, reach):
                return RegistroEvent(at: now, .delivery(item: item, session: session ?? Self.road(run), outcome: outcome, detail: detail))
            case .itemGiven where !entry.gift.delivered, .assigned where !entry.gift.delivered && [scope.role, "\(scope.project)/\(scope.role)"].contains(entry.givenTo):
                // Work read by its run is carried, not done: it goes on until its role moves it (E-R16).
                return RegistroEvent(at: now, .handed(item: item, session: session ?? Self.road(run), outcome: outcome, detail: detail,
                                                      work: try? tx.get(Engine.Work.self, item) != nil ? true : nil))
            // The person's comment on it: read by this run, and so carried (E-W2 issue_commented).
            case .commented:
                guard case .object(let fields)? = wake.payload, case .string(let message)? = fields["message"],
                      entry.thread.contains(where: { $0.message.id == message && !$0.way.delivered }) else { return nil }
                return RegistroEvent(at: now, .carried(item: item, message: message, session: session ?? Self.road(run), outcome: outcome, detail: detail))
            default: return nil
            }
        }
    }

    /// The request a wake carries the settling of.
    static func request(of wake: Engine.Wake) -> String? {
        guard case .object(let fields)? = wake.payload, case .string(let id)? = fields["request"] else { return nil }
        return id
    }
}
