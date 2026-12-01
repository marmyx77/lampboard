import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Who caused a routine's run (T-R24): the token of the run that called, kept on the run it made,
/// and the chain above it, on the routine's page and the Mac's history.
enum RoutineCauseSuite {

    typealias C = RoutineCallSuite

    /// A call set up with the clock at the real now: run tokens are made with it.
    static func set(_ t: Assertions) -> C.Set? {
        guard let s = C.set(t, .bearer) else { return nil }
        s.clock.now = Date()
        return s
    }

    /// A run of the role going on with its token; its execution works on `item`.
    static func caller(_ s: C.Set, _ id: String, project: String = "shop", item: String? = nil, issued: Date = Date()) -> (token: String, run: String)? {
        guard let made = RunTokenCircuitSuite.running(s.p, id) else { return nil }
        guard let token = try? RunTokens(paths: s.p).issue(made.run, project: project, role: "qa", process: RunIdentity(pid: 4_000_002, start: "1", space: nil), now: issued) else { return nil }
        _ = try? Store.open(s.p).write { tx in
            try tx.query("UPDATE runs SET state = 'running' WHERE id = ?", [.text(made.run.text)])
            if let item { try tx.query("UPDATE executions SET item = ? WHERE id = ?", [.text(item), .text(id)]) }
        }
        return (token, made.run.text)
    }

    static func call(_ s: C.Set, key: String, body: String = "{}", token: String? = nil) -> RoutineDesk.Answer? {
        try? s.d.call(s.h.key.publicId, C.bearer(s, body, key: key), sourceRunToken: token)
    }

    static func made(_ s: C.Set, _ routineRun: String, item: String) {
        _ = try? Store.open(s.p).write { try $0.query("UPDATE routineRuns SET item = ? WHERE id = ?", [.text(item), .text(routineRun)]) }
    }

    static let suite = TestSuite("lampd: who caused a routine's run (T-R24)", [

        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › preserves creation ancestry through regular webhooks, child tasks, and standalone follow-ups
        TestCase("routines-service :274 the chain is kept through calls: a call from outside, the work it made, the run on it that calls again") { t in
            guard let s = set(t), let first = call(s, key: "a")?.run else { return t.fail("no first run") }
            made(s, first.id, item: "w1")
            guard let c = caller(s, "t1", item: "w1"), let second = call(s, key: "b", token: c.token)?.run else { return t.fail("no second run") }
            t.expectEqual(try? s.d.detail(run: second.id)?.causedBy, c.run, "the token's run is its cause")
            let chain = s.d.ancestry(second.id)
            t.expect(chain.known, "every link is there")
            t.expectEqual(chain.steps.map(\.routineRun), [second.id, first.id])
            t.expectEqual(chain.steps.first?.who, "shop/qa")
            t.expectEqual(chain.routines, [s.r.id])
            t.expectEqual(chain.root, "a call from outside")
            // The page and the Mac's history say it.
            let shown = (try? s.d.page(s.r.id))?.history.first { $0.id == second.id }
            t.expectEqual(shown?.chain?.known, true)
            let wire = (try? RoutineLink.run(second, s.d))?.cause ?? ""
            t.expect(wire.hasPrefix("Caused by shop/qa's run \(c.run)") && wire.contains("first cause: a call from outside"), wire)
            t.expect(RecurringWords.line(try! RoutineLink.run(second, s.d)).contains("Caused by shop/qa"), "the history line")
            // The first one, from outside, has no cause to say.
            t.expectNil((try? RoutineLink.run(first, s.d))?.cause)
            // The engine keeps a run for ever (its rows are referenced): a cause naming a run nobody has is :377's.
        },

        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › ignores sender-supplied provenance in ordinary webhook payloads
        TestCase("routines-service :339 what the body says of who caused it is not read") { t in
            guard let s = set(t), let c = caller(s, "t1") else { return t.fail("not made") }
            let body = "{\"causedBy\":\"\(c.run)\",\"createdByRunId\":\"\(c.run)\",\"creationProvenance\":{\"routineIds\":[\"x\"]}}"
            guard let run = call(s, key: "a", body: body)?.run else { return t.fail("no run") }
            t.expectNil(try? s.d.detail(run: run.id)?.causedBy)
            let chain = s.d.ancestry(run.id)
            t.expect(chain.known && chain.steps.count == 1, "a call from outside, and nothing above it")
            t.expectNil((try? RoutineLink.run(run, s.d))?.cause)
        },

        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › rejects forged, foreign, and stopped caller tokens before creating work
        TestCase("routines-service :353 a forged, foreign, stopped, ended or expired token is refused before any work is made") { t in
            guard let s = set(t) else { return }
            guard let foreign = caller(s, "t2", project: "other"), let stopped = caller(s, "t3"), let ended = caller(s, "t4"),
                  let expired = caller(s, "t5", issued: Date().addingTimeInterval(-3 * 24 * 3600)) else { return t.fail("not made") }
            _ = try? Store.open(s.p).write { tx in
                try tx.query("UPDATE runs SET state = 'stopping' WHERE id = ?", [.text(stopped.run)])
                try tx.query("UPDATE runs SET state = 'cancelled' WHERE id = ?", [.text(ended.run)])
            }
            for (n, token) in ["forged", "lbrt_" + String(repeating: "A", count: 43), foreign.token, stopped.token, ended.token, expired.token].enumerated() {
                let out = call(s, key: "k\(n)", token: token)
                t.expectEqual(out?.status, 401, "token \(n)")
                t.expectNil(out?.run, "token \(n): no run")
            }
            t.expectEqual(s.runs().count, 0, "no work was made")
            t.expectEqual((try? s.d.heard(s.id))?.filter { $0.word == .refused }.count, 6, "each refusal is written down")
            // A good one, after: received, and its cause kept.
            guard let live = caller(s, "t6") else { return t.fail("no live run") }
            t.expectEqual(call(s, key: "ok", token: live.token)?.status, 200)
            t.expectEqual(s.runs().count, 1)
        },

        TestCase("T-R24 a role that is no more: its run's token is refused") { t in
            guard let s = set(t), let c = caller(s, "t1") else { return t.fail("not made") }
            _ = try? EngineRoleStore(Store.open(s.p)).update("shop/qa") { _ in RoleStanding(id: "shop/qa", state: .terminated, updatedAt: Date()) }
            t.expectEqual(call(s, key: "a", token: c.token)?.status, 401)
            t.expectEqual(s.runs().count, 0)
        },

        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › keeps missing, cyclic, or foreign creation links unknown and private sources unshareable
        TestCase("routines-service :377 a missing or cyclic link leaves the chain unknown; an agent's ask with no token is unknown") { t in
            guard let s = set(t), let c = caller(s, "t1", item: "w1"), let run = call(s, key: "a", token: c.token)?.run else { return t.fail("not made") }
            t.expect(s.d.ancestry(run.id).known, "its caller works on nothing a routine made: known")
            // The work its caller did was made by this very run: a loop.
            made(s, run.id, item: "w1")
            t.expect(!s.d.ancestry(run.id).known, "a loop is unknown")
            t.expectNil(s.d.ancestry(run.id).root)
            // A cause that names a run nobody has.
            _ = try? Store.open(s.p).write { try $0.query("UPDATE routineRunDetails SET causedBy = 'nobody#1' WHERE run = ?", [.text(run.id)]) }
            t.expect(!s.d.ancestry(run.id).known, "a missing run is unknown")
            // theirs: «unattributed api run» — an agent's ask, with no run said.
            guard let api = try? s.d.fire(s.r.id, key: "z", source: .api, by: "shop/qa") else { return t.fail("no api run") }
            t.expect(!s.d.ancestry(api.id).known, "an agent's ask with no token")
            t.expect((try? RoutineLink.run(api, s.d))?.cause == nil, "nothing to say beside it: no run asked")
            guard let mine = try? s.d.fire(s.r.id, key: "y", by: "you") else { return t.fail("no run of the person's") }
            t.expectEqual(s.d.ancestry(mine.id).root, "you")
        },

        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › bounds the provenance query count for a long creator chain
        TestCase("routines-service :399 a long chain is read with at most 32 reads and 16 steps, and is unknown") { t in
            var reads = 0, made = 0
            func count() { reads += 1 }
            let chain = RoutineAncestry.of("r0", .init(
                fired: { id in count(); return .init(routine: "R", title: "Again", causedBy: "run-" + id, source: "webhook", by: "call") },
                ran: { id in count(); return .init(project: "shop", role: "qa", item: "w-" + id) },
                madeBy: { _ in count(); made += 1; return "r\(made)" }))
            t.expect(!chain.known, "past the bounds")
            t.expectEqual(reads, RoutineAncestry.maxReads)
            t.expect(chain.steps.count <= RoutineAncestry.maxDepth)
        },

        // theirs: server/src/__tests__/routines-service.test.ts › routine service live-execution coalescing › preserves the original database error and permits retry after a provenance lookup outage
        TestCase("routines-service :428 a read that fails leaves it unknown, never shorter; asked again, it is known") { t in
            var broken = true
            struct Down: Error {}
            func reads() -> RoutineAncestry.Reads {
                .init(fired: { _ in .init(routine: "R", title: "T", causedBy: "run-1", source: "webhook", by: "call") },
                      ran: { _ in if broken { throw Down() }; return .init(project: "shop", role: "qa", item: nil) },
                      madeBy: { _ in nil })
            }
            t.expect(!RoutineAncestry.of("r1", reads()).known)
            broken = false
            t.expect(RoutineAncestry.of("r1", reads()).known)
        },

        TestCase("T-R24 the hooks' port reads the token from its header, and refuses a bad one with 401") { t in
            guard let s = set(t), let c = caller(s, "t1") else { return t.fail("not made") }
            func post(_ key: String, _ token: String?) -> String {
                var headers = ["authorization": "Bearer " + s.h.key.key, "idempotency-key": key]
                if let token { headers[RoutineDesk.sourceRunHeader.lowercased()] = token }
                let request = HTTPRequest(method: "POST", path: "/r/" + s.h.key.publicId, headers: headers, body: Data("{}".utf8))
                return RoutineCalls.answer(request, paths: s.p, now: { s.clock.now }).map { String(decoding: $0, as: UTF8.self) } ?? "not ours"
            }
            t.expect(post("a", "forged").hasPrefix("HTTP/1.1 401"), "refused")
            t.expect(post("b", c.token).hasPrefix("HTTP/1.1 200"), "taken")
            t.expectEqual(s.runs().first.flatMap { try? s.d.detail(run: $0.id)?.causedBy }, c.run)
        },
    ])
}
