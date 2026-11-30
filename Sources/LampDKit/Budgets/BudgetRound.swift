import Foundation
import LampBoardCore

/// Stops a unit. Injected, so that a test never reaches systemd.
public protocol UnitStopper {
    func stop(unit: String) throws
}

/// `systemctl --user stop`: SIGTERM to the unit, and its exec writes the end.
public struct SystemctlStopper: UnitStopper {
    public var tool: String
    public init(tool: String) { self.tool = tool }

    public static func locate(environment: [String: String]) -> String? {
        if let named = environment["LAMPD_SYSTEMCTL"], !named.isEmpty { return named }
        let dirs = (environment["PATH"] ?? "").split(separator: ":").map(String.init) + ["/usr/bin", "/bin"]
        return dirs.map { $0 + "/systemctl" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public func stop(unit: String) throws {
        let result = try Command.run(tool, ["--user", "stop", "--no-block", "\(unit).service"], deadline: 10)
        guard result.succeeded else { throw LampDError.io("systemctl exited \(result.status)") }
    }
}

/// What the caps need done in a round: the person's answers, the windows that
/// ended, the stops still owed, the work that goes on after a raise. Each step
/// is its own transaction and finds what a killed one left.
public struct BudgetRound {
    public let paths: LampDPaths
    public var windows: BudgetBook.Windows
    public var stopper: UnitStopper?
    /// Nil with the executor off: nothing is let go on, and nothing is lost.
    public var executor: TaskExecutor?
    public var clock: () -> Date

    /// A run's own exec stops it at its next line; past this its unit is stopped.
    public static let grace: TimeInterval = 20
    public static let perRound = 16

    public init(paths: LampDPaths, executor: TaskExecutor?, stopper: UnitStopper? = nil, windows: BudgetBook.Windows? = nil, clock: @escaping () -> Date = Date.init) {
        self.paths = paths
        self.executor = executor
        self.stopper = stopper
        self.clock = clock
        self.windows = windows ?? BudgetWindows.cached(paths)
    }

    /// The round's: with the executor on it stops and lets go on; off, it only looks.
    public static func live(paths: LampDPaths, waker: TeamWaker?, environment: [String: String] = ProcessInfo.processInfo.environment) -> BudgetRound {
        let config = LampDConfig.load(paths.configFile).config
        let executor = config.executor ? (waker ?? TeamWaker.live(paths: paths, config: config, environment: environment))?.executor : nil
        let stopper = config.executor ? SystemctlStopper.locate(environment: environment).map(SystemctlStopper.init) : nil
        return BudgetRound(paths: paths, executor: executor, stopper: stopper)
    }

    public struct Report: Equatable, Sendable {
        public var resumed: [String] = []
        public var stopped: [String] = []
        public var answered: [String] = []
        public var problems: [String] = []
        public init() {}
    }

    @discardableResult
    public func run() -> Report {
        var report = Report()
        guard Store.exists(paths) else { return report }
        do {
            let store = try Store.open(paths, now: clock)
            guard try !store.read({ try $0.query("SELECT 1 FROM budgetPolicies LIMIT 1") }).isEmpty else { return report }
            try answers(store, &report)
            try Self.evaluate(store, windows: windows, clock: clock)
            try store.write { try BudgetBook($0, windows: windows).settleStops() }
            try deliver(store, &report)
            try goOn(store, &report)
            try store.flush()
        } catch { report.problems.append("\(error)") }
        return report
    }

    struct Straddled: Error {}

    /// A look that began in one window and ended in the next is thrown away and
    /// done again: nothing of it is written.
    public static func evaluate(_ store: Store, windows: @escaping BudgetBook.Windows, clock: () -> Date, tries: Int = 3) throws {
        for attempt in 1...max(1, tries) {
            do {
                try store.write { tx in
                    let book = BudgetBook(tx, windows: windows)
                    try book.evaluateAll()
                    let after = clock()
                    for policy in try book.policies() where policy.window == .week || policy.window == .month {
                        if policy.window.span(at: tx.at, zone: policy.timeZone).end <= after { throw Straddled() }
                    }
                }
                return
            } catch is Straddled where attempt < tries { continue }
        }
    }

    // MARK: the person's answers

    private func answers(_ store: Store, _ report: inout Report) throws {
        // What was committed and not yet told: a card on its way is not a card that is gone.
        do { try store.flush() } catch {
            report.problems.append("the cards could not be told: \(error)")
            return
        }
        let state = RegistroStore(paths: paths).state()
        for (incident, card) in try store.read({ try BudgetBook($0).asking() }) {
            guard let id = incident.item else { continue }
            let entry = state[id]
            // Still before the person, as it was written.
            if let entry, entry.isOpen, BudgetItems.isWhole(entry, card: card) { continue }
            let answer = entry.flatMap { $0.closed?.reason == .answered ? BudgetItems.answer($0, card: card) : nil }
            do {
                try store.write { tx in
                    let book = BudgetBook(tx, windows: windows)
                    switch answer {
                    case .keep: try book.keep(incident, by: "person")
                    case .raise(let amount): try book.raise(incident, to: amount, by: "person")
                    // Put away, answered in words, rewritten, gone: what holds still asks.
                    case nil: try book.askAgain(incident, why: entry == nil ? "its card is gone" : "its card was closed with no answer of its own")
                    }
                }
                if answer != nil { report.answered.append(incident.id) }
            } catch let refusal as BudgetBook.Refusal {
                // More was spent since it was asked: asked again, with what it takes now.
                try store.write { try BudgetBook($0, windows: windows).askAgain(incident, why: refusal.description) }
                report.problems.append("\(incident.id): \(refusal)")
            }
        }
    }

    // MARK: stopping

    // theirs: server/src/services/budgets.ts#deliverBudgetEnforcement at dadbc495
    private func deliver(_ store: Store, _ report: inout Report) throws {
        guard let stopper else { return }
        let due = EngineRowCodec.stamp(clock().addingTimeInterval(-Self.grace))
        // The one tried longest ago first: one that cannot be stopped does not keep the others waiting.
        let rows = try store.read { tx in
            try BudgetBook(tx).stops("state IN ('asked', 'delivered') AND run IS NOT NULL AND updatedAt <= ? ORDER BY triedAt IS NOT NULL, triedAt, createdAt, id LIMIT \(Self.perRound)", [.text(due)])
        }
        for row in rows {
            guard let id = row.run else { continue }
            let unit = try store.write { tx -> String? in
                let book = BudgetBook(tx, windows: windows)
                guard let run = try tx.get(Engine.Run.self, id), !run.state.isEnded, try book.owed(id) != nil else { return nil }
                return run.unit
            }
            guard let unit else { continue }
            var wrong: String?
            do { try stopper.stop(unit: unit) } catch { wrong = "\(error)" }
            let said = wrong
            try store.write { tx in
                let book = BudgetBook(tx, windows: windows)
                try book.tried(row.id, error: said)
                // Told, not stopped: it is stopped when its run says it ended.
                if said == nil { try book.told(id) }
            }
            if let said { report.problems.append("\(id) could not be stopped: \(said)") } else { report.stopped.append(id) }
        }
    }

    // MARK: going on

    private func goOn(_ store: Store, _ report: inout Report) throws {
        guard let executor else { return }
        let switches = RegistroSwitches(paths: paths)
        let holds: (String?, String?) -> [Engine.RoleHold] = { project, _ in
            (switches.stopped ? [.stop] : []) + (project.map { switches.projectStopped($0) } == true ? [.projectStop] : [])
        }
        for row in try store.read({ try BudgetBook($0).pendingClaims(limit: Int.max) }) {
            let next = try store.write { tx -> BudgetStop.Next? in
                try BudgetBook(tx, windows: windows).take(row, holds: holds)
            }
            guard next == .resume else { continue }
            let outcome = executor.resume(id: row.execution, now: clock(), onlyIf: .suspended, byPerson: false)
            try store.write { tx in
                let book = BudgetBook(tx, windows: windows)
                switch outcome {
                case .launched(let run, _), .queued(let run, _): try book.filed(row.id, run: run)
                // It may have started: never again by itself.
                case .launchTimedOut: try book.abandoned(row.id, "its start timed out")
                case .parked(_, let why): try book.put(off: row, why: why)
                // Proof that nothing ran: a bus that does not answer is not the work's fault.
                case .launchFailed(let why): _ = try book.startFailed(row, why: why)
                // What it was refused for is looked at again: if it is for good, the facts say so.
                case .refused(let why): try book.put(off: row, why: why)
                }
            }
            switch outcome {
            case .launched, .queued: report.resumed.append(row.execution)
            default: break
            }
        }
    }
}

extension BudgetBook {
    /// The open stops that ask, each with the card it asks by.
    func asking() throws -> [(BudgetIncident, String?)] {
        try tx.query("SELECT * FROM budgetIncidents WHERE state = 'open' AND threshold = 'hard' ORDER BY createdAt, rowid").compactMap { row in
            Self.incident(row).map { ($0, row["card"]?.text) }
        }
    }

    /// Its card was answered and the answer could not be, or it is there no more:
    /// the same incident asks anew, by another card; the one before is closed.
    func askAgain(_ incident: BudgetIncident, why: String) throws {
        guard let policy = try policy(incident.policy) else { return }
        let observed = try observe(policy)
        let id = "budget-\(UUID().uuidString.lowercased())"
        guard let item = BudgetItems.item(id: id, threshold: .hard, policy: policy, observed: observed, at: tx.at) else { return }
        if let old = incident.item { try tx.post(RegistroEvent(at: tx.at, .closed(item: old, reason: .superseded, by: "lampd"))) }
        try tx.query("UPDATE budgetIncidents SET item = ?, card = ?, observed = ? WHERE id = ? AND state = 'open'",
                     [.text(id), .text(try BudgetItems.card(item)), .int(Int64(observed.total)), .text(incident.id)])
        try tx.post(RegistroEvent(at: tx.at, .created(item)))
        try log("asked_again", policy, by: "lampd", ["incident": incident.id, "why": why])
    }
}
