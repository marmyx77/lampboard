import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Who gives the verdict on a piece of work in review (A-I27): its rule, read again at every verb
/// that gives one, and review cards each reviewer answers on their own. Cases of Paperclip's
/// `issue-review-policy` (policy) and `issue-stalled-review-decision-routes` (stalled).
enum ReviewRuleSuite {

    typealias Q = RequestCircuitSuite
    typealias A = AgentAnswerSuite
    typealias R = ReportLoopSuite
    typealias C = CheckoutSuite

    /// `w`, a piece of work in review that engineer's run `e1#1` handed over.
    static func reviewing(_ lampd: RealLampD, policy: ResolverPolicy = .anyone, handedOver: Bool = true) {
        DecisionCircuitSuite.piece(lampd, "w", state: .inReview)
        let now = Date()
        try? Q.store(lampd)?.write { tx in
            _ = try tx.claim(Engine.Work.self, "w", column: "version", seen: .int(1), set: ["role": .text("engineer")], by: "test")
            let spec = TaskSpec(id: "e1", adapter: .claude, folder: "/w/shop", instructions: "x")
            try tx.insert(Engine.Execution(id: "e1", item: "w", origin: "auto", status: "ready", spec: spec, createdAt: now, updatedAt: now))
            // Its run handed it over and ended: nothing else looks after it (A-A18).
            var run = Engine.Run(execution: "e1", n: 1, state: .succeeded, unit: "u", account: "a", at: now)
            run.endedAt = now
            try tx.insert(run)
            if handedOver { try WorkReviewDesk.handedOver(tx, "w", by: "shop/engineer") }
            if policy != .anyone { try WorkReviewDesk.set(tx, "w", policy, by: "you") }
        }
    }

    /// A review card of engineer's, to one reviewer: the person when `to` is nil.
    static func card(_ lampd: RealLampD, _ id: String, to: String?) -> RealLampD.Out {
        let addressee = to.map { #""addressee":"\#($0)","# } ?? ""
        let text = #"{"kind":"request_confirmation",\#(addressee)"parallel":true,"payload":{"version":1,"prompt":"Is build 12 good to ship?","target":{"type":"custom","key":"completion_review"}}}"#
        return R.ask(lampd, id, text, run: "e1#1")
    }

    static let yes = #"{"decision":"accept"}"#
    static func standing(_ lampd: RealLampD) -> WorkReviewRule.Standing? { try? Q.store(lampd)?.read { try WorkReviewDesk.standing($0, "w") } }
    static func resolve(_ lampd: RealLampD, role: String, run: String) -> RealLampD.Out {
        A.asRun(lampd, project: "shop", role: role, run: run, ["item", "resolve", "--item", "w"])
    }

    static let suite = TestSuite("lampd: who reviews a piece of work", rule + status + cards)

    // MARK: the rule alone

    static let rule: [TestCase] = [
        // theirs: server/src/__tests__/issue-review-policy.test.ts › issue review verdict policy › does no database work for the default anyone policy
        // theirs: server/src/__tests__/issue-review-policy.test.ts › issue review verdict policy › uses authenticated principal type for human_only
        TestCase("policy :84 and :224: anyone lets everybody; human_only the person alone, whoever handed it over") { t in
            t.expectNil(WorkReviewRule.refusal(.agent("shop/engineer"), .init(policy: .anyone, requester: "shop/engineer")))
            t.expectNil(WorkReviewRule.refusal(.person, .init(policy: .humanOnly)))
            t.expect(WorkReviewRule.refusal(.agent("shop/qa"), .init(policy: .humanOnly, requester: "shop/engineer"))?.contains("Only the person") == true)
        },
        // theirs: server/src/__tests__/issue-review-policy.test.ts › issue review verdict policy › blocks the in-review requester under not_creator and admits another agent
        TestCase("policy :97: not_creator keeps out who handed it over and admits another; with nobody known, nobody passes") { t in
            let known = WorkReviewRule.Standing(policy: .notCreator, requester: "shop/engineer")
            t.expect(WorkReviewRule.refusal(.agent("shop/engineer"), known)?.contains("does not also approve") == true)
            t.expectNil(WorkReviewRule.refusal(.agent("shop/qa"), known))
            t.expectNil(WorkReviewRule.refusal(.person, known))
            t.expect(WorkReviewRule.refusal(.person, .init(policy: .notCreator))?.contains("not known who") == true)
            t.expectEqual(WorkReviewRule.restriction(known), ResolverPolicy.Restriction(.notCreator, excluded: .agent("shop/engineer"), isReview: true))
            t.expectEqual(WorkReviewRule.restriction(.init(policy: .notCreator))?.excluded, .unknown)
            t.expectNil(WorkReviewRule.restriction(.init()))
        },
        // theirs: server/src/__tests__/issue-review-policy.test.ts › issue review verdict policy › classifies only confirmations created by the review requester as review verdicts
        // theirs: server/src/__tests__/issue-review-policy.test.ts › issue review verdict policy › classifies an unbound legacy confirmation only when the review requester created it
        TestCase("policy :170 and :201: a verdict is a request of who handed it over, while it is in review; with nobody known, none") { t in
            let known = WorkReviewRule.Standing(policy: .humanOnly, requester: "shop/engineer")
            t.expect(WorkReviewRule.isVerdict(creator: "shop/engineer", inReview: true, known))
            t.expect(!WorkReviewRule.isVerdict(creator: "shop/qa", inReview: true, known), "an unrelated writer's stays its own")
            t.expect(!WorkReviewRule.isVerdict(creator: "shop/engineer", inReview: false, known))
            t.expect(!WorkReviewRule.isVerdict(creator: "shop/engineer", inReview: true, .init(policy: .humanOnly)))
        },
        // theirs: server/src/__tests__/issue-review-policy.test.ts › issue review verdict policy › ignores later in-review snapshots that did not record a status transition
        TestCase("policy :130: handed over by a run, who did is written; written again only when it moves into review again") { t in
            WorkF.with(t) { p in
                C.team(p)
                t.expectEqual(C.assign(p, "a", "cto"), 0)
                let one = C.going(p, "one", role: "cto")
                t.expectEqual(C.work(p, ["take", "--item", "a"], as: one).code, 0)
                // Paperclip's order (A-M07, routes/issues.ts#assertInReviewReviewPath): somebody has the
                // next step before the work is handed over; here a check set on it.
                t.expectEqual(C.work(p, ["review", "--item", "a"], as: one).code, 3, "nobody would look at it yet")
                _ = try MonitorDesk(paths: p).set(ItemMonitor(item: "a", project: "shop", role: "cto", nextAt: Date().addingTimeInterval(3600), setBy: "shop/cto"), now: Date())
                t.expectEqual(C.work(p, ["review", "--item", "a"], as: one).code, 0)
                t.expectEqual(try Store.open(p).read { try WorkReviewDesk.standing($0, "a") }.requester, "shop/cto")
                try Store.open(p).write { try WorkReviewDesk.handedOver($0, "a", by: "shop/qa") }
                t.expectEqual(C.work(p, ["review", "--item", "a"], as: one).code, 3, "not its run's any more: nothing moved")
                t.expectEqual(try Store.open(p).read { try WorkReviewDesk.standing($0, "a") }.requester, "shop/qa")
            }
        },
        // theirs: server/src/__tests__/issue-stalled-review-decision-routes.test.ts › stalled review decision routes › does not let an excluded actor relax an existing review policy in a separate patch
        // theirs: server/src/__tests__/issue-stalled-review-decision-routes.test.ts › stalled review decision routes › does not let an agent bypass human_only by relaxing reviewPolicy in the verdict patch
        TestCase("stalled :439 and :369: a run does not loosen the rule, it only tightens it; the person sets any") { t in
            WorkF.with(t) { p in
                C.team(p)
                t.expectEqual(C.assign(p, "a", "cto"), 0)
                let one = C.going(p, "one", role: "cto")
                t.expectEqual(C.work(p, ["take", "--item", "a"], as: one).code, 0)
                t.expectEqual(C.work(p, ["review-policy", "--item", "a", "--policy", "human_only"]).code, 0)
                let loosen = C.work(p, ["review-policy", "--item", "a", "--policy", "anyone"], as: one)
                t.expectEqual(loosen.code, 2)
                t.expect(loosen.text.contains("review_policy_denied"), loosen.text)
                t.expectEqual(try Store.open(p).read { try WorkReviewDesk.standing($0, "a") }.policy, .humanOnly, "as it was")
                t.expectEqual(C.work(p, ["review-policy", "--item", "a", "--policy", "not_creator"]).code, 0, "the person loosens it")
                t.expectEqual(C.work(p, ["review-policy", "--item", "a", "--policy", "human_only"], as: one).code, 0, "a run tightens it")
                t.expectEqual(C.work(p, ["review-policy", "--item", "a", "--policy", "nobody"]).code, 2)
                t.expect(C.work(p, ["show", "--item", "a", "--json"]).text.contains(#""reviewPolicy":"human_only""#))
            }
        },
    ]

    // MARK: a verdict given as done

    static let status: [TestCase] = [
        // theirs: server/src/__tests__/issue-stalled-review-decision-routes.test.ts › stalled review decision routes › enforces not_creator for status verdicts and admits another agent
        TestCase("stalled :298: under not_creator who handed it over does not say it done; another role is not kept out by the rule") { t in
            guard let lampd = A.home(t) else { return }
            reviewing(lampd, policy: .notCreator)
            let mine = resolve(lampd, role: "engineer", run: "e1#2")
            t.expect(mine.code != 0, mine.out)
            t.expect(mine.err.contains("review_policy_denied") && mine.err.contains("does not also approve"), mine.err)
            t.expect(Q.state(lampd)["w"]?.isOpen == true, "still open")
            t.expect(!resolve(lampd, role: "qa", run: "q1#1").err.contains("review_policy_denied"))
        },
        // theirs: server/src/__tests__/issue-stalled-review-decision-routes.test.ts › stalled review decision routes › enforces human_only from the authenticated principal and admits a user
        TestCase("stalled :339: under human_only no role says it done, and the person's verdict is taken") { t in
            guard let lampd = A.home(t) else { return }
            reviewing(lampd, policy: .humanOnly)
            let agent = resolve(lampd, role: "qa", run: "q1#1")
            t.expect(agent.code != 0 && agent.err.contains("review_policy_denied") && agent.err.contains("Only the person"), agent.err)
            t.expectEqual(DecisionCircuitSuite.work(lampd, "w")?.state, .inReview)
            let person = lampd.run(["work", "verdict", "--item", "w", "--approve"])
            t.expectEqual(person.code, 0, person.out)
            t.expectEqual(DecisionCircuitSuite.work(lampd, "w")?.state, .done)
        },
        TestCase("under not_creator with nobody known to have handed it over, even the person's verdict waits: it is handed over again first") { t in
            guard let lampd = A.home(t) else { return }
            reviewing(lampd, policy: .notCreator, handedOver: false)
            let person = lampd.run(["work", "verdict", "--item", "w", "--approve"])
            t.expectEqual(person.code, 2)
            t.expect(person.out.contains("not known who") && person.out.contains("review_policy_denied"), person.out)
            t.expectEqual(DecisionCircuitSuite.work(lampd, "w")?.state, .inReview)
        },
    ]

    // MARK: review cards

    static let cards: [TestCase] = [
        // theirs: server/src/__tests__/issue-stalled-review-decision-routes.test.ts › stalled review decision routes › enforces not_creator when accepting or rejecting pending review interactions
        TestCase("stalled :466: a review card under not_creator is answered by another role; its own asker is kept out") { t in
            guard let lampd = A.home(t) else { return }
            reviewing(lampd, policy: .notCreator)
            t.expectEqual(card(lampd, "c1", to: "shop/qa").code, 0)
            R.ended(lampd, "e1")
            let own = A.reply(lampd, "c1", project: "shop", role: "engineer", run: "e1#2", yes)
            t.expect(own.code != 0, own.out)
            let qa = A.reply(lampd, "c1", project: "shop", role: "qa", run: "q1#1", yes)
            t.expectEqual(qa.code, 0, qa.err)
            t.expectEqual(Q.row(lampd, "c1")?.state, .accepted)
        },
        TestCase("the rule is read again when the card is answered: made the person's after it was asked, a role's yes is refused and the person's taken") { t in
            guard let lampd = A.home(t) else { return }
            reviewing(lampd)
            t.expectEqual(card(lampd, "c1", to: "shop/qa").code, 0)
            R.ended(lampd, "e1")
            t.expectEqual(lampd.run(["work", "review-policy", "--item", "w", "--policy", "human_only"]).code, 0)
            let listed = A.asRun(lampd, project: "shop", role: "qa", run: "q1#1", ["item", "list", "--answerable"])
            t.expect(!listed.out.contains("\"c1\""), listed.out)
            let qa = A.reply(lampd, "c1", project: "shop", role: "qa", run: "q1#1", yes)
            t.expect(qa.code != 0 && qa.err.contains("interaction_human_only"), qa.err)
            t.expectEqual(Q.row(lampd, "c1")?.state, .pending)
            t.expectEqual(Q.respond(lampd, "c1", yes).code, 0)
            t.expectEqual(DecisionCircuitSuite.work(lampd, "w")?.state, .done)
        },
        // theirs: server/src/services/issue-thread-interactions.ts#acceptRequestConfirmation › "Each explicit reviewer must be able to answer independently" (no unit case upstream; adapted)
        TestCase("two reviewers, a role and the person: the first yes cancels nothing and moves nothing; the last makes it done") { t in
            guard let lampd = A.home(t) else { return }
            reviewing(lampd)
            t.expectEqual(card(lampd, "c1", to: "shop/qa").code, 0)
            t.expectEqual(card(lampd, "c2", to: nil).code, 0)
            R.ended(lampd, "e1")
            t.expectEqual(A.reply(lampd, "c1", project: "shop", role: "qa", run: "q1#1", yes).code, 0)
            t.expectEqual(Q.row(lampd, "c2")?.state, .pending, "the person's card still waits")
            t.expectEqual(DecisionCircuitSuite.work(lampd, "w")?.state, .inReview)
            let said = Q.respond(lampd, "c2", yes)
            t.expectEqual(said.code, 0, said.err)
            t.expectEqual(DecisionCircuitSuite.work(lampd, "w")?.state, .done)
            t.expect(Q.state(lampd)["w"]?.isOpen == false, "closed with it")
        },
        TestCase("a no from either reviewer gives it back to its role; a review the task requires and still wants turns the last yes into to do") { t in
            guard let lampd = A.home(t) else { return }
            reviewing(lampd)
            t.expectEqual(card(lampd, "c1", to: nil).code, 0)
            R.ended(lampd, "e1")
            t.expectEqual(Q.respond(lampd, "c1", #"{"decision":"reject","reason":"The header is wrong"}"#).code, 0)
            t.expectEqual(DecisionCircuitSuite.work(lampd, "w")?.state, .todo)
            guard let other = A.home(t) else { return }
            reviewing(other)
            t.expectEqual(other.run(["item", "require", "--item", "w", "--deliverable", "notes=Release notes"]).code, 0)
            t.expectEqual(card(other, "c1", to: nil).code, 0)
            R.ended(other, "e1")
            t.expectEqual(Q.respond(other, "c1", yes).code, 0)
            t.expectEqual(DecisionCircuitSuite.work(other, "w")?.state, .todo)
            t.expect(Q.state(other)["w"]?.isOpen == true, "not closed: its review is wanting")
        },
    ]
}
