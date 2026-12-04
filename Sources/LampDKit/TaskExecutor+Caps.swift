import Foundation
import LampBoardCore

/// What a cap counts, and the item a hold writes.
extension TaskExecutor {

    /// The automatic runs of an account that have spent something.
    static func automaticSpend(_ snapshot: TaskLedger.Snapshot, account: String) -> [ExecutorCaps.Spend] {
        snapshot.runs.flatMap { task, runs -> [ExecutorCaps.Spend] in
            guard snapshot.tasks[task]?.origin == .auto else { return [] }
            return runs.filter { $0.account == account }.compactMap(\.spend)
        }
    }

    /// The one item a hold writes, written.
    @discardableResult
    func writePark(_ park: ExecutorCaps.Park, record: TaskRecord, now: Date) throws -> String {
        let item = parkItem(park, record: record, now: now)
        let store = RegistroStore(paths: paths)
        try store.append([RegistroEvent(at: now, .created(item))])
        return RegistroCommand.storedId([RegistroEvent(at: now, .created(item))], echo: item.id, in: store.state())
    }

    /// The one item a hold writes: per account for a quota, per task for its own cap.
    func parkItem(_ park: ExecutorCaps.Park, record: TaskRecord, now: Date) -> RegistroItem {
        let project = Self.project(record)
        let account = TaskRunner.account(record.spec)
        let teams = TeamsConfig.load(paths.teamsFile)
        let item: RegistroItem
        switch park.kind {
        case .quotaExhausted:
            // The person's words (J2): when it goes on, and the other way, an account; no ids, no commands.
            let back = park.resumesAt.map { "It goes on by itself when the account resets, at \(ISO8601DateFormatter().string(from: $0)). Or pick another account for \(project), and it goes on now." }
                ?? "Nobody said when the account resets. Pick another account for \(project), and it goes on now."
            item = RegistroItem(
                id: "quota-\(Self.slug(Self.accountKey(record.spec)))-\(Int(now.timeIntervalSince1970))", kind: .quotaExhausted,
                title: "Tasks on \(account) are held: \(park.reason)", detail: back,
                owner: ItemOwner(project: project, role: record.team?.role), account: account, author: "lampd",
                source: ItemSource(text: park.reason, via: ItemSource.executor), createdAt: now,
                identityKey: Self.quotaCardKey(paths, account: Self.accountKey(record.spec), resetsAt: park.resumesAt, now: now))
        case .blocked:
            // To the director in an Org chart team; a director's own task, or a
            // task in no team, reaches the person.
            let director = record.team.flatMap { teams.projects[$0.project]?.director }
            let toPerson = record.team == nil || record.team?.role == director
            item = RegistroItem(
                id: "cap-\(record.id)-\(Int(now.timeIntervalSince1970))", kind: .blocked,
                title: "Task \(record.id) is suspended: past its cap", detail: "\(park.reason). lampd task resume --id \(record.id) to go on.",
                owner: ItemOwner(project: project, role: record.team?.role), account: account,
                author: record.team?.role ?? "lampd", source: ItemSource(text: park.reason, via: ItemSource.executor), createdAt: now,
                identityKey: "\(project):task-cap:\(record.id)", waiting: .budget, gesture: toPerson)
        }
        return item
    }

    static func slug(_ text: String) -> String {
        String(text.map { $0.isLetter || $0.isNumber ? $0 : "-" })
    }

    // MARK: the caps of the person (lane 4)

    /// Whether the person has set any cap at all.
    func hasCaps(_ store: Store) -> Bool { (try? store.read { try !$0.query("SELECT 1 FROM budgetPolicies LIMIT 1").isEmpty }) == true }

    var budgetWindows: BudgetBook.Windows { BudgetWindows.cached(paths) }

    static func work(_ record: TaskRecord) -> BudgetWork {
        BudgetWork(project: record.team?.project, role: record.team?.role, account: accountKey(record.spec))
    }

    /// Whether a cap refuses this run; what is held for it is held in the same transaction.
    func budget(_ record: TaskRecord, run n: Int, tx: StoreTransaction) throws -> BudgetBook.Block? {
        try BudgetBook(tx, windows: budgetWindows).admit(Self.work(record), run: Engine.Run.id(record.id, n), budget: record.spec.tokenBudget)
    }

    /// A task a cap does not let start: suspended, kept to go on after a raise. Of
    /// a role's own wakes only the last is: a newer one reads what the older would have.
    func park(_ record: inout TaskRecord, _ block: BudgetBook.Block, tx: StoreTransaction) throws {
        let book = BudgetBook(tx, windows: budgetWindows)
        record.status = .suspended
        record.reason = BudgetBook.words(block.policy)
        try tx.put(record)
        if record.origin == .auto, let team = record.team {
            for var older in try tx.tasks().all where older.team == team && older.origin == .auto && older.id != record.id && older.status == .suspended {
                guard try book.supersede(older.id) else { continue }
                older.status = .done
                older.reason = "carried by the wake \(record.id)"
                older.at = record.at
                try tx.put(older)
            }
        }
        try book.park(record.id, block)
    }

    func budgetItem(_ block: BudgetBook.Block) -> String {
        guard let id = block.incident, let incident = try? Store.open(paths).read({ try BudgetBook($0).incident(id) }) else { return "?" }
        return incident.item ?? id
    }

    /// Why a role is not to be woken now, in a receipt's words: `budget.blocked role:shop/ceo`.
    /// For lane 2's admission of a wake; nothing is held and nothing is written.
    public func budgetBlocks(project: String, role: String, account: String) -> String? {
        Self.budgetBlocks(paths, project: project, role: role, account: account)
    }

    static func budgetBlocks(_ paths: LampDPaths, project: String, role: String, account: String) -> String? {
        (try? Store.open(paths).read { tx in
            try BudgetBook(tx, windows: BudgetWindows.cached(paths)).hold(BudgetWork(project: project, role: role, account: account))
        })?.map { "budget.blocked \($0.policy.scope.id)" }
    }

    /// The run's process, watched for its caps: also with none yet, so that one set
    /// while it goes sees what it has spent and stops it.
    func watched(_ process: TaskProcess, run: String) -> TaskProcess {
        BudgetedProcess(process, paths: paths, run: run, windows: budgetWindows)
    }

    /// The cap that stopped a run, and its words: its task waits, it did not fail.
    func stoppedByBudget(_ run: String) -> String? {
        (try? Store.open(paths).read { try BudgetBook($0).ended(by: run) })?.reason
    }

    /// After the run's end is written: what it cost, and what its cap says of it.
    func settleCosts(run: String) {
        guard let store = try? Store.open(paths) else { return }
        _ = try? RunCosts(paths: paths).settle(run: run, store: store)
        _ = try? store.write { try BudgetBook($0, windows: budgetWindows).settleStops() }
        _ = try? store.flush()
    }
}

extension StoreTransaction {
    /// Something of a cap is held for this run already.
    func isHeldFor(_ run: String) throws -> Bool { try !query("SELECT 1 FROM budgetReservations WHERE run = ? LIMIT 1", [.text(run)]).isEmpty }
}

extension TaskExecutor {
    /// The keys of the quota cards that are open: one limit is one card, whoever reads it first (D369).
    static func openQuotaCards(_ paths: LampDPaths) -> [String] {
        RegistroStore(paths: paths).state().all.compactMap { $0.isOpen && $0.item.kind == .quotaExhausted ? $0.item.identityKey : nil }
            .filter { $0.hasPrefix(LimitCard.prefix) }
    }
}
