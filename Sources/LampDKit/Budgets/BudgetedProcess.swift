import Foundation
import LampBoardCore

/// A run's process, watched for the caps over it: looked at before it starts,
/// what it spends written while it spends it, stopped at the line after its cap
/// is reached or a stop is asked for. Around any process; knows nothing of it.
final class BudgetedProcess: TaskProcess {
    let inner: TaskProcess
    let paths: LampDPaths
    let run: String
    let windows: BudgetBook.Windows
    let now: () -> Date
    /// Between two writes of what it spends, unless the cap is nearer than that.
    let every: TimeInterval

    private let lock = NSLock()
    private var attempt = 0
    private var seq = 0
    private var meter = LiveMeter()
    private var writtenAt: Date?
    private var written = 0
    private var room = Int.max
    private var stopping = false
    /// Kept open while the run goes: a look is a transaction, not an opening.
    private var kept: Store?
    private func store() throws -> Store {
        if let kept { return kept }
        let opened = try Store.open(paths)
        kept = opened
        return opened
    }

    init(_ inner: TaskProcess, paths: LampDPaths, run: String, windows: @escaping BudgetBook.Windows, every: TimeInterval = 0.5, now: @escaping () -> Date = Date.init) {
        self.inner = inner; self.paths = paths; self.run = run; self.windows = windows; self.every = every; self.now = now
    }

    func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
        attempt += 1
        meter = LiveMeter()
        if refused() { return TaskProcessOutput(status: 1, stdout: "", stderr: "a cap was reached before it started", stopped: true) }
        return try inner.run(invocation, deadline: deadline) { [self] text in
            let over = line(text)
            return spent(text) || over
        }
    }

    /// The last look before the process: admitted, and its cap reached meanwhile.
    private func refused() -> Bool {
        (try? store().write { tx -> Bool in
            guard let row = try tx.get(Engine.Run.self, run) else { return false }
            let book = BudgetBook(tx, windows: windows)
            guard let block = try book.recheck(BudgetWork(project: row.project, role: row.role, account: row.account)) else { return false }
            try book.refuse(row, block)
            return true
        }) ?? false
    }

    private func spent(_ text: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if stopping { return true }
        let grew = meter.feed(text)
        let at = now()
        let due = writtenAt.map { at.timeIntervalSince($0) >= every } ?? true
        // Near the cap every line is looked at: one that passes it is the last.
        guard due || (grew && meter.tokens.total - written >= room) else { return false }
        writtenAt = at
        seq += 1
        let receipt = meter.receipt, attempt = "\(self.attempt)", seq = self.seq, total = meter.tokens.total
        guard let look = try? look(receipt, attempt: attempt, seq: grew || written != total ? seq : nil) else { return false }
        written = total
        room = look.room
        stopping = look.stop
        return stopping
    }

    private func look(_ receipt: CostReceipt, attempt: String, seq: Int?) throws -> (stop: Bool, room: Int) {
        let store = try store()
        let out = try store.write { tx -> (Bool, Int) in
            guard let row = try tx.get(Engine.Run.self, run) else { return (false, Int.max) }
            let book = BudgetBook(tx, windows: windows)
            var said = receipt
            said.billing = try CostAccounts.billing(tx, account: row.account) ?? .unknown
            if let seq { try book.saw(run, said, attempt: attempt, seq: seq) }
            if try book.owed(run) != nil {
                try book.told(run)
                return (true, 0)
            }
            return (false, try book.room(BudgetWork(project: row.project, role: row.role, account: row.account)))
        }
        _ = try? store.flush()
        return out
    }
}

extension BudgetBook {
    /// How many tokens a run may spend before it is looked at again: its part of
    /// what is left under the nearest cap, with the others that go on under it.
    func room(_ work: BudgetWork) throws -> Int {
        let starting = RunState.live.map { "'\($0.rawValue)'" }.joined(separator: ", ")
        return try policies(over: work).filter { $0.isActive && $0.hardStop && $0.amount > 0 && $0.metric == .tokens }.map { policy in
            let (scope, values) = Self.condition(policy.scope, "r")
            let going = try tx.query("SELECT count(*) AS n FROM runs r WHERE r.state IN (\(starting)) AND \(scope)", values).first?["n"]?.int ?? 1
            return max(1, try (policy.amount - observe(policy).total) / max(1, going + 1))
        }.min() ?? Int.max
    }
}

/// A stream's tokens so far, a message once at its largest, by model.
struct LiveMeter {
    private var messages: [String: (model: String, tokens: TaskTokens)] = [:]
    private var anonymous = 0
    private(set) var tokens = TaskTokens()

    /// - Returns: whether it counts more than before.
    mutating func feed(_ line: String) -> Bool {
        guard line.contains("\"usage\""), line.contains("\"assistant\""),
              let record = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any], record["type"] as? String == "assistant",
              let message = record["message"] as? [String: Any], let usage = message["usage"] as? [String: Any], message["model"] as? String != "<synthetic>" else { return false }
        func n(_ key: String) -> Int { max(0, (usage[key] as? NSNumber)?.intValue ?? 0) }
        let id = (message["id"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? { anonymous += 1; return "anonymous:\(anonymous)" }()
        let before = messages[id]?.tokens ?? TaskTokens()
        let after = TaskTokens(input: max(before.input, n("input_tokens")), cacheWrite: max(before.cacheWrite, n("cache_creation_input_tokens")),
                               cacheRead: max(before.cacheRead, n("cache_read_input_tokens")), output: max(before.output, n("output_tokens")))
        messages[id] = (message["model"] as? String ?? CostReceipt.unknown, after)
        tokens.input += after.input - before.input; tokens.cacheWrite += after.cacheWrite - before.cacheWrite
        tokens.cacheRead += after.cacheRead - before.cacheRead; tokens.output += after.output - before.output
        tokens.calls = messages.count
        return after != before
    }

    var receipt: CostReceipt {
        let models = Set(messages.values.map(\.model))
        return CostReceipt(complete: false, provider: "anthropic", biller: "anthropic", model: models.count == 1 ? models.first ?? CostReceipt.unknown : CostReceipt.mixed, tokens: tokens)
    }
}
