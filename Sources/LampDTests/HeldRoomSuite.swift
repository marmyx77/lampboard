import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// D258 without the quiet reclaim: a run that holds room and goes quiet. What gives the room back
/// to the run its hold stopped, and what the person sees while nothing does.
enum HeldRoomSuite {
    typealias S = Verify4Slice

    /// Two runs under one cap of 200: «a» holds its slice and goes quiet, «b» reads until it finds
    /// the room held and stops with the held-room card; then `release` is what «a» does, or nothing.
    /// - Returns: what the rounds resumed, and the cap's card while it stands.
    static func held(_ t: Assertions, _ release: (BudgetBookSuite.Bench, Verify4Slice.P) throws -> Void) -> (went: [String], card: RegistroItem?) {
        var out: ([String], RegistroItem?) = ([], nil)
        S.with(t) { b in
            try b.cap(.project("shop"), 200, .tokens, .lifetime)
            try b.run("a", role: "a"); let a = try S.proc(b, "a#1"); _ = a.line?(S.say("a0", 1))
            try b.run("b", role: "b"); let pb = try S.proc(b, "b#1")
            var k = 0
            while k < 400 { k += 1; if pb.line?(S.say("b\(k)", 5)) == true { break } }
            pb.line = nil
            t.expect(k < 400, "b found the room held and stopped")
            try b.end("b", .cancelled, by: "budget"); try b.suspend("b")
            try release(b, a)
            a.line = nil
            _ = try RunCosts(paths: b.p).settleAll()
            let launcher = ExecutorSuite.FakeLauncher(paths: b.p)
            var went: [String] = []
            for _ in 0..<3 { b.clock.tick(120); went += b.round(b.executor(launcher)).resumed }
            let card = RegistroStore(paths: b.p).state().all.first { $0.isOpen && $0.item.source.via == "budget" && $0.item.kind == .onlyYou }?.item
            out = (went, card)
        }
        return out
    }

    static let suite = TestSuite("lampd: room held by a quiet run (D258)", [
        TestCase("the quiet run ends: the room is given back and the stopped run goes on, once") { t in
            let got = held(t) { b, _ in try b.end("a", .succeeded) }
            t.expectEqual(got.went, ["b"])
            t.expectNil(got.card, "the held-room card goes")
        },
        TestCase("the person stops the quiet run: the room is given back and the stopped run goes on, once") { t in
            let got = held(t) { b, _ in try b.end("a", .cancelled, by: "person") }
            t.expectEqual(got.went, ["b"])
        },
        TestCase("the quiet run writes a line: it gives back what it holds and does not use, and the stopped run goes on") { t in
            let got = held(t) { _, a in _ = a.line?(S.say("a1", 1)) }
            t.expectEqual(got.went, ["b"])
        },
        TestCase("the quiet run never ends nor writes: the stopped run waits, and the card says so") { t in
            let got = held(t) { _, _ in }
            t.expectEqual(got.went, [], "nothing takes the room from outside the run")
            print("HeldRoom never: title «\(got.card?.title ?? "-")» detail «\(got.card?.detail ?? "-")» options \(got.card?.options.map(\.label) ?? [])")
            t.expectNotNil(got.card, "the held-room card stands")
        },
    ])
}
