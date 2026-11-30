import Foundation
import LampBoardCore
import TestKit

/// What holds a blocked piece of work up (A-A17): issue-blocker-attention.test.ts and
/// attention-service-blockers-and-feed.test.ts at dadbc495, their graphs as facts.
enum BlockerAttentionSuite {

    typealias N = BlockerAttention.Node
    static func facts(_ nodes: [N], _ edges: [String: [String]], active: Set<String> = [], waiting: Set<String> = [], pending: Set<String> = []) -> BlockerAttention.Facts {
        var f = BlockerAttention.Facts()
        f.nodes = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0) })
        f.edges = edges; f.active = active; f.waiting = waiting; f.pendingFinalize = pending
        return f
    }
    static func state(_ f: BlockerAttention.Facts, _ root: String = "A") -> BlockerAttention.State { BlockerAttention.verdict(f, root: root).state }
    static let blocked = N(id: "A", status: "blocked", role: "qa")

    static let I = "server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › "
    static let suite = TestSuite("Attention: what holds blocked work up", [
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › classifies a blocked parent as covered when its child has a running execution path
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › classifies a blocked parent as covered when its child's wake already created a queued run that has not started
        TestCase(":171, :197 a child with a run going, or queued, covers its parent") { t in
            let f = facts([blocked, N(id: "C", parent: "A", status: "todo", role: "eng")], ["A": ["C"]], active: ["C"])
            t.expectEqual(state(f), .covered)
        },
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › classifies a blocked parent whose children are all done as covered while its own children-completed run is queued
        TestCase(":229 children all done and its own run queued: covered") { t in
            t.expectEqual(state(facts([blocked, N(id: "C", parent: "A", status: "done")], ["A": ["C"]], active: ["A"])), .covered)
        },
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › keeps a blocked issue with no unresolved blockers and no active run as needs_attention
        TestCase(":263 nothing unresolved and no run: needs attention, on itself") { t in
            let v = BlockerAttention.verdict(facts([blocked], [:]), root: "A")
            t.expectEqual(v.state, .needsAttention); t.expectEqual(v.terminal, "A")
        },
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › does not cover a blocked parent through a wake whose created run already finished
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › does not cover a blocker from a stale run the issue no longer owns
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › does not treat an expired scheduled retry as actively covered work
        TestCase(":292, :502, :753 a run that ended, a run that is not the item's, a retry that expired: no cover") { t in
            t.expectEqual(state(facts([blocked, N(id: "B", status: "todo", role: "eng")], ["A": ["B"]], active: [])), .needsAttention)
        },
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › classifies an assigned backlog blocker leaf without a waiting path as attention-needed
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › treats a human-owned backlog blocker as a covered waiting path
        TestCase(":323, :348 a role's backlog leaf needs attention; the person's is covered") { t in
            let roleLeaf = BlockerAttention.verdict(facts([blocked, N(id: "B", status: "backlog", role: "eng")], ["A": ["B"]]), root: "A")
            t.expectEqual(roleLeaf.state, .needsAttention); t.expectEqual(roleLeaf.terminal, "B")
            t.expectEqual(state(facts([blocked, N(id: "B", status: "backlog", person: "me")], ["A": ["B"]])), .covered)
        },
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › keeps mixed blockers attention-required when any path lacks active work
        TestCase(":372 mixed: any path without work makes it attention") { t in
            let f = facts([blocked, N(id: "B", status: "todo", role: "eng"), N(id: "C", status: "todo", role: "ops")], ["A": ["B", "C"]], active: ["B"])
            let v = BlockerAttention.verdict(f, root: "A")
            t.expectEqual(v.state, .needsAttention); t.expectEqual([v.covered, v.attention], [1, 1]); t.expectEqual(v.terminal, "C")
        },
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › ignores cancelled direct children when counting unresolved blocker attention
        TestCase(":406 a cancelled child is a terminal blocker; a done one is none") { t in
            let v = BlockerAttention.verdict(facts([blocked, N(id: "C", parent: "A", status: "cancelled"), N(id: "D", parent: "A", status: "done")], ["A": ["C", "D"]]), root: "A")
            t.expectEqual(v.unresolved, 1); t.expectEqual(v.terminal, "C")
        },
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › covers recursive blocker chains when the downstream leaf has active work
        TestCase(":449 a chain whose leaf works is covered, however deep") { t in
            let f = facts([blocked, N(id: "B", status: "blocked", role: "x"), N(id: "C", status: "blocked", role: "y"), N(id: "D", status: "todo", role: "z")], ["A": ["B"], "B": ["C"], "C": ["D"]], active: ["D"])
            t.expectEqual(state(f), .covered)
        },
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › flags a chain whose leaf is in_review without an action path as stalled
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › does not flag an in_review leaf as stalled when an active run is still progressing it
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › flags a deep chain whose leaf is stalled in_review through multiple layers
        TestCase(":527, :553, :574 a leaf in review with nobody on it stalls the chain, through layers; with a run it does not") { t in
            let nodes = [blocked, N(id: "B", status: "blocked", role: "x"), N(id: "C", status: "blocked", role: "y"), N(id: "R", identifier: "LB-9", status: "in_review", role: "z")]
            let edges = ["A": ["B"], "B": ["C"], "C": ["R"]]
            let v = BlockerAttention.verdict(facts(nodes, edges), root: "A")
            t.expectEqual(v.state, .stalled); t.expectEqual(v.terminal, "R")
            t.expectEqual(state(facts(nodes, edges, active: ["R"])), .covered)
        },
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › returns the direct path and link details when an intermediate blocker is selected
        TestCase(":598 the direct blocker and the terminal one, as two") { t in
            let v = BlockerAttention.verdict(facts([blocked, N(id: "B", status: "blocked", role: "x"), N(id: "C", status: "backlog", role: "y")], ["A": ["B"], "B": ["C"]]), root: "A")
            t.expectEqual(v.direct, "B"); t.expectEqual(v.terminal, "C")
        },
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › prefers needs_attention over stalled when the chain also has a hard attention case
        TestCase(":639 a hard case is chosen over a stall") { t in
            let f = facts([blocked, N(id: "R", status: "in_review", role: "x"), N(id: "C", status: "cancelled")], ["A": ["R", "C"]])
            let v = BlockerAttention.verdict(f, root: "A")
            t.expectEqual(v.state, .needsAttention); t.expectEqual(v.terminal, "C")
        },
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › treats open liveness escalation blockers as covered waiting paths
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › does not treat cancelled liveness escalation issues as covered waiting paths
        TestCase(":671, :717 an open escalation is a waiting path; a cancelled one is not") { t in
            t.expectEqual(state(facts([blocked, N(id: "E", status: "todo", role: "x")], ["A": ["E"]], waiting: ["E"])), .covered)
            t.expectEqual(state(facts([blocked, N(id: "E", status: "cancelled")], ["A": ["E"]])), .needsAttention)
        },
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › returns blocked inbox attention for an unassigned blocker leaf and supports count/search
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › surfaces cancelled-blocker attention on an assigned todo source
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › excludes healthy active blockers from blocked inbox attention
        TestCase(":786, :817, :887 a leaf nobody has, a cancelled blocker: a row each; a healthy one: none") { t in
            let f = facts([blocked, N(id: "U", status: "todo"), N(id: "S", status: "todo", role: "a"), N(id: "X", status: "cancelled"), N(id: "H", status: "blocked", role: "b"), N(id: "W", status: "todo", role: "c")],
                          ["A": ["U"], "S": ["X"], "H": ["W"]], active: ["W"])
            t.expectEqual(BlockerAttention.rows(f, blocked: ["A", "S", "H"]).map(\.terminal).sorted(), ["U", "X"])
        },
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › classifies assigned backlog and invalid review leaves for blocked inbox attention
        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › classifies recovery issues and missing successful-run dispositions
        TestCase(":903, :951 a backlog leaf of a role and a review with nobody: rows; done but its end not settled: still a blocker") { t in
            let f = facts([blocked, N(id: "B", status: "backlog", role: "x"), N(id: "S", status: "blocked", role: "q"), N(id: "R", status: "in_review", role: "y"), N(id: "P", status: "blocked", role: "z"), N(id: "D", status: "done")],
                          ["A": ["B"], "S": ["R"], "P": ["D"]], pending: ["D"])
            t.expectEqual(Set(BlockerAttention.rows(f, blocked: ["A", "S", "P"]).map(\.terminal)), ["B", "R", "D"])
        },

        // theirs: server/src/__tests__/attention-service-blockers-and-feed.test.ts › attention service: blockers and feed › reports no blocking task rather than a self-reference when the blocker is unknown
        // theirs: server/src/__tests__/attention-service-blockers-and-feed.test.ts › attention service: blockers and feed › does not name the blocked task as its own blocker on a human-owned unblock row
        TestCase(":93, :259 an unknown blocker is named by its id, never as itself") { t in
            let v = BlockerAttention.verdict(facts([blocked], ["A": ["gone"]]), root: "A")
            t.expectEqual(v.sample, "gone"); t.expect(v.terminal != "A")
            let cycle = BlockerAttention.verdict(facts([blocked, N(id: "B", status: "blocked", role: "x")], ["A": ["B"], "B": ["A"]]), root: "A")
            t.expect(cycle.terminal != "A", "a cycle back to it names it not")
        },
        // theirs: server/src/__tests__/attention-service-blockers-and-feed.test.ts › attention service: blockers and feed › suppresses a blocked dependency row while its blocker is actively progressing
        // theirs: server/src/__tests__/attention-service-blockers-and-feed.test.ts › attention service: blockers and feed › suppresses a mixed blocker tree when any blocker is live
        TestCase(":111, :137 no row while any branch is alive") { t in
            let f = facts([blocked, N(id: "B", status: "in_progress", role: "x"), N(id: "C", status: "backlog", role: "y")], ["A": ["B", "C"]])
            t.expectEqual(BlockerAttention.rows(f, blocked: ["A"]).count, 0)
        },
        // theirs: server/src/__tests__/attention-service-blockers-and-feed.test.ts › attention service: blockers and feed › emits one terminal-blocker row with a cycle-safe transitive blocked-work count
        // theirs: server/src/__tests__/attention-service-blockers-and-feed.test.ts › attention service: blockers and feed › orders terminal blockers by blocked-work weight descending
        TestCase(":163, :217 one row per terminal blocker, cycle-safe, counting what waits through others; the heaviest first") { t in
            // QA waits on the engineer, who waits on the person's leaf nobody runs: one row, holds 2.
            let f = facts([N(id: "QA", status: "blocked", role: "qa"), N(id: "ENG", status: "blocked", role: "eng"), N(id: "LEAF", status: "todo"),
                           N(id: "X", status: "blocked", role: "x"), N(id: "L2", status: "cancelled")],
                          ["QA": ["ENG"], "ENG": ["LEAF", "QA"], "X": ["L2"]])
            let rows = BlockerAttention.rows(f, blocked: ["QA", "ENG", "X"])
            t.expectEqual(rows.map(\.terminal), ["LEAF", "L2"]); t.expectEqual(rows.first?.holds, ["ENG", "QA"]); t.expectEqual(rows.map(\.weight), [2, 1])
            // What waits through it without being blocked itself counts too: the review that waits on the engineer.
            let through = facts([N(id: "ENG", status: "blocked", role: "eng"), N(id: "LEAF", status: "todo"), N(id: "REV", status: "in_review", role: "qa")],
                                ["ENG": ["LEAF"], "REV": ["ENG"]])
            t.expectEqual(BlockerAttention.rows(through, blocked: ["ENG"]).first?.holds, ["ENG", "REV"])
        },
        TestCase("A-A17: deeper than eight is not followed: what is past it is not taken for covered") { t in
            var nodes = [blocked]; var edges: [String: [String]] = [:]
            var last = "A"
            for i in 0..<12 { let id = "n\(i)"; nodes.append(N(id: id, status: "blocked", role: "r")); edges[last] = [id]; last = id }
            nodes.append(N(id: "deep", status: "todo", role: "w")); edges[last] = ["deep"]
            t.expectEqual(state(facts(nodes, edges, active: ["deep"])), .needsAttention, "beyond the depth, no cover is assumed")
        },

        TestCase("A-A17: a cycle shorter than eight is cut where it closes, not at the depth: seven that all wait on each other are answered at once") { t in
            let ids = (0..<7).map { "c\($0)" }
            var nodes = [blocked] + ids.map { N(id: $0, status: "blocked", role: "r") }
            nodes.append(N(id: "leaf", status: "cancelled"))
            var edges = Dictionary(uniqueKeysWithValues: ids.map { id in (id, ids.filter { $0 != id }) })
            edges["A"] = ids
            edges["c6"]?.append("leaf")
            let f = facts(nodes, edges)
            let started = Date()
            let v = BlockerAttention.verdict(f, root: "A")
            let took = Date().timeIntervalSince(started)
            t.expectEqual(v.terminal, "leaf")
            // Without the cut, 7^8 paths: minutes in a debug build. With it, the paths of distinct items only.
            t.expect(took < 5, "\(took) s")
        },
    ])
}
