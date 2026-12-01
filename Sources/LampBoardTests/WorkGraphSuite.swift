import Foundation
import LampBoardCore
import TestKit

/// What blocks what, walked to the first leaf with no path.
// Every case: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier
enum WorkGraphSuite {
    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    typealias G = WorkGraph

    static let manager = G.Role("manager"), coder = G.Role("coder", reportsTo: "manager")
    static func source(_ status: WorkState = .blocked, role: String? = "coder") -> G.Node { G.Node("source", status, role: role) }
    static func blocker(_ status: WorkState, role: String? = nil, _ change: (inout G.Node) -> Void = { _ in }) -> G.Node {
        var n = G.Node("blocker", status, role: role)
        change(&n)
        return n
    }
    static func find(_ nodes: [G.Node], edges: [G.Edge] = [.init("blocker", blocks: "source")], roles: [G.Role] = [coder, manager]) -> [G.Finding] {
        G.findings(project: "shop", nodes, edges: edges, roles: roles, now: t0)
    }
    static func reviewed(_ change: (inout G.Node) -> Void = { _ in }) -> G.Node {
        var n = G.Node("review", .inReview, role: "coder")
        change(&n)
        return n
    }

    static let suite = TestSuite("Recovery: what blocks what", [

        // theirs: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › detects a PAP-1703-style blocked chain with an unassigned blocker and stable incident key
        TestCase("E-R13: a blocker that is nobody's, with a key that does not change") { t in
            let f = find([source(), blocker(.todo)])
            t.expectEqual(f.count, 1)
            t.expectEqual(f.first.map { [$0.item, $0.state.rawValue, $0.leaf, $0.candidates.first?.role ?? "-", $0.key] },
                          ["source", "blocked_by_unassigned_issue", "blocker", "manager", "harness_liveness:shop:source:blocked_by_unassigned_issue:blocker"])
            t.expectEqual(f.first?.path, ["source", "blocker"])
        },

        // theirs: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › does not use free-form executive role or name matching for recovery ownership
        TestCase("E-R14: never by a name or a title: the one at the top, then anybody") { t in
            let f = find([source(role: nil), blocker(.todo)], roles: [G.Role("chief-executive", reportsTo: "root"), G.Role("root")])
            t.expectEqual(f.first?.candidates, [.init("root", .root), .init("chief-executive", .fallback)])
        },

        // theirs: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › does not flag a live blocked chain with an active assignee and wake path
        TestCase("E-R13: a blocker whose role is woken is no trouble") { t in
            t.expectEqual(find([source(), blocker(.todo, role: "b") { $0.wakes = 1 }], roles: [coder, manager, G.Role("b", reportsTo: "manager")]), [])
        },

        // theirs: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › detects an assigned backlog blocker leaf with no action path
        TestCase("E-R13: a blocker somebody has put aside") { t in
            let f = find([source(), blocker(.backlog, role: "b")], roles: [coder, manager, G.Role("b", reportsTo: "manager")])
            t.expectEqual(f.map { [$0.state.rawValue, $0.candidates.first?.role ?? "-", $0.key] }, [["blocked_by_assigned_backlog_issue", "b", "harness_liveness:shop:source:blocked_by_assigned_backlog_issue:blocker"]])
        },

        // theirs: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › does not flag an assigned backlog blocker that has an explicit waiting path
        TestCase("E-R13: put aside, and the person's, or running, or being recovered: no trouble") { t in
            let roles = [coder, manager, G.Role("b", reportsTo: "manager")]
            t.expectEqual(find([source(), blocker(.backlog) { $0.person = true }], roles: roles), [])
            t.expectEqual(find([source(), blocker(.backlog, role: "b") { $0.running = 1 }], roles: roles), [])
            t.expectEqual(find([source(), blocker(.backlog, role: "b") { $0.recoveries = 1 }], roles: roles), [])
        },

        // theirs: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › does not flag an unassigned blocker that already has an active execution path
        TestCase("E-R13: nobody's, and already running") { t in t.expectEqual(find([source(), blocker(.todo) { $0.running = 1 }]), []) },

        // theirs: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › detects cancelled blockers and uninvokable blocker assignees deterministically
        TestCase("E-R13: a blocker that was withdrawn is named; one whose role is paused too") { t in
            let paused = [coder, manager, G.Role("b", .paused)]
            let gone = find([source(), blocker(.cancelled, role: "b")], roles: paused)
            t.expectEqual(gone.first?.state, .cancelled)
            t.expectEqual(gone.first?.reason, "source is still blocked by blocker, which was withdrawn.")
            t.expectEqual(find([source(), blocker(.todo, role: "b")], roles: paused).first?.state, .uninvokable)
        },

        // theirs: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › detects a cancelled blocker on an assigned todo source
        TestCase("E-R13: a piece of work to do, behind one that was withdrawn") { t in
            let f = find([source(.todo), blocker(.cancelled, role: "b")], roles: [coder, manager, G.Role("b")])
            t.expectEqual(f.map { [$0.item, $0.state.rawValue, $0.leaf] }, [["source", "blocked_by_cancelled_issue", "blocker"]])
        },

        // theirs: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › prefers the blocker finding for an in-review source with a cancelled blocker
        TestCase("E-R13: in review behind one that was withdrawn: one finding, the blocker's") { t in
            t.expectEqual(find([source(.inReview), blocker(.cancelled, role: "b")], roles: [coder, manager, G.Role("b")]).map(\.state), [.cancelled])
        },

        // theirs: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › detects blocker assignees under terminated org ancestors as uninvokable
        TestCase("E-R13: a role that answers to one that is over may not run") { t in
            let f = find([source(), blocker(.todo, role: "qa2")], roles: [coder, manager, G.Role("qa2", reportsTo: "cto2"), G.Role("cto2", .terminated, reportsTo: "ceo2"), G.Role("ceo2", .terminated)])
            t.expectEqual(f.map(\.state), [.uninvokable])
            t.expectEqual(f.first?.reason, "source is blocked by blocker, whose role, qa2, answers to somebody who is gone.")
            t.expectEqual(f.first?.candidates.first?.role, "manager")
        },

        // theirs: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › detects invalid in_review execution participant
        TestCase("E-R13: a review by a role there is not") { t in
            var n = source(.inReview)
            n.reviewer = .role("missing")
            t.expectEqual(find([n], edges: []).map { [$0.state.rawValue, $0.key] }, [["invalid_review_participant", "harness_liveness:shop:source:invalid_review_participant:missing"]])
            n.reviewer = .unknown
            t.expectEqual(find([n], edges: []).map(\.key), ["harness_liveness:shop:source:invalid_review_participant:none"])
        },

        // theirs: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › detects the PAP-2239-style blocked chain at the first stalled in_review leaf without duplicate findings
        TestCase("E-R13: down the chain to the first leaf that stands still, said once") { t in
            let f = find([source(), G.Node("phase", .blocked, role: "coder"), G.Node("leaf", .inReview, role: "coder")], edges: [.init("phase", blocks: "source"), .init("leaf", blocks: "phase")])
            t.expectEqual(f.map { [$0.item, $0.state.rawValue, $0.leaf, $0.candidates.first?.role ?? "-"] }, [["source", "in_review_without_action_path", "leaf", "coder"]])
            t.expectEqual(f.first?.path, ["source", "phase", "leaf"])
        },

        // theirs: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › skips paused stalled review assignees when choosing recovery owner candidates
        TestCase("E-R14: a role that is paused is passed over: the next up the chain") { t in
            let f = find([reviewed()], edges: [], roles: [G.Role("coder", .paused, reportsTo: "manager"), manager])
            t.expectEqual(f.map(\.state), [.review])
            t.expectEqual(f.first?.candidates, [.init("manager", .assigneeChain)])
        },

        TestCase("E-R14: its role paused and its manager paused: the next up the chain, then the one at the top, then anybody; a paused one never") { t in
            let roles = [G.Role("b", .paused, reportsTo: "manager"), G.Role("manager", .paused, reportsTo: "boss"), G.Role("boss"), G.Role("coder", reportsTo: "manager")]
            let f = find([source(), blocker(.todo, role: "b")], roles: roles)
            t.expectEqual(f.map(\.state), [.uninvokable])
            t.expectEqual(f.first?.candidates, [.init("boss", .assigneeChain), .init("coder", .fallback)])
        },

        // theirs: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › does not flag healthy in_review issues with an explicit action path
        TestCase("E-R13: a review with a reviewer, a person, a run, a wake, a question, an approval, a recovery, a check to come") { t in
            let paths: [(inout G.Node) -> Void] = [{ $0.reviewer = .role("coder") }, { $0.reviewer = .person }, { $0.person = true; $0.role = nil }, { $0.running = 1 }, { $0.wakes = 1 }, { $0.questions = 1 },
                                                   { $0.approvals = 1 }, { $0.recoveries = 1 }, { $0.outside = 1 }, { $0.monitorAt = t0 + 60 }]
            for (i, change) in paths.enumerated() { t.expectEqual(find([reviewed(change)], edges: []), [], "path \(i)") }
            t.expectEqual(find([reviewed { $0.monitorAt = t0 - 60 }], edges: []).count, 1, "a check of the past")
        },

        // theirs: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › does not treat a participant retained after changes are requested as an active review path
        TestCase("E-R13: changes were asked for: its reviewer is no path any more") { t in t.expectEqual(find([reviewed { $0.reviewer = nil }], edges: []).map(\.state), [.review]) },

        // theirs: server/src/__tests__/issue-liveness.test.ts › issue graph liveness classifier › still flags a stalled in_review issue when its blocker has an active run
        TestCase("E-R13: a review that stands still is said, though what blocks it runs") { t in
            var running = G.Node("blocker", .inProgress, role: "coder")
            running.running = 1
            t.expectEqual(find([reviewed(), running], edges: [.init("blocker", blocks: "review")]).map { [$0.item, $0.state.rawValue, $0.leaf] }, [["review", "in_review_without_action_path", "review"]])
        },

        // theirs: server/src/__tests__/issue-graph-liveness-equivalence.test.ts › returns the pre-fix findings for blocked chains, cycles and terminal blockers
        TestCase("E-R13: a circle is cut, and a blocker that is done is none") { t in
            let a = G.Node("a", .blocked, role: "coder"), b = G.Node("b", .blocked, role: "coder")
            t.expectEqual(find([a, b], edges: [.init("a", blocks: "b"), .init("b", blocks: "a")]), [], "each is inside the other: the rule of two that wait on each other says it")
            let entry = find([source(), a, b], edges: [.init("a", blocks: "source"), .init("b", blocks: "a"), .init("a", blocks: "b")])
            t.expectEqual(entry, [], "no leaf: cut")
            let walked = G.walk(project: "shop", [source(), a, b], edges: [.init("a", blocks: "source"), .init("b", blocks: "a"), .init("a", blocks: "b")], roles: [coder, manager], now: t0)
            t.expect(walked.steps <= 6, "cut at once, in \(walked.steps) steps")
            t.expectEqual(find([source(), blocker(.done)]), [])
            t.expectEqual(find([source()], edges: [.init("nowhere", blocks: "source")]), [])
        },

        // theirs: server/src/__tests__/issue-graph-liveness-equivalence.test.ts › reads each agent and each path a number of times that does not grow with the reviews
        TestCase("E-R13: eight hundred pieces of work are walked in a moment") { t in
            let nodes = (0..<800).map { G.Node("n\($0)", $0 % 3 == 0 ? .inReview : .blocked, role: "coder") }
            let edges = (1..<800).map { G.Edge("n\($0 - 1)", blocks: "n\($0)") }
            let from = Date()
            _ = find(nodes, edges: edges)
            t.expect(Date().timeIntervalSince(from) < 5, "\(Date().timeIntervalSince(from)) s")
        },
    ])
}
