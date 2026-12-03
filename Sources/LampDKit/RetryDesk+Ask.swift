import Foundation
import LampBoardCore

/// A run tried again at somebody's word: the receipt and its run are one write, under the
/// lock every start takes, so that two taps are one run (E-T14, E-T15, E-T16).
extension TaskExecutor {

    public struct RetryRequest: Sendable {
        public var execution: String
        /// The run that was seen: the last there is, when nobody said.
        public var observed: String?
        public var key: String?
        /// The unit's execution an agent asks from; nil for the person.
        public var from: String?
        public var isAgent: Bool
        public init(execution: String, observed: String? = nil, key: String? = nil, from: String? = nil, isAgent: Bool = false) {
            self.execution = execution; self.observed = observed; self.key = key; self.from = from; self.isAgent = isAgent
        }
    }

    /// What a request came to: the run, and whether this call started it.
    public enum Retried: Equatable, Sendable {
        case started(run: String, Outcome)
        case already(run: String)
        case refused(String)

        public var line: String {
            switch self {
            case .started(let run, let outcome): return "\(run): \(outcome.line)"
            case .already(let run): return "\(run) answers it already"
            case .refused(let why): return why
            }
        }
        public var exitCode: Int32 {
            switch self {
            case .started(_, let outcome): return outcome.exitCode
            case .already: return 0
            case .refused: return 1
            }
        }
    }

    public func retry(_ request: RetryRequest, now: Date) -> Retried {
        // Dropped on the person's word: nobody tries it again (D346, «Drop it»).
        if ((try? Store.open(paths).read { try $0.record(request.execution) }) ?? nil)?.status == .dropped { return .refused(Self.droppedWords(request.execution)) }
        var decided: (observed: String, actor: String, answer: RetryAsk.Answer)?
        do {
            // Its retry that counts down: let go in the same write as its receipt.
            let made = try ledger.transact(now: now) { tx -> String? in
                let found = try ask(tx, request)
                decided = found
                guard case .now(let run) = found.answer else { return nil }
                guard try tx.move(Engine.Run.self, run, seen: .scheduled, event: .due, by: request.isAgent ? "agent" : "person", change: { $0.queuedAt = tx.at }).won != nil else {
                    throw RetryAsk.Refusal.stillGoing(run)
                }
                try receipt(tx, request, observed: found.observed, actor: found.actor, run: run)
                return run
            }
            if let made { return .started(run: made, dispatch(made, now: now)) }
        } catch let refusal as RetryAsk.Refusal {
            return refusedRetry(request, refusal, now: now)
        } catch { return .refused("\(error)") }
        guard let decided else { return .refused("no task \(request.execution)") }
        if case .already(let run) = decided.answer { return .already(run: run) }
        return behind(request, now: now)
    }

    static func droppedWords(_ id: String) -> String { "\(id) was dropped by the person" }

    /// A run behind the one they saw, with its receipt, decided again in the write that makes it.
    private func behind(_ request: RetryRequest, now: Date) -> Retried {
        guard let known = (try? Store.open(paths).read { try $0.record(request.execution) }) ?? nil else { return .refused("no task \(request.execution)") }
        var record = known
        record.status = .ready
        record.reason = nil
        record.rotatedFrom = nil
        record.at = now
        let scope = WakeDesk.Scope.of(record)
        var made: String?
        var refusal: RetryAsk.Refusal?
        var other: String?
        let outcome = launch(record, now: now, attaching: { tx, run in
            let found: (observed: String, actor: String, answer: RetryAsk.Answer)
            do { found = try ask(tx, request, besides: run.id) } catch let no as RetryAsk.Refusal { refusal = no; throw no }
            guard case .make = found.answer else {
                if case .already(let run) = found.answer { other = run }
                throw RetryAsk.Refusal.newerWork(found.observed)
            }
            try tx.query("UPDATE runs SET predecessor = ? WHERE id = ?", [.text(found.observed), .text(run.id)])
            for wake in try WakeDesk.wakes(tx, scope, WakeDesk.waiting) where !request.isAgent || WakeDesk.hold(wake) != .stoppedByPerson {
                // Another piece of work's waits for a run of its own.
                guard try WakeDesk.rides(tx, wake, with: known.item) else { continue }
                try WakeDesk.attach(tx, wake, to: run.id)
            }
            let wake = WakeDesk.make(scope, request.isAgent ? .retryFailedRun : .taskRetry, source: .onDemand, by: request.isAgent ? .role : .person, found.actor,
                                     key: WakeKey.retry(of: found.observed, attempt: 0), at: tx.at)
            try tx.insert(wake)
            try WakeDesk.attach(tx, wake, to: run.id)
            try receipt(tx, request, observed: found.observed, actor: found.actor, run: run.id)
            made = run.id
        }) { found in found?.status == .dropped ? Self.droppedWords(request.execution) : nil }
        if let other { return .already(run: other) }
        if let refusal { return refusedRetry(request, refusal, now: now) }
        if let made { return .started(run: made, outcome) }
        // Two at once: whoever was first has the run.
        if let first = try? Store.open(paths).read({ tx in try ask(tx, request) }), case .already(let run) = first.answer { return .already(run: run) }
        return .refused(outcome.line)
    }

    /// The request against what stands now.
    private func ask(_ tx: StoreTransaction, _ request: RetryRequest, besides: String? = nil) throws -> (observed: String, actor: String, answer: RetryAsk.Answer) {
        guard let record = try tx.record(request.execution) else { throw RetryAsk.Refusal.noSuchRun }
        let runs = try tx.all(Engine.Run.self, where: "execution = ?", [.text(request.execution)], order: "n").filter { $0.id != besides }
        guard let last = runs.last else { throw RetryAsk.Refusal.noSuchRun }
        let asking = try request.from.flatMap { try tx.record($0) }?.team
        let role = request.isAgent ? asking.flatMap { $0.project == Self.project(record) ? $0.role : nil } ?? "-" : nil
        let actor = role.map { "role:\(Self.project(record))/\($0)" } ?? "person"
        var facts = RetryAsk.Facts(runs: runs.map { .init($0.id, $0.state) })
        facts.granted = try tx.query("SELECT role FROM retryGrants WHERE project = ?", [.text(Self.project(record))]).first?["role"]?.text
        facts.sameKey = try request.key.flatMap { try receipts(tx, "key = ?", [.text($0)]).first }
        // Nobody said which they saw: the failed one whose retry counts down, or the last.
        let observed = request.observed ?? facts.sameKey?.observed ?? runs.last { $0.state != .cancelled || $0.startedAt != nil || $0.id == last.id }?.id ?? last.id
        facts.answered = try receipts(tx, "observed = ?", [.text(observed)]).first
        facts.agentsToday = try receipts(tx, "execution = ? AND actorKind = 'agent' AND at > ?",
                                         [.text(request.execution), .text(EngineRowCodec.stamp(tx.at.addingTimeInterval(-86_400)))]).count
        return (observed, actor, try RetryAsk.decide(execution: request.execution, observed: observed, actor: actor, agent: role, facts).get())
    }

    private func receipts(_ tx: StoreTransaction, _ condition: String, _ values: [SQLValue]) throws -> [RetryAsk.Receipt] {
        try tx.query("SELECT key, execution, observed, actor, run, at FROM retryReceipts WHERE \(condition) ORDER BY at", values).compactMap { row in
            guard let key = row["key"]?.text, let execution = row["execution"]?.text, let observed = row["observed"]?.text, let actor = row["actor"]?.text,
                  let run = row["run"]?.text, let at = row["at"]?.text.flatMap(EngineRowCodec.date) else { return nil }
            return .init(key: key, execution: execution, observed: observed, actor: actor, run: run, at: at)
        }
    }

    private func receipt(_ tx: StoreTransaction, _ request: RetryRequest, observed: String, actor: String, run: String) throws {
        try tx.query("INSERT INTO retryReceipts (key, execution, observed, actorKind, actor, run, at) VALUES (?, ?, ?, ?, ?, ?, ?)",
                     [.text(request.key ?? "retry:" + observed), .text(request.execution), .text(observed), .text(request.isAgent ? "agent" : "person"),
                      .text(actor), .text(run), .text(EngineRowCodec.stamp(tx.at))])
    }

    /// The fourth of an agent's in a day is asked of the person (E-T16).
    private func refusedRetry(_ request: RetryRequest, _ refusal: RetryAsk.Refusal, now: Date) -> Retried {
        if refusal == .tooMany, let record = (try? Store.open(paths).read { try $0.record(request.execution) }) ?? nil {
            try? RegistroStore(paths: paths).append([RegistroEvent(at: now, .created(RegistroItem(
                id: "retry-\(record.id)-\(Int(now.timeIntervalSince1970))", kind: .problem, title: "\(record.id) was tried again \(RetryAsk.agentsPerDay) times today by its agents",
                detail: "It still fails. lampd task retry --id \(record.id) to try it yourself.", owner: ItemOwner(project: Self.project(record), role: record.team?.role),
                account: TaskRunner.account(record.spec), author: "lampd", source: ItemSource(text: refusal.words, via: ItemSource.executor), createdAt: now,
                identityKey: TaskExecutor.failedKey(record))))])
        }
        return .refused(refusal.words)
    }
}
