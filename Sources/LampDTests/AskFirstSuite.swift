import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Ask-first actions (A-I30): off until the person turns them on; one approval per call, of the stored,
/// signed call; run once; given back to the run's role in one wake per run; the person's alone.
enum AskFirstSuite {

    final class Ran: @unchecked Sendable {
        private let lock = NSLock()
        private var calls: [AskFirst.Call] = []
        var ok = true
        var all: [AskFirst.Call] { lock.lock(); defer { lock.unlock() }; return calls }
        func run(_ call: AskFirst.Call) -> (ok: Bool, text: String) {
            lock.lock(); calls.append(call); lock.unlock()
            usleep(20_000)
            return (ok, ok ? "exit 0\ndeployed" : "exit 1\nno")
        }
    }

    struct Set {
        var p: LampDPaths
        var ran = Ran()
        var token: String
        var run: String
        var desk: AskFirstDesk {
            var d = AskFirstDesk(paths: p)
            let ran = self.ran
            d.runner = { ran.run($0) }
            return d
        }
    }

    static func set(_ t: Assertions, on: Bool = true, id: String = "t1") -> Set? {
        let p = ExecutorSuite.home()
        if on { ExecutorSuite.config(p, #"{"askFirst":true}"#) }
        ExecutorSuite.shop(p, adapter: ExecutorSuite.adapter(p))
        guard let made = caller(p, id) else { t.fail("no run"); return nil }
        return Set(p: p, token: made.token, run: made.run)
    }

    static func caller(_ p: LampDPaths, _ id: String) -> (token: String, run: String)? {
        guard let made = RunTokenCircuitSuite.running(p, id) else { return nil }
        _ = try? Store.open(p).write { try $0.query("UPDATE runs SET state = 'running' WHERE id = ?", [.text(made.run.text)]) }
        return (made.token, made.run.text)
    }

    static func call(_ s: Set, _ words: [String] = ["/bin/echo", "deploy", "--env", "staging"]) -> AskFirst.Call {
        AskFirst.Call(tool: "deploy", argv: words, cwd: ExecutorSuite.folder(s.p), summary: "Ship the fix.")
    }

    static func pending(_ t: Assertions, _ s: Set, _ c: AskFirst.Call? = nil, token: String? = nil) -> AskFirstDesk.Row? {
        do {
            guard case .pending(let row) = try s.desk.ask(c ?? call(s), token: token ?? s.token) else { t.fail("not pending"); return nil }
            // lampd's look seals it and makes its card: a run never holds the key.
            try s.desk.seal()
            return try s.desk.row(row.id) ?? row
        } catch { t.fail("\(error)"); return nil }
    }

    static func wakes(_ p: LampDPaths) -> [Engine.Wake] {
        (try? Store.open(p).read { try $0.all(Engine.Wake.self, where: "reason = ?", [.text(WakeReason.continuationNeeded.rawValue)]) }) ?? []
    }

    static func why(_ body: () throws -> Void) -> String? { RoutineSuite.why(body) }

    static let suite = TestSuite("lampd: ask-first actions (A-I30)", [

        TestCase("A-I30 off as it comes: a run's ask is refused and nothing is kept") { t in
            guard let s = set(t, on: false) else { return }
            t.expectEqual(why { _ = try s.desk.ask(call(s), token: s.token) }, AskFirstDesk.off)
            t.expectEqual((try? s.desk.list())?.count, 0)
            t.expectEqual(RegistroStore(paths: s.p).state().all.count, 0, "no card")
        },

        // theirs: server/src/__tests__/tool-gateway-action-approvals.test.ts › gates write tools with an action request and executes only stored reviewed arguments once
        TestCase("tool-gateway-action-approvals :95 a call waits on a sealed card of its redacted words; a yes runs the stored words once") { t in
            guard let s = set(t), let row = pending(t, s, call(s, ["/bin/echo", "deploy", "--token=abc123secret456def", String(repeating: "x", count: 3000)])) else { return }
            t.expectEqual(row.state, .pending)
            t.expectEqual(row.expiresAt.timeIntervalSince(row.createdAt), 3600, "an hour")
            guard let card = RegistroStore(paths: s.p).state()[row.item] else { return t.fail("no card") }
            t.expectEqual(card.item.kind, .onlyYou)
            t.expectEqual(CardStep.of(card.item), .approve(action: row.id))
            t.expect(CardProof(paths: s.p).holds(card.item), "lampd sealed it")
            let detail = card.item.detail ?? ""
            t.expect(!detail.contains("abc123secret456def"), "a secret is not shown: \(detail)")
            t.expect(detail.contains("[withheld: 3000 bytes]"), "a long word is withheld")
            t.expect(detail.contains("/bin/echo deploy"), "the rest is shown whole")
            t.expectEqual(s.ran.all.count, 0, "nothing ran before the yes")
            guard let done = try? s.desk.approve(row.id) else { return t.fail("not approved") }
            t.expectEqual(done.state, .executed)
            t.expectEqual(s.ran.all.map(\.argv), [row.call.argv], "exactly the stored words")
            t.expectEqual(why { _ = try s.desk.approve(row.id) }, "\(row.id) is executed already: a yes is given once")
            t.expectEqual(s.ran.all.count, 1, "once")
            let after = RegistroStore(paths: s.p).state()[row.item]
            t.expect(after?.isOpen == false && after?.ran == true, "its card says it ran")
        },

        TestCase("A-I30 the same call of the same task while one waits is that one; another call is another") { t in
            guard let s = set(t), let a = pending(t, s), let b = pending(t, s) else { return }
            t.expectEqual(a.id, b.id)
            t.expect(pending(t, s, call(s, ["/bin/echo", "other"]))?.id != a.id, "other words")
            t.expectEqual(RegistroStore(paths: s.p).state().all.count, 2, "two cards")
        },

        // theirs: server/src/__tests__/tool-gateway-action-approvals.test.ts › executes an approved identical-args race once and returns the winner result
        TestCase("tool-gateway-action-approvals :653 two yeses at once, from the Mac and the phone: it runs once, both see it ran") { t in
            guard let s = set(t), let row = pending(t, s) else { return }
            let said = Locked<[String]>([])
            DispatchQueue.concurrentPerform(iterations: 2) { _ in
                let one = (try? s.desk.approve(row.id))?.state.rawValue ?? "refused"
                said.with { $0.append(one) }
            }
            t.expectEqual(s.ran.all.count, 1, "once")
            t.expect(said.value.contains("executed"), "\(said.value)")
            t.expectEqual((try? s.desk.row(row.id))?.state, .executed)
        },

        // theirs: server/src/__tests__/tool-gateway-action-approvals.test.ts › refuses to execute an approved action after its issue closes
        TestCase("tool-gateway-action-approvals :683 a task dropped or its work done: the yes is refused, nothing runs") { t in
            guard let s = set(t), let row = pending(t, s) else { return }
            _ = try? Store.open(s.p).write { try $0.query("UPDATE executions SET status = 'dropped' WHERE id = 't1'") }
            t.expectEqual(why { _ = try s.desk.approve(row.id) }, "t1 was dropped: nothing is run for it")
            t.expectEqual(why { _ = try s.desk.ask(call(s, ["/bin/echo", "again"]), token: s.token) }, "t1 was dropped: nothing is run for it")
            t.expectEqual(s.ran.all.count, 0)
        },

        // theirs: server/src/__tests__/tool-gateway-action-approvals.test.ts › refuses to approve an action request through a different interaction
        TestCase("tool-gateway-action-approvals :585 a card closed, or another action's card: no yes through it") { t in
            guard let s = set(t), let a = pending(t, s), let b = pending(t, s, call(s, ["/bin/echo", "b"])) else { return }
            try? RegistroStore(paths: s.p).append([RegistroEvent(at: Date(), .closed(item: a.item, reason: .superseded, by: "lampd"))])
            t.expectEqual(why { _ = try s.desk.approve(a.id) }, "\(a.id)'s card is closed: a newer one, or none, takes its place")
            // b's card, its step changed by hand to name a: the seal no longer holds, and nothing runs.
            var forged = RegistroStore(paths: s.p).state()[b.item]!.item
            forged.id = "forged"
            forged.identityKey = nil
            forged.step = "lampd action approve --id \(a.id)"
            try? RegistroStore(paths: s.p).append([RegistroEvent(at: Date(), .created(forged))])
            var desk = ItemDesk(paths: s.p)
            desk.caller = { .person }
            t.expectEqual(desk.step(RegistroAction(item: "forged", verb: .step), now: Date())?.why, "forged's step carries no proof that lampd wrote it")
            t.expectEqual(s.ran.all.count, 0)
        },

        TestCase("A-I30 approvals are the person's: an agent's press of the card, and its command, are refused; nothing runs") { t in
            guard let s = set(t), let row = pending(t, s) else { return }
            var desk = ItemDesk(paths: s.p)
            desk.caller = { .agent("a run of shop") }
            t.expect(desk.step(RegistroAction(item: row.item, verb: .step), now: Date())?.why.hasPrefix("only the person") == true, "the card's step")
            t.expect(desk.drop(RegistroAction(item: row.item, verb: .drop), now: Date())?.why.hasPrefix("only the person") == true, "its Decline")
            for verb in [["action", "approve", "--id", row.id], ["action", "decline", "--id", row.id], ["action", "forget", "--project", "shop", "--role", "qa", "--tool", "deploy"]] {
                t.expect(PersonOnly.gate(verb, caller: { .agent("a run of shop") })?.hasPrefix("only the person") == true, "\(verb)")
                t.expectNil(PersonOnly.gate(verb, caller: { .person }), "the person's \(verb)")
            }
            // What a run may call: ask and show, never approve.
            let scope = RunScope(project: "shop", role: "qa")
            t.expectNil(scope.refusal(["action", "ask"], state: { RegistroStore(paths: s.p).state() }, product: { _ in nil }))
            t.expectNotNil(scope.refusal(["action", "approve", "--id", row.id], state: { RegistroStore(paths: s.p).state() }, product: { _ in nil }))
            t.expectEqual(s.ran.all.count, 0)
            t.expectEqual((try? s.desk.row(row.id))?.state, .pending)
            // The person's press: it runs, by lampd's own runner (the real /bin/echo here).
            desk.caller = { .person }
            t.expectNil(desk.step(RegistroAction(item: row.item, verb: .step), now: Date()))
            t.expectEqual((try? s.desk.row(row.id))?.state, .executed)
            t.expect((try? s.desk.row(row.id))?.result?.contains("deploy --env staging") == true, "its output kept")
        },

        // theirs: server/src/__tests__/tool-gateway-action-approvals.test.ts › waits for all reviews, then delivers both outcomes in one durable continuation
        // theirs: server/src/__tests__/tool-gateway-action-approvals.test.ts › keeps reviewed results from different source runs in separate non-coalescing wakes
        TestCase("tool-gateway-action-approvals :367 :394 one run's outcomes in one wake once none waits; another run's in a wake of its own") { t in
            guard let s = set(t), let a = pending(t, s), let b = pending(t, s, call(s, ["/bin/echo", "b"])) else { return }
            _ = try? s.desk.approve(a.id)
            t.expectEqual(wakes(s.p).count, 0, "b still waits: nobody is woken yet")
            _ = try? s.desk.decline(b.id)
            let one = wakes(s.p)
            t.expectEqual(one.count, 1, "one wake for both")
            if case .object(let f)? = one.first?.payload, case .string(let text)? = f["text"] {
                t.expect(text.contains("deploy ran, once") && text.contains("The person declined deploy"), text)
            } else { t.fail("no text") }
            t.expectEqual(one.first?.role, "qa")
            guard let other = caller(s.p, "t2"), let c = pending(t, s, call(s, ["/bin/echo", "c"]), token: other.token) else { return t.fail("no second run") }
            _ = try? s.desk.decline(c.id)
            t.expectEqual(wakes(s.p).count, 2, "another run, another wake")
            _ = try? s.desk.sweep()
            t.expectEqual(wakes(s.p).count, 2, "never given twice")
        },

        // theirs: server/src/__tests__/tool-gateway-action-approvals.test.ts › settles expired reviews and interrupted execution without replaying an uncertain external action
        TestCase("tool-gateway-action-approvals :495 past its hour it expires; one cut while it ran is failed, never run again") { t in
            guard let s = set(t), let a = pending(t, s), let b = pending(t, s, call(s, ["/bin/echo", "b"])) else { return }
            var later = s.desk
            later.now = { Date().addingTimeInterval(3601) }
            // b approved, claimed, and lampd stopped there.
            _ = try? Store.open(s.p).write { tx in
                try tx.query("UPDATE askFirstActions SET state = 'executing', startedAt = ? WHERE id = ?", [.text(EngineRowCodec.stamp(Date())), .text(b.id)])
            }
            let moved = (try? later.sweep()) ?? []
            t.expectEqual(Swift.Set(moved.map(\.id)), [a.id, b.id])
            t.expectEqual((try? s.desk.row(a.id))?.state, .expired)
            t.expectEqual((try? s.desk.row(b.id))?.state, .failed)
            t.expect((try? s.desk.row(b.id))?.result?.hasPrefix("uncertain") == true, "settled as uncertain")
            t.expectEqual(s.ran.all.count, 0, "nothing ran again")
            t.expectEqual(why { _ = try later.approve(a.id) }, "\(a.id) is expired already: a yes is given once")
            t.expectEqual(RegistroStore(paths: s.p).state()[a.item]?.isOpen, false, "its card went")
        },

        // theirs: server/src/__tests__/tool-gateway-action-approvals.test.ts › remembers a read action atomically, allows changed arguments, and preserves explicit denials and definition review
        TestCase("tool-gateway-action-approvals :522 «remember»: the next call of that tool runs at once, whatever its words; another tool still asks") { t in
            guard let s = set(t), let a = pending(t, s) else { return }
            _ = try? s.desk.approve(a.id, remember: true)
            guard case .ran(let asked)? = try? s.desk.ask(call(s, ["/bin/echo", "deploy", "--env", "prod"]), token: s.token) else { return t.fail("not approved at once") }
            t.expectEqual(asked.state, .approved, "approved by the person's word for good; lampd runs it, not the run")
            t.expectEqual(s.ran.all.count, 1, "not run by the asking run")
            _ = try? s.desk.seal()
            guard let next = try? s.desk.row(asked.id) else { return t.fail("gone") }
            t.expectEqual(next.state, .executed)
            t.expectEqual(next.decidedBy, "remembered")
            t.expectEqual(s.ran.all.count, 2)
            var other = call(s); other.tool = "migrate"
            t.expect(pending(t, s, other) != nil, "another tool asks")
            t.expectEqual((try? s.desk.forget(project: "shop", role: "qa", tool: "deploy")), true)
            t.expect(pending(t, s, call(s, ["/bin/echo", "after"])) != nil, "forgotten: it asks again")
        },

        // theirs: server/src/__tests__/tool-gateway-action-approvals.test.ts › rolls back approval when remembered permission cannot be saved
        TestCase("tool-gateway-action-approvals :570 a «remember» that cannot be kept leaves nothing approved") { t in
            guard let s = set(t), let row = pending(t, s) else { return }
            _ = try? Store.open(s.p).write { try $0.query("DROP TABLE askFirstRemembered") }
            t.expectNotNil(why { _ = try s.desk.approve(row.id, remember: true) })
            t.expectEqual((try? s.desk.row(row.id))?.state, .pending, "rolled back")
            t.expectEqual(s.ran.all.count, 0)
        },

        // theirs: server/src/__tests__/tool-gateway-action-approvals.test.ts › does not leave unsigned action requests pending when signing is unavailable
        TestCase("tool-gateway-action-approvals :867 no key to sign with: nothing is asked, nothing waits; a stored call changed by hand is not run") { t in
            guard let s = set(t) else { return }
            var broken = s.desk
            broken.environment[DecisionSigning.variable] = "short"
            guard case .pending(let unsigned)? = try? broken.ask(call(s, ["/bin/echo", "unsigned"]), token: s.token) else { return t.fail("not asked") }
            _ = try? broken.seal()
            t.expectEqual((try? s.desk.row(unsigned.id))?.state, .failed, "it could not be signed: failed, never left pending")
            t.expectEqual((try? s.desk.list(state: .pending))?.count, 0, "nothing pending")
            t.expectNil(RegistroStore(paths: s.p).state()[unsigned.item], "no card")
            t.expectEqual(why { _ = try s.desk.approve(unsigned.id) }, "\(unsigned.id) is failed already: a yes is given once")
            guard let row = pending(t, s) else { return }
            _ = try? Store.open(s.p).write { try $0.query("UPDATE askFirstActions SET call = ? WHERE id = ?", [.text(#"{"tool":"deploy","argv":["/bin/rm","-rf","x"],"cwd":"/tmp/x"}"#), .text(row.id)]) }
            t.expectEqual(why { _ = try s.desk.approve(row.id) }, "\(row.id)'s stored call does not hold its seal: it is not run")
            t.expectEqual(s.ran.all.count, 0)
        },

        // The Mac collaudo on 2087e03e: «/proc/self/fd/3» was taken as an action's folder. Theirs runs no
        // local program, so has no folder to check: stricter here, a real folder of the run's own project.
        TestCase("A-I30 an action's folder: a real folder inside its run's project, resolved; never /proc, a device, a descriptor, a link out, a file or elsewhere; asked again when it runs") { t in
            guard let s = set(t) else { return }
            let root = ExecutorSuite.folder(s.p), fm = FileManager.default
            try? fm.createDirectory(atPath: root + "/sub", withIntermediateDirectories: true)
            try? fm.createDirectory(atPath: s.p.home + "/elsewhere", withIntermediateDirectories: true)
            try? fm.createSymbolicLink(atPath: root + "/out", withDestinationPath: "/etc")
            _ = fm.createFile(atPath: root + "/a-file", contents: Data("x".utf8))
            func asked(_ cwd: String) -> String? {
                why { _ = try s.desk.ask(AskFirst.Call(tool: "deploy", argv: ["/bin/echo", "x", cwd], cwd: cwd), token: s.token) }
            }
            for bad in ["/proc/self/fd/3", "/proc/self/cwd", "/proc/1/root", "/dev", "/dev/fd/0", "/sys/kernel", root + "/out", root + "/a-file",
                        s.p.home + "/elsewhere", root + "/missing", "/tmp", root + "/../.."] {
                t.expect(asked(bad)?.contains("is not") == true, "\(bad): \(asked(bad) ?? "taken")")
            }
            t.expectNil(asked(root), "its project's folder")
            t.expectNil(asked(root + "/sub"), "a folder inside it")
            t.expectNil(asked(root + "/sub/../sub"), "said another way, the same folder")
            // Approved, then its folder swapped for a link out: asked again, not run.
            guard let row = pending(t, s, AskFirst.Call(tool: "deploy", argv: ["/bin/echo", "late"], cwd: root + "/sub")) else { return }
            try? fm.removeItem(atPath: root + "/sub")
            try? fm.createSymbolicLink(atPath: root + "/sub", withDestinationPath: "/etc")
            let done = try? s.desk.approve(row.id)
            t.expectEqual(done?.state, .failed, "\(done?.result ?? "")")
            t.expect(done?.result?.contains("is not") == true, "\(done?.result ?? "")")
            t.expectEqual(s.ran.all.count, 0, "nothing ran")
        },

        TestCase("A-I30 only a run asks, with its own token; a call with no program, or past 16 KB, is refused whole") { t in
            guard let s = set(t) else { return }
            t.expect(why { _ = try s.desk.ask(call(s), token: nil) }?.hasPrefix("only a run asks") == true)
            // Asked and not sealed yet: no yes before lampd has sealed it.
            guard case .pending(let fresh)? = try? s.desk.ask(call(s, ["/bin/echo", "fresh"]), token: s.token) else { return t.fail("not asked") }
            t.expectEqual(why { _ = try s.desk.approve(fresh.id) }, "\(fresh.id) is not sealed yet: lampd seals it at its next look")
            t.expect(why { _ = try s.desk.ask(call(s), token: "lbrt_" + String(repeating: "A", count: 43)) }?.hasPrefix("only a run asks") == true)
            t.expectEqual(why { _ = try s.desk.ask(call(s, []), token: s.token) }, "argv names the program first")
            t.expect(why { _ = try s.desk.ask(call(s, ["/bin/echo", String(repeating: "y", count: 17_000)]), token: s.token) }?.contains("refused, not cut") == true)
        },

        TestCase("A-I30 the card shows Approve and run, and Decline; a failed run is told apart from a no") { t in
            guard let s = set(t), let a = pending(t, s), let b = pending(t, s, call(s, ["/bin/echo", "b"])) else { return }
            let state = RegistroStore(paths: s.p).state()
            let inbox = RegistroInbox(state: state, context: ItemReach.context(paths: s.p, state: state, now: Date(), heartbeat: Date()))
            guard let row = inbox.rows.first(where: { $0.id == a.item }) else { return t.fail("not in the Inbox") }
            t.expectEqual(row.section, .needsYou)
            let item = InboxItem(RegistroInboxJSON.row(row), here: .init(now: Date(), can: Swift.Set(RegistroInboxJSON.can)))
            t.expectEqual(item.options.map(\.button.title), ["Approve and run", "Decline"])
            t.expect(item.options.allSatisfy { !$0.proposed }, "the yes is never drawn as the agent's proposal")
            for verb in ["give", "done", "did", "answer"] { t.expect(row.facts?.verbs.contains(verb) == false, "no \(verb) on an action's card") }
            s.ran.ok = false
            t.expectEqual((try? s.desk.approve(a.id))?.state, .failed)
            t.expectEqual((try? s.desk.decline(b.id))?.state, .declined)
            let after = RegistroStore(paths: s.p).state()
            t.expectEqual(after[a.item]?.closed?.reason, .done)
            t.expect(after[a.item]?.result?.hasPrefix("deploy failed") == true, "what came of it is on its card: \(after[a.item]?.result ?? "")")
            t.expectEqual(after[b.item]?.closed?.reason, .notNow)
            t.expect(AskFirst.outcome(.failed, tool: "deploy", result: "exit 1") != AskFirst.outcome(.declined, tool: "deploy", result: nil), "failed is not declined")
        },
    ])
}
