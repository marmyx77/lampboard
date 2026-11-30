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
            // It waits two seconds, as lampd's run waits ten: its asks to give back go once a second at most,
            // so one that gave up at once might leave none behind (991b03dc).
            try b.run("b", role: "b"); let pb = try S.proc(b, "b#1", patience: 2)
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
        TestCase("the quiet run never ends nor writes: the stopped run waits, and the card says the room is held, not the cap reached") { t in
            let got = held(t) { _, _ in }
            t.expectEqual(got.went, [], "nothing takes the room from outside the run")
            t.expectEqual(got.card?.title, "what is left of the project shop's cap is held by runs at work: 101 tokens of 200 tokens spent")
            t.expectEqual(got.card?.detail, "What is left of the project shop's cap (200 tokens) is held by runs that go on. It frees when they write, end, or you stop one.")
            t.expectEqual(got.card?.options.map(\.label), ["Raise it to 300 tokens and go on", "Keep it waiting"])
        },
        // The run's own limit (TaskRunner.defaultDeadline, «no answer within 3600 s») reaches the held run's
        // process through the caps' wrapper, and the run it ends gives its room back as any end does.
        TestCase("the quiet run's limit: its process is given lampd's hour through the caps, and the run it ends gives the room back") { t in
            final class Limited: TaskProcess {
                var deadline: TimeInterval?
                func run(_ i: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
                    self.deadline = deadline; return TaskProcessOutput(status: 0, stdout: "", stderr: "")
                }
            }
            S.with(t) { b in
                try b.cap(.project("shop"), 200, .tokens, .lifetime)
                try b.run("a", role: "a")
                let inner = Limited()
                _ = try BudgetedProcess(inner, paths: b.p, run: "a#1", windows: { _, _ in nil }, every: 1e9, patience: 0, now: { b.clock.now })
                    .run(S.inv, deadline: TaskRunner.defaultDeadline) { _ in false }
                t.expectEqual(inner.deadline, 3600, "the hour is not lost in the wrapper")
            }
            let got = held(t) { b, _ in b.clock.tick(TaskRunner.defaultDeadline + 1); try b.end("a", .failed, by: "timeout") }
            t.expectEqual(got.went, ["b"], "ended by its limit, its room goes back and the stopped run goes on")
        },
        TestCase("a cap really reached keeps its words: reached, stopped, Keep it stopped") { t in
            S.with(t) { b in
                let policy = try b.cap(.project("shop"), 200, .tokens, .lifetime)
                var reached = try b.see { try $0.observe(policy) }
                reached.ledger = 250
                let card = BudgetItems.item(id: "budget-x", threshold: .hard, policy: policy, observed: reached, at: S.t0)
                t.expectEqual(card?.title, "the project shop reached its cap: 250 tokens of 200 tokens")
                t.expectEqual(card?.options.map(\.label).last, "Keep it stopped")
                var held = try b.see { try $0.observe(policy) }
                held.ledger = 101; held.held = 99
                t.expectEqual(BudgetItems.item(id: "budget-x", threshold: .hard, policy: policy, observed: held, at: S.t0)?.options.map(\.label).last, "Keep it waiting")
            }
        },
    ])
}
