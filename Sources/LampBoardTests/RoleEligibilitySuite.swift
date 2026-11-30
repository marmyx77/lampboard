import Foundation
import LampBoardCore
import TestKit

/// T-C01, T-C02, T-C03, T-C06: who may be given work and who may be started, by their life
/// and their managers'. Paperclip's packages/shared/src/agent-eligibility.test.ts and
/// server/src/__tests__/agent-reporting-chain.test.ts.
enum RoleEligibilitySuite {

    typealias Member = RoleChain.Member
    static func m(_ slug: String, _ name: String? = nil, _ status: RoleLifecycle.Status? = .idle, to boss: String? = nil) -> Member {
        Member(slug: slug, name: name, status: status, reportsTo: boss)
    }
    static func of(_ slug: String, _ members: [Member]) -> RoleEligibility { RoleEligibility.of(slug, among: members) }
    static let cto = m("cto", "CTO")

    static let suite = TestSuite("RoleEligibility", work + warning + generated)

    static let work: [TestCase] = [
        // theirs: packages/shared/src/agent-eligibility.test.ts › agent work eligibility › allows healthy active agents to accept work and be invoked
        TestCase("agent-eligibility.test.ts :24 a role that stands, under one that stands, takes work and may be started") { t in
            let e = of("coder", [m("coder", "Coder", .idle, to: "cto"), cto])
            t.expect(e.mayBeAssigned && e.mayBeWoken && !e.endsRuns)
            t.expectEqual(e.assigning, .eligible)
            t.expectEqual(e.waking, .eligible)
            t.expect(e.health.isHealthy)
            t.expectNil(e.assignmentRefusal())
            t.expectNil(e.wakeRefusal)
            t.expectEqual(e.name, "Coder")
            for status in [RoleLifecycle.Status.running, .error] { t.expect(of("coder", [m("coder", nil, status)]).mayBeWoken, status.rawValue) }
        },
        // theirs: packages/shared/src/agent-eligibility.test.ts › agent work eligibility › blocks terminated and pending approval agents from assignment and invocation
        TestCase("agent-eligibility.test.ts :41 one that is over, or waits for a yes, takes no work and is not started") { t in
            for (status, reason) in [(RoleLifecycle.Status.terminated, RoleEligibility.Reason.terminated), (.pendingApproval, .pendingApproval)] {
                let e = of("coder", [m("coder", "Coder", status, to: "cto"), cto])
                t.expect(!e.mayBeAssigned && !e.mayBeWoken)
                t.expectEqual(e.assigning, reason)
                t.expectEqual(e.waking, reason)
                t.expectEqual(e.endsRuns, status == .terminated, "only what is over stops its runs")
            }
            t.expectEqual(of("c", [m("c", "Coder", .terminated)]).assignmentRefusal(), "Coder is no longer a role: it cannot be given work")
            t.expectEqual(of("c", [m("c", "Coder", .terminated)]).assignmentRefusal(.routine), "Coder is no longer a role: it cannot be given a routine")
            t.expectEqual(of("c", [m("c", "Coder", .pendingApproval)]).assignmentRefusal(), "Coder waits for your yes: it cannot be given work yet")
            t.expectEqual(of("c", [m("c", "Coder", .terminated)]).wakeRefusal, "Coder is no longer a role")
            t.expectEqual(of("c", [m("c", "Coder", .pendingApproval)]).wakeRefusal, "Coder waits for your yes")
        },
        // theirs: packages/shared/src/agent-eligibility.test.ts › agent work eligibility › allows paused agents to keep assignments but blocks invocation
        TestCase("agent-eligibility.test.ts :55 one that is paused keeps its work, and is not started") { t in
            let e = of("coder", [m("coder", "Coder", .paused, to: "cto"), cto])
            t.expect(e.mayBeAssigned && !e.mayBeWoken && !e.endsRuns)
            t.expectEqual(e.assigning, .eligible)
            t.expectEqual(e.waking, .paused)
            t.expectEqual(e.wakeRefusal, "Coder is paused")
        },
        // theirs: packages/shared/src/agent-eligibility.test.ts › agent work eligibility › reports unknown lifecycle statuses explicitly
        TestCase("agent-eligibility.test.ts :67 one whose life cannot be read takes nothing, and that is said as what it is") { t in
            let e = of("coder", [m("coder", "Coder", nil, to: "cto"), cto])
            t.expect(!e.mayBeAssigned && !e.mayBeWoken && !e.endsRuns)
            t.expectEqual(e.assigning, .unknown)
            t.expectEqual(e.waking, .unknown)
            t.expect(e.health.isHealthy)
            t.expectEqual(e.assignmentRefusal(), "how Coder stands cannot be read: it cannot be given work now")
            t.expectEqual(e.wakeRefusal, "how Coder stands cannot be read")
        },
        // theirs: packages/shared/src/agent-eligibility.test.ts › agent work eligibility › blocks active descendants of terminated ancestors and reports repair details
        TestCase("agent-eligibility.test.ts :80 under managers that are over: every one is told, the nearest first, with what to do") { t in
            let members = [m("qa-2", "QA 2", .idle, to: "cto-2"), m("cto-2", "CTO 2", .terminated, to: "ceo-2"), m("ceo-2", "CEO 2", .terminated)]
            let h = RoleChain.health(of: "qa-2", among: members)
            t.expectEqual(h.broken, .terminated)
            t.expectEqual(h.chain, [.init(slug: "qa-2", name: "QA 2", status: "idle", reportsTo: "cto-2", depth: 0),
                                    .init(slug: "cto-2", name: "CTO 2", status: "terminated", reportsTo: "ceo-2", depth: 1),
                                    .init(slug: "ceo-2", name: "CEO 2", status: "terminated", depth: 2)])
            t.expectEqual(h.chain.map(\.isSelf), [true, false, false])
            t.expectEqual(h.at, "cto-2")
            t.expectEqual(h.invalid.map(\.slug), ["cto-2", "ceo-2"])
            t.expectEqual(h.repair, "QA 2 answers to CTO 2, which is no longer a role. Change who QA 2, or the manager in between, answers to; or end QA 2.")
            let e = of("qa-2", members)
            t.expect(!e.mayBeAssigned && !e.mayBeWoken && e.endsRuns)
            t.expectEqual(e.assigning, .invalidChain)
            t.expectEqual(e.waking, .invalidChain)
            t.expectEqual(e.assignmentRefusal(.routine), "QA 2 cannot be given a routine: " + (h.repair ?? "(no repair)"))
            t.expectEqual(e.wakeRefusal, h.repair)
            // Its own life is said before its chain.
            t.expectEqual(of("q", [m("q", nil, .paused, to: "x")]).waking, .paused)
            t.expectEqual(of("q", [m("q", nil, .paused, to: "x")]).assigning, .invalidChain)
        },
        // theirs: packages/shared/src/agent-eligibility.test.ts › agent work eligibility › blocks agents whose manager is missing from the company org
        TestCase("agent-eligibility.test.ts :118 under a manager that is not there") { t in
            let e = of("qa-3", [m("qa-3", "QA 3", .idle, to: "gone")])
            t.expectEqual(e.health.broken, .missing)
            t.expectEqual(e.health.chain.last, .init(slug: "gone", name: "gone", status: "missing", depth: 1))
            t.expectEqual(e.health.chain.count, 2)
            t.expectEqual(e.health.invalid.map(\.status), ["missing"])
            t.expectEqual(e.health.repair, "QA 3 answers to gone, which is not a role of the team. Change who QA 3, or the manager in between, answers to; or end QA 3.")
            t.expectEqual(e.assigning, .invalidChain)
            t.expectEqual(e.waking, .invalidChain)
        },
        // theirs: packages/shared/src/agent-eligibility.test.ts › agent work eligibility › blocks agents with reporting cycles
        TestCase("agent-eligibility.test.ts :137 in a loop") { t in
            let e = of("qa-4", [m("qa-4", "QA 4", .idle, to: "cto-4"), m("cto-4", "CTO 4", .idle, to: "qa-4")])
            t.expectEqual(e.health.broken, .cycle)
            t.expectEqual(e.health.chain.map { "\($0.slug) \($0.status) \($0.depth)" }, ["qa-4 idle 0", "cto-4 idle 1", "qa-4 cycle 2"])
            t.expectEqual(e.health.chain.last?.reportsTo, "cto-4")
            t.expectEqual(e.health.repair, "QA 4 answers to QA 4, which answers to it in turn. Change who QA 4, or the manager in between, answers to; or end QA 4.")
            t.expectEqual(e.assigning, .invalidChain)
            t.expectEqual(e.waking, .invalidChain)
        },
        // theirs: server/src/services/agent-invokability.ts#evaluateAgentInvokability at dadbc495
        TestCase("a name that is no role is said as that, whatever is asked") { t in
            let e = of("nobody", [cto])
            t.expectEqual(e.assigning, .missing)
            t.expectEqual(e.waking, .missing)
            t.expect(!e.endsRuns)
            t.expectEqual(e.assignmentRefusal(), "nobody is not a role of the team")
            t.expectEqual(e.wakeRefusal, "nobody is not a role of the team")
        },
    ]

    static let warning: [TestCase] = [
        // theirs: packages/shared/src/agent-eligibility.test.ts › paused escalation path warning › warns when an active agent's manager is paused
        TestCase("agent-eligibility.test.ts :161 its manager is paused: it goes on, and whom to resume is said") { t in
            let e = of("coder", [m("coder", "Coder", .idle, to: "cto"), m("cto", "CTO", .paused)])
            t.expect(e.mayBeWoken && e.health.isHealthy)
            t.expectEqual(e.health.paused, ["cto"])
            t.expectEqual(e.health.warning, "Coder answers to CTO, which is paused: what is passed up to it is never worked on. Resume CTO, or change who Coder answers to.")
        },
        // theirs: packages/shared/src/agent-eligibility.test.ts › paused escalation path warning › warns about a paused grandparent through a healthy manager
        TestCase("agent-eligibility.test.ts :175 one further up is paused; of two, the nearest is named") { t in
            let up = of("coder", [m("coder", "Coder", .idle, to: "cto"), m("cto", "CTO", .idle, to: "ceo"), m("ceo", "CEO", .paused)])
            t.expectEqual(up.health.paused, ["ceo"])
            t.expectEqual(up.health.warning?.contains("CEO, which is paused"), true)
            let both = of("coder", [m("coder", "Coder", .idle, to: "cto"), m("cto", "CTO", .paused, to: "ceo"), m("ceo", "CEO", .paused)])
            t.expectEqual(both.health.paused, ["cto", "ceo"])
            t.expectEqual(both.health.warning?.hasPrefix("Coder answers to CTO,"), true)
        },
        // theirs: packages/shared/src/agent-eligibility.test.ts › paused escalation path warning › does not warn when the agent itself is paused
        TestCase("agent-eligibility.test.ts :187 no warning for one that is paused itself, or over, or waits for a yes: its managers are still told") { t in
            for status in [RoleLifecycle.Status.paused, .terminated, .pendingApproval] {
                let h = of("coder", [m("coder", "Coder", status, to: "cto"), m("cto", "CTO", .paused)]).health
                t.expectNil(h.warning, status.rawValue)
                t.expectEqual(h.paused, ["cto"])
            }
        },
        // theirs: packages/shared/src/agent-eligibility.test.ts › paused escalation path warning › does not warn for agents with unknown statuses
        TestCase("agent-eligibility.test.ts :198 no warning for one whose life cannot be read") { t in
            let e = of("coder", [m("coder", "Coder", nil, to: "cto"), m("cto", "CTO", .paused)])
            t.expect(!e.mayBeWoken)
            t.expectNil(e.health.warning)
        },
        // theirs: packages/shared/src/agent-eligibility.test.ts › paused escalation path warning › does not warn on a fully active chain
        TestCase("agent-eligibility.test.ts :207 no warning when all stand") { t in
            let h = of("coder", [m("coder", "Coder", .idle, to: "cto"), cto]).health
            t.expectNil(h.warning)
            t.expectEqual(h.paused, [])
        },
        // theirs: packages/shared/src/agent-eligibility.test.ts › paused escalation path warning › keeps invalid-chain classification for terminated ancestors, without duplicating them as paused
        TestCase("agent-eligibility.test.ts :216 a manager that is over is not also one that is paused") { t in
            let h = of("coder", [m("coder", "Coder", .idle, to: "cto"), m("cto", "CTO", .terminated)]).health
            t.expectEqual(h.broken, .terminated)
            t.expectEqual(h.paused, [])
            t.expectNil(h.warning)
        },
    ]

    /// A chart made from a seed: deep, a tree, a loop, or anything.
    static func chart(_ seed: UInt64) -> [Member] {
        var x = seed &* 0x9E37_79B9_7F4A_7C15 | 1
        func next(_ n: Int) -> Int { x ^= x << 13; x ^= x >> 7; x ^= x << 17; return Int(x % UInt64(n)) }
        let statuses: [RoleLifecycle.Status?] = [.idle, .idle, .idle, .running, .error, .paused, .terminated, .pendingApproval, nil]
        let shape = seed % 4, size = shape == 0 ? 45 : 2 + next(44)
        return (0..<size).map { i in
            var boss: String?
            switch shape {
            case 0: boss = i == 0 ? nil : "r\(i - 1)"
            case 1: boss = i == 0 || next(8) == 0 ? nil : "r\(next(i))"
            case 2: boss = "r\((i + 1) % size)"
            default: boss = next(6) == 0 ? nil : next(7) == 0 ? "gone" : "r\(next(size))"
            }
            return m("r\(i)", nil, next(5) < 3 ? .idle : statuses[next(statuses.count)], to: boss)
        }
    }

    static let generated: [TestCase] = [
        // theirs: server/src/__tests__/agent-reporting-chain.test.ts › agent reporting chain › gives the same invokability and org-chain health as the whole-company list for generated org charts
        TestCase("agent-reporting-chain.test.ts :58 of sixty charts, each role's own managers alone say what the whole team says") { t in
            var reasons: Set<RoleEligibility.Reason> = [], broken: Set<String> = [], deepest = 0
            for seed in 1...60 {
                let all = chart(UInt64(seed))
                for role in all {
                    let whole = of(role.slug, all)
                    // Only itself and those it answers to.
                    var above: [Member] = [role], current = role.reportsTo
                    while let slug = current, !above.contains(where: { $0.slug == slug }), let found = all.first(where: { $0.slug == slug }) { above.append(found); current = found.reportsTo }
                    t.expectEqual(of(role.slug, above.reversed()), whole, "chart \(seed), \(role.slug)")
                    reasons.insert(whole.waking)
                    broken.insert(whole.health.broken?.rawValue ?? "healthy")
                    deepest = max(deepest, whole.health.chain.count - 1)
                }
            }
            t.expectEqual(reasons, [.eligible, .paused, .terminated, .pendingApproval, .unknown, .invalidChain])
            t.expectEqual(broken, ["healthy", "missing", "cycle", "terminated"])
            t.expect(deepest >= 40, "\(deepest)")
        },
        // theirs: server/src/__tests__/agent-reporting-chain.test.ts › agent reporting chain › reads only the agent's own managers, and nothing for a root agent
        TestCase("agent-reporting-chain.test.ts :85 a chain holds its own managers, nearest first, and one at the top nobody") { t in
            let all = (0..<50).map { i in m("a\(i)", nil, .idle, to: i == 0 ? nil : "a\(i < 10 ? i - 1 : 0)") }
            t.expectEqual(of("a9", all).health.chain.dropFirst().map(\.slug), (0..<9).reversed().map { "a\($0)" })
            t.expectEqual(of("a0", all).health.chain.map(\.slug), ["a0"])
            t.expectEqual(of("a49", all).health.chain.map(\.slug), ["a49", "a0"])
            t.expectEqual(of("a9", [all[9]]).health.broken, .missing)
        },
    ]
}
