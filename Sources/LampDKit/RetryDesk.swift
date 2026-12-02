import Foundation
import LampBoardCore

/// What automatic starts are counted against (lane A): the hour of a piece of work, the
/// minute of the machine, its brake, how many go at once. Read and written in the
/// transaction of the start it is asked for: no file, no process.
enum RetryDesk {

    // MARK: whose start it is

    /// Nobody's word: a retry, or a run whose every wake is lampd's own.
    static func isAutomatic(_ tx: StoreTransaction, _ run: Engine.Run) throws -> Bool {
        // Said at its launch: its wakes are elsewhere once it has ended.
        if try !tx.query("SELECT 1 FROM runEvents WHERE run = ? AND kind = ? LIMIT 1", [.text(run.id), .text(automaticKind)]).isEmpty { return true }
        if try tx.get(Engine.Execution.self, run.execution)?.origin == TaskRecord.Origin.person.rawValue, run.lane == nil { return false }
        let wakes = try WakeDesk.wakes(tx, of: run.id, [.queued, .claimed, .delivered, .returned])
        if wakes.contains(where: { $0.actorKind == RewakeThrottle.Actor.person.rawValue && WakeDesk.reason($0).isPerson }) { return false }
        guard run.lane != nil else { return !wakes.isEmpty }
        // A retry the person let go now is theirs.
        return try tx.query("SELECT 1 FROM runEvents WHERE run = ? AND by = 'person' LIMIT 1", [.text(run.id)]).isEmpty
    }

    /// The actor of the wakes lampd's own cards cause (part B's `WakeDesk.cardActor`, D329): their runs
    /// are repairs. The same word; at the merge, the one constant.
    static let cardActor = WakeDesk.cardActor
    static let repairKind = "work.repair"
    static let automaticKind = "work.automatic"

    /// A start made because an earlier one did not end well: retries, and what recovery asks for.
    static let repairs: [Engine.RetryLane] = [.transient, .quota, .maxTurns, .restart, .preparation, .storage]

    static func isRepair(_ tx: StoreTransaction, _ run: Engine.Run) throws -> Bool {
        if let lane = run.lane { return repairs.contains(lane) }
        if try !tx.query("SELECT 1 FROM runEvents WHERE run = ? AND kind = ? LIMIT 1", [.text(run.id), .text(repairKind)]).isEmpty { return true }
        return try WakeDesk.wakes(tx, of: run.id, [.queued, .claimed, .delivered, .returned]).contains {
            WakeDesk.reason($0).isRecovery || WakeDesk.reason($0) == .retryFailedRun || $0.actor == cardActor
        }
    }

    /// A repair and nothing else (D410, red 6): a retry lane, or every wake it carries one of lampd's
    /// repairs (recovery, a card of lampd's, a retry asked); one that also carries a role's own card, or
    /// anything else, is not held as a repair.
    static func isOnlyRepair(_ tx: StoreTransaction, _ run: Engine.Run) throws -> Bool {
        if let lane = run.lane { return repairs.contains(lane) }
        let wakes = try WakeDesk.wakes(tx, of: run.id, [.queued, .claimed, .delivered, .returned])
        guard !wakes.isEmpty else { return try isRepair(tx, run) }
        return wakes.allSatisfy { WakeDesk.reason($0).isRecovery || WakeDesk.reason($0) == .retryFailedRun || $0.actor == cardActor }
    }

    /// An automatic start of a role on a piece of work whose last run of that role on it failed:
    /// one more try of it, whatever woke it (a dependency ended again, a part, a stall, a clock),
    /// counted under the hour of the piece of work as theirs counts every automatic attempt (E-W19).
    // theirs: server/src/services/recovery/task-automatic-attempts.ts#taskAutomaticAttempts at dadbc495
    static func isRepeat(_ tx: StoreTransaction, _ run: Engine.Run) throws -> Bool {
        try lastFailed(tx, run) != nil
    }

    /// The role's last ended run on the same piece of work, when it failed.
    static func lastFailed(_ tx: StoreTransaction, _ run: Engine.Run) throws -> Engine.Run? {
        guard run.lane == nil, let project = run.project, let role = run.role, let item = try tx.get(Engine.Execution.self, run.execution)?.item else { return nil }
        let last = try tx.all(Engine.Run.self, where: "project = ? AND role = ? AND id <> ? AND endedAt IS NOT NULL AND execution IN (SELECT id FROM executions WHERE item = ?)",
                              [.text(project), .text(role), .text(run.id), .text(item)], order: "endedAt DESC, n DESC LIMIT 1").first
        return last.flatMap { $0.state == .failed || $0.state == .timedOut ? $0 : nil }
    }

    static let cardKind = "work.card"

    /// An ask of the repair ladder and nothing else (E-R18): its pace is the ladder's own, 0, 1, 2, 4, 8
    /// minutes, held on its wake; the spacing of a repair is not added to it. Still counted under the hour's cap.
    // theirs: server/src/services/recovery/assigned-work-invariant.ts#continuationAllowance at dadbc495
    static func isLadder(_ tx: StoreTransaction, _ run: Engine.Run) throws -> Bool {
        guard run.lane == nil else { return false }
        let wakes = try WakeDesk.wakes(tx, of: run.id, [.queued, .claimed])
        return !wakes.isEmpty && wakes.allSatisfy(ladderAsk)
    }

    static func ladderAsk(_ wake: Engine.Wake) -> Bool {
        // Its first ask among them: held for a retry, it rides with the later ones.
        [.successHandoff, .missingComment].contains(WakeDesk.reason(wake)) && RecoveryDesk.text(wake, "previousRun") != nil
    }

    /// The person's word in the run itself (D329, red 3): their answer, a decision of theirs, their
    /// assignment, comment or message, whoever wrote its wake. A run that carries it is no start by itself.
    /// A word of theirs that a run of the piece of work already carried and failed with is no word of now: held
    /// for a retry, it rides with whatever wakes the role next (its clock), and that start is still lampd's own,
    /// spaced as a repair (E-R6; theirs: a failed run's wakeup request is over, and a heartbeat carries none).
    static func carriesPersonsWord(_ tx: StoreTransaction, _ run: Engine.Run) throws -> Bool {
        let tried = try lastFailed(tx, run).map { $0.startedAt ?? $0.createdAt }
        return try WakeDesk.wakes(tx, of: run.id, [.queued, .claimed]).contains { wake in isPersonsWord(wake) && tried.map { wake.requestedAt >= $0 } ?? true }
    }

    static func isPersonsWord(_ wake: Engine.Wake) -> Bool {
        wake.actorKind == RewakeThrottle.Actor.person.rawValue || [.personAnswered, .decisionResolved].contains(WakeDesk.reason(wake)) || WakeDesk.reason(wake).isPerson
    }

    /// The person's own word waits behind this run, for its role: the run is no longer only lampd's.
    static func personWaits(_ tx: StoreTransaction, _ run: Engine.Run) throws -> Bool {
        guard let project = run.project, let role = run.role else { return false }
        return try WakeDesk.wakes(tx, .init(project: project, role: role), [.held]).contains { WakeDesk.isPersons($0) && [.behind, .running].contains(WakeDesk.hold($0)) }
    }

    /// Started for a card a role wrote: counted under the hour's cap like a repair, so a role that
    /// keeps writing cards cannot keep another one running (D329). Said at its launch.
    static func isCardStart(_ tx: StoreTransaction, _ run: Engine.Run) throws -> Bool {
        if try !tx.query("SELECT 1 FROM runEvents WHERE run = ? AND kind = ? LIMIT 1", [.text(run.id), .text(cardKind)]).isEmpty { return true }
        guard run.lane == nil else { return false }
        return try WakeDesk.wakes(tx, of: run.id, [.queued, .claimed]).contains { $0.actor == WakeDesk.roleCardActor || $0.actor == WakeDesk.cardActor }
    }

    /// The automatic starts of the same piece of work: the role's for the same item, or the task's (E-T9).
    static func starts(_ tx: StoreTransaction, like run: Engine.Run, now: Date) throws -> [Date] {
        let since: SQLValue = .text(EngineRowCodec.stamp(now.addingTimeInterval(-RetryAllowance.window)))
        let rows: [Engine.Run]
        if let project = run.project, let role = run.role {
            // A role's run of no item of its own (a director's, recovery's: what it is about is on its
            // wakes, which move on to its successor) counts with every such run of the role.
            let item = try tx.get(Engine.Execution.self, run.execution)?.item
            rows = try tx.all(Engine.Run.self, where: "project = ? AND role = ? AND createdAt > ? AND id <> ?", [.text(project), .text(role), since, .text(run.id)])
                .filter { try tx.get(Engine.Execution.self, $0.execution)?.item == item }
        } else {
            rows = try tx.all(Engine.Run.self, where: "execution = ? AND createdAt > ? AND id <> ?", [.text(run.execution), since, .text(run.id)])
        }
        // One taken back before it started started nothing.
        // Each at its start: a run is made when its wake comes and may wait for its spacing; theirs' attempt is made as it
        // starts, and the next is spaced from it (continuationAllowance: the latest, plus 2·2ⁿ⁻¹ minutes) (E-R6, b17a0c1e).
        return try rows.filter { !($0.state == .cancelled && $0.startedAt == nil) }.filter { try isRepair(tx, $0) || isCardStart(tx, $0) }.map { $0.launchedAt ?? $0.createdAt }
    }

    // MARK: the machine's brake

    static func brake(_ tx: StoreTransaction) throws -> RetryBrake.Brake {
        guard let text = try tx.query("SELECT brake FROM automaticBrake WHERE one = 1").first?["brake"]?.text else { return .init() }
        return (try? TaskLedger.decoder.decode(RetryBrake.Brake.self, from: Data(text.utf8))) ?? .init()
    }

    static func save(_ tx: StoreTransaction, _ brake: RetryBrake.Brake) throws {
        let text = String(decoding: try TaskLedger.encoder.encode(brake), as: UTF8.self)
        try tx.query("INSERT INTO automaticBrake (one, brake, at) VALUES (1, ?, ?) ON CONFLICT (one) DO UPDATE SET brake = excluded.brake, at = excluded.at",
                     [.text(text), .text(EngineRowCodec.stamp(tx.at))])
    }

    /// The automatic runs the brake looks at: those going, and those that ended since.
    static func evidence(_ tx: StoreTransaction, _ brake: RetryBrake.Brake, now: Date) throws -> [RetryBrake.Run] {
        let floor = now.addingTimeInterval(-RetryBrake.window)
        let since = brake.state == .open ? min(floor, brake.changedAt ?? floor) : floor
        let live = RunState.live.map { "'\($0.rawValue)'" }.joined(separator: ", ")
        let rows = try tx.all(Engine.Run.self, where: "(endedAt >= ? OR state IN (\(live)) OR id = ?)", [.text(EngineRowCodec.stamp(since)), .text(brake.probe ?? "")],
                              order: "createdAt DESC LIMIT 500")
        return try rows.filter { try isAutomatic(tx, $0) || $0.id == brake.probe }.map { run in
            let never = run.startedAt == nil && run.state == .failed || [TaskRunRecord.launchFailedCode, TaskExecutor.neverStartedCode].contains(run.errorCode ?? "")
            return RetryBrake.Run(id: run.id, state: run.state, startedAt: run.startedAt ?? run.launchedAt, endedAt: run.endedAt, code: run.failure?.code,
                                  neverStarted: never, workStarted: run.workStarted, hasOutput: run.lastOutputAt != nil)
        }
    }

    /// The brake as it is now, kept when it turned. Asked at each look.
    static func turn(_ tx: StoreTransaction, now: Date) throws {
        let kept = try brake(tx)
        let next = RetryBrake.look(kept, try evidence(tx, kept, now: now), now: now)
        if next != kept { try save(tx, next) }
    }

    /// Why an automatic run does not start now; nil takes its place in the brake.
    static func brakeHolds(_ tx: StoreTransaction, _ run: Engine.Run) throws -> String? {
        let kept = try brake(tx)
        let runs = try evidence(tx, kept, now: tx.at)
        let now = RetryBrake.look(kept, runs, now: tx.at)
        switch RetryBrake.start(run.id, now, runs, now: tx.at) {
        case .held: return RetryBrake.line(now) ?? "automatic work is paused"
        case .go(let next):
            if next != kept { try save(tx, next) }
            return nil
        }
    }

    // MARK: how many at once

    static func policy(_ tx: StoreTransaction, _ scope: String) throws -> Concurrency.Policy {
        guard let row = try tx.query("SELECT maximum FROM runCaps WHERE scope = ?", [.text(scope)]).first else { return .absent }
        return .configured(row["maximum"]?.int)
    }

    static func set(_ tx: StoreTransaction, _ scope: String, _ policy: Concurrency.Policy, by: String) throws {
        guard case .configured(let maximum) = policy else { return }
        try tx.query("INSERT INTO runCaps (scope, maximum, by, at) VALUES (?, ?, ?, ?) ON CONFLICT (scope) DO UPDATE SET maximum = excluded.maximum, by = excluded.by, at = excluded.at",
                     [.text(scope), maximum.map { .int(Int64($0)) } ?? .null, .text(by), .text(EngineRowCodec.stamp(tx.at))])
    }

    static func counts(_ tx: StoreTransaction, _ run: Engine.Run, _ record: TaskRecord) throws -> [Concurrency.Count] {
        let live = RunState.live.map { "'\($0.rawValue)'" }.joined(separator: ", ")
        func going(_ condition: String, _ values: [SQLValue]) throws -> Int {
            try tx.query("SELECT count(*) AS n FROM runs WHERE state IN (\(live)) AND id <> ? AND \(condition)", [.text(run.id)] + values).first?["n"]?.int ?? 0
        }
        var out: [Concurrency.Count] = []
        func count(_ scope: String, _ words: String, _ fallback: Int?, _ condition: String, _ values: [SQLValue]) throws {
            let policy = try policy(tx, scope)
            let most = policy == .absent ? fallback : policy.maximum
            if let most { out.append(.init(scope: words, going: try going(condition, values), maximum: most)) }
        }
        try count("machine", "this machine", Concurrency.machineDefault, "1", [])
        try count("account:" + run.account, run.account, nil, "account = ?", [.text(run.account)])
        if let project = run.project {
            try count("project:" + project, project, nil, "project = ?", [.text(project)])
            if let role = run.role { try count("role:\(project)/\(role)", "\(project)/\(role)", nil, "project = ? AND role = ?", [.text(project), .text(role)]) }
        }
        return out
    }

    // MARK: when there is something to look at again

    /// The next moment of a queued run that a limit or the brake holds.
    static func next(_ tx: StoreTransaction, after: Date) throws -> Date? {
        let queued = try tx.all(Engine.Run.self, where: "state = 'queued'", order: "queuedAt LIMIT 50").filter { try isAutomatic(tx, $0) }
        guard !queued.isEmpty else { return nil }
        var out = try Set(queued.map(\.account)).compactMap { try LimitDesk.held(tx, account: $0, model: nil, now: after)?.until }
        let kept = try brake(tx)
        switch kept.state {
        case .closed: break
        case .open: if let at = kept.nextProbeAt { out.append(at) }
        case .halfOpen: if let from = kept.changedAt { out.append(from.addingTimeInterval(Double(RetryBrake.ramp(kept, after) + 1) * RetryBrake.releaseEvery)) }
        }
        return out.filter { $0 > after }.min()
    }
}
