import Foundation
import LampBoardCore

/// A run's slice of each cap over it (D258): room taken from what is left, its share of
/// it, before it spends it. What all slices hold together is never past the cap, so N runs
/// are past a cap of A by less than N lines, at any load: a run stops itself at the line
/// that passes its slice unless it was given another, and only the store gives one.
extension BudgetBook {

    /// The caps that slice: in tokens or dollars, that stop. An account's percent is read.
    func sliced(_ work: BudgetWork) throws -> [BudgetPolicy] {
        try policies(over: work).filter { $0.isActive && $0.hardStop && $0.amount > 0 && $0.metric != .percent }
    }

    enum Grant: Equatable {
        /// What the run may have used of each cap, by its id, in the cap's unit.
        case granted([String: Int])
        case refused(String)
    }

    /// More room for a run under every cap over it, or why there is none.
    /// - Parameter used: what it used of each so far: what is kept for it is at least that.
    /// - Parameter lower: whether what is kept may come down to what was used: only for a count
    ///   taken at a line, exact. One asked ahead from another thread counts what was used a moment
    ///   ago, and the run may have read up to its slice since: what is kept never comes down by it.
    func grant(_ run: Engine.Run, used: [String: Int], lower: Bool = true) throws -> Grant {
        if try owed(run.id) != nil { return .refused("its stop is asked") }
        var out: [String: Int] = [:]
        for policy in try sliced(Self.work(run)) {
            let kept = try kept(run.id, policy.id), seen = try seen(run.id, policy)
            let using = max(seen, used[policy.id] ?? 0)
            let free = try free(policy, own: max(kept, seen))
            // What the others hold and do not use: they are asked to give it back at their next line,
            // where only they know exactly what they used. Nothing is cut from outside a run (D258).
            if free - using <= 0 {
                poke()
            }
            // A cap lowered is obeyed: nothing kept before passes it (X1).
            guard free - using > 0 else {
                if lower { try keep(run.id, policy.id, using) }
                try evaluate([policy])
                return .refused("\(policy.scope.words) has no room left under its cap of \(policy.said(policy.amount))")
            }
            // What it used and its share of what is left: a run that asks often holds no more for it.
            let given = max(lower ? 0 : kept, using + max(1, (free - using) / (try going(policy) + 1)))
            try keep(run.id, policy.id, given)
            out[policy.id] = given
        }
        return .granted(out)
    }

    /// What the cap has left for this run: what it holds is counted as its own.
    private func free(_ policy: BudgetPolicy, own: Int) throws -> Int {
        let observed = try observe(policy)
        return policy.amount - observed.ledger - observed.held + own
    }

    /// The others' slices cut to what they were seen to use; whether anything was given back.
    /// Each looks at its next line (the signal) and asks again with what it used.
    /// The runs that go on look again at their next line, and keep only their share: once a
    /// second at most, or every run would write at every line of the others.
    private func poke() {
        let paths = tx.paths
        guard BudgetSignal.age(paths) >= 1 else { return }
        tx.afterCommit { BudgetSignal.touch(paths) }
    }

    /// The first slice of work admitted with nothing of its own to hold: its share of what
    /// is left, and at least a twentieth of the cap (or what is left): fifty runs are not let
    /// into a hundred tokens with two each.
    func firstSlice(_ policy: BudgetPolicy, run: String) throws -> Int {
        let observed = try observe(policy)
        let free = policy.amount - observed.ledger - observed.held
        // Not a row yet: it is one more than those that go, and never takes more than half.
        return max(1, free / (try going(policy) + 2), min(free, policy.amount / 20))
    }

    /// A run that stopped itself at the end of its slice: the caps over it are looked at,
    /// and its stop is theirs, as if asked: its task waits for a raise, it did not fail.
    func stopped(_ run: Engine.Run, why: String) throws {
        let work = Self.work(run)
        try evaluate(over: work)
        if try owed(run.id) == nil, var block = try recheck(work, admitted: false) ?? hold(work).map({ Block(policy: $0.policy, reason: $0.reason, incident: try openIncident($0.policy)) }) {
            // Its room held by runs still at work: the held-room card, so that its task waits for
            // the room or a raise, and goes on when either comes (D258).
            if block.incident == nil {
                try open(.hard, block.policy, try observe(block.policy))
                block.incident = try openIncident(block.policy)
            }
            try refuse(run, block)
        }
        if try owed(run.id) != nil { try told(run.id) }
    }

    static func work(_ run: Engine.Run) -> BudgetWork { BudgetWork(project: run.project, role: run.role, account: run.account) }

    private func going(_ policy: BudgetPolicy) throws -> Int {
        let (scope, values) = Self.condition(policy.scope, "r")
        let live = RunState.live.map { "'\($0.rawValue)'" }.joined(separator: ", ")
        return try tx.query("SELECT count(*) AS n FROM runs r WHERE r.state IN (\(live)) AND \(scope)", values).first?["n"]?.int ?? 1
    }

    /// What was written of what the run spent, in the cap's unit.
    private func seen(_ run: String, _ policy: BudgetPolicy) throws -> Int {
        let column = policy.metric == .tokens ? "tokens" : policy.metric == .owed ? "owed" : "worth"
        return try tx.query("SELECT \(column) AS n FROM budgetLive WHERE run = ?", [.text(run)]).first?["n"]?.int ?? 0
    }

    func kept(_ run: String, _ policy: String) throws -> Int {
        try tx.query("SELECT amount FROM budgetReservations WHERE run = ? AND policy = ?", [.text(run), .text(policy)]).first?["amount"]?.int ?? 0
    }

    private func keep(_ run: String, _ policy: String, _ amount: Int) throws {
        try tx.query("""
        INSERT INTO budgetReservations (run, policy, amount, at) VALUES (?, ?, ?, ?)
        ON CONFLICT (run, policy) DO UPDATE SET amount = excluded.amount, at = excluded.at
        """, [.text(run), .text(policy), .int(Int64(amount)), .text(at)])
    }
}

/// A file that changes after every write of a cap: a run that goes on looks at its next line.
enum BudgetSignal {
    static func path(_ paths: LampDPaths) -> String { paths.stateDirectory + "/budget-caps.changed" }

    static func touch(_ paths: LampDPaths) {
        try? Data(UUID().uuidString.utf8).write(to: URL(fileURLWithPath: path(paths)), options: .atomic)
    }

    /// Seconds since it was last touched; a long time when it never was.
    static func age(_ paths: LampDPaths) -> TimeInterval {
        var info = stat()
        guard stat(path(paths), &info) == 0 else { return .infinity }
        #if canImport(Darwin)
        let time = info.st_mtimespec
        #else
        let time = info.st_mtim
        #endif
        return Date().timeIntervalSince1970 - (Double(time.tv_sec) + Double(time.tv_nsec) / 1e9)
    }

    /// The file as it stands: another when a cap was written since.
    static func mark(_ paths: LampDPaths) -> String {
        var info = stat()
        guard stat(path(paths), &info) == 0 else { return "none" }
        #if canImport(Darwin)
        let time = info.st_mtimespec
        #else
        let time = info.st_mtim
        #endif
        return "\(info.st_ino):\(time.tv_sec):\(time.tv_nsec)"
    }
}
