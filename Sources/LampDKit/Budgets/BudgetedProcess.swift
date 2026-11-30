import Foundation
import LampBoardCore

/// A run's process, watched for the caps over it: looked at before it starts,
/// what it spends written while it spends it, stopped at the line after its cap
/// is reached or a stop is asked for. Around any process; knows nothing of it.
///
/// Under a cap every line that spends is looked at, in a write of its own. So at any
/// moment a run has one line at most that no look has seen, and what is seen of N runs
/// is past a cap of A by less than N lines: **A + N × the largest line** (D258). What
/// a process spends while a look is made and until its stop lands is past that, and
/// is the machine's time, not a figure of ours.
final class BudgetedProcess: TaskProcess {
    let inner: TaskProcess
    let paths: LampDPaths
    let run: String
    let windows: BudgetBook.Windows
    let now: () -> Date
    /// Between two looks with no cap over it: one may be set while it runs.
    let every: TimeInterval

    private let lock = NSLock()
    private var attempt = 0
    private var seq = 0
    private var meter = LiveMeter()
    private var writtenAt: Date?
    private var written = 0
    private var capped = true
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
        guard due || (grew && capped) else { return false }
        writtenAt = at
        seq += 1
        let receipt = meter.receipt, attempt = "\(self.attempt)", seq = self.seq, total = meter.tokens.total
        guard let look = try? look(receipt, attempt: attempt, seq: grew || written != total ? seq : nil) else { return false }
        written = total
        capped = look.capped
        stopping = look.stop
        return stopping
    }

    private func look(_ receipt: CostReceipt, attempt: String, seq: Int?) throws -> (stop: Bool, capped: Bool) {
        let store = try store()
        let out = try store.write { tx -> (Bool, Bool) in
            guard let row = try tx.get(Engine.Run.self, run) else { return (false, true) }
            let book = BudgetBook(tx, windows: windows)
            var said = receipt
            said.billing = try CostAccounts.billing(tx, account: row.account) ?? .unknown
            if let seq { try book.saw(run, said, attempt: attempt, seq: seq) }
            if try book.owed(run) != nil {
                try book.told(run)
                return (true, true)
            }
            return (false, try book.policies(over: BudgetWork(project: row.project, role: row.role, account: row.account)).contains { $0.isActive && $0.hardStop && $0.amount > 0 })
        }
        _ = try? store.flush()
        return out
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
