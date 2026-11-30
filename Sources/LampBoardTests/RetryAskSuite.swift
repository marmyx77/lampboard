import Foundation
import LampBoardCore
import TestKit

/// Somebody asks for a run to be tried again (E-T14, E-T15, E-T16): task-retry.test.ts and
/// issue-scheduled-retry-routes.test.ts at dadbc495, the cases that are a decision.
enum RetryAskSuite {

    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static func facts(_ states: RunState..., change: (inout RetryAsk.Facts) -> Void = { _ in }) -> RetryAsk.Facts {
        var f = RetryAsk.Facts(runs: states.enumerated().map { .init("t#\($0.offset + 1)", $0.element) })
        change(&f)
        return f
    }
    static func ask(_ f: RetryAsk.Facts, _ observed: String = "t#1", actor: String = "person", agent: String? = nil) -> Result<RetryAsk.Answer, RetryAsk.Refusal> {
        RetryAsk.decide(execution: "t", observed: observed, actor: actor, agent: agent, f)
    }
    static func receipt(_ key: String = "k", observed: String = "t#1", actor: String = "person", execution: String = "t") -> RetryAsk.Receipt {
        .init(key: key, execution: execution, observed: observed, actor: actor, run: "t#2", at: now)
    }

    static let suite = TestSuite("Retries: asked for", [
        // theirs: server/src/services/task-retry.test.ts › durable task Retry admission › serializes concurrent clicks and remembers each key after completion
        // theirs: server/src/services/task-retry.test.ts › durable task Retry admission › binds a key to its company, task and actor across all statuses
        TestCase(":774, :1073 the same key is the same answer, after it ended too; it is bound to its task, its run and who asked") { t in
            for after in RunState.allCases { t.expectEqual(ask(facts(.failed, after) { $0.sameKey = receipt() }), .success(.already(run: "t#2")), after.rawValue) }
            t.expectEqual(ask(facts(.failed) { $0.sameKey = receipt(execution: "other") }), .failure(.keyUsed)); t.expectEqual(ask(facts(.failed) { $0.sameKey = receipt(actor: "role:a/b") }), .failure(.keyUsed))
            t.expectEqual(ask(facts(.failed, .failed) { $0.sameKey = receipt() }, "t#2"), .failure(.keyUsed))
        },
        // theirs: server/src/services/task-retry.test.ts › durable task Retry admission › does not resurrect completed tasks or retry an obsolete assignment
        // theirs: server/src/services/task-retry.test.ts › durable task Retry admission › does not attach a new deliberate Retry to an unadmitted request for an older run
        TestCase(":820, :1319 what ended well, newer work, a run nobody has: refused, each with its reason") { t in
            t.expectEqual(ask(facts(.succeeded)), .failure(.done)); t.expectEqual(ask(facts(.failed, .failed)), .failure(.newerWork("t#2")))
            t.expectEqual(ask(facts(.failed, .running)), .failure(.newerWork("t#2"))); t.expectEqual(ask(facts(.failed), "t#9"), .failure(.noSuchRun))
            t.expectEqual(ask(facts(.unknown)), .failure(.unproven), "the person's word on it is another verb's")
            for going in RunState.live { t.expectEqual(ask(facts(going)), .failure(.stillGoing("t#1")), going.rawValue) }
            for over in [RunState.failed, .timedOut, .cancelled, .interrupted] { t.expectEqual(ask(facts(over)), .success(.make), over.rawValue) }
            t.expectEqual(ask(facts(.failed, .cancelled)), .success(.make), "one taken back before it started is no newer work")
        },
        // theirs: server/src/services/task-retry-refusal.test.ts › Retry refusal in the Retry answer › names a refusal that another click cannot change
        // theirs: server/src/services/task-retry-refusal.test.ts › Retry refusal in the Retry answer › keeps a wait that the system finishes by itself accepted even when the task view hides Retry
        TestCase("task-retry-refusal :12, :25 which refusal another click cannot change; each has words of its own") { t in
            let all: [RetryAsk.Refusal] = [.keyUsed, .noSuchRun, .newerWork("r"), .stillGoing("r"), .done, .unproven, .notGranted, .tooMany]
            t.expectEqual(all.filter { !$0.lasts }, [.stillGoing("r"), .unproven, .tooMany]); t.expectEqual(Set(all.map(\.words)).count, all.count)
        },
        // theirs: server/src/__tests__/issue-scheduled-retry-routes.test.ts › issue scheduled retry routes › starts a scheduled retry now when the task Retry is clicked during its countdown
        // theirs: server/src/__tests__/issue-scheduled-retry-routes.test.ts › issue scheduled retry routes › promotes the existing scheduled retry and treats duplicate clicks as idempotent
        // theirs: server/src/__tests__/issue-scheduled-retry-routes.test.ts › issue scheduled retry routes › returns a clear no-op response when there is no scheduled retry
        // theirs: server/src/__tests__/issue-scheduled-retry-routes.test.ts › issue scheduled retry routes › reports already-promoted retries without creating another run
        TestCase(":789, :856, :921, :953 the retry that counts down goes now; twice is once; one that went already is named; with none there is a run of its own") { t in
            t.expectEqual(ask(facts(.failed, .scheduled)), .success(.now(run: "t#2"))); t.expectEqual(ask(facts(.failed, .scheduled), "t#2"), .success(.now(run: "t#2")))
            t.expectEqual(ask(facts(.failed, .queued) { $0.answered = receipt() }), .success(.already(run: "t#2")))
            t.expectEqual(ask(facts(.failed, .queued)), .failure(.newerWork("t#2"))); t.expectEqual(ask(facts(.failed)), .success(.make))
        },
        // theirs: server/src/__tests__/issue-scheduled-retry-routes.test.ts › agent Retry with a board user's tasks:retry grant › caps an agent's Retries on one task per day
        // theirs: server/src/__tests__/issue-scheduled-retry-routes.test.ts › agent Retry with a board user's tasks:retry grant › counts a replayed request once toward the cap
        TestCase("E-T16 :1206, :1217 an agent three times a day, with the person's word; a request played again is not counted, nor refused; the person is never counted") { t in
            func agent(_ n: Int, granted: String? = "ceo", key: Bool = false) -> Result<RetryAsk.Answer, RetryAsk.Refusal> {
                ask(facts(.failed) { $0.agentsToday = n; $0.granted = granted; if key { $0.sameKey = receipt(actor: "role:shop/ceo") } }, actor: "role:shop/ceo", agent: "ceo")
            }
            t.expectEqual(agent(2), .success(.make)); t.expectEqual(agent(3), .failure(.tooMany)); t.expectEqual(agent(3, key: true), .success(.already(run: "t#2")))
            t.expectEqual(agent(0, granted: nil), .failure(.notGranted)); t.expectEqual(agent(0, granted: "cto"), .failure(.notGranted)); t.expectEqual(agent(0, granted: nil, key: true), .failure(.notGranted), "a word taken back")
            t.expectEqual(ask(facts(.failed) { $0.agentsToday = 9 }), .success(.make))
        },
    ])
}
