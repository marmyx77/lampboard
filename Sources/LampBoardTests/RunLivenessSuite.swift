import Foundation
import LampBoardCore
import TestKit

/// What a run moved (E-F12): Paperclip's cases,
/// server/src/__tests__/run-liveness.test.ts at dadbc495.
enum RunLivenessSuite {
    typealias L = RunLiveness

    static let suite = TestSuite("Run liveness", [

        TestCase("E-F12: words are no work") { t in
            // theirs: server/src/__tests__/run-liveness.test.ts › run liveness classifier › classifies text-only future work as plan_only
            let plan = L.classify(ended: .succeeded, work: .open, text: "I will inspect the repo next and then implement the fix.")
            t.expectEqual(plan.state, .planOnly)
            t.expectEqual(plan.actionability, .runnable)
            t.expect(plan.nextAction?.contains("inspect the repo") == true, plan.nextAction ?? "")
            // theirs: server/src/__tests__/run-liveness.test.ts › run liveness classifier › classifies empty successful output as empty_response
            let empty = L.classify(ended: .succeeded, work: .open)
            t.expectEqual(empty.state, .emptyResponse)
            t.expectEqual(empty.actionability, .unknown)
            // theirs: server/src/__tests__/run-liveness.test.ts › run liveness classifier › marks unclear useful output as unknown actionability
            let unclear = L.classify(ended: .succeeded, work: .open, text: "Observed mixed output and left notes for a later pass.")
            t.expectEqual(unclear.state, .needsFollowup)
            t.expectEqual(unclear.actionability, .unknown)
            t.expectNil(unclear.nextAction)
        },

        TestCase("E-F12: what was left is") { t in
            let at = Date(timeIntervalSince1970: 1_776_513_600)
            // theirs: server/src/__tests__/run-liveness.test.ts › run liveness classifier › treats issue comments, documents, products, and actions as progress
            let moved = L.classify(ended: .succeeded, work: .open, text: "Updated implementation.", evidence: .init(items: 1, notes: 1, files: 1, tools: 1, products: 1, latestAt: at))
            t.expectEqual(moved.state, .advanced)
            t.expectEqual(moved.lastUsefulAt, at)
            t.expectEqual(moved.reason, "it left 1 item, 1 note, 1 file, 1 product, 1 action")
            for one in [L.Evidence(items: 1), .init(notes: 1), .init(files: 2), .init(tools: 1), .init(products: 1)] {
                t.expectEqual(L.classify(ended: .succeeded, work: .open, text: "I will inspect the repo next.", evidence: one).state, .advanced, "each alone")
                t.expectEqual(L.classify(ended: .succeeded, work: .open, evidence: one).state, .advanced, "with no words")
            }
            // theirs: server/src/__tests__/run-liveness.test.ts › run liveness classifier › does not treat workspace operations alone as concrete progress
            let folder = L.classify(ended: .succeeded, work: .open, text: "I will inspect the repo next.", evidence: .init(folders: 1, latestAt: at))
            t.expectEqual(folder.state, .planOnly)
            t.expectNil(folder.lastUsefulAt)
            t.expectEqual(L.Evidence(items: -3), L.Evidence(), "no count is less than none")
        },

        TestCase("E-F12: a plan, when a plan was asked") { t in
            // theirs: server/src/__tests__/run-liveness.test.ts › run liveness classifier › uses explicit planning mode for the planning diagnostic exemption
            t.expectEqual(L.classify(ended: .succeeded, work: .open, text: "Plan:\n- Inspect files\n- Implement after approval", planning: true).state, .advanced)
            t.expectEqual(L.classify(ended: .succeeded, work: .open, text: "Plan:\n- Inspect files\n- Implement the service", planning: true).state, .advanced)
            // theirs: server/src/__tests__/run-liveness.test.ts › run liveness classifier › title and description cannot change liveness in explicit mode %s
            t.expectEqual(L.classify(ended: .succeeded, work: .open, text: "I will inspect the repo next.", planning: true).state, .advanced)
            t.expectEqual(L.classify(ended: .succeeded, work: .open, text: "I will inspect the repo next.").state, .planOnly, "a title is not read at all")
            // theirs: server/src/__tests__/run-liveness.test.ts › run liveness classifier › a standard-mode task can deliver a plan and complete without entering planning mode
            let written = "Plan:\n1. Inspect files.\n2. Implement the service."
            t.expectEqual(L.classify(ended: .succeeded, work: .open, text: written, evidence: .init(files: 1, plans: 1)).state, .advanced)
            t.expectEqual(L.classify(ended: .succeeded, work: .closed, text: written, evidence: .init(files: 1, plans: 1)).state, .completed)
            // theirs: server/src/__tests__/run-liveness.test.ts › run liveness classifier › exempts runs that update the plan document from plan-only classification
            t.expectEqual(L.classify(ended: .succeeded, work: .open, text: "Next steps:\n- inspect files\n- implement the service", evidence: .init(plans: 1)).state, .advanced)
            t.expectEqual(L.classify(ended: .succeeded, work: .open, text: "Next steps:\n- inspect files\n- implement the service").state, .planOnly)
            t.expectEqual(L.classify(ended: .succeeded, work: .open, text: "Plan: inspect files").state, .planOnly)
            t.expectEqual(L.classify(ended: .succeeded, work: .open, planning: true).state, .emptyResponse, "a plan that says nothing is none")
        },

        TestCase("E-F12: closed, blocked, reviewed, failed") { t in
            // theirs: server/src/__tests__/run-liveness.test.ts › run liveness classifier › classifies done issues as completed
            t.expectEqual(L.classify(ended: .succeeded, work: .closed, text: "Finished the implementation.").state, .completed)
            t.expectEqual(L.classify(ended: .succeeded, work: .blocked, text: "Done what could be.", evidence: .init(files: 1)).state, .blocked)
            // theirs: server/src/__tests__/run-liveness.test.ts › run liveness classifier › classifies declared blockers as blocked
            let blocked = L.classify(ended: .succeeded, work: .open, text: "I cannot proceed because I need access credentials.")
            t.expectEqual(blocked.state, .blocked)
            t.expectEqual(blocked.actionability, .blockedExternal)
            // theirs: server/src/__tests__/run-liveness.test.ts › run liveness classifier › treats PAP-2000-style validation output as runnable follow-up, not an external blocker
            let chain = L.classify(ended: .succeeded, work: .open, text: "A-1949 remains blocked until A-2000 is resolved.",
                                   notes: ["Validation is ready for the next pass.\n\n- Blocked chain context: A-1949 -> A-1999 -> A-2000\n- Next action: run npm test and report the row counts."])
            t.expectEqual(chain.state, .planOnly)
            t.expectEqual(chain.actionability, .runnable)
            t.expectEqual(chain.nextAction, "run npm test and report the row counts.")
            // theirs: server/src/__tests__/run-liveness.test.ts › run liveness classifier › prefers durable comments over raw transcript next-action noise
            let noted = L.classify(ended: .succeeded, work: .open, notes: ["Next action: run pnpm test -- --runInBand."], raw: ["tool_call: write\ncommand: rm -rf production-data\nNext action: deploy to production"])
            t.expectEqual(noted.actionability, .runnable)
            t.expectEqual(noted.nextAction, "run pnpm test -- --runInBand.")
            let raw = L.classify(ended: .succeeded, work: .open, raw: ["tool_call: write\n$ git push\n{\"event\": 1}\nNext action:\n- cat notes\n- deploy to production"])
            t.expectEqual(raw.nextAction, "deploy to production", "its noise left out")
            t.expectEqual(raw.state, .needsFollowup)
            t.expectEqual(L.classify(ended: .succeeded, work: .open, raw: ["tool_call: write\n$ git push\n{\"event\": 1}"]).state, .emptyResponse, "noise alone is no words")
            // theirs: server/src/__tests__/run-liveness.test.ts › run liveness classifier › keeps approval requests out of automatic continuation
            let approval = L.classify(ended: .succeeded, work: .open, text: "Next action: wait for board approval before continuing.")
            t.expectEqual(approval.state, .blocked)
            t.expectEqual(approval.actionability, .approvalRequired)
            t.expectEqual(approval.nextAction, "wait for board approval before continuing.")
            // theirs: server/src/__tests__/run-liveness.test.ts › run liveness classifier › routes production-sensitive next actions to manager review
            let deploy = L.classify(ended: .succeeded, work: .open, text: "Next action: deploy to production and verify live traffic.")
            t.expectEqual(deploy.state, .needsFollowup)
            t.expectEqual(deploy.actionability, .managerReview)
            t.expectEqual(deploy.nextAction, "deploy to production and verify live traffic.")
            t.expectEqual(L.classify(ended: .succeeded, work: .open, text: "Not blocked. Next: run tests").actionability, .runnable)
            t.expectEqual(L.classify(ended: .succeeded, work: .open, text: "Not blocked: it needs an access token later. Next: run tests").actionability, .runnable, "what it says it is not")
            t.expectEqual(L.classify(ended: .succeeded, work: .open, text: "No blockers.").actionability, .unknown)
            // theirs: server/src/__tests__/run-liveness.test.ts › run liveness classifier › uses killed background-task evidence instead of a generic failed-run reason
            t.expectEqual(L.classify(ended: .failed("process_lost"), work: .open, background: true).reason, "work left in the background was stopped; nothing durable goes on")
            t.expectEqual(L.classify(ended: .failed("timeout"), work: .closed, text: "Done.").state, .failed, "a failed run completes nothing")
            t.expectEqual(L.classify(ended: .failed("timeout")).reason, "the run failed (timeout)")
            t.expectEqual(L.classify(ended: .interrupted("killed")).state, .needsFollowup)
            t.expectEqual(L.classify(ended: .failed(String(repeating: "x", count: 900))).reason.count, 500)
        },
    ])
}
