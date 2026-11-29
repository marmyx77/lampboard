import Foundation
import LampBoardCore
import TestKit

/// Whether work has stopped (A-M11), whether a run is taken up again (A-M09), and what a
/// recovery reads (A-M17). Cases of Paperclip's `task-watchdogs-incident-fixture`,
/// `run-continuations` and `server-utils` tests, by line; those of the classifier itself,
/// which has no suite of theirs, are written from its source.
enum WakeWordsSuite {

    typealias S = StopClassifier
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    static func input(_ tasks: [S.Task], _ more: (inout S.Input) -> Void = { _ in }) -> S.Input {
        var input = S.Input(project: "shop", root: "root", tasks: tasks)
        more(&input)
        return input
    }
    static let tree = [S.Task(id: "root", status: "in_progress"), S.Task(id: "a", parent: "root", status: "blocked"), S.Task(id: "b", parent: "root", status: "todo"),
                       S.Task(id: "c", parent: "root", status: "done")]
    static func snapshot(_ verdict: S.Verdict) -> S.Snapshot? {
        switch verdict { case .stopped(let s), .alreadyReviewed(let s): return s; default: return nil }
    }
    static func stopped(_ verdict: S.Verdict) -> Bool { if case .stopped = verdict { return true }; return false }
    static func reviewed(_ verdict: S.Verdict) -> Bool { if case .alreadyReviewed = verdict { return true }; return false }

    static func run(_ liveness: RunContinuation.Liveness? = .planOnly, attempt: Int = 0, reason: String? = nil, next: String? = nil,
                    _ more: (inout RunContinuation.Situation) -> Void = { _ in }) -> RunContinuation.Decision {
        var s = RunContinuation.Situation(run: "run-1", task: "issue-1", role: "qa", attempt: attempt, liveness: liveness, reason: reason, nextAction: next,
                                          work: .inProgress, assignee: "qa")
        more(&s)
        return RunContinuation.decide(s)
    }

    static let suite = TestSuite("Stopped work, continued runs, recovery", stopping + continuing + recovering)

    static let stopping: [TestCase] = [

        TestCase("incident :6: their recorded stop has their recorded fingerprint, byte for byte") { t in
            let leaves = [
                S.Leaf(issueId: "1c2d9fb4-f9d1-4dc3-baaa-7fc5971b52d4", status: "in_review", assigneeAgentId: "352aa64b-2a22-4d00-928f-71f5fb884f66",
                       pendingInteractionIds: ["8bef17ef-6df4-4e52-8333-f3a789580be0"]),
                S.Leaf(issueId: "56c974ca-a506-4088-aa63-3b833c726094", status: "blocked", assigneeAgentId: "eae27ade-c807-4723-97e8-23808ad4fa14",
                       blockerIssueIds: ["6d1707c9-2c37-4eb4-9cb5-1faf17f194e2"]),
                S.Leaf(issueId: "6d1707c9-2c37-4eb4-9cb5-1faf17f194e2", status: "blocked", assigneeAgentId: "6176c74d-1b42-4f04-8aed-8af2f4cbe51f",
                       blockerIssueIds: ["bebf57a9-1ad4-4e63-a454-ae6f28d14a99"]),
            ]
            let waits = ["1c2d9fb4-f9d1-4dc3-baaa-7fc5971b52d4": S.Waits(pendingInteractionIds: ["8bef17ef-6df4-4e52-8333-f3a789580be0"], pendingApprovalIds: [])]
            t.expectEqual(S.fingerprint(project: "5cbe79ee-acb3-4597-896e-7662742593cd", root: "80f77c6d-87b5-4585-b1a6-eaf2b68667de", leaves: leaves, waits: waits),
                          "task_watchdog_stop:427b917d8175df5b4fc657e2f568c03fe8785fa7fd4f30b99d277d0b6f8970f2")
        },

        TestCase("incident :19 and :32: what waits on the person is settled by no agent, and once they answer it is no wait") { t in
            var item = RegistroSuite.item("q1", .onlyYou, gesture: true)
            item.options = []
            let asked = RegistroState(events: [RegistroSuite.ev(0, .created(item))])
            t.expect(asked["q1"]?.settleRefusal != nil, "a watchdog may not settle it")
            let answered = RegistroState(events: [RegistroSuite.ev(0, .created(item)), RegistroSuite.ev(1, .did(item: "q1", by: "iphone"))])
            t.expectEqual(answered["q1"]?.closedBy, "iphone", "the person's, and said so")
            t.expect(answered["q1"]?.isOpen == false, "no wait any more")
        },

        TestCase("stopped: no run, no wake, no retry in the whole tree; its open leaves and what they wait for") { t in
            let verdict = S.classify(input(tree) { $0.blockers = [("x", "a"), ("x", "a")]; $0.interactions = [.init(task: "b", id: "q2"), .init(task: "b", id: "q1")]; $0.approvals = [.init(task: "root", id: "p")] })
            t.expect(stopped(verdict), "\(verdict)")
            let found = snapshot(verdict)
            t.expectEqual(found?.materialLeaves.map(\.issueId), ["a", "b"], "the done one and the parent are no leaves")
            t.expectEqual(found?.materialLeaves.first?.blockerIssueIds, ["x"])
            t.expectEqual(found?.materialLeaves.last?.pendingInteractionIds, ["q1", "q2"])
            t.expectEqual(found?.waitsByIssueId["root"]?.pendingApprovalIds, ["p"], "a parent's wait counts too")
        },

        TestCase("live, missing, a watchdog's own, and a tree too deep to have been read: never «stopped»") { t in
            t.expectEqual(S.classify(input(tree) { $0.live = ["b", "elsewhere"] }), .live(["b"]))
            t.expect(stopped(S.classify(input(tree) { $0.live = ["elsewhere"] })), "another tree's run")
            if case .notApplicable = S.classify(input([])) {} else { t.fail("missing") }
            if case .notApplicable = S.classify(input([S.Task(id: "root", status: "todo", isWatchdog: true)])) {} else { t.fail("a watchdog's") }
            let watch = S.Task(id: "w", parent: "root", status: "todo", isWatchdog: true)
            t.expectEqual(snapshot(S.classify(input(tree + [watch, S.Task(id: "under", parent: "w", status: "todo")])))?.materialLeaves.map(\.issueId), ["a", "b"])
            func chain(_ n: Int) -> [S.Task] { [S.Task(id: "root", status: "todo")] + (1...n).map { S.Task(id: "t\($0)", parent: $0 == 1 ? "root" : "t\($0 - 1)", status: "todo") } }
            t.expect(stopped(S.classify(input(chain(100)))), "a hundred deep is read")
            t.expectEqual(S.classify(input(chain(101))), .incomplete)
        },

        TestCase("just made and never run: fifteen seconds of grace, not for what ended nor for what ran") { t in
            func at(_ seconds: Double, completed: Set<String> = [], status: String = "todo") -> S.Verdict {
                S.classify(input([S.Task(id: "root", status: status, createdAt: t0)]) { $0.now = t0.addingTimeInterval(seconds); $0.completed = completed })
            }
            t.expectEqual(at(14.9), .pendingFirstRun(["root"]))
            t.expect(stopped(at(15)), "the grace is over")
            t.expect(stopped(at(5, completed: ["root"])), "it ran once")
            t.expect(stopped(at(5, status: "done")), "it is done")
        },

        TestCase("looked at already: the same stop, or the same with something settled out of it; anything else is new") { t in
            let first = snapshot(S.classify(input(tree)))
            t.expect(reviewed(S.classify(input(tree) { $0.reviewedFingerprint = first?.fingerprint })), "the same")
            var less = tree
            less[2].status = "done"
            t.expect(reviewed(S.classify(input(less) { $0.reviewed = first })), "a shrink")
            t.expect(stopped(S.classify(input(less) { $0.reviewed = nil })), "with nothing reviewed it is new")
            var moved = tree
            moved[1].status = "todo"
            t.expect(stopped(S.classify(input(moved) { $0.reviewed = first })), "a leaf that changed")
            t.expect(stopped(S.classify(input(tree + [S.Task(id: "d", parent: "root", status: "todo")]) { $0.reviewed = first })), "one more leaf")
            t.expect(stopped(S.classify(input(tree) { $0.reviewed = first; $0.interactions = [.init(task: "root", id: "q")] })), "a new wait")
        },
    ]

    static let continuing: [TestCase] = [

        TestCase("run-continuations :48: the first time it only planned, it is taken up again, with what it said it would do") { t in
            t.expectEqual(run(next: "Take the first concrete action now."),
                          .go(attempt: 1, key: "run_liveness_continuation:issue-1:run-1:plan_only:1", instruction: "Take the first concrete action now."))
        },

        TestCase("run-continuations :94: an empty answer a second time is the second and last") { t in
            guard case .go(let attempt, _, let words) = run(.emptyResponse, attempt: 1) else { return t.fail("not taken up") }
            t.expectEqual(attempt, 2)
            t.expect(words.contains("left nothing"), words)
        },

        TestCase("run-continuations :111: one that did something is another rule's") { t in
            t.expectEqual(run(.advanced, next: "Resume"), .skip("what it did is not for this to continue"))
        },

        TestCase("run-continuations :129: not a third time: it is said, with how it ended and the attempts used") { t in
            guard case .exhausted(let comment) = run(attempt: 2, reason: "Still planning") else { return t.fail("not exhausted") }
            for words in ["Attempts used: 2/2", "plan_only", "Still planning"] { t.expect(comment.contains(words), words) }
        },

        TestCase("run-continuations :147: nothing is taken up over a state, an owner, a hold, a pause, a budget, or one queued already") { t in
            var cases: [(String, RunContinuation.Decision)] = [("advanced", run(.advanced)), ("none", run(nil))]
            for state in [WorkState.done, .blocked, .inReview, .cancelled, .backlog] { cases.append((state.rawValue, run { $0.work = state })) }
            cases.append(("gone", run { $0.work = nil }))
            cases.append(("another's", run { $0.assignee = "ceo" }))
            cases.append(("nobody's", run { $0.assignee = nil }))
            cases.append(("held", run { $0.held = true }))
            cases.append(("paused", run { $0.roleRuns = false }))
            cases.append(("budget", run { $0.budgetBlocked = true }))
            cases.append(("queued", run { $0.alreadyQueued = true }))
            for (name, decision) in cases {
                guard case .skip = decision else { t.fail(name); continue }
            }
            let todo = run { $0.work = .todo }
            guard case .go = todo else { return t.fail("to do is continued") }
            let spent = run(attempt: 2) { $0.alreadyQueued = true }
            guard case .exhausted = spent else { return t.fail("queued or not, two is the most") }
        },
    ]

    static let recovering: [TestCase] = [

        TestCase("server-utils :1988: each of the six causes has its own contract in the place of the general one") { t in
            let causes: [(String, String)] = [("process_lost", "Try again — resume from durable progress; don't redo completed steps."),
                                   ("successful_run_missing_state", "Your run completed but left no final disposition."),
                                   ("provider_quota", "Check that the wait for the provider's reset is written"),
                                   ("codex_output_inactivity_monitor", "stopped because it was silent for too long"),
                                   ("workspace_validation_failed", "Recover the folder (worktree, branch, link)"),
                                   ("stranded_assigned_issue", "Fix the underlying problem (sign-in, configuration, adapter, budget…)")]
            for (cause, words) in causes {
                let text = RecoveryWords.contract(.init(cause: cause, failure: "adapter stopped", owner: "Coder", attempt: 2, maxAttempts: 3, nextAction: "Restore the execution path."))
                for needed in ["Recovery contract: your job is to RECOVER this task, not to do the work. Do not produce the deliverable yourself.", words,
                               "(1) send it back to Coder", "- recovery cause: \(cause)", "- failure summary: adapter stopped", "- original owner: Coder",
                               "- recovery attempt: 2/3", "- next action: Restore the execution path."] {
                    t.expect(text.contains(needed), "\(cause): \(needed)")
                }
                t.expect(!text.contains("## The contract") && !text.contains("Do the work in this run"), "\(cause): not the general one")
                let short = text.contains("at most three lines") && text.contains("No headings, no run-by-run narrative.")
                t.expectEqual(short, cause != "successful_run_missing_state", cause)
            }
        },

        TestCase("server-utils :2073: after a run that was lost, the work first and not the recovery") { t in
            t.expect(RecoveryWords.contract(.init(cause: "process_lost", owner: "Coder", attempt: 1)).contains(RecoveryWords.leadWithWork), "said")
            t.expect(RecoveryWords.contract(.init(cause: "process_lost")).contains("no failure summary available"), "and what is not known is said so")
        },

        TestCase("server-utils :2099: an owner given its work back leads with it too") { t in
            t.expect(RecoveryWords.restored().contains("lead with the work"), RecoveryWords.restored())
        },
    ]
}
