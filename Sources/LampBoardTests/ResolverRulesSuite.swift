import Foundation
import LampBoardCore
import TestKit

/// What a request keeps of who may answer it, what is never an agent's, who it may be addressed
/// to, and the cap of a run (A-I20, A-I21, A-I37). Cases of Paperclip's
/// `issue-thread-interactions-service.test.ts`, `cross-issue-influence-limit.test.ts` and
/// `issue-write-denial.test.ts`.
enum ResolverRulesSuite {

    typealias P = ResolverPolicy

    static func request(_ json: String) -> ItemRequest? {
        ItemRequest.read((try? JSONDecoder().decode(Engine.JSON.self, from: Data(json.utf8))) ?? .null).request
    }
    static let form = #""payload":{"version":1,"prompt":"Go?"}"#

    static let suite = TestSuite("What a request keeps of who answers it", [

        TestCase("the row keeps the snapshot whole; the requests of before are the person's; one that cannot be read, or is wider than it asked, is the person's") { t in
            for snapshot in [P.snapshot(requested: .anyone), P.snapshot(requested: .anyone, cap: .notCreator), P.snapshot(requested: .anyone, governed: true),
                             P.snapshot(requested: nil, standard: .anyone), P.snapshot(requested: .humanOnly)] {
                t.expectEqual(P.snapshot(column: P.column(snapshot)), snapshot)
            }
            t.expectEqual(P.column(P.snapshot(requested: nil)), "person", "what every request of before was")
            t.expectEqual(P.snapshot(column: "person").effective, .humanOnly)
            for column in ["", "anyone", "{", #"{"requested":"anyone"}"#] { t.expectEqual(P.snapshot(column: column).effective, .humanOnly, column) }
            let wider = #"{"effective":"anyone","provenance":"explicit","requested":"human_only","source":"requested"}"#
            t.expectEqual(P.snapshot(column: wider).effective, .humanOnly, "never wider than it asked")
        },

        TestCase("a request reads who may answer it and who it is for; resolver: person of before still reads; anything else is refused by name") { t in
            let read = request(#"{"kind":"request_confirmation","resolverPolicy":"not_creator","addressee":"shop/qa",\#(form)}"#)
            t.expectEqual(read?.resolverPolicy, .notCreator)
            t.expectEqual(read?.addressee, "shop/qa")
            t.expect(request(#"{"kind":"request_confirmation","resolver":"person",\#(form)}"#) != nil)
            for bad in [#""resolverPolicy":"board_only""#, #""resolver":"anyone""#, #""addressee":"qa""#, #""addressee":"shop/qa/x""#, #""addressee":"shop/ qa""#] {
                t.expectNil(request(#"{"kind":"request_confirmation",\#(bad),\#(form)}"#), bad)
            }
        },

        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › blocks human-only and tool-action interactions for agents
        TestCase("routes :3674: a choice lampd carries out, a review the project requires, a visit of several: governed, the person's whatever is asked") { t in
            let decision = request(#"{"kind":"decision","payload":{"version":1,"title":"T","options":[{"id":"a","label":"A","effects":[]}]}}"#)
            t.expect(decision.map(P.isGoverned) == true)
            t.expect(request(#"{"kind":"request_confirmation",\#(form)}"#).map(P.isGoverned) == false)
            t.expectEqual(P.snapshot(requested: .anyone, governed: true).effective, .humanOnly)
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › keeps ordinary task addressing optional and enforces valid explicit recipients
        TestCase("svc :489: addressed to itself, to a role that is gone, paused or cannot be woken, or with what is the person's: refused, each with why") { t in
            t.expectNil(P.addressRefusal("shop/qa", asker: "shop/dev", governed: false, standing: .active))
            t.expect(P.addressRefusal("shop/qa", asker: "shop/qa", governed: false, standing: .active)?.contains("itself") == true)
            t.expect(P.addressRefusal("shop/qa", asker: nil, governed: true, standing: .active)?.contains("the person's") == true)
            for (standing, words) in [(P.Standing.gone, "no role"), (.paused, "paused"), (.unknown, "cannot be woken")] {
                t.expect(P.addressRefusal("shop/qa", asker: "shop/dev", governed: false, standing: standing)?.contains(words) == true, words)
            }
            t.expect(P.isAgentName("acme-1/qa.lead") && !P.isAgentName("/qa") && !P.isAgentName("shop/") && !P.isAgentName("shop"))
        },

        // theirs: server/src/__tests__/cross-issue-influence-limit.test.ts › cross-issue influence limit rollout › allows the twentieth influence and fails closed on the twenty-first after the flip
        TestCase("limit :73: the twentieth goes, the twenty-first does not; the count is the attempt's") { t in
            t.expectEqual(P.cap(prior: 19), P.CapVerdict(allowed: true, count: 20, cap: 20))
            t.expectEqual(P.cap(prior: 20), P.CapVerdict(allowed: false, count: 21, cap: 20))
            t.expectEqual(P.answersPerRun, 20)
        },

        // theirs: packages/shared/src/issue-write-denial.test.ts › describeIssueWriteDenial › frames the per-run cap as a rate backstop, not a permission decision
        TestCase("denial: the cap is a brake on a run and not a refusal: the boundary, the attempt, who can act, and the next run as the way on") { t in
            let words = P.capWords(P.cap(prior: 20), agent: "blog/ed", owner: "shop/director")
            for part in ["cap of 20", "attempt 21", "not a refusal", "may still answer", "Who can act: blog/ed in its next run, or shop/director or the person", "next one"] {
                t.expect(words.contains(part), part)
            }
        },
    ])
}
