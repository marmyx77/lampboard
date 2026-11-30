import Foundation
import LampBoardCore

/// A run's process, watched for the caps over it: looked at before it starts, given a
/// slice of each cap's room before it spends (`BudgetBook.grant`), stopped by itself at the
/// line that passes its slice unless the store gave it another, and stopped at the line
/// after a stop is asked for. Around any process; knows nothing of it.
///
/// What all slices hold is never past a cap, so N runs are past a cap of A by less than
/// N lines, **A + N × the largest line** read, at any load, by construction; what the runs spend is
/// that and what each prints while its stop lands, A + 2N lines as measured (D258). A new slice is asked for
/// when half of one is used, by another thread: the run never waits for the store to read
/// on, and when the answer is late it stops. A cap that cannot be looked at stops the run.
final class BudgetedProcess: TaskProcess {
    let inner: TaskProcess
    let paths: LampDPaths
    let run: String
    let windows: BudgetBook.Windows
    let now: () -> Date
    /// Between two writes of what it spends, for the others to see, and its stop asked.
    let every: TimeInterval

    private struct Slice { var policy: BudgetPolicy; var granted: Int }

    private let lock = NSLock()
    private let asker = DispatchQueue(label: "lampd.budget.slices")
    private var attempt = 0
    private var seq = 0
    private var meter = LiveMeter()
    /// The attempts before this one in the same run: their spending is the run's too.
    private var before: [LiveMeter] = []
    private var writtenAt: Date?
    private var written = 0
    private var slices: [String: Slice] = [:]
    /// A percent cap over it: it is read, not counted, and looked at with every write.
    private var reads = false
    private var asking = false
    private var exhausted = false
    private var mark = ""
    private var billing: Engine.BillingType = .unknown
    private var stopping = false
    /// Why it stopped by itself: said in its stop.
    private(set) var why: String?
    /// Kept open while the run goes: a look is a transaction, not an opening.
    private var kept: Store?
    private func store() throws -> Store {
        if let kept { return kept }
        let opened = try Store.open(paths)
        kept = opened
        return opened
    }

    /// How long a run whose slice is used waits for others to use theirs; zero asks once.
    let patience: TimeInterval

    init(_ inner: TaskProcess, paths: LampDPaths, run: String, windows: @escaping BudgetBook.Windows, every: TimeInterval = 0.5,
         patience: TimeInterval = 10, now: @escaping () -> Date = Date.init) {
        self.inner = inner; self.paths = paths; self.run = run; self.windows = windows; self.every = every; self.patience = patience; self.now = now
    }

    func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
        attempt += 1
        if meter.tokens.total > 0 { before.append(meter) }
        meter = LiveMeter()
        if let refused = refused() { return TaskProcessOutput(status: 1, stdout: "", stderr: refused, stopped: true) }
        return try inner.run(invocation, deadline: deadline) { [self] text in
            let over = line(text)
            return spent(text) || over
        }
    }

    /// The last look before the process: admitted, its cap not reached meanwhile, and its
    /// slices given. Nil when it may start.
    private func refused() -> String? {
        guard Store.exists(paths) else { return nil }
        do {
            mark = BudgetSignal.mark(paths)
            return try store().write { tx -> String? in
                guard let row = try tx.get(Engine.Run.self, run) else { return nil }
                let book = BudgetBook(tx, windows: windows)
                if let block = try book.recheck(BudgetBook.work(row)) {
                    try book.refuse(row, block)
                    return "a cap was reached before it started"
                }
                billing = try CostAccounts.billing(tx, account: row.account) ?? .unknown
                return try take(book, row)
            }
        } catch {
            return "the caps cannot be looked at: \(error)"
        }
    }

    private struct Taken { var reads: Bool; var slices: [String: Slice]?; var why: String? }

    /// Slices given anew in this transaction, of what was used; why not, when not.
    private static func taken(_ book: BudgetBook, _ row: Engine.Run, lower: Bool = true, used: ([BudgetPolicy]) -> [String: Int]) throws -> Taken {
        let over = try book.policies(over: BudgetBook.work(row))
        let reads = over.contains { $0.isActive && $0.hardStop && $0.amount > 0 && $0.metric == .percent }
        let caps = try book.sliced(BudgetBook.work(row))
        switch try book.grant(row, used: used(caps), lower: lower) {
        case .refused(let why): return Taken(reads: reads, slices: nil, why: why)
        case .granted(let granted):
            return Taken(reads: reads, slices: Dictionary(uniqueKeysWithValues: caps.compactMap { p in granted[p.id].map { (p.id, Slice(policy: p, granted: $0)) } }), why: nil)
        }
    }

    /// Under the lock.
    private func apply(_ t: Taken) -> String? {
        reads = t.reads
        // The store's word is the slice: a lowered cap, or a slice taken back, is obeyed.
        if let given = t.slices { slices = given; exhausted = false } else { exhausted = true }
        return t.why
    }

    /// On the run's thread, under the lock or before it reads.
    private func take(_ book: BudgetBook, _ row: Engine.Run) throws -> String? {
        apply(try Self.taken(book, row) { used($0) })
    }

    private func used(_ caps: [BudgetPolicy]) -> [String: Int] {
        var out: [String: Int] = [:]
        for policy in caps { if let n = use(policy) { out[policy.id] = n } }
        return out
    }

    /// What it used of a cap, in the cap's unit; nil for dollars it has no price of.
    private func use(_ policy: BudgetPolicy) -> Int? {
        let all = before + [meter]
        switch policy.metric {
        case .tokens, .percent: return all.reduce(0) { $0 + $1.tokens.total }
        case .worth, .owed:
            if policy.metric == .owed, billing == .subscriptionIncluded || billing == .fixed { return 0 }
            var sum = 0
            for (model, tokens) in all.flatMap(\.byModel) {
                guard let price = RateCard.listValue(model: model, tokens: tokens)?.microUsd else { return nil }
                sum += price
            }
            return sum
        }
    }

    private func spent(_ text: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if stopping { return true }
        let grew = meter.feed(text)
        // A cap written since: looked at now, before another line.
        let seen = BudgetSignal.mark(paths)
        if seen != mark {
            mark = seen
            guard renew() else { return stop(why ?? "a cap was written and could not be looked at") }
        }
        if grew {
            switch local() {
            case .stop(let over): return stop(over)
            case .wait: if let over = waitForSlice() { return stop(over) }
            case .go: break
            }
        }
        if let said = told { return stop(said) }
        let at = now()
        let due = writtenAt.map({ at.timeIntervalSince($0) >= every }) ?? true || (grew && reads)
        if due { writtenAt = at; write() } else if grew { flushSoon() }
        return false
    }

    /// What the last write said: its stop is asked, or the caps could not be looked at.
    private var told: String?
    private var writing = false

    /// What it spent written for the others, by another thread: the run reads on meanwhile
    /// (its slices bound it), and what the write says is heard at its next line.
    private func write() {
        guard !writing else { return }
        writing = true
        seq += 1
        let receipt = meter.receipt, attempt = "\(self.attempt)", total = meter.tokens.total, seq = self.seq
        let fresh = written != total
        asker.async { [self] in
            let said: String?
            do { said = try look(receipt, attempt: attempt, seq: fresh ? seq : nil) ? "its stop is asked" : nil } catch {
                // What cannot be looked at is not let pass.
                lock.lock(); let capped = !slices.isEmpty || reads; lock.unlock()
                said = capped ? "the caps cannot be looked at: \(error)" : nil
            }
            lock.lock()
            writing = false
            if said == nil { written = max(written, total) }
            told = told ?? said
            lock.unlock()
        }
    }

    /// A line not written: written a second from now if no other is, so that a run gone
    /// quiet has said all it used, for those who read what goes on.
    private var flushing = false
    private func flushSoon() {
        guard !flushing else { return }
        flushing = true
        asker.asyncAfter(deadline: .now() + Self.quiet / 3) { [self] in
            lock.lock(); defer { lock.unlock() }
            flushing = false
            if !stopping, written != meter.tokens.total { write() }
        }
    }

    /// Quiet this long, a run has written all it used (D258).
    static let quiet: TimeInterval = 3

    private enum Next { case go, wait, stop(String) }

    /// The slices as they stand, with nothing asked of the store.
    private func local() -> Next {
        var wait = false
        for (id, slice) in slices {
            guard let n = use(slice.policy) else {
                // Dollars nobody can price under a cap in dollars: not let pass (D258).
                if slice.policy.unpriced == .block { return .stop("\(meter.receipt.model) has no price, and the cap of \(slice.policy.scope.words) is in dollars") }
                continue
            }
            if n > slice.granted { wait = true } else if n * 2 >= slice.granted, !asking, !exhausted { ask(id) }
        }
        return wait ? .wait : .go
    }

    /// Its slice is used: not a line more is read until the store gives another. What it
    /// spent is written as it asks; at its cap it stops, and while others hold what is
    /// left it waits for them, a while.
    private func waitForSlice() -> String? {
        let end = Date().addingTimeInterval(patience)
        // It prints nothing while it waits: what passes its slice is this one line.
        RunPause.hold()
        while true {
            seq += 1
            let receipt = meter.receipt, attempt = "\(self.attempt)", seq = self.seq
            let got: (Taken?, Bool)
            do {
                got = try store().write { tx -> (Taken?, Bool) in
                    guard let row = try tx.get(Engine.Run.self, run) else { return (nil, false) }
                    let book = BudgetBook(tx, windows: windows)
                    var said = receipt
                    said.billing = billing
                    try book.saw(run, said, attempt: attempt, seq: seq)
                    let taken = try Self.taken(book, row) { caps in caps.reduce(into: [String: Int]()) { if let n = use($1) { $0[$1.id] = n } } }
                    let held = try book.owed(run) != nil || book.hold(BudgetBook.work(row)) != nil
                    return (taken, held)
                }
            } catch { return "the caps cannot be looked at: \(error)" }
            guard let taken = got.0 else { RunPause.release(); return nil }
            if taken.slices != nil, apply(taken) == nil, case .go = local() { RunPause.release(); return nil }
            if got.1 { return taken.why ?? "its cap is reached" }
            guard Date() < end else { return (taken.why ?? "no room") + ", held by runs that go on" }
            usleep(200_000)
        }
    }

    private func stop(_ said: String) -> Bool {
        // Frozen first: what it prints while its stop lands is nothing (its supervisor lets it go to end it).
        RunPause.hold()
        stopping = true
        why = why ?? said
        // What it spent, written as it stops: its cap is told, and its stop is the cap's.
        seq += 1
        let receipt = meter.receipt, attempt = "\(self.attempt)", seq = self.seq
        _ = try? store().write { tx in
            guard let row = try tx.get(Engine.Run.self, run) else { return }
            let book = BudgetBook(tx, windows: windows)
            var said = receipt
            said.billing = billing
            try book.saw(run, said, attempt: attempt, seq: seq)
            try book.stopped(row, why: self.why ?? "")
        }
        _ = try? store().flush()
        return true
    }

    /// Another slice, asked of the store by another thread.
    private func ask(_ id: String) {
        asking = true
        // What it used, taken now: the store is asked with the lock let go.
        let snapshot = slices.values.reduce(into: [String: Int]()) { out, s in if let n = use(s.policy) { out[s.policy.id] = n } }
        asker.async { [self] in
            let got: Taken? = try? store().write { tx -> Taken? in
                guard let row = try tx.get(Engine.Run.self, run) else { return nil }
                return try Self.taken(BudgetBook(tx, windows: windows), row, lower: false) { caps in snapshot.filter { id, _ in caps.contains { $0.id == id } } }
            }
            lock.lock()
            asking = false
            if let got { _ = apply(got) } else { exhausted = true }
            lock.unlock()
        }
    }

    /// The slices taken again now, on this thread: a cap was written.
    private func renew() -> Bool {
        do {
            return try store().write { tx -> Bool in
                guard let row = try tx.get(Engine.Run.self, run) else { return true }
                if let why = try take(BudgetBook(tx, windows: windows), row) { self.why = why; return false }
                return true
            }
        } catch { return false }
    }

    /// What it spent written, for the others; whether its stop is asked.
    private func look(_ receipt: CostReceipt, attempt: String, seq: Int?) throws -> Bool {
        let store = try store()
        let out = try store.write { tx -> Bool in
            guard try tx.get(Engine.Run.self, run) != nil else { return false }
            let book = BudgetBook(tx, windows: windows)
            var said = receipt
            said.billing = billing
            if let seq { try book.saw(run, said, attempt: attempt, seq: seq) }
            if try book.owed(run) != nil {
                try book.told(run)
                return true
            }
            return false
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

    /// Each model's tokens: what a cap in dollars prices.
    var byModel: [(String, TaskTokens)] {
        var out: [String: TaskTokens] = [:]
        for (model, t) in messages.values {
            var sum = out[model] ?? TaskTokens()
            sum.input += t.input; sum.cacheWrite += t.cacheWrite; sum.cacheRead += t.cacheRead; sum.output += t.output
            out[model] = sum
        }
        return out.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    var receipt: CostReceipt {
        let models = Set(messages.values.map(\.model))
        return CostReceipt(complete: false, provider: "anthropic", biller: "anthropic", model: models.count == 1 ? models.first ?? CostReceipt.unknown : CostReceipt.mixed, tokens: tokens)
    }
}
