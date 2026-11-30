import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// One question for the version of a plan (A-I43). Cases of Paperclip's
/// `server/src/__tests__/native-plan-review-card.test.ts`.
enum PlanReviewSuite {

    typealias Q = RequestCircuitSuite
    typealias O = PlanReview.Outcome

    struct Plan {
        let lampd: RealLampD
        let spec: TaskSpec
        var review: PlanReview { PlanReview(paths: Q.desk(lampd).paths, planFile: { _ in "PLAN.md" }) }
        init?(_ t: Assertions) {
            guard let lampd = RealLampD(t) else { return nil }
            self.lampd = lampd
            spec = TaskSpec(id: "t", adapter: .claude, folder: RequestTargetSuite.folder(lampd), instructions: "Plan.")
        }
        func write(_ text: String) { RequestTargetSuite.write(text, spec.folder + "/PLAN.md") }
        func began(_ n: Int) { try? review.began("t", run: n, spec: spec) }
        func ended(_ n: Int, seen: String? = nil) -> O? { try? review.ended("t", run: n, spec: spec, project: "shop", role: "ceo", session: Q.agent, seen: seen, now: Date()) }
        /// A run that leaves the plan so.
        func run(_ n: Int, _ text: String?) -> O? {
            began(n)
            if let text { write(text) }
            return ended(n)
        }
        func cards(_ state: RequestState? = nil) -> [Engine.Request] {
            ((try? Q.store(lampd)?.read { try $0.all(Engine.Request.self, where: "kind = 'request_confirmation'", order: "createdAt, item") }) ?? []).filter { state == nil || $0.state == state }
        }
        func own(_ id: String, key: String) {
            let text = RequestTargetSuite.confirm(RequestTargetSuite.file(spec.folder), more: #","parallel":true,"idempotencyKey":"\#(key)","sourceRun":"t#1""#)
            lampd.run(["item", "new", "--project", "shop", "--role", "ceo", "--id", id, "--request", text, "--session", Q.agent])
        }
        func created(_ outcome: O?) -> String? { if case .created(let id)? = outcome { return id }; return nil }
        func revision(_ id: String) -> String? { RequestBound(Q.row(lampd, id)?.bound)?.whole?.target.revision }
    }

    static let suite = TestSuite("lampd: a plan's review", [

        // theirs: server/src/__tests__/native-plan-review-card.test.ts › Plan-mode review card on settle › opens exactly one review card for a recovered run's new plan revision
        TestCase("a run killed and the one that recovered: one question, bound to the plan as it is") { t in
            guard let p = Plan(t) else { return }
            p.began(1)
            guard let id = p.created(p.run(2, "v1")) else { return t.fail("none opened") }
            t.expectEqual(p.cards().map(\.item), [id])
            t.expectEqual([p.revision(id), Q.row(p.lampd, id)?.sourceRun, Q.state(p.lampd)[id]?.item.title], [RequestTargetSuite.sha("v1"), "t#2", "Approve the plan PLAN.md?"])
            t.expectEqual(Q.state(p.lampd)[id]?.isOpen, true)
            // What the killed one wrote is its own too.
            guard let q = Plan(t) else { return }
            q.began(1)
            q.write("by the killed one")
            t.expect(q.created(q.run(2, nil)) != nil, "left by a run that never ended")
        },

        // theirs: server/src/__tests__/native-plan-review-card.test.ts › Plan-mode review card on settle › does nothing when the agent already opened its plan card for the revision
        // theirs: server/src/__tests__/native-plan-review-card.test.ts › Plan-mode review card on settle › keeps run A's pending %s plan card as the gate when run B settles a Plan-mode conversation
        TestCase("the agent opened its own for this version, or an earlier run did: that is the one") { t in
            guard let p = Plan(t) else { return }
            p.began(1)
            p.write("v1")
            p.own("own", key: "confirm-plan-v1")
            t.expectEqual(p.ended(1), .pending("own"))
            t.expectEqual(p.run(2, nil), .pending("own"))
            t.expectEqual(p.cards().count, 1)
        },

        // theirs: server/src/__tests__/native-plan-review-card.test.ts › Plan-mode review card on settle › keeps one card across repeated and concurrent settles of the same and later runs
        TestCase("ended again, and by many at once: one question, one line of it") { t in
            guard let p = Plan(t) else { return }
            p.began(1)
            p.write("v1")
            p.began(2)
            let said = Q.Said()
            DispatchQueue.concurrentPerform(iterations: 6) { n in said.add(p.ended(n % 2 + 1).map { "\($0)" } ?? "threw") }
            _ = (p.ended(1), p.ended(2))
            t.expectEqual(said.all.filter { $0.hasPrefix("created") }.count, 1, "\(said.all)")
            t.expectEqual(p.cards().count, 1)
            let lines = RegistroStore(paths: Q.desk(p.lampd).paths).load().events.filter { if case .created = $0.change { return true }; return false }
            t.expectEqual(lines.count, 1)
        },

        // theirs: server/src/__tests__/native-plan-review-card.test.ts › Plan-mode review card on settle › opens a new card for the revision written after Request changes and leaves the old one unanswerable
        TestCase("changes asked: nothing new until there is a new version; then one, and the old is as it was answered") { t in
            guard let p = Plan(t), let old = p.created(p.run(1, "v1")) else { return t.fail("none") }
            t.expectEqual(Q.respond(p.lampd, old, #"{"decision":"reject","reason":"Name the file"}"#).code, 0)
            t.expectEqual(p.ended(1), .reviewed)
            guard let new = p.created(p.run(2, "v2")) else { return t.fail("none for v2") }
            t.expectEqual([Q.row(p.lampd, old)?.state, Q.row(p.lampd, new)?.state], [.rejected, .pending])
            t.expectEqual(p.revision(new), RequestTargetSuite.sha("v2"))
            t.expect(Q.respond(p.lampd, old, #"{"decision":"accept"}"#).code == 1, "the old one")
        },

        // theirs: server/src/__tests__/native-plan-review-card.test.ts › Plan-mode review card on settle › replaces a still-pending card for an older revision
        // theirs: server/src/__tests__/native-plan-review-card.test.ts › Plan-mode review card on settle › withdraws the agent's plan card for v1 when a recovered run writes v2, leaving one answerable card
        TestCase("a question about an older version, lampd's or the agent's, is withdrawn: one can be answered") { t in
            for mine in [true, false] {
                guard let p = Plan(t) else { return }
                p.began(1)
                p.write("v1")
                let old: String
                if mine { old = p.created(p.ended(1)) ?? "" } else { p.own("own", key: "v1"); old = "own" }
                guard let new = p.created(p.run(2, "v2")) else { return t.fail("none") }
                t.expectEqual(p.cards(.pending).map(\.item), [new])
                t.expectEqual([Q.row(p.lampd, old)?.state.rawValue, Q.state(p.lampd)[old]?.closed?.reason.rawValue], ["expired", "superseded"])
                t.expect(Q.respond(p.lampd, old, #"{"decision":"accept"}"#).code == 1, "not answered any more")
                t.expectEqual(Q.respond(p.lampd, new, #"{"decision":"accept"}"#).code, 0)
            }
        },

        // theirs: server/src/__tests__/native-plan-review-card.test.ts › Plan-mode review card on settle › never withdraws a newer revision's card from a delayed settle of an older one
        TestCase("an older run ended late withdraws nothing of a newer one's") { t in
            guard let p = Plan(t) else { return }
            p.began(1)
            p.write("v1")
            let seen = RequestTargetSuite.sha("v1")
            guard let new = p.created(p.run(2, "v2")) else { return t.fail("none") }
            t.expectEqual(p.ended(1, seen: seen), .notApplicable)
            t.expectEqual(p.cards().map { [$0.item, $0.state.rawValue] }, [[new, "pending"]])
        },

        // theirs: server/src/__tests__/native-plan-review-card.test.ts › Plan-mode review card on settle › keeps an unrelated confirmation opened after the plan ordinary: answering it never approves the plan
        // theirs: server/src/__tests__/native-plan-review-card.test.ts › Plan-mode review card on settle › leaves a card opened before plan binding existed answerable, and still opens the current plan's card
        TestCase("a confirmation about something else, or bound to nothing, is ordinary: its yes approves no plan, and the plan's own waits") { t in
            guard let p = Plan(t) else { return }
            p.began(1)
            t.expectEqual(Q.file(p.lampd, "rename", Q.confirm, role: "ceo").code, 0)
            p.write("v1")
            guard let id = p.created(p.ended(1)) else { return t.fail("none") }
            t.expectEqual(Q.respond(p.lampd, "rename", #"{"decision":"accept"}"#).code, 0)
            // Another file of the very same bytes, approved: it is not the plan.
            guard let q = Plan(t) else { return }
            RequestTargetSuite.write("v1", q.spec.folder + "/COPY.md")
            t.expectEqual(Q.file(q.lampd, "copy", RequestTargetSuite.confirm(RequestTargetSuite.file(q.spec.folder, "COPY.md")), role: "ceo").code, 0)
            t.expectEqual(Q.respond(q.lampd, "copy", #"{"decision":"accept"}"#).code, 0)
            t.expect(q.created(q.run(1, "v1")) != nil, "another file's yes")
            t.expectEqual(Q.row(p.lampd, id)?.state, .pending)
            t.expectEqual(p.ended(1), .pending(id))
        },

        // theirs: server/src/__tests__/native-plan-review-card.test.ts › Plan-mode review card on settle › reports a Plan-mode run with no plan, and leaves Standard tasks untouched
        // theirs: server/src/__tests__/native-plan-review-card.test.ts › Plan-mode review card on settle › does not put a person's own plan edit up for review
        TestCase("a run that should have planned and did not is said; a task that plans in no file is left alone; the person's own edit is not put to them") { t in
            guard let p = Plan(t) else { return }
            t.expectEqual(p.run(1, nil), .noPlan)
            let plain = PlanReview(paths: Q.desk(p.lampd).paths, planFile: { _ in nil })
            p.write("v1")
            t.expectEqual(try? plain.ended("t", run: 1, spec: p.spec, project: "shop", role: nil, session: nil, now: Date()), .notApplicable)
            t.expectEqual(p.cards().count, 0)
            guard let q = Plan(t) else { return }
            _ = q.run(1, nil)
            q.write("# My plan")
            t.expectEqual(q.run(2, nil), .notApplicable, "between two runs, the first ended")
            t.expectEqual(q.cards().count, 0)
            t.expect(q.created(q.run(3, "theirs")) != nil, "and the next the agent writes is")
        },

        // theirs: server/src/__tests__/native-plan-review-card.test.ts › Plan-mode review card on settle › current revision's card $status (by $by, dismissed $dismissed, later comment $laterComment) -> $outcome
        TestCase("every end this version's question may have: the person's own is an answer; what a rule or an agent ended is asked anew, once") { t in
            let ends: [(String, String, (Plan, String) -> Void)] = [
                ("pending", "pending", { _, _ in }),
                ("set aside", "pending", { p, id in p.lampd.run(["item", "dismiss", "--item", id, "--device", "iphone"]) }),
                ("a later word", "pending", { p, id in p.lampd.run(["item", "say", "--item", id, "--text", "Looking now", "--device", "iphone"]) }),
                ("accepted", "reviewed", { p, id in _ = Q.respond(p.lampd, id, #"{"decision":"accept"}"#) }),
                ("rejected", "reviewed", { p, id in _ = Q.respond(p.lampd, id, #"{"decision":"reject","reason":"No"}"#) }),
                ("skipped by the person", "reviewed", { p, id in p.lampd.run(["item", "skip", "--item", id, "--device", "iphone"]) }),
                ("withdrawn by its agent", "created", { p, id in p.lampd.run(["item", "withdraw", "--item", id], session: Q.agent); _ = p.lampd.run(["round"]) }),
                ("expired by a rule", "created", { p, id in
                    try? RegistroStore(paths: Q.desk(p.lampd).paths).append([RegistroEvent(at: Date(), .closed(item: id, reason: .expiredHeld, by: "lampd"))])
                    _ = try? Q.desk(p.lampd).reconcile(Q.state(p.lampd), now: Date())
                }),
            ]
            for (name, wanted, end) in ends {
                guard let p = Plan(t), let id = p.created(p.run(1, "v1")) else { return t.fail("none") }
                end(p, id)
                let first = p.run(2, nil)
                t.expect("\(first.map { "\($0)" } ?? "threw")".hasPrefix(wanted), "\(name): \(String(describing: first))")
                let again = p.run(3, nil)
                t.expect("\(again.map { "\($0)" } ?? "threw")".hasPrefix(wanted == "created" ? "pending" : wanted), "\(name) again: \(String(describing: again))")
                t.expectEqual(p.cards(.pending).count, wanted == "reviewed" ? 0 : 1, name)
                if let new = p.created(first) { t.expect(new != id, name) }
            }
        },

        // theirs: server/src/__tests__/native-plan-review-card.test.ts › Plan-mode review card on settle › $name
        TestCase("what the run left: a question of its own that still holds is the one thing asked; one overtaken, set aside, or about something else is not") { t in
            func plan(_ setUp: (Plan) -> Void) -> String {
                guard let p = Plan(t) else { return "" }
                RequestTargetSuite.run(p.lampd, "t", .succeeded, folder: p.spec.folder)
                p.began(1)
                setUp(p)
                p.write("v1")
                let first = p.ended(1), again = p.ended(1)
                if case .created? = first, case .pending? = again {} else if first != again { t.fail("\(String(describing: first)) then \(String(describing: again))") }
                return first.map { "\($0)".components(separatedBy: "(")[0] } ?? "threw"
            }
            func asks(_ p: Plan, by task: String = "t") { _ = RequestTaskSuite.ask(p.lampd, "q", Q.question("q", "Which?"), of: task) }
            t.expectEqual(plan { asks($0) }, "pending", "a current question")
            t.expectEqual(plan { p in asks(p); p.lampd.run(["item", "say", "--item", "q", "--text", "Use A", "--device", "iphone"]) }, "created", "overtaken by a word")
            t.expectEqual(plan { p in asks(p); p.lampd.run(["item", "dismiss", "--item", "q", "--device", "iphone"]) }, "created", "set aside")
            t.expectEqual(plan { p in RequestTargetSuite.run(p.lampd, "u", .succeeded); asks(p, by: "u") }, "created", "another run's")
            t.expectEqual(plan { p in _ = Q.file(p.lampd, "c", Q.confirm, role: "ceo"); _ = Q.respond(p.lampd, "c", #"{"decision":"reject","reason":"No"}"#) }, "created", "somebody else's confirmation")
        },

        // theirs: server/src/__tests__/native-plan-review-card.test.ts › Plan-mode review card on settle › opens exactly one card for the current revision when settles race across a revision change
        TestCase("many ends at once across a change of the plan: one question, for the version there is") { t in
            for round in 0..<4 {
                guard let p = Plan(t) else { return }
                _ = p.run(1, "v1")
                for n in 2...5 { p.began(n) }
                p.write("v2 of \(round)")
                DispatchQueue.concurrentPerform(iterations: 4) { n in _ = p.ended(n + 2) }
                t.expectEqual(p.cards(.pending).compactMap { p.revision($0.item) }, [RequestTargetSuite.sha("v2 of \(round)")])
            }
        },
    ])
}
