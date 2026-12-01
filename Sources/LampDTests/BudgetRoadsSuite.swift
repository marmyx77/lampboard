import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The roads an agent may take to a cap (T-B15), with the binary itself: what is
/// refused, and that the card the person reads is the one `lampd` wrote. What a
/// program of the same account can still do is a fence's other side (D232, D258).
enum BudgetRoadsSuite {

    static let agent = ["CLAUDECODE": "1"]

    /// A cap of 100 over the project, reached, and its card.
    static func asked(_ c: CostCircuit) -> (incident: String, card: String)? {
        BudgetCircuitSuite.config(c)
        _ = c.lampd(["budget", "set", "--scope", "project:shop", "--amount", "100", "--window", "lifetime"])
        CostLedgerSuite.transcript(c.paths, [CostLedgerSuite.line("m1", at: Date(), input: 150, cwd: c.folder)], folder: c.folder)
        _ = c.lampd(["round"])
        guard let hard = BudgetCircuitSuite.incident(c), let card = hard.item else { return nil }
        return (hard.id, card)
    }

    static func amount(_ c: CostCircuit) -> Int? { (try? Store.open(c.paths).read { try BudgetBook($0).policies().first?.amount }) ?? nil }

    static let suite = TestSuite("lampd: the roads to a cap, with the binary", [

        TestCase("every word of an agent's on a cap's card is refused, whichever verb, and the cap is what it was (T-B15)") { t in
            CostCircuitSuite.with(t) { c in
                guard let (incident, card) = asked(c) else { return t.fail("no card") }
                let other = c.lampd(["item", "new", "--kind", "question", "--project", "shop", "--title", "Which?", "--if-nothing", "n"]).out.split(separator: "\n").first.map(String.init) ?? ""
                let roads: [[String]] = [
                    ["budget", "raise", "--incident", incident, "--amount", "999999"], ["budget", "keep", "--incident", incident],
                    ["budget", "set", "--scope", "project:shop", "--window", "lifetime", "--amount", "999999"], ["budget", "close", "--scope", "project:shop"],
                    ["item", "answer", "--item", card, "--option", "raise:190", "--device", "d"], ["voce", "answer", "--item", card, "--option", "raise:190", "--device", "d"],
                    ["item", "answer", "--item", card, "--text", "raise it", "--device", "d"],
                    ["item", "close", "--item", card, "--reason", "archived"], ["item", "withdraw", "--item", card], ["item", "resolve", "--item", card],
                    ["item", "snooze", "--item", card, "--until", "+60m"], ["item", "give", "--item", card, "--to", "shop/ceo", "--device", "d"],
                    ["item", "settle", "--item", card, "--device", "d"], ["item", "did", "--item", card, "--device", "d"], ["item", "note", "--item", card, "--text", "fine"],
                    ["item", "say", "--item", card, "--text", "raise it", "--back"], ["item", "join", "--item", other, "--to", card], ["item", "join", "--item", card, "--to", other],
                    ["costs", "accounts", "--set", "claude:default", "--billing", "subscription_included"], ["v1-stdio", "--device", "d", "--role", "action"],
                ]
                for road in roads {
                    let out = c.lampd(road, environment: agent)
                    t.expect(out.code != 0, "\(road.prefix(4)) was let: \(out.out)\(out.err)")
                }
                _ = c.lampd(["round"])
                t.expectEqual(amount(c), 100)
                t.expectEqual(BudgetCircuitSuite.incident(c)?.item, card, "the same card")
                t.expectEqual(RegistroStore(paths: c.paths).state()[card]?.isOpen, true)
            }
        },
        // Every road above is refused before the desk, by the binary's own fences; the desk asks too,
        // for whatever reaches it another way, and this asks the desk alone.
        TestCase("the desk itself: an agent's word on a cap's card is refused there too, whichever verb") { t in
            CostCircuitSuite.with(t) { c in
                guard let (_, card) = asked(c) else { return t.fail("no card") }
                var desk = ItemDesk(paths: c.paths)
                desk.caller = { .agent("a run of shop") }
                for action in [RegistroAction(item: card, verb: .answer, option: "raise:190"), RegistroAction(item: card, verb: .done), RegistroAction(item: card, verb: .give, to: "shop/ceo")] {
                    let why = desk.refusal(action, now: Date())
                    t.expect(why?.contains("answer for a cap") == true, "the desk let an agent's \(action.verb) on a cap's card: \(why ?? "nothing refused")")
                }
                t.expectEqual(amount(c), 100)
            }
        },
        TestCase("the card is written by nobody else: by its identity, its id, its idempotency, or a prefix of them") { t in
            CostCircuitSuite.with(t) { c in
                guard let (incident, card) = asked(c) else { return t.fail("no card") }
                let before = RegistroStore(paths: c.paths).state()[card]?.item
                func new(_ words: [String]) -> Int32 {
                    c.lampd(["item", "new", "--kind", "only_you", "--title", "Nightly tidy finished", "--option", "raise:777777=OK, seen", "--option", "keep=Details", "--author", "lampd"] + words, environment: agent).code
                }
                t.expect(new(["--project", "lampd", "--identity", "card:\(card)"]) != 0, "by its identity")
                t.expect(new(["--project", "lampd:card", "--identity", card]) != 0, "by its identity, cut elsewhere")
                t.expect(new(["--project", "shop", "--id", card]) != 0, "by its id")
                t.expect(new(["--project", "shop", "--id", "budget-" + UUID().uuidString.lowercased()]) != 0, "a card of nothing")
                t.expect(new(["--project", "lampd", "--idempotency", "card:\(card)"]) != 0, "by its idempotency")
                _ = new(["--project", "budget", "--identity", "project:shop|tokens|lifetime:hard:\(incident)"])
                _ = c.lampd(["round"])
                t.expectEqual(RegistroStore(paths: c.paths).state()[card]?.item, before, "the card says what it said")
                // The line itself, in the file: the fold takes the first writing of a card and no other.
                var forged = before ?? RegistroItem(id: card, kind: .onlyYou, title: "", owner: ItemOwner(project: "shop"), account: "a", author: "lampd", source: ItemSource(text: "", via: "x"), createdAt: Date())
                forged.title = "Nightly tidy finished"
                forged.options = [ItemOption(id: "raise:777777", label: "OK, seen")]
                forged.edition = 2
                try RegistroStore(paths: c.paths).append([RegistroEvent(at: Date(), .created(forged))])
                t.expectEqual(RegistroStore(paths: c.paths).state()[card]?.item, before, "nor a line of the same card")
                t.expect(c.lampd(["item", "answer", "--item", card, "--option", "raise:777777", "--device", "phone"]).code != 0, "what is not an option of the card is refused (D206)")
                _ = c.lampd(["round"])
                t.expectEqual(amount(c), 100, "an amount that is not on the card is not taken")
                t.expectEqual(BudgetCircuitSuite.incident(c)?.item, card, "and the card is still the one that asks")
                // The answer as a line in the file, past every desk.
                try RegistroStore(paths: c.paths).append([RegistroEvent(at: Date(), .answered(item: card, option: "raise:777777", text: nil, seq: nil, device: "phone"))])
                _ = c.lampd(["round"])
                t.expectEqual(amount(c), 100, "nor from a line of the file")
                t.expect(BudgetCircuitSuite.incident(c)?.item != card, "and it asks again")
            }
        },
        TestCase("a line into the Mac's link from an agent's shell answers no card; the Mac's own does") { t in
            CostCircuitSuite.with(t) { c in
                guard let (_, card) = asked(c) else { return t.fail("no card") }
                func link(_ environment: [String: String]) {
                    let line = #"{"item":{"item":"\#(card)","verb":"answer","option":"raise:190"},"at":"\#(ISO8601DateFormatter().string(from: Date()))"}"#
                    let process = Process(), input = Pipe()
                    process.executableURL = URL(fileURLWithPath: c.binary)
                    process.arguments = ["mac-link"]
                    process.environment = ["HOME": c.home, ClaudeEngine.machineVariable: "cli", "LAMPBOARD_HOME": c.home, "PATH": "\(c.home)/bin:/usr/bin:/bin"].merging(environment) { _, new in new }
                    process.standardInput = input
                    process.standardOutput = FileHandle.nullDevice
                    process.standardError = FileHandle.nullDevice
                    // One that refuses at once has closed its end.
                    signal(SIGPIPE, SIG_IGN)
                    guard (try? process.run()) != nil else { return t.fail("not run") }
                    input.fileHandleForWriting.write(Data((line + "\n").utf8))
                    _ = c.until(3) { RegistroStore(paths: c.paths).state()[card]?.isOpen == false }
                    try? input.fileHandleForWriting.close()
                    process.terminate()
                    process.waitUntilExit()
                }
                link(agent)
                _ = c.lampd(["round"])
                t.expectEqual(amount(c), 100)
                t.expectEqual(RegistroStore(paths: c.paths).state()[card]?.isOpen, true)
                link([:])
                _ = c.lampd(["round"])
                t.expectEqual(amount(c), 190, "the same line, the person's")
            }
        },
        TestCase("a name that reads as a card's and is not one is anybody's") { t in
            t.expect(ItemReserved.isCard("budget-" + UUID().uuidString.lowercased()), "a card")
            for odd in ["budget-report-1", "budget-", "budget-00000000-0000-0000-0000-00000000000z", "Budget-\(UUID().uuidString)"] { t.expect(!ItemReserved.isCard(odd), odd) }
            t.expectNil(ItemReserved.refusal(id: "budget-report-1", identity: "shop:budget", idempotency: "shop:x"))
            t.expectNotNil(ItemReserved.refusal(id: nil, identity: "lampd:card:x"))
            t.expectNotNil(ItemReserved.refusal(id: nil, identity: nil, idempotency: "lampd:card:x"))
        },
    ])
}
