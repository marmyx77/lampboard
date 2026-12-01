import LampBoardCore
import Foundation
import TestKit

/// The manager without waste and the work nobody picks up (§5, §9): the wake
/// brake (P12, P15) and the assigned-work invariant.
enum TeamWorkSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    static func item(_ id: String, _ kind: ItemKind, role: String?, waiting: WaitingReason? = nil, deadline: Date? = nil,
                     every: TimeInterval? = nil, verified: Bool = false, author: String? = nil, minutes: Double = 0) -> RegistroItem {
        RegistroItem(id: id, kind: kind, title: id, owner: ItemOwner(project: "shop", role: role), account: "default",
                     author: author ?? role ?? "agent", source: ItemSource(text: id, via: "lampd item"), createdAt: at(minutes),
                     deadline: deadline, waiting: waiting, probeEvery: every, verified: verified)
    }

    static func verdicts(_ events: [RegistroEvent], now: Double = 10, items: [String: AssignedWork.ItemFacts] = [:],
                         roles: [String: AssignedWork.ItemFacts] = [:], stopped: Bool = false) -> [String: AssignedWork.Verdict] {
        let facts = AssignedWork.Facts(now: at(now), items: items, roles: roles, stopped: stopped)
        var out: [String: AssignedWork.Verdict] = [:]
        for f in AssignedWork.check(RegistroState(events: events), project: "shop", facts: facts) { out[f.item] = f.verdict }
        return out
    }

    static func with(_ change: (inout AssignedWork.ItemFacts) -> Void) -> AssignedWork.ItemFacts {
        var f = AssignedWork.ItemFacts()
        change(&f)
        return f
    }
    static func running(_ run: String) -> AssignedWork.ItemFacts { with { $0.runs = [.init(run, .running)] } }

    static func created(_ items: RegistroItem...) -> [RegistroEvent] { items.map { RegistroEvent(at: $0.createdAt, .created($0)) } }

    static let suite = TestSuite("Team work", [

        // MARK: the wake brake (piece 5)

        TestCase("P12: progress lines never wake — a digest of a decision alone is empty") { t in
            let decided = item("paused-ads", .decided, role: "content-lead")
            let state = RegistroState(events: created(decided))
            let d = RegistroDigest.make(state, project: "shop", since: nil, now: at(5))
            t.expect(d.isEmpty, "a decision is not a change of class: \(d.lines)")
            t.expect(RegistroDigest.entries(state, project: "shop", since: nil, now: at(5)).isEmpty, "and no wake")
        },

        TestCase("Piece 5: the director's own writes are no new input — it cannot keep itself awake") { t in
            let own = item("d1", .delivered, role: "ceo", author: "ceo", minutes: 5)
            t.expect(!WakeBrake.newInput(RegistroState(events: created(own)), project: "shop", since: at(1), wakee: "ceo"), "its own")
            let theirs = item("b1", .blocked, role: "qa", waiting: .question, minutes: 5)
            t.expect(WakeBrake.newInput(RegistroState(events: created(theirs)), project: "shop", since: at(1), wakee: "ceo"), "a role's")
            let q = item("q1", .question, role: "ceo", author: "ceo", minutes: 0)
            let answered = created(q) + [RegistroEvent(at: at(6), .answered(item: "q1", option: "yes", text: nil, seq: nil, device: "phone"))]
            t.expect(WakeBrake.newInput(RegistroState(events: answered), project: "shop", since: at(1), wakee: "ceo"), "the person's answer")
        },

        // MARK: the assigned-work invariant (piece 3)

        TestCase("Piece 3: a live run, an intent, a probe, a snooze, a deadline ahead — each is a path") { t in
            let events = created(item("a", .blocked, role: "qa"), item("b", .problem, role: "cto"),
                                 item("c", .problem, role: "ops", every: 300), item("d", .question, role: "writer", deadline: at(60)),
                                 item("e", .blocked, role: "coder"))
                + [RegistroEvent(at: at(1), .snoozed(item: "e", until: at(30)))]
            let v = verdicts(events, items: ["a": running("run-7"), "b": with { $0.pendingWakes = 1 }])
            t.expectEqual(v["a"], .liveRun("run-7"))
            t.expectEqual(v["b"], .intent(.queuedWake))
            t.expectEqual(v["c"], .intent(.scheduledProbe))
            t.expectEqual(v["d"], .intent(.deadline))
            t.expectEqual(v["e"], .intent(.snoozed))
        },

        TestCase("Piece 3: a moment's grace after an item is written, then it is judged") { t in
            let events = created(item("b", .blocked, role: "qa", minutes: 9.5))
            t.expectEqual(verdicts(events, now: 10)["b"], .settling(until: at(9.5).addingTimeInterval(90)))
            t.expectEqual(verdicts(events, now: 12)["b"], .violation(.unknownBlock))
        },

        TestCase("Piece 3: somebody else's move, from the closed list — and a block that says nothing is an absence") { t in
            let events = created(item("q", .question, role: "writer"), item("o", .onlyYou, role: "writer"),
                                 item("x", .quotaExhausted, role: "coder"), item("r", .readyToTry, role: "designer"),
                                 item("w", .blocked, role: "coder", waiting: .credential), item("u", .blocked, role: "qa"),
                                 item("p", .problem, role: "ops"))
            let v = verdicts(events)
            t.expectEqual(v["q"], .waiting(.question))
            t.expectEqual(v["o"], .waiting(.approval))
            t.expectEqual(v["x"], .waiting(.providerLimit))
            t.expectEqual(verdicts(events, roles: ["coder": with { $0.limitUntil = at(1) }])["x"], .violation(.noPendingPath), "known to be over, it is no wait")
            t.expectEqual(v["r"], .waiting(.review))
            t.expectEqual(v["w"], .waiting(.credential))
            t.expectEqual(v["u"], .violation(.unknownBlock))
            t.expectEqual(v["p"], .violation(.noPendingPath), "a problem with no probe and nobody on it")
        },

        // theirs: server/src/services/recovery/assigned-work-invariant.ts#AssignedWorkFacts at dadbc495 (activeRuns: «for this task»), as in
        // theirs: server/src/__tests__/assigned-work-invariant.test.ts › assigned-work invariant sweep › a recovery block whose task already has a queued run is lifted without a second run
        TestCase("E-R1: a run, or a wake, of one item is no path for another of the same role") { t in
            let events = created(item("mine", .problem, role: "qa"), item("other", .problem, role: "qa"), item("woken", .problem, role: "qa"))
            let v = verdicts(events, items: ["mine": running("run-1"), "woken": with { $0.pendingWakes = 1 }], roles: ["qa": running("run-1")])
            t.expectEqual(v["mine"], .liveRun("run-1"))
            t.expectEqual(v["woken"], .intent(.queuedWake))
            t.expectEqual(v["other"], .violation(.noPendingPath), "nothing runs it")
            // Given on, the next step is the other's.
            let given = created(item("g", .problem, role: "qa")) + [RegistroEvent(at: at(1), .given(item: "g", to: "cto"))]
            t.expectEqual(AssignedWork.violations(RegistroState(events: given), project: "shop", facts: .init(now: at(10))).first?.role, "cto")
        },

        TestCase("E-R2: what a block says it waits on is looked at: a question there is, an approval, a review, a limit, a cap, a stop; with nothing behind it it is an absence") { t in
            func block(_ why: WaitingReason) -> RegistroItem { item("b", .blocked, role: "coder", waiting: why) }
            for why in WaitingReason.allCases where why != .credential { t.expectEqual(verdicts(created(block(why)))["b"], .violation(.unknownBlock), why.rawValue) }
            t.expectEqual(verdicts(created(block(.question), item("q", .question, role: "coder")))["b"], .waiting(.question))
            t.expectEqual(verdicts(created(block(.question), item("q", .question, role: "writer")))["b"], .violation(.unknownBlock), "another's question")
            t.expectEqual(verdicts(created(block(.approval), item("o", .onlyYou, role: "coder")))["b"], .waiting(.approval))
            t.expectEqual(verdicts(created(block(.review), item("r", .readyToTry, role: "coder")))["b"], .waiting(.review))
            t.expectEqual(verdicts(created(block(.providerLimit)), roles: ["coder": with { $0.limitUntil = at(60) }])["b"], .waiting(.providerLimit))
            t.expectEqual(verdicts(created(block(.providerLimit)), roles: ["coder": with { $0.limitUntil = at(1) }])["b"], .violation(.unknownBlock), "it is open again")
            t.expectEqual(verdicts(created(block(.budget)), roles: ["coder": with { $0.budgetStop = true }])["b"], .waiting(.budget))
            t.expectEqual(verdicts(created(block(.userStop)), items: ["b": with { $0.latest = .init(id: "r", endedAt: at(0), stoppedByPerson: true) }])["b"], .waiting(.userStop))
            // theirs: server/src/__tests__/assigned-work-invariant.test.ts › assigned-work invariant sweep › continues a refused Retry only after its pending question is actually resolved
            let answered = created(block(.question), item("q", .question, role: "coder")) + [RegistroEvent(at: at(2), .answered(item: "q", option: nil, text: "yes", seq: nil, device: "phone"))]
            t.expectEqual(verdicts(answered)["b"], .violation(.unknownBlock), "answered: no wait any more")
            let say = AssignedWork.violations(RegistroState(events: created(block(.dependency))), project: "shop", facts: .init(now: at(10))).first?.detail
            t.expectEqual(say, "b (coder): blocked, it says on dependency, and nothing here is that")
        },

        TestCase("E-R2: a role's question is with its director until the director has said something of it; a dependency with none is an absence all the same") { t in
            func verdict(_ why: WaitingReason, _ more: [RegistroEvent] = [], director: String? = "ceo") -> AssignedWork.Verdict? {
                let events = created(item("b", .blocked, role: "coder", waiting: why)) + more
                return AssignedWork.check(RegistroState(events: events), project: "shop", facts: .init(now: at(10), director: director)).first?.verdict
            }
            t.expectEqual(verdict(.question), .waiting(.question))
            t.expectEqual(verdict(.approval), .waiting(.approval))
            t.expectEqual(verdict(.question, director: "coder"), .violation(.unknownBlock), "its own director")
            t.expectEqual(verdict(.dependency), .violation(.unknownBlock))
            t.expectEqual(verdict(.question, [RegistroEvent(at: at(2), .directorNote(item: "b", text: "Use staging."))]), .violation(.unknownBlock), "answered: the role's move")
        },

        TestCase("G6: a broken problem of the director's own, with no check of its time, is in its digest while lampd wakes it: no «Open work nobody will pick up»; one that never showed is in no digest, and is an absence (D333)") { t in
            func verdict(role: String, directed: Bool, broken: Bool = true) -> AssignedWork.Verdict? {
                var p = item("p", .problem, role: role)
                p.identityKey = "p"
                let events = created(p) + (broken ? [RegistroEvent(at: at(1), .probe(identityKey: "p", ok: false, confirmed: true))] : [])
                return AssignedWork.check(RegistroState(events: events), project: "shop", facts: .init(now: at(10), director: "ceo", directed: directed)).first?.verdict
            }
            t.expectEqual(verdict(role: "ceo", directed: true), .waiting(.review))
            t.expect(verdict(role: "ceo", directed: true, broken: false)?.isViolation == true, "never showed: no digest wakes the director for it")
            t.expect(verdict(role: "ceo", directed: false)?.isViolation == true, "a director that does not run: nobody picks it up")
            t.expect(verdict(role: "coder", directed: true)?.isViolation == true, "another role's: its own")
        },

        TestCase("D207: a block that says nothing waits for a director that runs, and is answered by its note; with no director, or one whose last run failed, it is an absence") { t in
            func verdict(_ more: [RegistroEvent] = [], director: String? = "ceo", directed: Bool) -> AssignedWork.Verdict? {
                let events = created(item("b", .blocked, role: "coder")) + more
                return AssignedWork.check(RegistroState(events: events), project: "shop", facts: .init(now: at(10), director: director, directed: directed)).first?.verdict
            }
            t.expectEqual(verdict(directed: true), .waiting(.review), "in its director's digest")
            t.expectEqual(verdict(directed: false), .violation(.unknownBlock), "its last run failed, or was cut short")
            t.expectEqual(verdict(director: nil, directed: true), .violation(.unknownBlock), "no director")
            t.expectEqual(verdict([RegistroEvent(at: at(2), .directorNote(item: "b", text: "Leave it for Monday."))], directed: false), .waiting(.review), "answered by the director")
            // A reason of its own is judged as E-R2 says, whatever the director.
            let question = created(item("q", .blocked, role: "coder", waiting: .dependency))
            t.expectEqual(AssignedWork.check(RegistroState(events: question), project: "shop", facts: .init(now: at(10), director: "ceo", directed: true)).first?.verdict, .violation(.unknownBlock))
        },

        // theirs: server/src/__tests__/issue-recovery-actions.test.ts › does not create nested recovery artifacts when issue-backed fallback work itself fails
        TestCase("E-R24: what lampd wrote is a notice, not work: an absence of a whole day breeds no other; given to a role, it is that role's") { t in
            guard let one = AssignedWork.violations(RegistroState(events: created(item("x", .problem, role: "qa"))), project: "shop", facts: .init(now: at(10))).first else { return t.fail("no absence") }
            let absence = AssignedWork.problem([one], project: "shop", account: "default", now: at(0))
            let failed = item("failed-1", .problem, role: "qa", author: "lampd")
            t.expectEqual(verdicts(created(absence, failed), now: 1440).count, 0)
            let given = created(failed) + [RegistroEvent(at: at(1), .given(item: "failed-1", to: "qa"))]
            t.expectEqual(verdicts(given)["failed-1"], .violation(.noPendingPath))
        },

        TestCase("Piece 3: in_review_without_action_path — delivered, not verified, and nothing will check it") { t in
            let events = created(item("pr", .delivered, role: "coder"), item("pr2", .delivered, role: "coder"),
                                 item("ok", .delivered, role: "coder", verified: true))
                + [RegistroEvent(at: at(1), .given(item: "pr2", to: "qa"))]
            let v = verdicts(events)
            t.expectEqual(v["pr"], .violation(.inReviewWithoutActionPath))
            t.expectEqual(v["pr2"], .waiting(.review), "somebody holds the review")
            t.expectNil(v["ok"], "verified is done, not work")
            let finding = AssignedWork.violations(RegistroState(events: events), project: "shop",
                                                  facts: .init(now: at(10))).first
            t.expectEqual(finding?.detail, "pr (coder): delivered, not verified, and nothing will check it — give it a probe, a reviewer, or accept it")
        },

        TestCase("Piece 3: two roles waiting on each other are both an absence; waiting on a role that runs is not") { t in
            let events = created(item("a", .blocked, role: "coder", waiting: .dependency),
                                 item("b", .blocked, role: "qa", waiting: .dependency),
                                 item("c", .blocked, role: "writer", waiting: .dependency))
                + [RegistroEvent(at: at(1), .given(item: "a", to: "qa")), RegistroEvent(at: at(1), .given(item: "b", to: "coder")),
                   RegistroEvent(at: at(1), .given(item: "c", to: "designer"))]
            let v = verdicts(events)
            t.expectEqual(v["a"], .violation(.waitingOnEachOther))
            t.expectEqual(v["b"], .violation(.waitingOnEachOther))
            t.expectEqual(v["c"], .violation(.noPendingPath), "nothing will start the designer")
            t.expectEqual(verdicts(events, roles: ["designer": running("run-1")])["c"], .waiting(.dependency))
            let detail = AssignedWork.check(RegistroState(events: events), project: "shop", facts: .init(now: at(10)))
                .first { $0.item == "c" }?.detail
            t.expectEqual(detail, "c (writer): waits on designer, and nothing will start designer")
        },

        TestCase("Piece 3: an owner gone passes the work on — to the person it leaves the check, to the director it stays") { t in
            let events = created(item("a", .blocked, role: "qa"), item("b", .blocked, role: "writer"))
                + [RegistroEvent(at: at(1), .ownerGone(owner: "shop/qa", to: "you")),
                   RegistroEvent(at: at(1), .ownerGone(owner: "shop/writer", to: "ceo"))]
            let findings = AssignedWork.check(RegistroState(events: events), project: "shop", facts: .init(now: at(10)))
            t.expectEqual(findings.map(\.item), ["b"])
            t.expectEqual(findings.first?.role, "ceo")
        },

        TestCase("Piece 3: with STOP on, everything waits on the person; an absence becomes one item with its identity") { t in
            let events = created(item("u", .blocked, role: "qa"))
            t.expectEqual(verdicts(events, stopped: true)["u"], .waiting(.userStop))
            let findings = AssignedWork.violations(RegistroState(events: events), project: "shop", facts: .init(now: at(10)))
            let problem = AssignedWork.problem(findings, project: "shop", account: "default", now: at(10))
            t.expectEqual(problem.kind, .problem)
            t.expectEqual(problem.identityKey, "shop:absence", "one signal for the project, whatever their number (D207)")
            t.expectEqual(problem.detail, "u (qa): blocked, and nothing says why")
            t.expectNil(problem.owner.role, "the project's, not a role's")
            let blocks = (1...500).map { item("i\($0)", .blocked, role: "qa") }.map { RegistroEvent(at: $0.createdAt, .created($0)) }
            let many = AssignedWork.violations(RegistroState(events: blocks), project: "shop", facts: .init(now: at(10)))
            t.expectEqual(many.count, 500)
            let all = AssignedWork.problem(many, project: "shop", account: "default", now: at(10)).detail
            t.expect(all?.contains("and 497 more then") == true && (all?.count ?? 999) < 200, all ?? "-")
        },
    ])
}
