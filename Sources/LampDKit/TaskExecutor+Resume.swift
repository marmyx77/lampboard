import Foundation
import LampBoardCore

/// A task started again on its last session, with what the person answered.
extension TaskExecutor {

    /// The person's: starts a deferred, suspended, cut-short or ended task again, on
    /// its last session, told what they answered meanwhile. What waits for it goes
    /// with it, whatever it waited for.
    /// - Parameter onlyIf: refused when it stands otherwise by then.
    public func resume(id: String, now: Date, onlyIf: TaskRecord.Status? = nil, byPerson: Bool = true) -> Outcome {
        guard let known = (try? Store.open(paths).read { try $0.record(id) }) ?? nil else { return .refused("no task \(id)") }
        // Dropped on the person's word: nothing starts it again (D346, «Drop it»).
        if known.status == .dropped { return .refused(Self.droppedWords(id)) }
        // Nobody but the person lifts a person's Stop.
        if !byPerson, let last = (try? Store.open(paths).read({ try $0.all(Engine.Run.self, where: "execution = ?", [.text(id)], order: "n").last })) ?? nil,
           Self.stoppedByPerson(last) {
            return .refused("\(id) was stopped by the person: theirs to start again")
        }
        // Nor ends for them a run nobody can prove (one lost before its unit ran nothing, and
        // never will: its exec does not claim it), nor starts a retry before its time.
        if !byPerson, let open = (try? Store.open(paths).read({ tx in
            try tx.all(Engine.Run.self, where: "execution = ? AND state IN ('unknown', 'launch_unsure', 'scheduled') AND NOT (\(BudgetBook.neverRan))", [.text(id)]).last })) ?? nil {
            return .refused("\(open.id) is \(open.state.rawValue): the person's to start again")
        }
        // A run given up without proof is ended by the person's word, not by a guess of ours.
        if let onlyIf, known.status != onlyIf { return .refused("\(id) is \(known.status.rawValue)") }
        settleUnsure(id, now: now)
        if let waiting = (try? Store.open(paths).read { try $0.openRuns(of: id).first { $0.state == .scheduled } }) ?? nil { return startNow(waiting.id, now: now) }
        var record = known
        record.status = .ready
        record.reason = nil
        record.rotatedFrom = nil
        record.at = now
        let scope = WakeDesk.Scope.of(record)
        // Held on quota and going on, on another account or at the reset: its card says what is no longer true (J2).
        defer { if known.status == .suspended, TeamAccount.onQuota(known.reason) { settleQuotaCards(now: now) } }
        return launch(record, now: now, attaching: { tx, run in
            for wake in try WakeDesk.wakes(tx, scope, WakeDesk.waiting) where byPerson || WakeDesk.hold(wake) != .stoppedByPerson {
                // Another piece of work's waits for a run of its own.
                guard try WakeDesk.rides(tx, wake, with: known.item) else { continue }
                try WakeDesk.attach(tx, wake, to: run.id)
            }
            // What it waited on, told with it; read again when it starts.
            for item in known.waitingOn {
                let wake = WakeDesk.make(scope, .taskResumed, source: .onDemand, item: item, by: byPerson ? .person : .lampd, "task resume", at: tx.at)
                try tx.insert(wake)
                try WakeDesk.attach(tx, wake, to: run.id)
            }
        }) { found in
            if found?.status == .dropped { return Self.droppedWords(id) }
            return onlyIf == nil || found?.status == onlyIf ? nil : "\(id) is \(found?.status.rawValue ?? "not there")"
        }
    }

    static func stoppedByPerson(_ run: Engine.Run) -> Bool { run.stopRequestedAt != nil && run.stopSource == RunCancellation.Source.operator.rawValue }

    /// Its runs whose process is gone, ended; one with no proof either way is the
    /// person's to end, and starting it again is how they say so.
    private func settleUnsure(_ id: String, now: Date) {
        let open = ((try? Store.open(paths).read { tx in
            try tx.all(Engine.Run.self, where: "execution = ? AND state IN ('launching', 'launched', 'launch_unsure', 'running', 'settling', 'stopping', 'unknown')", [.text(id)])
        }) ?? nil) ?? []
        for run in open where run.state != .unknown { _ = settle(live: run, now: now) }
        try? ledger.transact(now: now) { tx in
            for run in try tx.all(Engine.Run.self, where: "execution = ? AND state IN ('launch_unsure', 'unknown')", [.text(id)]) {
                var seen = run.state
                // A start that had no answer, with nothing here to ask: past any launch, it is theirs.
                if seen == .launchUnsure {
                    guard now.timeIntervalSince(run.updatedAt) > Self.launchLost, proof(run) != .alive,
                          try tx.move(Engine.Run.self, run.id, seen: seen, event: .unsure, by: "person").won != nil else { continue }
                    seen = .unknown
                }
                let won = try tx.move(Engine.Run.self, run.id, seen: seen, event: .cancel, by: "person") {
                    $0.endedAt = tx.at
                    $0.detail = "the person started it again"
                }.won
                if let won { try tx.tell(won) }
            }
        }
    }

    /// The deferred tasks whose every item is answered, started again once, on the
    /// round (§10, `defer`): how the answer reaches a task with no live process. Each
    /// answer is a wake of the task's own, written first; a run that reads it and does
    /// not end well gives it back. The answer's other road, `AnswerCourier`, carries
    /// it into a live session's box: so a task is resumed only when no answer it waits
    /// on was delivered or is being, and its session has no box now.
    /// - Parameter enabled: the projects whose teams' tasks may resume; the
    ///   person's own tasks always may. A director's never: its own wakes do it.
    @discardableResult
    public func resumeAnswered(now: Date, enabled: Set<String>, projectStopped: (String) -> Bool = { _ in false },
                               boxes: SessionBoxes? = nil) -> [String: Outcome] {
        let state = RegistroStore(paths: paths).state()
        let boxes = boxes ?? SessionBoxes(directory: paths.claudeDirectory + "/sessions")
        let teams = TeamsConfig.load(paths.teamsFile)
        let waiting = ((try? Store.open(paths).read { try $0.all(Engine.Execution.self, where: "status = 'deferred'", order: "rowid") }) ?? nil) ?? []
        var out: [String: Outcome] = [:]
        for record in waiting.compactMap({ TaskRecord($0) }) where !record.waitingOn.isEmpty {
            guard record.team.map({ enabled.contains($0.project) }) ?? (record.origin == .person) else { continue }
            // A director hears the answer as a wake of its own.
            if let team = record.team, teams.projects[team.project]?.director == team.role { continue }
            let entries = record.waitingOn.compactMap { state[$0] }
            guard entries.count == record.waitingOn.count, entries.allSatisfy({ $0.closed?.reason == .answered }),
                  entries.allSatisfy({ !$0.delivery.delivered && !$0.delivery.unknown }) else { continue }
            if let session = session(of: record), boxes.find(session) != nil { continue }
            let scope = WakeDesk.Scope.of(record)
            let asked = entries.map { entry in
                WakeDesk.make(scope, .personAnswered, source: .automation, item: entry.item.id, by: .person, entry.closedBy ?? "person",
                              key: WakeKey.item(.personAnswered, entry.item.id, at: entry.closed?.at ?? entry.openedAt) + "@" + record.id, at: now)
            }
            if let outcome = wakeTask(record, scope: scope, asked: asked, now: now) { out[record.id] = outcome }
        }
        return out
    }

    /// A task's own wakes looked at, and the run they come to, started.
    func wakeTask(_ record: TaskRecord, scope: WakeDesk.Scope, asked: [Engine.Wake], now: Date) -> Outcome? {
        var facts = WakeAdmission.Facts()
        // A project stopped alone starts nothing again: its task's wakes wait for it.
        facts.stopped = isStopped(record)
        let role = WakeDesk.Role(scope: scope, facts: facts, record: { tx in
            var again = try tx.record(record.id) ?? record
            again.status = .ready
            again.reason = nil
            again.at = now
            return again
        }, gathers: false)
        guard let pass = try? WakeDesk(paths: paths).pass(role, asked: asked, now: now), let run = pass.run else { return nil }
        return dispatch(run, now: now)
    }

    /// What a task started again reads: what came of what it waited on, and its own words.
    static func resumedInstructions(_ record: TaskRecord, items: [String], state: RegistroState) -> String {
        var lines: [String] = []
        var seen = Set<String>()
        for id in items + record.waitingOn where seen.insert(id).inserted {
            guard let entry = state[id] else { continue }
            if let answer = entry.answer {
                let said = entry.item.options.first { $0.id == answer }?.label ?? answer
                lines.append("- \(Untrusted.line(entry.item.title)) → the person answered: \(said)")
            } else if entry.isOpen {
                lines.append("- \(Untrusted.line(entry.item.title)) → not answered yet")
            } else {
                lines.append("- \(Untrusted.line(entry.item.title)) → closed (\(entry.closed?.reason.rawValue ?? "?"))")
            }
        }
        let head = lines.isEmpty ? "You were stopped and are started again." : "Since you stopped:\n" + lines.joined(separator: "\n")
        return head + "\n\nGo on from where you stopped. Your task was:\n\n" + record.spec.instructions
    }
}
