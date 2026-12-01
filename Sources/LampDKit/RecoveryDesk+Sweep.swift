// The sweep ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/recovery/assigned-work-sweep.ts at dadbc495: `act`,
// `claimContinuation`, `settleContinuationActivity`. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: a block is not lifted before the run that takes it up (the checkout does), so a
// refused continuation has nothing to put back; the claim and its wake are one transaction.
// See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// Each item with no path, acted on (E-R4, E-R5).
extension RecoveryDesk {

    enum Outcome: Equatable {
        case ok, settling(Date), stale, left(String), settledLost, changed, off, waitingUnchanged(Date), capped(Date)
        case repaired(run: String?), replaced(run: String?), refused
    }

    /// What was made of each item, for the checks and for `recover`.
    @discardableResult
    func sweep(project: String, team: TeamsConfig.Team, executor: TaskExecutor, stopped: Bool, on: Bool, now: Date) -> [String: Outcome] {
        let state = RegistroStore(paths: paths).state()
        let owner: (Engine.Run) -> AssignedWork.Owner = { run in Self.owner(run, executor) }
        let facts = facts(project: project, team: team, state: state, stopped: stopped, owner: owner, now: now)
        var out: [String: Outcome] = [:]
        for finding in AssignedWork.check(state, project: project, facts: facts) {
            out[finding.item] = act(finding, project: project, team: team, executor: executor, stopped: stopped, on: on, now: now)
        }
        letGo(project: project, state: state, now: now)
        return out
    }

    /// Alive unless proven gone: by systemd, by the kernel's lock, by another boot; and by its
    /// own recorded process, of which not being sure is being alive.
    static func owner(_ run: Engine.Run, _ executor: TaskExecutor) -> AssignedWork.Owner {
        guard run.unit != TaskExecutor.externalUnit else { return .unprovable }
        guard case .dead = executor.proof(run) else { return executor.proof(run) == .alive ? .alive : .unprovable }
        return isProvenDead(run, boot: executor.bootId) ? .gone : .unprovable
    }

    /// What its recorded process says: nothing recorded is nothing spawned, or nothing to add.
    static func isProvenDead(_ run: Engine.Run, boot: String?) -> Bool {
        if let theirs = run.bootId, let boot, theirs != boot { return true }
        guard let identity = RunIdentity(run) else { return true }
        return identity.verdict() == .dead
    }

    // theirs: server/src/services/recovery/assigned-work-sweep.ts#act at dadbc495
    private func act(_ finding: AssignedWork.Finding, project: String, team: TeamsConfig.Team, executor: TaskExecutor, stopped: Bool, on: Bool, now: Date) -> Outcome {
        guard case .violation(let why, let run, let stale) = finding.verdict else {
            if case .settling(let until) = finding.verdict { return .settling(until) }
            return .ok
        }
        if stale { return .stale }
        switch why {
        // The run that has it lifts it, when it takes it.
        case .blockedWithLiveRun: return .left("its own run")
        // No wake of one of them starts the other.
        case .waitingOnEachOther, .inReviewWithoutActionPath: return .left("the person")
        case .runOwnerGone:
            let lost = run.flatMap { id in (try? Store.open(paths).read { try $0.get(Engine.Run.self, id) }) ?? nil }
            return lost.map { executor.settle(live: $0, now: now) } == true ? .settledLost : .changed
        case .queuedRunStalled:
            let stall = finding.facts.runs.first { $0.id == run }?.stall
            guard let stall, !stall.personWork, !stall.replacement else {
                if let run, let stall { sayStalled(finding, project: project, run: run, stall: stall, now: now) }
                return .left(stall?.personWork == true ? "the person's work" : "a replacement that stalled too")
            }
        default: break
        }
        // A block that somebody else answers for is theirs.
        if let action = finding.facts.action, action.ownerIsPerson { return .left("its owner") }
        guard on else { return .off }
        // The class of its last run's end decides how it is taken up (E-R20).
        if let last = finding.facts.latest?.id, let class_ = try? TaskLedger(paths: paths).transact(now: now, { tx -> Stranded in
            let verdict = try Self.stranded(tx, run: last, project: project, item: finding.item)
            if case .block(let why, let attempts) = verdict { try Self.strandedNotice(tx, project: project, role: finding.role, item: finding.item, run: last, why: why, attempts: attempts) }
            return verdict
        }) {
            switch class_ {
            case .go: break
            case .wait(let until): return .waitingUnchanged(until)
            case .block(let why, _): return .left(why)
            }
        }
        // A role lampd does not start by itself: what is absent of it is said, and nothing asked.
        if !((try? Store.open(paths).read { try Self.runs($0, paths, .init(project: project, role: finding.role)) }) ?? false) { return .left(Self.notRun) }
        guard team.folder != nil, team.roles.map({ $0.contains(finding.role) || team.director == finding.role }) ?? true else { return .left("a role the team does not have") }
        // Its last run ended with nobody sure that its process is gone: it is not taken from it.
        if let last = finding.facts.latest, !gone(last.id, executor) { return .left("a process that is not proven gone") }
        let key = RecoveryPace.key(why, finding.facts)
        let unchanged: (count: Int, until: Date?) = (try? Store.open(paths).read { try RecoveryPace.waitUntil(Self.tries($0, project: project, item: finding.item), key: key) }) ?? (count: 0, until: nil)
        if let until = unchanged.until, until > now { return .waitingUnchanged(until) }
        return take(finding, key: key, refused: unchanged.count, project: project, team: team, executor: executor, stopped: stopped, now: now)
    }

    func gone(_ run: String, _ executor: TaskExecutor) -> Bool {
        guard let row = (try? Store.open(paths).read { try $0.get(Engine.Run.self, run) }) ?? nil, row.errorCode == "process_lost" else { return true }
        return Self.isProvenDead(row, boot: executor.bootId)
    }

    private struct Claim {
        var id: String
        var wake: String
        var why: AssignedWork.Violation
        var cancelled: String?
    }
    private enum Taken { case claimed(Claim), changed, capped(Date) }

    /// The claim, the facts read again under the lock, and the wake, as one; then its admission.
    // theirs: server/src/services/recovery/assigned-work-sweep.ts#claimContinuation at dadbc495
    private func take(_ finding: AssignedWork.Finding, key: String, refused: Int, project: String, team: TeamsConfig.Team, executor: TaskExecutor, stopped: Bool, now: Date) -> Outcome {
        let owner: (Engine.Run) -> AssignedWork.Owner = { run in Self.owner(run, executor) }
        let state = RegistroStore(paths: paths).state()
        let limits = limits(project: project, team: team, state: state, now: now)
        // Reads a log: before the transaction.
        let last = finding.facts.latest?.id, note = last.flatMap { cutNote(run: $0, state: state) }
        RecoveryFault.reach(.recoveryRead)
        let taken: Taken? = try? TaskLedger(paths: paths).transact(now: now) { tx in
            // What was asked or answered since the first look is in the file.
            let fresh = RegistroStore(paths: paths).state()
            let facts = try read(tx, project: project, state: fresh, limits: limits, director: Self.director(team), stopped: stopped || RegistroSwitches(paths: paths).stopped(project: project), owner: owner, now: now)
            guard let again = AssignedWork.check(fresh, project: project, facts: facts).first(where: { $0.item == finding.item }),
                  case .violation(let why, let run, false) = again.verdict, why == finding.verdict.why, again.role == finding.role else { return .changed }
            guard try Self.runs(tx, paths, .init(project: project, role: again.role)) else { return .changed }
            if let until = try Self.allowance(tx, project, finding.item) { return .capped(until) }
            var cancelled: String?
            if why == .queuedRunStalled, let run {
                let stall = again.facts.runs.first { $0.id == run }?.stall
                guard let stall, !stall.personWork, !stall.replacement else { return .changed }
                let carried = try WakeDesk.wakes(tx, of: run, [.queued])
                guard try tx.move(Engine.Run.self, run, seen: .queued, event: .cancel, by: "recovery", change: {
                    $0.errorCode = "queued_run_stalled"
                    $0.detail = "it waited over an hour while newer ones started"
                    $0.workStarted = false
                    $0.endedAt = tx.at
                }).won != nil else { return .changed }
                // What it carried goes with the one that takes its place.
                for wake in carried { try WakeDesk.hold(tx, wake, .gathering) }
                cancelled = run
            }
            let reason: WakeReason = again.facts.latest == nil && cancelled == nil ? .assigned : .continuationNeeded
            let id = "rc-" + UUID().uuidString.lowercased()
            var payload: [String: Engine.JSON] = ["violation": .string(why.rawValue), "claim": .string(id)]
            if let last = again.facts.latest { payload["previousRun"] = .string(last.id) }
            if let note, again.facts.latest?.id == last { payload["text"] = .string(note) }
            let wake = WakeDesk.make(.init(project: project, role: again.role), reason, source: again.facts.latest == nil ? .assignment : .automation, item: finding.item,
                                     payload: .object(payload), by: .lampd, Self.actor, key: "recovery:\(finding.item):\(id)", at: tx.at)
            try WakeDesk.request(tx, wake)
            try tx.query("INSERT INTO recoveryClaims (id, project, role, item, violation, stateKey, attempt, outcome, message, wake, at, updatedAt) VALUES (?, ?, ?, ?, ?, ?, ?, 'pending', ?, ?, ?, ?)",
                         [.text(id), .text(project), .text(again.role), .text(finding.item), .text(why.rawValue), .text(key), .int(Int64(try Self.attempts(tx, project: project, item: finding.item) + 1)),
                          .text(RecoveryPace.pending), .text(wake.id), .text(EngineRowCodec.stamp(tx.at)), .text(EngineRowCodec.stamp(tx.at))])
            return .claimed(Claim(id: id, wake: wake.id, why: why, cancelled: cancelled))
        }
        RecoveryFault.reach(.recoveryClaimed)
        switch taken {
        case nil, .changed?: return .changed
        case .capped(let until)?: return .capped(until)
        case .claimed(let claim)?:
            let run = admit(project: project, role: finding.role, team: team, executor: executor, now: now)
            RecoveryFault.reach(.recoveryAdmitted)
            let settled = settle(claim: claim.id, wake: claim.wake, why: claim.why, refused: refused, now: now)
            if !settled { return .refused }
            return claim.cancelled == nil ? .repaired(run: run) : .replaced(run: run)
        }
    }

    /// The role's wakes looked at, and the run they come to, started: every gate of any wake.
    @discardableResult
    func admit(project: String, role: String, team: TeamsConfig.Team, executor: TaskExecutor, now: Date) -> String? {
        let scope = WakeDesk.Scope(project: project, role: role)
        if (try? Store.open(paths).read { try $0.unproven(scope) }) ?? false { return nil }
        var desk = TeamWaker.role(paths, scope, team: team, now: now)
        // Only a director reads the digest: another role's wakes are its own.
        if !WakeDesk.isDirector(paths, scope) { desk.entries = [] }
        guard let pass = try? WakeDesk(paths: paths).pass(desk, now: now), let run = pass.run else { return nil }
        _ = executor.dispatch(run, now: now)
        refuseUnstarted(run, now: now)
        return run
    }

    /// A start that was refused ran nothing: what recovery asked of it is asked again at the
    /// pace of a refusal, not at every look (E-R7).
    private func refuseUnstarted(_ run: String, now: Date) {
        guard let store = try? Store.open(paths), let row = (try? store.read { try $0.get(Engine.Run.self, run) }) ?? nil, row.state == .failed || row.state == .cancelled,
              row.startedAt == nil, row.stopRequestedAt == nil else { return }
        _ = try? TaskLedger(paths: paths).transact(now: now) { tx in
            // Its own lane tries it again: that is its path.
            guard try tx.query("SELECT 1 FROM runs WHERE predecessor = ? LIMIT 1", [.text(run)]).isEmpty else { return }
            for wake in try WakeDesk.wakes(tx, of: run, [.queued]) where wake.actorKind == RewakeThrottle.Actor.lampd.rawValue && wake.actor == Self.actor {
                try WakeDesk.cancel(tx, wake, "it could not start")
                let before = try tx.query("SELECT item, project FROM recoveryClaims WHERE wake = ?", [.text(wake.id)]).first
                let again = try before.map { try Self.tries(tx, project: $0["project"]?.text ?? "", item: $0["item"]?.text ?? "").dropFirst().first.flatMap { $0 } != nil } ?? false
                try tx.query("UPDATE recoveryClaims SET outcome = 'not_started', message = ?, refusedAt = ?, updatedAt = ? WHERE wake = ? AND outcome IN ('pending', 'queued')",
                             [.text(again ? RecoveryPace.refusedAgain : RecoveryPace.refused), .text(EngineRowCodec.stamp(tx.at)), .text(EngineRowCodec.stamp(tx.at)), .text(wake.id)])
            }
        }
    }

    /// What became of the wake: a run, or a wait that ends by itself, is let go; anything else
    /// is refused, and it is a violation again (E-R7).
    // theirs: server/src/services/recovery/assigned-work-sweep.ts#settleContinuationActivity at dadbc495
    private func settle(claim id: String, wake: String, why: AssignedWork.Violation, refused: Int, now: Date) -> Bool {
        ((try? TaskLedger(paths: paths).transact(now: now) { tx -> Bool in
            guard let row = try tx.get(Engine.Wake.self, wake) else { return false }
            let run = try row.run.flatMap { try tx.get(Engine.Run.self, $0) }
            // Its start was refused: nothing of it ran, and it is asked again at the pace of a refusal.
            let refusedStart = try run.map { run in try run.state.isEnded && run.startedAt == nil && run.stopRequestedAt == nil && tx.query("SELECT 1 FROM runs WHERE predecessor = ? LIMIT 1", [.text(run.id)]).isEmpty } ?? false
            let goes = [.delivered, .coalesced].contains(row.state) || (!refusedStart && Self.goes(row, run: run, roleOpen: true, now: now))
            let words = goes ? RecoveryPace.words(why) : refused > 0 ? RecoveryPace.refusedAgain : RecoveryPace.refused
            try Self.settle(tx, claim: id, outcome: goes ? "queued" : "not_started", message: words, run: row.run)
            // A wake that was refused does not wait on: the next try is another.
            if !goes, [.requested, .held, .returned, .queued].contains(row.state) { try WakeDesk.cancel(tx, row, "it could not start") }
            return goes
        }) ?? false)
    }

    /// The claims a killed process left pending, said as their wakes say.
    func settleClaims(now: Date) {
        guard let store = try? Store.open(paths) else { return }
        let stale = EngineRowCodec.stamp(now.addingTimeInterval(-60))
        let rows = (try? store.read { try $0.query("SELECT id, wake, violation FROM recoveryClaims WHERE outcome = 'pending' AND at <= ?", [.text(stale)]) }) ?? []
        for row in rows {
            guard let id = row["id"]?.text, let wake = row["wake"]?.text else { continue }
            _ = settle(claim: id, wake: wake, why: row["violation"]?.text.flatMap(AssignedWork.Violation.init) ?? .noPendingPath, refused: 0, now: now)
        }
    }

    /// The roles with a wake of recovery's that waits: looked at again, as a director's are.
    func drive(project: String, team: TeamsConfig.Team, executor: TaskExecutor, now: Date) {
        guard let store = try? Store.open(paths) else { return }
        let roles = (try? store.read { tx in
            try tx.query("SELECT DISTINCT role FROM wakes WHERE project = ? AND actorKind = 'lampd' AND actor = ? AND state IN ('requested', 'held', 'returned')", [.text(project), .text(Self.actor)])
        })?.compactMap { $0["role"]?.text } ?? []
        for role in roles where !role.hasPrefix(WakeDesk.Scope.taskPrefix) && ((try? store.read { try Self.runs($0, paths, .init(project: project, role: role)) }) ?? false) { admit(project: project, role: role, team: team, executor: executor, now: now) }
    }

    /// What lampd did about an item is over when the item is, or when a run that had it ended well.
    private func letGo(project: String, state: RegistroState, now: Date) {
        guard let store = try? Store.open(paths), let open = try? store.read({ try Self.open($0, project: project) }), !open.isEmpty else { return }
        _ = try? store.write { tx in
            for action in open {
                if let entry = state[action.item], !entry.isOpen { try Self.settle(tx, action: action.id, .resolved, .restored, note: "it is closed"); continue }
                let well = try tx.query("SELECT 1 FROM wakes w JOIN runs r ON r.id = w.run WHERE w.item = ? AND w.state = 'delivered' AND r.state = 'succeeded' AND r.endedAt > ? LIMIT 1",
                                        [.text(action.item), .text(EngineRowCodec.stamp(action.updatedAt))])
                if !well.isEmpty { try Self.settle(tx, action: action.id, .resolved, .restored, note: "a run of it ended well") }
            }
        }
    }

    private func sayStalled(_ finding: AssignedWork.Finding, project: String, run: String, stall: AssignedWork.OpenRun.Stall, now: Date) {
        let seed = RecoveryNotice.seed(.queueStalled, title: finding.item, role: finding.role)
        _ = try? Store.open(paths, now: { now }).write { tx in
            try Self.upsert(tx, RecoveryAction(id: "ra-" + UUID().uuidString.lowercased(), project: project, item: finding.item, role: finding.role, cause: .queueStalled,
                                               fingerprint: "queued:\(run)", owner: .person, nextAction: seed.next, maxAttempts: 1, run: run, at: tx.at))
        }
    }
}

/// Points of recovery where a check may stop the process. Nothing sets it outside the checks.
package enum RecoveryFault: String, CaseIterable, Sendable {
    case recoveryRead, recoveryClaimed, recoveryAdmitted, recoveryJudged, recoveryAsked
    nonisolated(unsafe) package static var at: ((RecoveryFault) -> Void)?
    @inline(__always) static func reach(_ point: RecoveryFault) { at?(point) }
}
