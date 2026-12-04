import Foundation
import LampBoardCore

/// The card of an account at its limit (E-L5), and what a retry makes of what a run's end
/// says: a failure that is tried again is no card yet, and one that was tried enough is one.
extension TaskExecutor {

    /// What the Registro is told at a run's end, given what was decided of its retry.
    func retryTold(_ events: [RegistroEvent], run: Engine.Run, record: TaskRecord?, result: TaskResult?, verdict: RetryPlan.Verdict?, scheduled: Bool, now: Date) -> [RegistroEvent] {
        guard let record else { return events }
        var out = events.compactMap { event -> RegistroEvent? in
            guard case .created(var item) = event.change, item.source.via == ItemSource.executor, let key = item.identityKey else { return event }
            if key == LimitCard.prefix + run.account || key.hasPrefix(LimitCard.prefix + run.account + "@") || key == "executor:account:" + run.account, let card = limitCard(item, run: run, result: result, scheduled: scheduled, now: now) {
                return RegistroEvent(at: event.at, .created(card))
            }
            guard key.hasPrefix("executor:failed:") || key.hasPrefix("executor:unclassified:") else { return event }
            // Told when it is over, or works: not while it is tried again (E-T8).
            if scheduled { return nil }
            if case .exhausted(_, let attempts, _)? = verdict, attempts > 0 { item = exhausted(item, attempts: attempts, run: run) }
            // One new run, said so: the card's own step (A-A16).
            if item.step == nil { item.step = AttentionDesk.retryStep(record.id) }
            return RegistroEvent(at: event.at, .created(CardProof(paths: paths).seal(item)))
        }
        // A card of tries that were enough closes at the first that goes well (E-T8).
        let back = out.compactMap { event -> String? in
            if case .probe(let key, true?, _) = event.change, key.hasPrefix("executor:failed:") { return key }
            return nil
        }
        if !back.isEmpty {
            let state = RegistroStore(paths: paths).state()
            out += state.all.filter { $0.isOpen && $0.item.title.hasSuffix(Self.triedMark) && back.contains($0.item.identityKey ?? "") }
                .map { RegistroEvent(at: now, .closed(item: $0.item.id, reason: .recovered, by: "lampd")) }
        }
        // A start that was never, tried enough: nothing else says it.
        let saysIt = out.contains { if case .created(let item) = $0.change { return item.identityKey?.hasPrefix("executor:failed:") == true }; return false }
        if case .exhausted(_, let attempts, _)? = verdict, attempts > 0, result == nil, !saysIt {
            let lost = lostEvent(record, run, why: run.detail ?? "It could not be started", now: now)
            if case .created(let item) = lost.change { out.append(RegistroEvent(at: now, .created(CardProof(paths: paths).seal(exhausted(item, attempts: attempts, run: run))))) }
        }
        return out
    }

    static let triedMark = " by itself)"

    private func exhausted(_ item: RegistroItem, attempts: Int, run: Engine.Run) -> RegistroItem {
        var item = item
        item.title += " (tried \(attempts + 1) times" + Self.triedMark
        item.detail = "Tried again \(attempts) time\(attempts == 1 ? "" : "s") by itself, and no more. Last: " + (item.detail ?? "")
        // The person's answer it carried is not delivered, and they are told so (E-W14).
        let answers = ((try? Store.open(paths).read { tx in
            try tx.all(Engine.Wake.self, where: "run = ? AND reason = ?", [.text(run.id), .text(WakeReason.personAnswered.rawValue)]).compactMap(\.item)
        }) ?? nil) ?? []
        if !answers.isEmpty { item.detail = (item.detail ?? "") + " What you answered to \(answers.joined(separator: ", ")) has not been read yet." }
        return item
    }

    /// One per account and reset; one of a window nobody said the reset of is the run's own.
    private func limitCard(_ item: RegistroItem, run: Engine.Run, result: TaskResult?, scheduled: Bool, now: Date) -> RegistroItem? {
        guard let failure = result?.failure, case .resets(let at, let estimated) = AccountLimit.read(failure, observedAt: now) else { return nil }
        let limit = LimitCard.of(.init(run: run.id, account: run.account, resetsAt: at, estimated: estimated, automatic: scheduled))
        var card = RegistroItem(id: "quota-\(Self.slug(run.account))-\(Int(now.timeIntervalSince1970))", kind: .quotaExhausted,
                                // Other words when nothing goes on by itself: what is shown is told anew by its title.
                                title: "\(item.account) is at its limit: its work \(scheduled ? "goes on at the reset" : "is held")",
                                detail: LimitResume.nextAction(resetsAt: at, estimated: estimated, automatic: scheduled) + ". " + failure.detail,
                                owner: item.owner, account: item.account, author: "lampd", source: item.source, createdAt: item.createdAt, identityKey: limit.grouping == .accountWindow ? Self.quotaCardKey(paths, account: run.account, resetsAt: at, now: now) : limit.episode)
        card.edition = 1
        return card
    }

    /// The cards whose account works again: closed by what happened, never by a guess.
    func closeLimitCards(_ store: Store, now: Date) {
        let any = (try? store.read { try !$0.query("SELECT 1 FROM runs WHERE errorFamily = 'provider_quota' OR errorCode = 'cap' LIMIT 1").isEmpty }) ?? false
        guard any else { return }
        let open = RegistroStore(paths: paths).state().all.filter { $0.isOpen && $0.item.kind == .quotaExhausted && $0.item.source.via == ItemSource.executor
            && ($0.item.identityKey?.hasPrefix(LimitCard.prefix) ?? false) }
        guard !open.isEmpty else { return }
        let back = open.filter { entry in
            guard let key = entry.item.identityKey else { return false }
            return (try? store.read { tx -> Bool in
                let account = try LimitCard.account(of: key) ?? tx.get(Engine.Run.self, String(key.dropFirst((LimitCard.prefix + "run:").count)))?.account
                guard let account else { return false }
                // Work that went well on the account since, and no limit met after it.
                let well = try tx.query("SELECT 1 FROM runs WHERE account = ? AND state = 'succeeded' AND startedAt > ? LIMIT 1",
                                        [.text(account), .text(EngineRowCodec.stamp(entry.openedAt))])
                let limit = try LimitDesk.limit(tx, account: account, model: nil, now: now)
                let holds = limit != nil
                if !well.isEmpty, !holds { return true }
                // Its reset gone by, and nothing held for it: what it said is no longer true (E-L5). A
                // limit that holds with another reset is another card's.
                guard let reset = LimitCard.reset(of: key), reset <= now else { return false }
                if let limit, abs(limit.resetsAt.timeIntervalSince(reset)) <= LimitCard.tolerance { return false }
                return try Self.nothingWaits(tx, account: account)
            }) ?? false
        }
        guard !back.isEmpty else { return }
        try? RegistroStore(paths: paths).append(back.map { RegistroEvent(at: now, .closed(item: $0.item.id, reason: .recovered, by: "lampd")) })
        _ = try? Store.open(paths, now: { now }).write { tx in for entry in back { if let key = entry.item.identityKey { try Self.releaseQuotaCard(tx, key: key) } } }
    }

    /// The quota cards of lampd's whose account holds nothing on quota any more, withdrawn (J2): a task held on
    /// one went on, on another account or at the reset, and its card still said to start it.
    func settleQuotaCards(now: Date) {
        let open = RegistroStore(paths: paths).state().all.filter { $0.isOpen && $0.item.kind == .quotaExhausted && $0.item.source.via == ItemSource.executor }
        guard !open.isEmpty, let store = try? Store.open(paths, now: { now }) else { return }
        let gone = open.filter { entry in
            (try? store.read { tx -> Bool in
                let tasks = try tx.tasks().all
                let account = entry.item.identityKey.flatMap(LimitCard.account(of:))
                // Still holding a task of its account: it stays. A run of it going again at the reset is no hold.
                return !tasks.contains { $0.status == .suspended && TeamAccount.onQuota($0.reason)
                    && (TaskExecutor.accountKey($0.spec) == account || TaskRunner.account($0.spec) == entry.item.account) }
            }) ?? false
        }
        guard !gone.isEmpty else { return }
        try? RegistroStore(paths: paths).append(gone.map { RegistroEvent(at: now, .closed(item: $0.item.id, reason: .recovered, by: "lampd")) })
        _ = try? store.write { tx in for entry in gone { if let key = entry.item.identityKey { try Self.releaseQuotaCard(tx, key: key) } } }
    }

    /// Nothing of an account waits for its limit: no run of it queued or counting down, no wake held by a limit.
    static func nothingWaits(_ tx: StoreTransaction, account: String) throws -> Bool {
        let runs = try tx.query("SELECT 1 FROM runs WHERE account = ? AND state IN ('queued', 'scheduled') LIMIT 1", [.text(account)])
        let wakes = try tx.query("SELECT 1 FROM wakes WHERE state = 'held' AND holdReason = ? LIMIT 1", [.text(WakeAdmission.Hold.quota.rawValue)])
        return runs.isEmpty && wakes.isEmpty
    }

    /// An account that is at its limit, and whose windows, read since, are not: its work is
    /// looked at again now (E-L2). The provider is asked no more than every ten minutes.
    func releaseLimits(_ store: Store, now: Date) {
        let since: SQLValue = .text(EngineRowCodec.stamp(now.addingTimeInterval(-AccountLimit.evidenceLife)))
        let accounts = (try? store.read { tx in
            try tx.query("SELECT DISTINCT account FROM runs WHERE errorFamily = 'provider_quota' AND endedAt > ?", [since]).compactMap { $0["account"]?.text }
        }) ?? []
        for account in accounts {
            guard let found = (try? store.read { tx -> (AccountLimit.Limit, TaskSpec)? in
                guard let limit = try LimitDesk.limit(tx, account: account, model: nil, now: now), let run = try tx.get(Engine.Run.self, limit.run),
                      let spec = try tx.record(run.execution)?.spec else { return nil }
                return (limit, spec)
            }) ?? nil, now.timeIntervalSince(found.0.observedAt) > ExecutorWindows.fresh, Self.asked.allows(paths.stateDirectory + account, now: now),
                  case .read(let session, let week) = windows(found.1) else { continue }
            let read = [session, week].compactMap { $0 }
            guard !read.isEmpty, read.allSatisfy({ $0.percent < settings.parkAtPercent }) else { continue }
            let why = "its windows are at \(read.map { "\($0.percent)%" }.joined(separator: " and "))"
            _ = try? Store.open(paths, now: { now }).write { try LimitDesk.release($0, account: account, why: why, by: "windows") }
        }
    }

    static let asked = Asked()
    /// When the provider was last asked of an account, as this process remembers it.
    final class Asked: @unchecked Sendable {
        private let lock = NSLock()
        private var last: [String: Date] = [:]
        func allows(_ key: String, now: Date) -> Bool {
            lock.withLock {
                if let at = last[key], abs(now.timeIntervalSince(at)) < ExecutorWindows.fresh { return false }
                last[key] = now
                return true
            }
        }
    }
}
