import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The person's verdict on work in review by the roads the apps use (A-A18, A-W02, A-W13): the
/// Inbox row a real `lampd` sends carries the work and what it made (`facts.review`), the Mac's
/// verb over its link runs the verdict on the node, and the phone's words are the same verdict.
enum ReviewRoadsSuite {

    typealias Q = RequestCircuitSuite
    typealias A = AgentAnswerSuite
    typealias R = ReportLoopSuite

    static func paths(_ lampd: RealLampD) -> LampDPaths { LampDPaths.current(environment: ["HOME": lampd.home, "LAMPBOARD_HOME": lampd.home]) }

    /// The row of `item` in what `lampd inbox --json` prints, decoded as the apps decode it.
    static func row(_ lampd: RealLampD, _ item: String) -> RegistroInboxJSON.RowPayload? {
        let out = lampd.run(["inbox", "--json"])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let payload = try? decoder.decode(RegistroInboxJSON.Payload.self, from: Data(out.out.utf8)) else { return nil }
        return InboxList.rows(payload).first { $0.id == item }
    }

    static func desk(_ lampd: RealLampD) -> ItemDesk {
        var desk = ItemDesk(paths: paths(lampd))
        desk.caller = { .person }
        return desk
    }

    static let suite = TestSuite("lampd: the verdict's roads", [
        // theirs: server/src/services/attention.ts#attentionService at dadbc495 (A-A18: the review row; no case upstream for the payload, adapted)
        TestCase("the Inbox row of work in review carries its work, its role and what it made, offers the three verbs, and is in To do") { t in
            guard let lampd = A.home(t), let product = R.inReview(lampd) else { return t.fail("no product") }
            guard let row = row(lampd, "w") else { return t.fail("no row w in the Inbox") }
            t.expectEqual(row.facts?.review?.work, "in_review")
            t.expectEqual(row.facts?.review?.role, "engineer")
            t.expectEqual(row.facts?.review?.products.map(\.id), [product])
            t.expectEqual(row.facts?.review?.products.first?.status, "ready_for_review")
            t.expectEqual(row.facts?.review?.products.first?.reviewState, "needs_review")
            t.expectEqual(row.facts?.review?.products.first?.url, "https://example.com/notes")
            t.expectEqual(row.facts?.review?.products.first?.kind, "document")
            for verb in ["approve", "request_changes", "send_back"] { t.expect(row.facts?.verbs.contains(verb) == true, "\(verb) in \(row.facts?.verbs ?? [])") }
            t.expectEqual(row.place?.view, "todo")
            t.expectEqual(row.place?.group, "decide")
        },
        TestCase("work not in review carries its state and offers no verdict; an item with no work and nothing made carries no review") { t in
            guard let lampd = A.home(t) else { return t.fail("no home") }
            DecisionCircuitSuite.piece(lampd, "todo", state: .todo)
            lampd.run(["item", "new", "--project", "shop", "--kind", "question", "--title", "Plain", "--id", "plain"])
            guard let todo = row(lampd, "todo") else { return t.fail("no row todo") }
            t.expectEqual(todo.facts?.review?.work, "todo")
            t.expect(todo.facts?.verbs.contains("approve") == false, "\(todo.facts?.verbs ?? [])")
            t.expectNil(row(lampd, "plain")?.facts?.review)
        },
        // theirs: server/src/__tests__/issue-stalled-review-decision-routes.test.ts › stalled review decision routes › persists request-changes notes as attributed comments and only wakes with a typed reference
        TestCase("the Mac's «Request changes» over its link: the work stays its role's in progress, what it made is changes_requested, the note is the person's from the Mac, its role woken") { t in
            guard let lampd = A.home(t), let product = R.inReview(lampd) else { return t.fail("no product") }
            let refused = try? desk(lampd).take(RegistroAction(item: "w", verb: .requestChanges, text: "Fix the header."), device: "mac", now: Date())
            t.expectNil(refused ?? nil, "\(String(describing: refused))")
            t.expectEqual(DecisionCircuitSuite.work(lampd, "w")?.state, .inProgress)
            t.expectEqual(R.productState(lampd, product), .changesRequested)
            let said = Q.state(lampd)["w"]?.thread.last?.message
            t.expectEqual(said?.text, "Fix the header.")
            t.expectEqual(said?.device, "mac")
            t.expectEqual(R.wakes(lampd, "engineer").first?.reason, WakeReason.changesRequested.rawValue)
            t.expect(row(lampd, "w")?.facts?.verbs.contains("approve") == false, "no verdict offered once it is given")
        },
        TestCase("the Mac's «Approve»: done, approved, closed; a second verdict on it is refused and changes nothing") { t in
            guard let lampd = A.home(t), let product = R.inReview(lampd) else { return t.fail("no product") }
            t.expectNil((try? desk(lampd).take(RegistroAction(item: "w", verb: .approve), device: "mac", now: Date())) ?? nil)
            t.expectEqual(DecisionCircuitSuite.work(lampd, "w")?.state, .done)
            t.expectEqual(R.productState(lampd, product), .approved)
            t.expect(Q.state(lampd)["w"]?.isOpen == false, "closed")
            let again = (try? desk(lampd).take(RegistroAction(item: "w", verb: .sendBack), device: "mac", now: Date())) ?? nil
            t.expect(again?.why.contains("not in review") == true, "\(String(describing: again))")
            t.expectEqual(DecisionCircuitSuite.work(lampd, "w")?.state, .done)
        },
        // theirs: server/src/__tests__/issue-stalled-review-decision-routes.test.ts › stalled review decision routes › denies agents, viewers, and cross-company users without exposing issue existence
        TestCase("over the link too: an agent gives no verdict, and changes with no note are refused before anything moves") { t in
            guard let lampd = A.home(t), R.inReview(lampd) != nil else { return t.fail("no product") }
            var agent = desk(lampd)
            agent.caller = { .agent("a run of shop") }
            t.expect(((try? agent.take(RegistroAction(item: "w", verb: .approve), device: "mac", now: Date())) ?? nil) != nil, "an agent's verdict is refused")
            let bare = (try? desk(lampd).take(RegistroAction(item: "w", verb: .requestChanges, text: "  "), device: "mac", now: Date())) ?? nil
            t.expect(bare?.why.contains("note") == true, "\(String(describing: bare))")
            t.expectEqual(DecisionCircuitSuite.work(lampd, "w")?.state, .inReview)
        },
        TestCase("the phone's words for the three verbs are `lampd item` verbs, read back as the person's verdict from the phone") { t in
            guard let lampd = A.home(t), let product = R.inReview(lampd) else { return t.fail("no product") }
            for verb in ItemReview.verbs {
                let words = NodeAction.itemArguments(RegistroAction(item: "w", verb: verb, text: verb == .requestChanges ? "Shorter" : nil))
                    .split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
                t.expectEqual(RegistroCommand.action(words)?.action.verb, verb, words.joined(separator: " "))
                t.expectEqual(RegistroCommand.action(words)?.device, "phone")
                t.expectNil(RegistroCommand.action(words, inSession: true), "inside a conversation nobody speaks as the person")
                t.expectEqual(LampDArguments.check(["item"] + words), .run, words.joined(separator: " "))
            }
            let words = NodeAction.itemArguments(RegistroAction(item: "w", verb: .requestChanges, text: "Shorter"))
                .split(separator: " ").map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
            let out = lampd.run(["item"] + words)
            t.expectEqual(out.code, 0, out.out)
            t.expectEqual(R.productState(lampd, product), .changesRequested)
            t.expectEqual(Q.state(lampd)["w"]?.thread.last?.message.device, "phone")
        },
    ])
}
