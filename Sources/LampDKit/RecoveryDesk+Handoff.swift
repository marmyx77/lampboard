// The caller of the successful-run handoff ported from Paperclip
// (github.com/paperclipai/paperclip), server/src/services/recovery/successful-run-handoff.ts and the disposition
// repair of server/src/services/recovery/disposition-repair.ts at dadbc495. MIT, Copyright
// (c) 2025 Paperclip AI. Changed: the facts are read from lampd's store and the Registro; the
// corrective ask is a wake of the same role's. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A run that ended well and left its work in progress with nothing after it (E-R16, A-M08):
/// its role is asked once where the work stands, with its own report quoted; a corrective run
/// that fails is asked again on the repair ladder (E-R18); one that ends well and says nothing
/// still goes to the person.
extension RecoveryDesk {

    enum Handoff: Equatable {
        case ask(Engine.Wake, String)
        case exhausted
        case none
    }

    func handoff(_ tx: StoreTransaction, _ one: Ended, state: RegistroState, budget: Bool, stopped: Bool) throws -> Handoff {
        let run = one.run
        let reasons = one.wakes.map(WakeDesk.reason)
        guard let team = one.record.team else { return .none }
        let item = try one.wakes.compactMap(\.item).first ?? tx.get(Engine.Execution.self, run.execution)?.item
        guard let item, let work = try tx.get(Engine.Work.self, item) else { return .none }
        let scope = WakeDesk.Scope(project: team.project, role: team.role)
        // The corrective run itself: what it left decides.
        if reasons.contains(.successHandoff) {
            let after = try facts(tx, run, item: item, work: work, scope: scope, reasons: [.assigned], state: state, budget: budget, stopped: stopped)
            guard case .ask = SuccessHandoff.decide(after) else { return .none }
            return .exhausted
        }
        var f = try facts(tx, run, item: item, work: work, scope: scope, reasons: reasons, state: state, budget: budget, stopped: stopped)
        f.wakeExists = try !tx.all(Engine.Wake.self, where: "idempotencyKey = ?", [.text(SuccessHandoff.key(item: item, run: run.id))]).filter { SuccessHandoff.stands($0.state) }.isEmpty
        guard case .ask(let key) = SuccessHandoff.decide(f), let entry = state[item] else { return .none }
        let words = SuccessHandoff.instruction(item: item, title: entry.item.title, description: entry.item.detail, run: run.id, report: Self.report(paths, run),
                                               progress: f.progress)
        return .ask(WakeDesk.make(scope, .successHandoff, source: .automation, item: item,
                                  payload: .object(["text": .string(words), "previousRun": .string(run.id), "repairAttempt": .number(1)]),
                                  by: .lampd, Self.actor, key: key, at: tx.at), "handoff asked")
    }

    /// What the handoff decides on, read from the store and the Registro.
    private func facts(_ tx: StoreTransaction, _ run: Engine.Run, item: String, work: Engine.Work, scope: WakeDesk.Scope, reasons: [WakeReason],
                       state: RegistroState, budget: Bool, stopped: Bool) throws -> SuccessHandoff.Facts {
        var f = SuccessHandoff.Facts()
        f.run = run.id
        f.succeeded = run.state == .succeeded
        f.reasons = reasons
        // Asked for its word and said it: theirs' «satisfied», not retry_exhausted; its disposition is still asked (A-M08).
        f.wordOwed = try reasons.contains(.missingComment) && !tx.moved(run)
        f.item = item
        f.routine = try tx.get(Engine.Execution.self, run.execution)?.origin.hasPrefix("routine") == true
        f.rolePresent = work.role != nil
        f.sameRole = work.role == scope.role
        // The person's when given to them; the person's item given to a role is the role's (theirs: assigneeUserId) (A-M08).
        f.persons = state[item]?.givenTo == "you"
        f.status = work.state
        f.notInvokable = try tx.notInvokable(scope) ?? tx.pause(of: scope) ?? (stopped ? "STOP is on" : nil)
        f.liveness = run.liveness
        f.progress = try tx.query("SELECT 1 FROM runEvents WHERE run = ? AND kind = ? LIMIT 1", [.text(run.id), .text(StoreTransaction.progressKind)]).isEmpty ? nil : "it left progress"
        f.openRun = try tx.openRuns(of: scope).contains { $0.id != run.id && $0.state.isLive }
        f.queuedWake = try WakeDesk.wakes(tx, scope, [.requested, .held, .queued]).contains { $0.item == item }
        // A question or an approval of the role's about it, still open.
        f.asking = state.all.contains { $0.isOpen && $0.item.author == scope.role && $0.item.owner.project == scope.project && $0.item.id != item
                                        && ($0.item.related?.contains(item) == true || $0.item.source.text.contains(item)) }
        f.monitor = try !tx.query("SELECT 1 FROM itemMonitors WHERE item = ?", [.text(item)]).isEmpty
        f.blocker = try work.state == .blocked || !BlockerFacts.waits(tx, item: item).isEmpty
        f.recovering = try !Self.actions(tx, "item = ? AND state IN ('active', 'escalated') AND cause <> ?", [.text(item), .text(RecoveryAction.Cause.dispositionMissing.rawValue)]).isEmpty
        f.held = state[item].map { $0.snoozedUntil != nil } ?? false
        f.budgetStop = budget
        return f
    }

    /// The run's own last words, as it ended: what the person reads of it too.
    static func report(_ paths: LampDPaths, _ run: Engine.Run) -> String? {
        guard let data = FileManager.default.contents(atPath: "\(paths.stateDirectory)/task-results/\(run.execution)-\(run.n).json"),
              let result = try? TaskContract.decoder.decode(TaskResult.self, from: data) else { return nil }
        return SecretRedaction.text(result.text, known: []).trimmed.nilIfEmpty
    }

    enum Repair { case again(Engine.Wake, at: Date), exhausted(WakeReason, attempts: Int) }

    /// A corrective run that did not end well is asked again on the repair ladder: 0, 1, 2, 4
    /// and 8 minutes, a tenth more at most, five tries in all, the first ask the first of them;
    /// then the person (E-R18). The ask for its word is a corrective run too: one that failed is
    /// asked again the same way, never handed to the person at its first failure (the live sweep's
    /// red, b2 on 2087e03e). Its run carries the earlier asks too (held for a retry, they ride
    /// with the new one): the latest try counts, or the ladder would ask its second step again
    /// and stop there (the live box on 32d5c643).
    // theirs: server/src/services/recovery/disposition-repair.ts#DISPOSITION_REPAIR_MAX_ATTEMPTS at dadbc495
    func repair(_ tx: StoreTransaction, _ one: Ended) throws -> Repair? {
        let corrective: Set<WakeReason> = [.successHandoff, .missingComment]
        let asks = one.wakes.filter { corrective.contains(WakeDesk.reason($0)) && $0.item != nil && Self.text($0, "previousRun") != nil }
        guard one.run.state != .succeeded, let ask = asks.max(by: { Self.attempt([$0], "repairAttempt") < Self.attempt([$1], "repairAttempt") }),
              let item = ask.item, let source = Self.text(ask, "previousRun") else { return nil }
        let reason = WakeDesk.reason(ask)
        let spent = max(1, Self.attempt([ask], "repairAttempt"))
        let fingerprint = "\(item):\(source)"
        guard let timing = DispositionRepair.timing(spent + 1, fingerprint: fingerprint) else { return .exhausted(reason, attempts: spent) }
        var payload: [String: Engine.JSON] = [:]
        if case .object(let fields)? = ask.payload { payload = fields }
        payload["repairAttempt"] = .number(Double(spent + 1))
        let key = reason == .successHandoff ? SuccessHandoff.key(item: item, run: source, attempt: spent + 1) : "\(reason.rawValue):\(item):\(source):\(spent + 1)"
        let wake = WakeDesk.make(.init(project: ask.project, role: ask.role), reason, source: .automation, item: item, payload: .object(payload),
                                 by: .lampd, Self.actor, key: key, at: tx.at)
        return .again(wake, at: tx.at.addingTimeInterval(timing.delay))
    }
}
