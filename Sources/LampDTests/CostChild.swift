import Foundation
import LampBoardCore
@testable import LampDKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The ledger in another process, killed or beside one like it (`StoreChild`).
enum CostChild {

    static func fault(_ args: [String], _ from: Int) {
        guard args.count > from + 1, let fault = StoreFault(rawValue: args[from]), var left = Int(args[from + 1]) else { return }
        StoreFault.at = { point in
            guard point == fault else { return }
            left -= 1
            if left <= 0 { kill(getpid(), SIGKILL) }
        }
    }

    static func run(_ args: [String], _ p: LampDPaths) throws -> Int32 {
        switch args[0] {
        case "cost-round":
            // cost-round <home> [fault] [nth]
            fault(args, 2)
            let problems = CostsCommand.round(paths: p, teams: CostLedgerSuite.teams(), now: StoreChild.t0 + 3600)
            StoreChild.say(problems.isEmpty ? "done" : problems.joined(separator: "; "))
        case "budget-round":
            // budget-round <home> [fault] [nth]
            fault(args, 2)
            _ = try RunCosts(paths: p).settleAll()
            StoreChild.say("\(BudgetRound(paths: p, executor: nil, clock: { StoreChild.t0 + 120 }).run().problems)")
        case "budget-admit":
            // budget-admit <home> <run> <tokens>
            let block = try Store.open(p, now: { StoreChild.t0 }).write { try BudgetBook($0).admit(BudgetBookSuite.ceo, run: args[2], budget: Int(args[3])) }
            StoreChild.say(block == nil ? "admitted" : "refused")
        case "cost-bench":
            // cost-bench <home> <events>: how long that many take, said; no case runs it.
            let n = Int(args[2]) ?? 0, t0 = StoreChild.t0
            func timed<T>(_ what: String, _ body: () throws -> T) rethrows -> T {
                let start = Date()
                let value = try body()
                StoreChild.say("\(what): \(String(format: "%.2f", Date().timeIntervalSince(start))) s")
                return value
            }
            let store = try Store.open(p)
            for s in 0..<(n / 5000) {
                CostLedgerSuite.transcript(p, (0..<5000).map { CostLedgerSuite.line("m\(s)-\($0)", session: "s\(s)", at: t0 + Double(s * 5000 + $0), input: 1) }, session: "s\(s)")
            }
            try timed("scan \(n)") { _ = try CostLedgerSuite.scan(p) }
            try timed("scan again") { _ = try CostLedgerSuite.scan(p) }
            for by in CostGrouping.allCases {
                try timed("report by \(by.rawValue)") { _ = try store.read { try CostReports($0).report(CostRange(allTime: true), by: by, zone: .current) } }
            }
            try timed("total of the last 1000 s") { _ = try CostLedgerSuite.total(store, .init(project: "shop"), CostRange(from: t0 + Double(n - 1000), to: t0 + Double(n))) }
            try timed("gaps") { _ = try store.read { try CostReports($0).quality(CostRange(allTime: true), now: t0) } }
            StoreChild.say("events \(try CostLedgerSuite.total(store).events)")
        default:
            return 64
        }
        return 0
    }
}
