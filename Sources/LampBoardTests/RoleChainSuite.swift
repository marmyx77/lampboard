import Foundation
@testable import LampBoardCore
import TestKit

/// T-C13, and the part of T-C01 a resume and an end need: who answers to whom.
enum RoleChainSuite {

    static func role(_ slug: String, _ boss: String? = nil) -> TeamRole {
        TeamRole(slug: slug, name: slug.uppercased(), reportsTo: boss, instructions: "x")
    }
    /// ceo ← cto ← qa; ceo ← cmo.
    static let team = [role("ceo"), role("cto", "ceo"), role("qa", "cto"), role("cmo", "ceo")]

    static func health(_ slug: String, _ roles: [TeamRole] = team, over: Set<String> = [], paused: Set<String> = []) -> RoleChain.Health {
        RoleChain.health(of: slug, in: roles, over: over, paused: paused)
    }

    static let suite = TestSuite("RoleChain", [

        TestCase("the chain of command, nearest first; it stops at a loop and at a manager that is gone") { t in
            t.expectEqual(RoleChain.above("qa", in: team).map(\.slug), ["cto", "ceo"])
            t.expectEqual(RoleChain.above("ceo", in: team).map(\.slug), [])
            t.expectEqual(RoleChain.above("nobody", in: team).map(\.slug), [])
            t.expectEqual(RoleChain.above("a", in: [role("a", "b"), role("b", "c"), role("c", "b")]).map(\.slug), ["b", "c"])
            t.expectEqual(RoleChain.above("a", in: [role("a", "a")]).map(\.slug), [])
            t.expectEqual(RoleChain.above("a", in: [role("a", "gone")]).map(\.slug), [])
            let long = (0...60).map { role("r\($0)", $0 < 60 ? "r\($0 + 1)" : nil) }
            t.expectEqual(RoleChain.above("r0", in: long).count, 50)
        },
        TestCase("the team as a tree: every role once, in its order; one whose boss is gone, or a loop, is at the top rather than nowhere") { t in
            func text(_ nodes: [RoleChain.Node]) -> String { nodes.map { $0.role + ($0.reports.isEmpty ? "" : "(" + text($0.reports) + ")") }.joined(separator: " ") }
            t.expectEqual(text(RoleChain.tree(team)), "ceo(cto(qa) cmo)")
            t.expectEqual(text(RoleChain.tree([role("qa", "cto"), role("cto", "ceo"), role("ceo")])), "ceo(cto(qa))")
            t.expectEqual(text(RoleChain.tree([role("a", "gone"), role("b", "a")])), "a(b)")
            t.expectEqual(text(RoleChain.tree([role("a", "gone"), role("c")])), "a c", "in the team's order")
            t.expectEqual(text(RoleChain.tree([role("a", "b"), role("b", "a"), role("c")])), "c a(b)")
            t.expectEqual(text(RoleChain.tree([role("a", "a")])), "a")
            t.expectEqual(text(RoleChain.tree([])), "")
            t.expectEqual(RoleChain.tree(team).first?.name, "CEO")
        },
        TestCase("a healthy chain has nothing to mend; the first that breaks it is named, with what to do") { t in
            t.expect(health("qa").isHealthy)
            t.expectNil(health("qa").repair)
            t.expectEqual(health("qa", over: ["ceo"]).broken, .terminated)
            t.expectEqual(health("qa", over: ["ceo", "cto"]).at, "cto", "the nearest")
            t.expectEqual(health("qa", over: ["cto"]).repair, "qa answers to cto, which is no longer a role. Change who qa, or the manager in between, answers to; or end qa.")
            t.expect(health("qa", over: ["qa", "cmo"]).isHealthy, "its own end, or another branch's, is not its chain")
            let gone = health("a", [role("a", "b"), role("b", "gone")])
            t.expectEqual(gone.broken, .missing)
            t.expectEqual(gone.at, "gone")
            t.expectEqual(gone.repair, "a answers to gone, which is not a role of the team. Change who a, or the manager in between, answers to; or end a.")
            let loop = health("a", [role("a", "b"), role("b", "a")])
            t.expectEqual(loop.broken, .cycle)
            t.expectEqual(loop.at, "a")
            t.expectEqual(health("a", [role("a", "a")]).broken, .cycle)
            t.expectEqual(health("a", [role("a", "b"), role("b", "c"), role("c", "b")]).broken, .cycle, "a loop above it")
        },
        TestCase("the managers kept still are said, nearest first, and break nothing") { t in
            t.expectEqual(health("qa", paused: ["ceo", "cto", "qa"]).paused, ["cto", "ceo"])
            t.expect(health("qa", paused: ["ceo"]).isHealthy)
        },
        TestCase("the roles an end leaves with nobody to answer to: all those below it, but those already over") { t in
            t.expectEqual(RoleChain.orphans(of: "cto", in: team, over: []), ["qa"])
            t.expectEqual(RoleChain.orphans(of: "ceo", in: team, over: []), ["cto", "qa", "cmo"])
            t.expectEqual(RoleChain.orphans(of: "ceo", in: team, over: ["cto"]), ["qa", "cmo"])
            t.expectEqual(RoleChain.orphans(of: "qa", in: team, over: []), [])
            t.expectEqual(RoleChain.orphans(of: "ceo", in: [role("a", "a"), role("ceo")], over: []), [], "a loop elsewhere is not its doing")
        },
    ])
}
