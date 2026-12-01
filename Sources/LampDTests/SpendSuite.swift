import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The road of the Usage page (D293), with the binary itself.
enum SpendSuite {

    static func ask(_ c: CostCircuit, _ ask: SpendAsk, within: Double = 25) -> SpendAnswer? {
        guard let line = MacNodeLink.encode(MacToNode(spend: ask, at: Date())) else { return nil }
        return CrewSuite.lines(c, line, until: { $0.contains { $0.spend?.id == ask.id } }, within: within).compactMap(\.spend).first { $0.id == ask.id }
    }

    /// 150 tokens read of the project's and one written, seen.
    static func spent(_ c: CostCircuit) {
        BudgetCircuitSuite.config(c)
        // The store is there from the first thing said to it.
        _ = c.lampd(["budget", "list"])
        CostLedgerSuite.transcript(c.paths, [CostLedgerSuite.line("m1", at: Date(), input: 150, cwd: c.folder)], folder: c.folder)
        _ = c.lampd(["round"])
    }

    static let suite = TestSuite("lampd: the Hub's Usage page, with the binary", [

        TestCase("what was spent comes back by what was asked, with its days; a span that ends before it begins is refused (T-K07, T-K08)") { t in
            CostCircuitSuite.with(t) { c in
                spent(c)
                let by = ask(c, SpendAsk(.usage, period: "7d", by: .project, zone: "UTC"))?.usage
                t.expectEqual(by?.report.total.tokens, 151)
                t.expectEqual(by?.report.rows.map(\.key), ["shop"])
                t.expectEqual(by?.days.count, 14)
                t.expectEqual(by?.days.last?.tokens, 151)
                t.expectEqual(by?.projects, ["shop"])
                t.expectEqual(ask(c, SpendAsk(.usage, period: "7d", by: .item, zone: "UTC"))?.usage?.tasks.map(\.title), ["No task"])
                t.expectEqual(ask(c, SpendAsk(.split, period: "7d", project: "shop", zone: "UTC"))?.split?.reduce(0) { $0 + $1.totals.tokens }, 151)
                let wrong = ask(c, SpendAsk(.usage, from: "2026-11-29", to: "2026-11-24", by: .role, zone: "UTC"))
                t.expectEqual(wrong?.ok, false)
                t.expectEqual(wrong?.words, "the range ends before it begins")
            }
        },

        TestCase("a cap set over the link holds, is seen reached, raised over what was spent and refused under it; kept, it asks no more (T-B01, T-B09, T-B10)") { t in
            CostCircuitSuite.with(t) { c in
                spent(c)
                let set = ask(c, SpendAsk(.set, zone: "UTC", cap: ["scope": "project:shop", "metric": "tokens", "window": "week", "amount": "100", "warn": "80", "hard": "on", "active": "on"]))
                t.expectEqual(set?.ok, true, set?.words ?? "")
                _ = c.lampd(["round"])
                let card = ask(c, SpendAsk(.caps))?.caps?.cards.first
                t.expectEqual(card?.state, "reached")
                t.expectEqual(card?.policy.timeZone.secondsFromGMT(), 0, "the zone it was set in")
                guard let incident = card?.incident else { return t.fail("nothing asked") }
                let low = ask(c, SpendAsk(.raise, incident: incident, amount: "120"))
                t.expectEqual(low?.ok, false, low?.words ?? "")
                t.expectEqual(ask(c, SpendAsk(.keep, incident: incident))?.ok, true)
                let kept = ask(c, SpendAsk(.caps))?.caps?.cards.first
                t.expectEqual(kept?.kept, true)
                t.expect(kept.map { !SpendPage.card($0, now: Date()).asks } ?? false, "asks no more")
                let raised = ask(c, SpendAsk(.raise, incident: incident, amount: "300"))
                let again = ask(c, SpendAsk(.caps))?.caps?.cards.first
                // A cap kept is raised by changing it: its question is closed.
                if raised?.ok != true { t.expectEqual(ask(c, SpendAsk(.set, zone: "UTC", cap: ["scope": "project:shop", "metric": "tokens", "window": "week", "amount": "300", "active": "on"]))?.ok, true) }
                else { t.expectEqual(again?.state, "ok") }
                t.expectEqual(ask(c, SpendAsk(.caps))?.caps?.cards.first?.state, "ok")
                t.expectEqual(ask(c, SpendAsk(.set, zone: "UTC", cap: ["scope": "project:shop", "metric": "tokens", "window": "week", "amount": "0", "active": "off"]))?.ok, true)
                t.expectEqual(ask(c, SpendAsk(.caps))?.caps?.cards.first?.state, "off", "its numbers stay")
            }
        },

        TestCase("an account's fee is the person's, from the revision they saw; what nobody registered is there with nothing said of it (T-K06, T-K12)") { t in
            CostCircuitSuite.with(t) { c in
                spent(c)
                let name = ask(c, SpendAsk(.accounts, period: "month", zone: "UTC"))?.accounts?.first?.account
                t.expectNotNil(name)
                t.expectNil(ask(c, SpendAsk(.accounts, zone: "UTC"))?.accounts?.first?.billing)
                t.expectEqual(ask(c, SpendAsk(.fee, account: name, zone: "UTC", amount: "90", revision: 0))?.ok, true)
                let account = ask(c, SpendAsk(.accounts, zone: "UTC"))?.accounts?.first
                t.expectEqual(account?.monthlyMicro, 90_000_000)
                t.expectEqual(account?.billing, .subscriptionIncluded)
                t.expectEqual(ask(c, SpendAsk(.fee, account: name, zone: "UTC", amount: "10", revision: 7))?.ok, false, "changed since it was seen")
            }
        },

        TestCase("a cap, a fee, a count again from an agent's hands are refused and change nothing; the figures are read (T-B15)") { t in
            CostCircuitSuite.with(t) { c in
                spent(c)
                _ = c.lampd(["budget", "set", "--scope", "project:shop", "--amount", "100", "--window", "lifetime"])
                _ = c.lampd(["round"])
                let incident = BudgetCircuitSuite.incident(c)?.id ?? ""
                let desk = SpendDesk(paths: c.paths, caller: .agent("a run"))
                let acts: [SpendAsk] = [
                    .init(.set, cap: ["scope": "project:shop", "metric": "tokens", "window": "lifetime", "amount": "999999"]), .init(.raise, incident: incident, amount: "999999"),
                    .init(.keep, incident: incident), .init(.fee, account: "claude:default", amount: "1"), .init(.countAgain),
                    // The Mac's receipt of a LampMaster round (T-K16): the person's road, an agent's word is no receipt.
                    .init(.lampmaster, receipt: LampMasterReceipt(round: "forged", model: "claude-sonnet-5", input: 1_000_000, output: 1, costUSD: 99, at: Date())),
                ]
                t.expectEqual(Set(acts.map(\.verb)), Set(SpendAsk.Verb.allCases.filter { !$0.isRead }))
                for act in acts {
                    let said = desk.answer(act)
                    t.expect(!said.ok && said.words?.contains("only the person may") == true, "\(act.verb.rawValue): \(said.words ?? "")")
                }
                t.expectEqual(desk.answer(SpendAsk(.caps)).caps?.cards.first?.policy.amount, 100)
                t.expectEqual(BudgetCircuitSuite.incident(c)?.state, .open)
                t.expectEqual(desk.answer(SpendAsk(.gaps)).ok, true)
                // The same receipt said down the binary's own Mac link from an agent's shell: the link itself is refused.
                let forged = SpendAsk(.lampmaster, receipt: LampMasterReceipt(round: "forged-link", model: "claude-sonnet-5", input: 1_000_000, output: 1, costUSD: 99, at: Date()))
                guard let line = MacNodeLink.encode(MacToNode(spend: forged, at: Date())) else { return t.fail("no line") }
                let agent = c.lampd(["mac-link"], environment: ["CLAUDECODE": "1"], input: Data((line + "\n").utf8))
                t.expect(agent.code == 1 && agent.err.contains("only the person may"), "\(agent.code) \(agent.err)")
                t.expect(!agent.out.contains(forged.id), "no answer: it never reached the desk")
                t.expectEqual(try Store.open(c.paths).read { try $0.query("SELECT count(*) AS n FROM costDetails WHERE kind = 'lampmaster'").first?["n"]?.int }, 0, "nothing of it is kept")
                // The person's own road, the same binary: kept once.
                let mine = ask(c, SpendAsk(.lampmaster, receipt: LampMasterReceipt(round: "the-mac", model: "claude-sonnet-5", input: 10, output: 1, costUSD: nil, at: Date())))
                t.expectEqual(mine?.words, "kept", "the receipt crosses the link whole: \(mine?.words ?? "no answer")")
                t.expectEqual(try Store.open(c.paths).read { try $0.query("SELECT count(*) AS n FROM costDetails WHERE kind = 'lampmaster'").first?["n"]?.int }, 1)
            }
        },

        TestCase("a machine that counted nothing yet says nothing, and not a zero of caps") { t in
            CostCircuitSuite.with(t) { c in
                t.expectEqual(ask(c, SpendAsk(.caps))?.caps?.cards.count, 0)
                t.expectEqual(ask(c, SpendAsk(.caps))?.caps?.scopes.contains("project:shop"), true)
                t.expectEqual(ask(c, SpendAsk(.usage, period: "7d", by: .role))?.usage?.report.rows.count, 0)
                t.expectEqual(ask(c, SpendAsk(.gaps))?.ok, true)
                t.expectEqual(ask(c, SpendAsk(.accounts))?.accounts?.count, 0)
            }
        },
    ])
}
