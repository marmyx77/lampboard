import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// What comes of the person's yes, on lampd (J4): the work a role makes under the first task they
/// gave carries that word, its role may not close it alone, and it comes back to them for a look
/// with what it made. And «Talk to the chief» while the first conversation is open starts nothing.
enum FromYourYesCircuitSuite {

    typealias H = FirstTaskHandOffSuite
    static let t0 = H.t0

    /// The environment of a run of writer's, as lampd gives it.
    static func run(_ id: String) -> [String: String] {
        RunScope(project: "shop", role: "writer", run: id).variables.compactMapValues { $0 }
    }

    /// `lampd item new` from a run, as lampd writes it: the run's own origin on it.
    static func made(_ p: LampDPaths, _ id: String, run: String, at: Date) -> String? {
        let words = ["new", "--kind", "decided", "--project", "shop", "--role", "writer", "--title", "Make the printable price list PDF", "--id", id]
        guard case .wrote(let events, _) = RegistroCommand.voce(words, now: at, origin: PersonsYes.origin(ofRun: run, paths: p)) else { return nil }
        try? RegistroStore(paths: p).append(events)
        if case .created(let item)? = events.first?.change { return item.origin }
        return nil
    }

    /// What it made, kept on it as `lampd item deliver` keeps it.
    static func deliver(_ p: LampDPaths, _ item: String, run: String?, at: Date) {
        let fields: [String: Engine.JSON] = ["type": .string("artifact"), "provider": .string("agent"), "externalId": .string("sha256:abc"),
                                             "title": .string("price-list.pdf")]
        guard let draft = ProductDraft.read(.object(fields)).draft else { return }
        _ = try? ProductDesk(paths: p).add(draft, item: item, run: run, now: at)
    }

    static func row(_ p: LampDPaths, _ item: String, at: Date) -> RegistroInboxJSON.RowPayload? {
        ItemReach.payload(paths: p, state: RegistroStore(paths: p).state(), now: at, heartbeat: at).rows.first { $0.id == item }
    }

    static let suite = TestSuite("lampd: what comes of the person's yes", [

        TestCase("J4: approved, made, delivered, and to the person: its role's word does not close it; their look does") { t in
            WorkF.with(t) { p in
                let m = H.machine(p)
                guard let (d, task) = H.start(t, m) else { return }
                H.exec(m, session: "ses-first", at: t0 + 10)
                H.yes(t, d, task)
                m.look(t0 + 50)
                // The run the yes woke makes the work it names: the person's word is written on it.
                let woken = H.exec(m, session: "ses-first", at: t0 + 60) { run in
                    t.expectEqual(made(p, "price-list", run: run, at: t0 + 61), task, "it comes from the first task they gave")
                    t.expectEqual(H.work(p, ["assign", "--item", "price-list", "--to", "writer"], run: run, at: t0 + 62).code, 0)
                }
                guard woken != nil else { return t.fail("the yes woke nobody: \(m.said())") }
                m.look(t0 + 300)
                // Its own run makes the file, and says it is done: refused, and told the way.
                let child = H.exec(m, session: "ses-child", at: t0 + 310) { run in
                    deliver(p, "price-list", run: run, at: t0 + 311)
                    let said = ProductCommand.files(["item", "resolve", "--item", "price-list", "--by", "writer"], paths: p, environment: Self.run(run), now: t0 + 312)
                    t.expect(said?.problem?.contains("comes from what the person said yes to (\(task))") == true, "refused: \(String(describing: said?.problem))")
                    t.expect(said?.problem?.contains("lampd work review --item price-list") == true, "and told the way: \(String(describing: said?.problem))")
                    let closing = ProductCommand.files(["item", "close", "--item", "price-list", "--reason", "done", "--by", "writer"], paths: p, environment: Self.run(run), now: t0 + 312)
                    t.expect(closing?.problem?.contains("said yes to") == true, "nor closed as done another way: \(String(describing: closing?.problem))")
                    // Handed over for the person's look: their look is the way, no card needed.
                    let review = H.work(p, ["review", "--item", "price-list"], run: run, at: t0 + 313)
                    t.expectEqual(review.code, 0, review.text)
                }
                guard child != nil else { return t.fail("the child never ran: \(m.said())") }
                t.expect(RegistroStore(paths: p).state()["price-list"]?.isOpen == true, "still open")
                t.expectEqual(H.row(p, "price-list")?.state, .inReview)
                // In To do, with the file it made, and never «Decided for you».
                let shown = row(p, "price-list", at: t0 + 400)
                t.expectEqual([shown?.place?.view, shown?.section], ["todo", "needsYou"])
                t.expectEqual(shown?.facts?.fromYou, task)
                t.expectEqual(shown?.facts?.review?.products.map(\.title), ["price-list.pdf"])
                t.expect(shown?.facts?.verbs.contains("approve") == true, "the person approves it, or asks for changes: \(shown?.facts?.verbs ?? [])")
                // The person's word is theirs to give.
                t.expectNil(PersonsYes.refusal("price-list", paths: p, asker: RequestAsker(isPerson: true)), "the person may")
            }
        },

        TestCase("J4: work part of the person's first task comes from it though nothing was written on it; work of nobody's yes is closed by its role as before") { t in
            WorkF.with(t) { p in
                let m = H.machine(p)
                guard let (d, task) = H.start(t, m) else { return }
                H.yes(t, d, task)
                H.made(p, "s-child", at: t0 + 1)
                t.expectNil(PersonsYes.origin("s-child", paths: p), "not yet part of it")
                _ = H.work(p, ["assign", "--item", "s-child", "--to", "writer"], run: task + "#1", at: t0 + 2)
                _ = H.work(p, ["part", "--item", "s-child", "--of", task], run: task + "#1", at: t0 + 3)
                t.expectEqual(PersonsYes.origin("s-child", paths: p), task)
                t.expectEqual(ProductCommand.files(["item", "resolve", "--item", "s-child", "--by", "writer"], paths: p, environment: run("shop-s-child#1"), now: t0 + 4)?.problem?.contains("said yes to") ,
                              true)
                t.expectEqual(row(p, "s-child", at: t0 + 5)?.facts?.fromYou, task, "the Inbox is told too")
                H.made(p, "s-other", at: t0 + 6)
                t.expectNil(ProductCommand.files(["item", "resolve", "--item", "s-other", "--by", "writer"], paths: p, environment: run("shop-s-other#1"), now: t0 + 7)?.problem,
                            "nobody's yes: its role's word, as before")
                t.expectNil(PersonsYes.origin(task, paths: p), "the first task itself comes from nothing")
            }
        },

        TestCase("J4: «Talk to the chief» while the first conversation is open goes to it, and starts nothing") { t in
            let p = InterviewLinkSuite.home()
            guard let task = InterviewLinkSuite.link(p).act(InterviewAsk(ask: "a", action: InterviewAction(verb: .start, project: "bakery", way: .ask))).wire?.task else { return t.fail("not started") }
            let talk = TeamFolderCommand.run(["team", "chat", "--project", "bakery", "--welcome"], paths: p, input: { Data() }, asker: .person, now: t0) ?? .init(text: "nil", code: -1)
            t.expectEqual(talk.code, 0, talk.text)
            t.expect(talk.text.contains(task), "it goes to the first conversation: \(talk.text)")
            t.expectEqual(((try? Store.open(p).read { try $0.all(Engine.Wake.self, where: "idempotencyKey LIKE 'chat-welcome:%'") }) ?? []).count, 0, "no welcome, no second task")
            t.expectNil(RegistroStore(paths: p).state()[ChatDesk.item("bakery")], "and no chat beside it")
            // Ended, the chat is the way again.
            t.expectNil(RoutineSuite.why { try InterviewDesk(paths: p, now: { t0 }).close(task, asker: .person) })
            let later = TeamFolderCommand.run(["team", "chat", "--project", "bakery", "--welcome"], paths: p, input: { Data() }, asker: .person, now: t0 + 60)
            t.expect(later?.text.contains("welcome asked of chief") == true, later?.text ?? "nil")
        },
    ])
}
