import Foundation
import LampBoardCore

/// The run taken by its unit, and the last look before anything is spawned.
extension TaskExecutor {

    /// `launching`, `launched` or `launch_unsure` → `running`, once. The wakes it
    /// carries are read into its prompt in the same transaction: claimed, not delivered.
    func claim(id: String, run n: Int, now: Date) -> (Engine.Run, TaskRecord)? {
        let runId = Engine.Run.id(id, n)
        let state = RegistroStore(paths: paths).state()
        // Reads transcripts: before the transaction.
        let footing = self.footing(execution: id, run: n, state: state, now: now)
        return try? ledger.transact(now: now) { tx -> (Engine.Run, TaskRecord)? in
            guard let known = try tx.get(Engine.Run.self, runId), RunState.movable(by: .claim).contains(known.state),
                  var record = try tx.record(id) else { return nil }
            var rendered = record
            if Self.preambleIsSystem(record.spec.adapter), let preamble = footing.preamble { rendered.spec.appendSystemPrompt = preamble }
            rendered.spec.session = n > 1 ? footing.session : record.spec.session ?? footing.session
            guard let run = try tx.move(Engine.Run.self, runId, seen: known.state, event: .claim, by: "exec", change: {
                $0.startedAt = tx.at
                $0.bootId = bootId
                $0.invocation = invocation ?? $0.invocation
                $0.sessionBefore = rendered.spec.session
            }).won else { return nil }
            try tx.tell(run)
            try CheckoutDesk(paths: paths).claimed(tx, run, record)
            try WakeDesk(paths: paths).read(tx, run, &rendered, footing: footing, state: state)
            // T-G06: every run is told the goal it carries, in its prompt: `claude -p` and ACP read the same words.
            // The piece of work it took up may be known only now, by the wake it read: its own goal comes first then.
            // What the run took up, by its wakes' own items: the payload is a digest, and leaves out what is not
            // this role's to answer (T-C15), so a role's own blocked piece of work is not in it.
            let taken = Set(try WakeDesk.wakes(tx, of: runId, [.claimed]).compactMap(\.item))
            let worked = rendered.item ?? (rendered.spec.wake?.items.count == 1 ? rendered.spec.wake?.items.first?.id : nil)
                ?? (taken.count == 1 ? taken.first : nil)
            var told = footing.goal
            if let worked, let own = itemGoal(worked), footing.goal?.hasPrefix(own.text) != true {
                told = TaskGoal.told(own: own, project: record.team.flatMap { goal($0.project) })
                if let before = footing.goal, let now = told {
                    rendered.spec.instructions = rendered.spec.instructions.replacingOccurrences(of: Self.goalLead + Untrusted.line(before), with: Self.goalLead + Untrusted.line(now))
                }
            }
            rendered.spec.instructions = Self.goalPrompted(rendered.spec.instructions, goal: told)
            // What was rendered is this run's alone: the task keeps its own words.
            record.status = .ready
            record.reason = nil
            record.waitingOn = []
            record.rotatedFrom = rendered.rotatedFrom
            record.instructionsAtStart = rendered.instructionsAtStart
            record.at = tx.at
            try tx.put(record)
            rendered.status = .ready
            rendered.reason = nil
            rendered.waitingOn = []
            if rendered.spec.session != run.sessionBefore {
                try tx.query("UPDATE runs SET sessionBefore = ? WHERE id = ?", [rendered.spec.session.map { .text($0) } ?? .null, .text(runId)])
            }
            return (run, rendered)
        } ?? nil
    }

    static let goalLead = "The goal, the person's: "

    /// Whose role words are its system words, not its prompt's: Claude Code's, and the agent
    /// that applies them afresh at each call (E-H2).
    static func preambleIsSystem(_ adapter: TaskAdapter) -> Bool { adapter == .claude || adapter == .nous }

    /// The instructions with the goal said first, once; as they are when it is said already or there is none.
    static func goalPrompted(_ instructions: String, goal: String?) -> String {
        guard let goal, !goal.isEmpty, !instructions.contains(goalLead) else { return instructions }
        return goalLead + Untrusted.line(goal) + "\n\n" + instructions
    }

    /// The session a run starts on, or the note a fresh one starts from (E-E35): asked
    /// when the run starts, never carried from when it was queued.
    func footing(execution id: String, run n: Int, state: RegistroState, now: Date) -> WakeDesk.Footing {
        var out = WakeDesk.Footing()
        guard let store = try? Store.open(paths),
              let known = try? store.read({ tx -> (TaskRecord, Date?, String?)? in
                  guard let record = try tx.record(id) else { return nil }
                  return (record, try WakeDesk.lastRead(tx, .of(record)), try tx.get(Engine.Execution.self, id)?.item)
              }) else { return out }
        let (record, read, executionItem) = known
        // The piece of work: the execution's, else the one its wake is about (a role given work).
        let item = executionItem ?? record.item
        out.preamble = preamble(record)
        // T-G02: a task's own goal first, its project's beside it.
        out.goal = TaskGoal.told(own: item.flatMap(itemGoal), project: record.team.flatMap { goal($0.project) })
        let (session, left) = nextSession(of: record, prompt: record.spec.adapter == .claude ? out.preamble ?? record.spec.appendSystemPrompt : nil)
        out.session = session
        let current = record.team.flatMap { RoleFiles.fingerprint(folder: record.spec.folder, role: $0.role) }
            ?? RegistroCollect.instructionsFingerprint(record.spec.folder) ?? "none"
        out.instructionsAtStart = record.instructionsAtStart
        if record.spec.adapter == .claude {
            let collect = RegistroCollect(paths: paths)
            if record.team != nil, let old = session, let tokens = collect.tokens(session: old, since: nil),
               SessionRotation.decide(tokens, now: now, instructionsAtStart: lastInstructions(record), instructionsNow: current) != nil,
               let note = collect.handoff(session: old), SessionHandoff.hasHistory(note) {
                // Rotation between turns, from the handoff (§9): the transcript says when.
                out = .init(session: nil, note: note, leaving: old)
            } else if session == nil, let old = left, let note = collect.handoff(session: old), SessionHandoff.hasHistory(note) {
                // The conversation it had is gone: what is left of it is told once.
                out = .init(session: nil, note: note, leaving: old)
            }
        }
        if out.session == nil { out.instructionsAtStart = current }
        let scope = WakeDesk.Scope.of(record)
        if WakeDesk.isDirector(paths, scope) {
            out.entries = WakeDesk(paths: paths).entries(state, scope, since: read, now: now)
            let reach = ItemReach(paths: paths, state: state)
            out.hears = Set(out.entries.filter { $0.reason == .personAnswered }.map(\.item).filter { id in state[id].map { reach.answers(scope.role, for: $0) } ?? false })
        }
        return out
    }

    /// The instructions' fingerprint when a role's session began.
    private func lastInstructions(_ record: TaskRecord) -> String? {
        guard let team = record.team, let store = try? Store.open(paths) else { return record.instructionsAtStart }
        return (try? store.read { tx in
            try tx.all(Engine.Execution.self, where: "project = ? AND role = ? AND instructionsAtStart IS NOT NULL", [.text(team.project), .text(team.role)],
                       order: "createdAt DESC").first?.instructionsAtStart
        }) ?? nil
    }

    /// Why a claimed run does not start after all.
    enum LastGate: Equatable { case stopped, role(String), stopAsked, nothingToDo, capped(String), stale(CheckoutDesk.Stale), folder(String) }

    /// STOP pressed, the run stopped, or what woke it gone, since the row was written.
    func lastGate(_ run: Engine.Run, _ record: TaskRecord) -> LastGate? {
        if isStopped(record) { return .stopped }
        if let team = record.team, let why = roleGate(team.project, team.role) { return .role(why) }
        guard let store = try? Store.open(paths) else { return nil }
        // Its cap reached since it was admitted (E-B1's last look).
        if hasCaps(store), let block = try? store.write({ tx -> BudgetBook.Block? in
            let book = BudgetBook(tx, windows: budgetWindows)
            guard let block = try book.recheck(Self.work(record)) else { return nil }
            try book.refuse(run, block)
            return block
        }) {
            _ = try? store.flush()
            return .capped(BudgetBook.words(block.policy))
        }
        if let why = folderGate(run, record) { return .folder(why) }
        return try? store.read { tx -> LastGate? in
            if let why = try held(tx, record) { return .role(why) }
            if try tx.get(Engine.Run.self, run.id)?.state == .stopping { return .stopAsked }
            if let why = try CheckoutDesk(paths: paths).stale(tx, run, record) { return .stale(why) }
            return try WakeDesk.hasNothing(tx, run) ? .nothingToDo : nil
        }
    }

    /// A claimed run in which nothing was spawned: ended, its wakes given back.
    func endUnread(_ run: Engine.Run, _ record: TaskRecord, _ held: LastGate, now: Date) {
        var after = record
        switch held {
        case .stopped, .stopAsked:
            after.status = .suspended
            after.reason = held == .stopped ? "STOP was pressed before it started" : "stopped before it started"
        case .role(let why), .capped(let why), .folder(let why):
            after.status = .suspended
            after.reason = why
        case .stale(let why):
            after.status = why.status
            after.reason = why.words
        case .nothingToDo:
            // A task whose answers went to its own conversation goes on there.
            after.status = record.team == nil ? .deferred : .done
            after.waitingOn = record.team == nil ? ((try? Store.open(paths).read { try WakeDesk.items(of: run, $0) }) ?? []) : []
            after.reason = "what woke it was settled meanwhile"
        }
        guard let settling = exited(run, now: now) else { return }
        end(settling, seen: .settling, event: .cancel, by: "exec", record: after, result: nil, registro: folderItems(record, held, now: now), now: now) {
            $0.workStarted = false
            $0.detail = after.reason
            $0.errorCode = held == .nothingToDo ? "nothing_to_do" : "stopped_before_start"
            if case .folder = held { $0.errorCode = FolderRefusal.code }
            if case .stale(let why) = held { $0.errorCode = why.code }
            if case .capped = held { $0.stopBy = BudgetBook.stopBy; $0.errorCode = "budget" }
        }
        settleCosts(run: run.id)
    }

    /// The process group is gone: `running` or `stopping` → `settling`. A Stop that
    /// came first is seen here; the one that lost is written down by the move.
    func exited(_ run: Engine.Run, now: Date) -> Engine.Run? {
        try? ledger.transact(now: now) { tx -> Engine.Run? in
            for seen in [RunState.running, .stopping] {
                switch try tx.move(Engine.Run.self, run.id, seen: seen, event: .exited, by: "exec") {
                case .moved(let won):
                    try tx.tell(won)
                    return won
                case .lost(let found): if found?.state == .settling { return found }
                case .same(let row): return row
                case .refused: return nil
                }
            }
            return nil
        } ?? nil
    }
}
