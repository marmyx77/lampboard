import Foundation
import LampBoardCore

/// The hello of a role's test (T-L10): it starts the agent, so it spends. Not a run of
/// `lampd`'s, and as a run in the two things that count: the caps over its project and its
/// account are looked at before it, in the write that says it begins, and what it took is
/// in the ledger, said as the role's and the system's. The role's own cap is its work's.
/// One that began and never said its end is a spend nobody knows, and is said.
public struct HelloCosts {

    public let paths: LampDPaths
    var windows: BudgetBook.Windows
    var open: (LampDPaths) throws -> Store = { try Store.open($0) }
    var newId: () -> String = { UUID().uuidString.lowercased() }

    public init(paths: LampDPaths, windows: BudgetBook.Windows? = nil) {
        self.paths = paths
        self.windows = windows ?? BudgetWindows.cached(paths)
    }

    enum Begun: Equatable {
        case begun(String)
        /// A cap's words, or why it could not be kept: nothing is started.
        case refused(String)
    }

    static func account(_ config: ProbeConfig) -> String {
        config.agent == .claude ? CostAccounts.claude(config.environment["CLAUDE_CONFIG_DIR"]) : "\(config.agent.rawValue):default"
    }

    /// The caps a hello is looked at by and held under: its project's and its account's,
    /// never its role's own (J6). A new role's first test passed the cap typed for it and
    /// stopped it at once; upstream's environment test is charged to no agent's budget.
    static func work(_ config: ProbeConfig) -> BudgetWork { BudgetWork(project: config.project, role: nil, account: account(config)) }

    /// The cap that holds it now, in words; nil when it may be asked.
    func refusal(_ config: ProbeConfig) -> String? {
        guard Store.exists(paths) else { return nil }
        do {
            return try open(paths).write { try BudgetBook($0, windows: windows).recheck(Self.work(config), admitted: false)?.reason }
        } catch { return "the caps cannot be read: \(error)" }
    }

    func begin(_ config: ProbeConfig) -> Begun {
        do {
            return try open(paths).write { tx in
                let book = BudgetBook(tx, windows: windows)
                if let block = try book.recheck(Self.work(config), admitted: false) { return .refused(block.reason) }
                let id = "hello-\(newId())"
                try tx.query("INSERT INTO costHellos (id, project, role, account, state, at) VALUES (?, ?, ?, ?, 'waiting', ?)",
                             [.text(id), .text(config.project ?? ""), config.role.map { .text($0) } ?? .null, .text(Self.account(config)), .text(EngineRowCodec.stamp(tx.at))])
                // Its share of what is left held while it says hello, as a run's first slice (D258).
                for policy in try book.sliced(Self.work(config)) {
                    try tx.query("INSERT INTO costHelloHolds (hello, policy, amount) VALUES (?, ?, ?)", [.text(id), .text(policy.id), .int(Int64(try book.firstSlice(policy, run: id)))])
                }
                return .begun(id)
            }
        } catch { return .refused("its cost could not be kept: \(error)") }
    }

    /// What it left: charged, or said to be unknown. Nil for a program that did not start.
    func end(_ id: String, _ config: ProbeConfig, _ output: ProbeOutput?) throws {
        try open(paths).write { tx in
            let at = EngineRowCodec.stamp(tx.at)
            guard let output else {
                return _ = try tx.query("UPDATE costHellos SET state = 'none', endedAt = ? WHERE id = ?", [.text(at), .text(id)])
            }
            let account = Self.account(config)
            let read = Self.read(output, config, billing: try CostAccounts.billing(tx, account: account), at: tx.at)
            try tx.query("UPDATE costHellos SET session = ?, endedAt = ? WHERE id = ?", [read.session.map { .text($0) } ?? .null, .text(at), .text(id)])
            // Over, and nothing said of what it took: not known, and it holds nothing more.
            guard let receipt = read.receipt.map(RunCosts.valued) else {
                return _ = try tx.query("UPDATE costHellos SET state = 'unseen' WHERE id = ?", [.text(id)])
            }
            let scope = CostLedger.Scope(project: config.project, role: config.role, account: account, kind: .hello, session: read.session, source: "hello")
            for (n, share) in receipt.shares.enumerated() {
                _ = try CostLedger(tx: tx).insert(CostLedger.event(share, of: receipt, scope: scope, key: "\(id)/\(n)", supersedes: nil, occurredAt: tx.at, at: tx.at),
                                                  receipt: receipt, scope: scope)
            }
            try tx.query("UPDATE costHellos SET state = 'settled' WHERE id = ?", [.text(id)])
            try BudgetBook(tx, windows: windows).evaluate(over: Self.work(config))
        }
    }

    /// Its receipt, as a run's result is read; with no last word, what was seen of it.
    static func read(_ output: ProbeOutput, _ config: ProbeConfig, billing: Engine.BillingType?, at: Date) -> (receipt: CostReceipt?, session: String?) {
        guard config.agent == .claude else { return (nil, nil) }
        let spec = TaskSpec(id: "hello", adapter: .claude, folder: config.folder, instructions: Probe.prompt)
        let result = ClaudeTaskRun.result(spec: spec, stdout: output.stdout, stderr: "", exitCode: output.exitCode, startedAt: at, endedAt: at, account: account(config))
        if let data = try? TaskLedger.encoder.encode(result), let receipt = RunReceiptReading.result(data, account: billing),
           // A last word with no figure in it is not a zero.
           (receipt.tokens?.total ?? 0) > 0 || receipt.microUsd != nil { return (receipt, result.session) }
        var meter = LiveMeter()
        for line in output.stdout.split(separator: "\n") { _ = meter.feed(String(line)) }
        guard meter.tokens.total > 0 else { return (nil, result.session) }
        var seen = meter.receipt
        seen.billing = billing ?? .unknown
        return (seen, result.session)
    }
}
