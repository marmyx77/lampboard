import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// A piece of work in review that nothing looks after is stalled, and its verdict is the
/// person's on its row; one that something looks after is answered there (A-A18). Cases of
/// Paperclip's `issue-review-attention` and `issue-stalled-review-decision-routes`.
enum ReviewStallSuite {

    typealias Q = RequestCircuitSuite
    typealias A = AgentAnswerSuite
    typealias R = ReportLoopSuite

    static func review(_ lampd: RealLampD, _ item: String = "w") -> ItemReview? { ReviewFacts.read(Q.desk(lampd).paths)[item] }
    static func sql(_ lampd: RealLampD, _ text: String) { DecisionCircuitSuite.sql(lampd, text) }
    static let goOn = #""continuationPolicy":"wake_assignee""#
    /// Its run going again, as this check's own process: the caller of the lampd it calls.
    static func running(_ lampd: RealLampD) {
        sql(lampd, "UPDATE runs SET state = 'running', endedAt = NULL, project = 'shop', role = 'engineer', pid = \(getpid()), processStart = '\(RunIdentity.of(getpid()).column ?? "")' WHERE execution = 'e1'")
    }

    static let suite = TestSuite("lampd: a review nothing looks after", [

        // theirs: server/src/__tests__/issue-review-attention.test.ts › issue review attention › surfaces a pathless agent-owned review as stalled and a queued recovery as covered
        TestCase("attention :110: a review with no path is stalled and takes the three verbs; a wake of its role covers it") { t in
            guard let lampd = A.home(t), R.inReview(lampd) != nil else { return t.fail("no review") }
            t.expectEqual(review(lampd)?.stalled, true)
            t.expectNil(review(lampd)?.path)
            t.expect(review(lampd)?.awaitsVerdict == true, "the verdict is the person's, on the row")
            try? Q.store(lampd)?.write { tx in
                _ = try WakeDesk.request(tx, WakeDesk.make(.init(project: "shop", role: "engineer"), .commented, source: .onDemand, item: "w", by: .person, "you", at: tx.at))
            }
            t.expectEqual(review(lampd)?.stalled, false)
            t.expectEqual(review(lampd)?.path, ItemReview.Path.wake.rawValue)
            t.expect(review(lampd)?.awaitsVerdict == false, "answered where it is looked after")
        },
        // theirs: server/src/__tests__/issue-review-attention.test.ts › issue review attention › reports every healthy review path as covered
        TestCase("attention :146: a request asked from the work, a run going, a monitor, a recovery: each covers it, by its kind") { t in
            guard let lampd = A.home(t) else { return }
            ReviewRuleSuite.reviewing(lampd)
            t.expectEqual(review(lampd)?.stalled, true, "its run ended: nothing")
            t.expectEqual(ReviewRuleSuite.card(lampd, "c1", to: "shop/qa").code, 0)
            t.expectEqual(review(lampd)?.path, "request")
            t.expectEqual(review(lampd)?.pathItem, "c1")
            sql(lampd, "UPDATE requests SET state = 'accepted' WHERE item = 'c1'")
            sql(lampd, "UPDATE runs SET state = 'running', endedAt = NULL WHERE execution = 'e1'")
            t.expectEqual(review(lampd)?.path, "run")
            sql(lampd, "UPDATE runs SET state = 'succeeded' WHERE execution = 'e1'")
            sql(lampd, "INSERT INTO itemMonitors (item, nextAt, monitorJson) VALUES ('w', '2099-01-01T00:00:00.000Z', '{}')")
            t.expectEqual(review(lampd)?.path, "monitor")
            sql(lampd, "UPDATE itemMonitors SET nextAt = '2000-01-01T00:00:00.000Z'")
            t.expectEqual(review(lampd)?.stalled, true, "a monitor whose time is past looks after nothing")
            sql(lampd, """
                INSERT INTO recoveryActions (id, project, item, cause, fingerprint, owner, nextAction, state, attempts, maxAttempts, offersRetry, createdAt, updatedAt)
                VALUES ('r1', 'shop', 'w', 'review_path_lost', 'f', 'lampd', 'Restore the review path', 'active', 0, 3, 0, '2026-01-01T00:00:00.000Z', '2026-01-01T00:00:00.000Z')
                """)
            // A recovery covers it only when it will act (retries on, D410): off, the review is stalled.
            t.expectEqual(review(lampd)?.stalled, true, "a recovery that will not act looks after nothing")
            sql(lampd, "INSERT INTO engineSettings (name, value, by, at) VALUES ('automaticRetries', 'on', 'you', '2026-01-01T00:00:00.000Z')")
            t.expectEqual(review(lampd)?.path, "recovery")
        },
        // theirs: server/src/__tests__/issue-stalled-review-decision-routes.test.ts › stalled review decision routes › rejects stale or covered reviews and serializes concurrent decisions
        TestCase("stalled :590, covered: a verdict on a review a request looks after is refused, and nothing moves; stalled again, it is taken") { t in
            guard let lampd = A.home(t) else { return }
            ReviewRuleSuite.reviewing(lampd)
            t.expectEqual(ReviewRuleSuite.card(lampd, "c1", to: "shop/qa").code, 0)
            let covered = lampd.run(["work", "verdict", "--item", "w", "--approve"])
            t.expectEqual(covered.code, 2)
            t.expect(covered.out.contains("looked after already") && covered.out.contains("c1"), covered.out)
            t.expectEqual(DecisionCircuitSuite.work(lampd, "w")?.state, .inReview)
            sql(lampd, "UPDATE requests SET state = 'cancelled' WHERE item = 'c1'")
            t.expectEqual(review(lampd)?.stalled, true)
            t.expectEqual(lampd.run(["work", "verdict", "--item", "w", "--approve"]).code, 0)
            t.expectEqual(DecisionCircuitSuite.work(lampd, "w")?.state, .done)
        },
        // theirs: server/src/__tests__/issue-dependency-wakeups-routes.test.ts › issue dependency wakeups in issue routes › wakes dependents when the final blocker transitions to done
        TestCase("A-A18, E-W16: the person's approve completes the work as resolve does: its moment of done is written, and what waits on it is woken") { t in
            guard let lampd = A.home(t) else { return }
            DecisionCircuitSuite.piece(lampd, "p")
            ReviewRuleSuite.reviewing(lampd)
            let depends = lampd.run(["work", "depends", "--item", "p", "--on", "w"])
            t.expectEqual(depends.code, 0, depends.out + depends.err)
            let approve = lampd.run(["work", "verdict", "--item", "w", "--approve"])
            t.expectEqual(approve.code, 0, approve.out + approve.err)
            t.expectEqual(DecisionCircuitSuite.work(lampd, "w")?.state, .done)
            let doneAt = try? Q.store(lampd)?.read { try $0.fact("w")["doneAt"]?.text }
            t.expect(doneAt != nil, "no doneAt for w")
            // The engine's own look at what waited (E-W16), as its clock runs it between two rounds.
            _ = try? TaskLedger(paths: Q.desk(lampd).paths).transact(now: Date()) { tx in try WakeRound.dependencies(tx, enabled: ["shop"], automatic: false) }
            let woken = R.wakes(lampd, "ceo").filter { $0.reason == WakeReason.blockersResolved.rawValue && $0.item == "p" }
            t.expectEqual(woken.count, 1, "\(R.wakes(lampd, "ceo").map { "\($0.reason) \($0.item ?? "-")" })")
        },
        // theirs: server/src/services/issue-thread-interactions.ts#rejectRequestConfirmation (shouldResumeReviewedIssue: in_review, wake_assignee -> todo) at dadbc495
        TestCase("A-I27, a no that says go on: the work in review is its role's to do again; it takes it and hands it over again") { t in
            guard let lampd = A.home(t) else { return }
            ReviewRuleSuite.reviewing(lampd)
            t.expectEqual(R.ask(lampd, "q1", R.with(Q.confirm, goOn)).code, 0)
            t.expectEqual(Q.respond(lampd, "q1", #"{"decision":"reject","reason":"Say by noon."}"#).code, 0)
            t.expectEqual(DecisionCircuitSuite.work(lampd, "w").map { "\($0.state.rawValue) \($0.role ?? "-")" }, "todo engineer")
            t.expect(R.wakes(lampd, "engineer").contains { $0.reason == WakeReason.interactionResolved.rawValue && R.text($0).contains("Say by noon.") }, "\(R.wakes(lampd, "engineer").map(\.reason))")
            running(lampd)
            let take = A.asRun(lampd, project: "shop", role: "engineer", run: "e1#1", ["work", "take", "--item", "w"])
            t.expectEqual(take.code, 0, take.out + take.err)
            let again = A.asRun(lampd, project: "shop", role: "engineer", run: "e1#1", ["work", "review", "--item", "w"])
            t.expectEqual(again.code, 0, again.out + again.err)
            t.expectEqual(DecisionCircuitSuite.work(lampd, "w")?.state, .inReview)
        },
        // theirs: server/src/services/issue-thread-interactions.ts#rejectRequestConfirmation (shouldResumeReviewedIssue: back to todo) at dadbc495, and
        // server/src/services/issue-execution-policy.ts (changes requested: in_progress for the returnAssignee) at dadbc495
        TestCase("A-I27, the person's verdict on work whose one request asks the person: it is the answer to that request, the note its reason; the role is woken with it") { t in
            for policy in [goOn, nil] {
                guard let lampd = A.home(t) else { return }
                ReviewRuleSuite.reviewing(lampd)
                t.expectEqual(R.ask(lampd, "q1", policy.map { R.with(Q.confirm, $0) } ?? Q.confirm).code, 0)
                let changes = lampd.run(["work", "verdict", "--item", "w", "--changes", "--note", "Say by noon."])
                t.expectEqual(changes.code, 0, changes.out + changes.err)
                let q1 = try? Q.store(lampd)?.read { try $0.get(Engine.Request.self, "q1") }
                t.expectEqual(q1.map { "\($0.state.rawValue) \(RequestWakes.field($0.result, "reason") ?? "-")" }, "rejected Say by noon.")
                t.expectEqual(DecisionCircuitSuite.work(lampd, "w").map { "\($0.state.rawValue) \($0.role ?? "-")" },
                              policy == nil ? "in_progress engineer" : "todo engineer", "a no that says go on gives it back to do; else the verdict leaves it its role's in progress")
                let woken = R.wakes(lampd, "engineer").filter { [WakeReason.interactionResolved.rawValue, WakeReason.changesRequested.rawValue].contains($0.reason) }
                t.expectEqual(woken.count, 1, "\(woken.map(\.reason))")
                t.expect(woken.contains { R.text($0).contains("Say by noon.") || $0.reason == WakeReason.changesRequested.rawValue }, "\(woken.map(R.text))")
            }
        },
    ])
}
