import LampBoardCore
import Foundation
import TestKit

/// The manager without waste and the work nobody picks up (§5, §9): the wake
/// brake (P12, P15) and the assigned-work invariant.
enum TeamWorkSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static func at(_ minutes: Double) -> Date { t0.addingTimeInterval(minutes * 60) }

    static func digest(_ lines: [String]) -> RegistroDigest.Digest {
        RegistroDigest.Digest(lines: lines, fingerprint: lines.isEmpty ? "empty" : lines.joined(separator: "|"))
    }

    static let work = digest(["Blocked, waiting for you (1):", "- b1 qa: Which staging? [question]"])

    static func situation(_ minutes: Double, _ d: RegistroDigest.Digest = work, newInput: Bool = false,
                          stopped: Bool = false) -> WakeBrake.Situation {
        WakeBrake.Situation(now: at(minutes), digest: d, newInput: newInput, stopped: stopped)
    }

    /// A ledger after `runs` finished runs, the last ending at `endedAt`.
    static func ledger(runs: [(progress: Bool, ok: Bool)], endedAt: Double, fingerprint: String = "old") -> WakeBrake.Ledger {
        var l = WakeBrake.Ledger()
        l.runs = runs.enumerated().map { i, r in
            WakeBrake.Run(startedAt: at(endedAt - Double(i) * 10 - 1), finishedAt: at(endedAt - Double(i) * 10),
                          succeeded: r.ok, progress: r.progress, fingerprint: fingerprint, coalesced: 0)
        }
        l.lastFingerprint = fingerprint
        return l
    }

    static func item(_ id: String, _ kind: ItemKind, role: String?, waiting: WaitingReason? = nil, deadline: Date? = nil,
                     every: TimeInterval? = nil, verified: Bool = false, author: String? = nil, minutes: Double = 0) -> RegistroItem {
        RegistroItem(id: id, kind: kind, title: id, owner: ItemOwner(project: "shop", role: role), account: "default",
                     author: author ?? role ?? "agent", source: ItemSource(text: id, via: "lampd item"), createdAt: at(minutes),
                     deadline: deadline, waiting: waiting, probeEvery: every, verified: verified)
    }

    static func verdicts(_ events: [RegistroEvent], now: Double = 10, live: [String: String] = [:],
                         intents: [String: AssignedWork.Intent] = [:], stopped: Bool = false) -> [String: AssignedWork.Verdict] {
        let facts = AssignedWork.Facts(now: at(now), liveRuns: live, intents: intents, stopped: stopped)
        var out: [String: AssignedWork.Verdict] = [:]
        for f in AssignedWork.check(RegistroState(events: events), project: "shop", facts: facts) { out[f.item] = f.verdict }
        return out
    }

    static func created(_ items: RegistroItem...) -> [RegistroEvent] { items.map { RegistroEvent(at: $0.createdAt, .created($0)) } }

    static let suite = TestSuite("Team work", [

        // MARK: the wake brake (piece 5)

        TestCase("Piece 5: the person's message runs at once — inside the minimum interval, on the same digest") { t in
            var l = ledger(runs: [(false, true), (false, true)], endedAt: 0, fingerprint: work.fingerprint)
            l.pending = []
            let (after, v) = WakeBrake.request(l, .message, situation(0.5))
            t.expectEqual(v, .run(.message, coalesced: 0, fingerprint: work.fingerprint))
            t.expect(after.running != nil && after.pending.isEmpty, "the run takes the wake")
        },

        TestCase("Piece 5: a wake with nothing of class is skipped, and the skip is written with its reason") { t in
            let (after, v) = WakeBrake.request(WakeBrake.Ledger(), .timer, situation(5, digest([])))
            t.expectEqual(v, .skip(.noWork))
            t.expectEqual(after.skips.map(\.reason), ["skip no_work"])
            t.expect(after.pending.isEmpty && after.running == nil, "dropped, nothing runs")
        },

        TestCase("Piece 5: the same fingerprint as the last run read is no wake") { t in
            let l = ledger(runs: [(true, true)], endedAt: 0, fingerprint: work.fingerprint)
            let (after, v) = WakeBrake.request(l, .digest, situation(30))
            t.expectEqual(v, .skip(.sameDigest))
            t.expectEqual(after.skips.first?.reason, "skip same_digest")
        },

        TestCase("P12: progress lines never wake — a digest of a decision alone is empty, so the wake is skipped") { t in
            let decided = item("paused-ads", .decided, role: "content-lead")
            let state = RegistroState(events: created(decided))
            let d = RegistroDigest.make(state, project: "shop", since: nil, now: at(5))
            t.expect(d.isEmpty, "a decision is not a change of class: \(d.lines)")
            t.expectEqual(WakeBrake.request(WakeBrake.Ledger(), .timer, situation(5, d)).1, .skip(.noWork))
        },

        TestCase("Piece 5: wakes close together are gathered and fold into one run") { t in
            var (l, v) = WakeBrake.request(WakeBrake.Ledger(), .blocked, situation(0))
            t.expectEqual(v, .hold(.gathering, until: at(1)))
            (l, v) = WakeBrake.request(l, .digest, situation(0.5))
            t.expectEqual(v, .hold(.gathering, until: at(1)))
            t.expectEqual(l.skips.count, 1, "a hold is written once, not at every look")
            (l, v) = WakeBrake.request(l, nil, situation(1.1))
            t.expectEqual(v, .run(.digest, coalesced: 1, fingerprint: work.fingerprint))
            t.expectEqual(l.running?.coalesced, 1)
        },

        TestCase("Piece 5: while a run goes, new wakes wait for the next one, which takes them all") { t in
            var (l, _) = WakeBrake.request(WakeBrake.Ledger(), .message, situation(0))
            var v: WakeBrake.Verdict
            (l, v) = WakeBrake.request(l, .blocked, situation(1))
            t.expectEqual(v, .hold(.running, until: at(120)))
            (l, v) = WakeBrake.request(l, .timer, situation(2))
            l = WakeBrake.finished(l, at: at(3), succeeded: true, fingerprint: "after")
            (l, v) = WakeBrake.request(l, nil, situation(5, digest(["Broken: the feed"])))
            t.expectEqual(v, .run(.digest, coalesced: 1, fingerprint: "Broken: the feed"))
        },

        TestCase("Piece 5: never two runs closer than the minimum interval, the person's message apart") { t in
            var l = WakeBrake.Ledger()
            l.runs = [WakeBrake.Run(startedAt: at(0), finishedAt: at(0.5), succeeded: true, progress: true, fingerprint: "a", coalesced: 0)]
            l.lastFingerprint = "a"
            l.pending = [WakeBrake.Wake(.digest, at: at(0))]
            t.expectEqual(WakeBrake.decide(l, situation(1.5)), .hold(.minInterval, until: at(2)))
            t.expect(WakeBrake.decide(l, situation(2)).runs, "after the interval it runs")
        },

        TestCase("Piece 5: two runs that moved nothing slow status wakes, 2 minutes doubling to 30; new input passes") { t in
            t.expectEqual(WakeBrake.cooldown(streak: 2), 120)
            t.expectEqual(WakeBrake.cooldown(streak: 3), 240)
            t.expectEqual(WakeBrake.cooldown(streak: 40), 1800)
            var l = ledger(runs: [(false, true), (false, true)], endedAt: 10)
            l.pending = [WakeBrake.Wake(.timer, at: at(10))]
            t.expectEqual(WakeBrake.decide(l, situation(11.5)), .hold(.cooldown, until: at(12)))
            t.expect(WakeBrake.decide(l, situation(12)).runs, "after the cooldown")
            t.expect(WakeBrake.decide(l, situation(11.5, newInput: true)).runs, "something new from outside passes")
            var three = ledger(runs: [(false, true), (false, true), (false, true)], endedAt: 10)
            three.pending = l.pending
            t.expectEqual(WakeBrake.decide(three, situation(13)), .hold(.cooldown, until: at(14)))
            let broken = ledger(runs: [(false, true), (false, false), (false, true)], endedAt: 10)
            t.expectEqual(WakeBrake.streak(broken.runs), 1, "a failed run breaks the streak")
        },

        TestCase("Piece 5: STOP holds every wake, the person's too, and keeps it for after") { t in
            let (l, v) = WakeBrake.request(WakeBrake.Ledger(), .message, situation(0, stopped: true))
            t.expectEqual(v, .hold(.stopped, until: nil))
            t.expectEqual(l.pending.count, 1, "kept")
            t.expectEqual(WakeBrake.request(l, nil, situation(5)).1.runs, true)
        },

        TestCase("Piece 5: a run's end says whether it moved anything; the digest it left is the next one's floor") { t in
            var (l, _) = WakeBrake.request(WakeBrake.Ledger(), .message, situation(0))
            l = WakeBrake.finished(l, at: at(4), succeeded: true, fingerprint: work.fingerprint)
            t.expectEqual(l.runs.first?.progress, false, "the same digest at the end: nothing moved")
            t.expectEqual(l.lastFingerprint, work.fingerprint)
            (l, _) = WakeBrake.request(l, .message, situation(10))
            l = WakeBrake.finished(l, at: at(12), succeeded: true, fingerprint: "noted")
            t.expectEqual(l.runs.first?.progress, true, "it noted the blocked item: the digest changed")
            l.pending = [WakeBrake.Wake(.digest, at: at(18))]
            t.expectEqual(WakeBrake.decide(l, situation(20, digest(["noted"]))), .skip(.sameDigest), "the floor itself is no wake")
            t.expect(WakeBrake.decide(l, situation(20, digest(["noted", "Broken: the feed"]))).runs, "past the floor runs")
        },

        TestCase("Piece 5: a run that never says it ended stops holding the wakes after two hours") { t in
            var (l, _) = WakeBrake.request(WakeBrake.Ledger(), .message, situation(0))
            let v: WakeBrake.Verdict
            (l, v) = WakeBrake.request(l, .digest, situation(121, digest(["new"])))
            t.expectEqual(v, .hold(.gathering, until: at(122)))
            t.expect(l.running == nil, "the old run counts as ended")
            t.expectEqual(l.runs.first?.progress, false)
            t.expect(l.skips.contains { $0.reason == "run never said it ended" }, "and that is written down")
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

        TestCase("Piece 5: the verdict as lampd prints it") { t in
            t.expectEqual(WakeBrake.Verdict.run(.digest, coalesced: 2, fingerprint: "x").line, "run digest (3 wakes in one)")
            t.expectEqual(WakeBrake.Verdict.skip(.sameDigest).line, "skip same_digest")
            t.expectEqual(WakeBrake.Verdict.hold(.minInterval, until: t0).line, "hold min_interval until 2027-01-15T08:00:00Z")
        },

        // MARK: the assigned-work invariant (piece 3)

        TestCase("Piece 3: a live run, an intent, a probe, a snooze, a deadline ahead — each is a path") { t in
            let events = created(item("a", .blocked, role: "qa"), item("b", .problem, role: "cto"),
                                 item("c", .problem, role: "ops", every: 300), item("d", .question, role: "writer", deadline: at(60)),
                                 item("e", .blocked, role: "coder"))
                + [RegistroEvent(at: at(1), .snoozed(item: "e", until: at(30)))]
            let v = verdicts(events, live: ["qa": "run-7"], intents: ["cto": .queuedWake])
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
            t.expectEqual(v["r"], .waiting(.review))
            t.expectEqual(v["w"], .waiting(.credential))
            t.expectEqual(v["u"], .violation(.unknownBlock))
            t.expectEqual(v["p"], .violation(.noPendingPath), "a problem with no probe and nobody on it")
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
            t.expectEqual(verdicts(events, live: ["designer": "run-1"])["c"], .waiting(.dependency))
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
            t.expectEqual(problem.identityKey, "shop:absence", "one signal for the project, whatever their number")
            t.expectEqual(problem.detail, "u (qa): blocked, and nothing says why")
            let blocks = (1...500).map { item("i\($0)", .blocked, role: "qa") }.map { RegistroEvent(at: $0.createdAt, .created($0)) }
            let many = AssignedWork.violations(RegistroState(events: blocks), project: "shop", facts: .init(now: at(10)))
            let all = AssignedWork.problem(many, project: "shop", account: "default", now: at(10)).detail
            t.expect(all?.contains("and 497 more then") == true && (all?.count ?? 999) < 200, all ?? "-")
        },
    ])
}
