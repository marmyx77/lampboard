import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The cap of a run on the requests of other tasks it answers (A-I37), over the real `lampd`.
/// Cases of Paperclip's `interaction-resolution-cross-issue-cap-postgres` (cap) and
/// `cross-issue-influence-limit` (limit).
enum AnswerCapSuite {

    typealias A = AgentAnswerSuite
    typealias Q = RequestCircuitSuite

    static func counter(_ lampd: RealLampD) -> AnswerCounter { AnswerCounter(paths: Q.desk(lampd).paths) }

    /// A run that has answered `n` requests of other tasks already.
    static func spend(_ lampd: RealLampD, run: String = "b7#1", _ n: Int) {
        for i in 0..<n { try? counter(lampd).charge(run: run, item: "spent-\(i)", at: Date()) }
    }

    static func count(_ lampd: RealLampD, run: String = "b7#1") -> Int { (try? counter(lampd).count(run: run)) ?? -1 }

    static let anyone = #","resolverPolicy":"anyone""#

    static let suite = TestSuite("lampd: the cap of a run on other tasks' requests", [

        // theirs: server/src/__tests__/interaction-resolution-cross-issue-cap-postgres.test.ts › cross-issue interaction resolution cap (routes + postgres) › charges one budget slot for an allowed cross-issue resolution
        TestCase("cap :317: an answer to another task's request takes one place of the run's cap, and the same answered again takes none") { t in
            guard let lampd = A.home(t) else { return }
            t.expectEqual(A.ask(lampd, "q1", anyone).code, 0)
            t.expectEqual(A.reply(lampd, "q1").code, 0)
            t.expectEqual(count(lampd), 1)
            t.expectEqual(A.reply(lampd, "q1").code, 1, "answered already")
            t.expectEqual(count(lampd), 1)
        },

        // theirs: server/src/__tests__/interaction-resolution-cross-issue-cap-postgres.test.ts › cross-issue interaction resolution cap (routes + postgres) › leaves same-issue and board resolutions outside the counter
        TestCase("cap :347: with the cap spent, a request of the run's own task and the person's answer still go, and count nothing") { t in
            guard let lampd = A.home(t) else { return }
            spend(lampd, ResolverPolicy.answersPerRun)
            t.expectEqual(A.ask(lampd, "own", anyone, role: "ed", run: "b7#0", project: "blog").code, 0)
            t.expectEqual(A.ask(lampd, "board", anyone).code, 0)
            let own = A.reply(lampd, "own")
            t.expectEqual(own.code, 0, own.err)
            t.expectEqual(Q.respond(lampd, "board", A.answer).code, 0)
            t.expectEqual(count(lampd), ResolverPolicy.answersPerRun)
        },

        // theirs: server/src/__tests__/interaction-resolution-cross-issue-cap-postgres.test.ts › cross-issue interaction resolution cap (routes + postgres) › cannot let concurrent cross-issue resolutions race past the cap
        TestCase("cap :371: one place left, two answers at once: one is taken and one is refused, and one request still waits") { t in
            guard let lampd = A.home(t) else { return }
            spend(lampd, ResolverPolicy.answersPerRun - 1)
            for id in ["x", "y"] { t.expectEqual(A.ask(lampd, id, anyone).code, 0) }
            final class Outs: @unchecked Sendable { var codes: [Int32] = []; let lock = NSLock() }
            let outs = Outs(), group = DispatchGroup()
            for id in ["x", "y"] {
                group.enter()
                DispatchQueue.global().async {
                    let code = A.reply(lampd, id).code
                    outs.lock.lock(); outs.codes.append(code); outs.lock.unlock()
                    group.leave()
                }
            }
            group.wait()
            t.expectEqual(outs.codes.sorted(), [0, 1])
            t.expectEqual([Q.row(lampd, "x")?.state, Q.row(lampd, "y")?.state].compactMap { $0?.rawValue }.sorted(), ["answered", "pending"])
            t.expectEqual(count(lampd), ResolverPolicy.answersPerRun)
        },

        // theirs: server/src/__tests__/cross-issue-influence-limit.test.ts › cross-issue influence limit rollout › allows the twentieth influence and fails closed on the twenty-first after the flip
        TestCase("limit :73: the twentieth answer goes, the twenty-first is refused with the boundary, who can act and what to do, and writes nothing") { t in
            guard let lampd = A.home(t) else { return }
            spend(lampd, 19)
            for id in ["twentieth", "next"] { t.expectEqual(A.ask(lampd, id, anyone).code, 0) }
            t.expectEqual(A.reply(lampd, "twentieth").code, 0)
            let out = A.reply(lampd, "next")
            t.expectEqual(out.code, 1)
            for words in [ResolverPolicy.capCode, "cap of 20", "attempt 21", "may still answer", "Who can act", "next run"] { t.expect(out.err.contains(words), "\(words): \(out.err)") }
            t.expect(A.pending(lampd, "next"), "nothing was written")
            t.expectEqual(A.reply(lampd, "next", run: "b8#1").code, 0, "the next run starts again")
        },

        // theirs: server/src/__tests__/cross-issue-influence-limit.test.ts › cross-issue influence limit rollout › fails closed before querying for a malformed run id
        TestCase("limit :185, changed: a count that cannot be read is a cap reached; nothing is answered on it") { t in
            // Theirs refuses a run id it cannot parse; ours has the run from RunScope, and what can be
            // malformed is the count itself.
            guard let lampd = A.home(t) else { return }
            t.expectEqual(A.ask(lampd, "q1", anyone).code, 0)
            _ = FileManager.default.createFile(atPath: counter(lampd).file, contents: Data("not a line\n".utf8))
            let out = A.reply(lampd, "q1")
            t.expect(out.code == 1 && out.err.contains(ResolverPolicy.capCode), out.err)
            t.expect(A.pending(lampd, "q1"))
        },

        // theirs: server/src/__tests__/cross-issue-influence-limit.test.ts › cross-issue influence limit rollout › counts writes from an unscoped run instead of rejecting them
        TestCase("limit :201: a request asked from no run is another task's for every run that answers it, and counts") { t in
            guard let lampd = A.home(t) else { return }
            let filed = lampd.run(["item", "new", "--project", "shop", "--id", "free", "--request", "-", "--session", Q.agent], input: A.question(anyone))
            t.expectEqual(filed.code, 0, filed.err)
            t.expectEqual(A.reply(lampd, "free").code, 0)
            t.expectEqual(count(lampd), 1)
        },

        // theirs: server/src/__tests__/cross-issue-influence-limit.test.ts › cross-issue influence limit rollout › still caps an unscoped run once its budget is spent
        TestCase("limit :223: and capped like any other once the run's places are spent") { t in
            guard let lampd = A.home(t) else { return }
            spend(lampd, ResolverPolicy.answersPerRun)
            t.expectEqual(lampd.run(["item", "new", "--project", "shop", "--id", "free", "--request", "-", "--session", Q.agent], input: A.question(anyone)).code, 0)
            t.expectEqual(A.reply(lampd, "free").code, 1)
            t.expect(A.pending(lampd, "free"))
        },
    ])
}
