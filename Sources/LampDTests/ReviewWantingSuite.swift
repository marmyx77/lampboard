import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The journey's first task (J4): work sent to the person for a review nothing put to them, and
/// their Approve refused in words of the engine. A review the person must give is a way into review
/// only once something waits for their verdict on each thing it asks; and what refuses the
/// person's word says it in theirs.
enum ReviewWantingSuite {

    typealias C = CheckoutSuite
    static let prices = RequiredReview(slots: [.init(key: "prices", label: "The price list")])

    /// `a`, given to cto, its run going, the price list asked of the person's review.
    static func asked(_ p: LampDPaths) throws -> Engine.Run {
        C.team(p)
        _ = C.assign(p, "a", "cto")
        let run = C.going(p, "one", role: "cto")
        _ = C.work(p, ["take", "--item", "a"], as: run)
        _ = try RequiredReviewDesk(paths: p).require(prices, of: "a", by: RequestAsker(isPerson: false), now: C.t0)
        return run
    }

    /// A card that puts the price list to the person, waiting for their word.
    static func card(_ p: LampDPaths) throws {
        try Store.open(p).write { tx in
            try tx.insert(Engine.Request(item: "card-1", project: "shop", kind: .requestConfirmation, payload: .object(["prompt": .string("Approve the price list?")]), at: C.t0))
            try tx.query("INSERT INTO reviewCards (item, task, slot, thing, hash) VALUES ('card-1', 'a', 'prices', NULL, ?)", [.text(prices.hash)])
        }
    }

    static let suite = TestSuite("lampd: a review the person must give, and nothing put to them (J4)", [

        // Theirs counts no requirement as a review path: only a pending interaction, an approval, a human
        // assignee, a participant or a monitor. Ours counts the requirement once each thing has its card.
        // theirs: server/src/routes/issues.ts (INVALID_AGENT_IN_REVIEW_DISPOSITION_MESSAGE, validReviewPaths) at dadbc495
        TestCase("J4: asked and nothing put to the person, the run may not send it to review, and is told which to put; with a card waiting, it may") { t in
            WorkF.with(t) { p in
                let run = try asked(p)
                let refused = C.work(p, ["review", "--item", "a"], as: run)
                t.expectEqual(refused.code, 3, refused.text)
                t.expect(refused.text.hasPrefix("invalid_issue_disposition") && refused.text.contains("The price list (prices)") && refused.text.contains("qualityReview"), refused.text)
                t.expectEqual(C.said(p, "a"), "in_progress cto one#1", "nothing moved")
                try card(p)
                let sent = C.work(p, ["review", "--item", "a"], as: run)
                t.expectEqual(sent.code, 0, sent.text)
                t.expectEqual(C.said(p, "a"), "in_review cto -")
            }
        },

        TestCase("J4: the person's Approve on work whose review is wanting is refused in their words: the thing by its name, no ids or keys, one full stop, and what to do") { t in
            WorkF.with(t) { p in
                let run = try asked(p)
                // In review however it came there (before this lane, by the requirement alone), its run ended.
                try Store.open(p).write { tx in
                    try tx.query("UPDATE work SET state = 'in_review', run = NULL WHERE item = 'a'")
                    _ = try tx.move(Engine.Run.self, run.id, seen: .running, event: .exited, by: "check")
                    _ = try tx.move(Engine.Run.self, run.id, seen: .settling, event: .succeed, by: "check")
                    try tx.query("UPDATE wakes SET state = 'delivered' WHERE item = 'a'")
                }
                t.expectEqual(C.said(p, "a"), "in_review cto -")
                do {
                    let said = try ReviewVerdict(paths: p).decide("a", .approve, note: nil, by: "mac", now: C.t0 + 100)
                    t.fail("approved: \(said)")
                } catch let refused as ReviewVerdict.Refused {
                    let text = refused.description
                    t.expect(text.contains("The price list") && text.lowercased().contains("send it back"), text)
                    for word in ["(prices)", "a is", "missing", "wanting", ".."] { t.expect(!text.contains(word), "\(word): \(text)") }
                    t.expect(text.hasSuffix(".") && !text.hasSuffix(".."), text)
                } catch { t.fail("\(error)") }
                t.expectEqual(C.said(p, "a"), "in_review cto -", "nothing moved")
            }
        },

        // The journey's first task (J4): «Close it» marked it done in the Inbox while lampd kept the work in review.
        TestCase("J4: Close it on work whose review is wanting is refused in the person's words, and the Inbox and the engine still agree") { t in
            WorkF.with(t) { p in
                let run = try asked(p)
                try Store.open(p).write { tx in
                    try tx.query("UPDATE work SET state = 'in_review', run = NULL WHERE item = 'a'")
                    _ = try tx.move(Engine.Run.self, run.id, seen: .running, event: .exited, by: "check")
                }
                var desk = ItemDesk(paths: p)
                desk.caller = { .person }
                let refused = try desk.take(RegistroAction(item: "a", verb: .close), device: "mac", now: C.t0 + 100)
                t.expect(refused?.why.contains("The price list") == true && refused?.why.contains("(prices)") == false, refused?.why ?? "taken")
                _ = try TaskLedger(paths: p).transact(now: C.t0 + 101) { try CheckoutDesk.follow($0, RegistroStore(paths: p).state()) }
                t.expectEqual(RegistroStore(paths: p).state()["a"]?.isOpen, true, "not done in the Inbox")
                t.expectEqual(C.said(p, "a"), "in_review cto -", "nor in the engine")
            }
        },

        TestCase("J4: Close it on work in review that needs nothing more closes the engine's work too") { t in
            WorkF.with(t) { p in
                C.team(p)
                _ = C.assign(p, "a", "cto")
                try Store.open(p).write { try $0.query("UPDATE work SET state = 'in_review', run = NULL WHERE item = 'a'") }
                var desk = ItemDesk(paths: p)
                desk.caller = { .person }
                t.expectNil(try desk.take(RegistroAction(item: "a", verb: .close), device: "mac", now: C.t0 + 100))
                _ = try TaskLedger(paths: p).transact(now: C.t0 + 101) { try CheckoutDesk.follow($0, RegistroStore(paths: p).state()) }
                t.expectEqual(RegistroStore(paths: p).state()["a"]?.isOpen, false)
                t.expectEqual(C.said(p, "a"), "done cto -")
            }
        },
    ])
}
