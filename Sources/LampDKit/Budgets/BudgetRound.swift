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
        let state = RegistroStore(paths: paths).state()
        let open = try store.read { try BudgetBook($0).incidents(open: true) }.filter { $0.threshold == .hard && $0.item != nil }
        for incident in open {
            guard let id = incident.item, let entry = state[id], entry.closed?.reason == .answered, let answer = entry.answer else { continue }
            do {
                try store.write { tx in
                    let book = BudgetBook(tx, windows: windows)
                    if answer == BudgetItems.keep {
                        try book.keep(incident, by: "person")
                    } else if answer.hasPrefix(BudgetItems.raisePrefix), let amount = Int(answer.dropFirst(BudgetItems.raisePrefix.count)) {
                        try book.raise(incident, to: amount, by: "person")
                    }
                }
                report.answered.append(incident.id)
            } catch let refusal as BudgetBook.Refusal {
                // More was spent since it was asked: asked again, with what it takes now.
                try store.write { try BudgetBook($0, windows: windows).askAgain(incident, why: refusal.description) }
                report.problems.append("\(incident.id): \(refusal)")
            }
        }
    }

    // MARK: stopping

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
        for row in try store.read({ try BudgetBook($0).pendingClaims() }) {
            let next = try store.write { tx -> BudgetStop.Next? in
                let book = BudgetBook(tx, windows: windows)
                // Another round may have taken it since it was read.
                guard try book.pendingClaims().contains(where: { $0.id == row.id }) else { return nil }
                return try book.take(row, holds: holds)
            }
            guard next == .resume else { continue }
            let outcome = executor.resume(id: row.execution, now: clock(), onlyIf: .suspended)
            try store.write { tx in
                let book = BudgetBook(tx, windows: windows)
                switch outcome {
                case .launched(let run, _), .queued(let run, _): try book.filed(row.id, run: run)
                // It may have started: never again by itself.
                case .launchTimedOut: try book.abandoned(row.id, "its start timed out")
                case .parked(_, let why): try book.released(row.id, why)
                case .launchFailed(let why): try book.abandoned(row.id, "its start failed: \(why)")
                case .refused(let why): try book.abandoned(row.id, why)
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
    /// Its item was answered and the answer could not be: the same incident asks anew.
    func askAgain(_ incident: BudgetIncident, why: String) throws {
        guard let policy = try policy(incident.policy) else { return }
        let observed = try observe(policy)
        let id = "budget-\(UUID().uuidString.lowercased())"
        guard let item = BudgetItems.item(id: id, threshold: .hard, policy: policy, observed: observed, at: tx.at) else { return }
        try tx.query("UPDATE budgetIncidents SET item = ?, observed = ? WHERE id = ? AND state = 'open'", [.text(id), .int(Int64(observed.total)), .text(incident.id)])
        try tx.post(RegistroEvent(at: tx.at, .created(item)))
        try log("raise_refused", policy, by: "lampd", ["incident": incident.id, "why": why])
    }
}
