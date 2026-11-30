import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// The second verifier's hire.sh, hook.sh and trial.sh: a yes, its program and a draft, cut
/// short at each moment.
extension RoleSetupSuite {

    static func twice(_ b: Bench, _ name: String) -> String { H.propose(b, other(name)) }
    static func answered(_ b: Bench, _ item: String) throws {
        _ = try ItemDesk(paths: b.paths).write(RegistroAction(item: item, verb: .answer, option: RoleProposal.add), device: "phone", now: b.now)
    }
    /// The hire as it is kept, set back to a moment of before.
    static func back(_ b: Bench, _ item: String, _ change: (inout RoleHireDesk.Hire) -> Void) throws {
        try Store.open(b.paths).write { tx in
            var hire = try tx.get(RoleHireDesk.Hire.self, item)!
            change(&hire)
            try tx.save(hire)
        }
    }

    static let killed: [TestCase] = [
        bench("hire.sh: killed between the role made ready and the hire's own mark: it is ready, said once; nobody is told it is not, and no hello is said again") { t, b in
            H.desk(b).round()
            let item = H.propose(b)
            try answered(b, item)
            let engine = try Store.open(b.paths)
            let p = try RoleProposal.read(Data(payload.utf8), project: b.project).get()
            let written = try H.desk(b).write(try H.desk(b).take(H.entry(b, item)!, proposal: p, answeredAt: H.entry(b, item)!.closed!.at, in: engine)!, engine)
            var trying = try H.desk(b).set(written, .trying, engine)
            try b.keeper.pass(only: "core-exec-team/growth", trying: true)
            t.expectEqual(b.role("growth")?.state, .ready)
            trying = H.hire(b, item)!
            t.expectEqual(trying.state, .trying)
            H.desk(b).round(); H.desk(b).round()
            t.expectEqual(H.words(b, item), [])
            t.expectEqual(H.hire(b, item)?.state, .ready)
            t.expectEqual(stage(b, item), .ready)
            t.expectEqual(b.probe.calls, ["hello"])
        },
        bench("a test that failed, mended and tried again by the person: the role is ready and so is its item, with no other yes; before that it is not touched, and one that was never made is not ready by another's role") { t, b in
            H.desk(b).round()
            b.probe.fake(stderr: "Please run claude login", exit: 1)
            let item = H.propose(b)
            H.press(b, item)
            t.expectEqual(H.hire(b, item)?.state, .failed)
            H.desk(b).round()
            t.expectEqual(H.hire(b, item)?.state, .failed)
            b.probe.fake(stdout: [RoleProbeSuite.initLine, RoleProbeSuite.hello])
            b.later(60)
            t.expectEqual(b.ask(.retry, "growth").code, 0)
            H.desk(b).round()
            t.expectEqual(H.entry(b, item)?.isOpen, false)
            t.expectEqual(stage(b, item), .ready)
            t.expectEqual(H.entry(b, item)?.result, "Growth is in the team, tested and ready")
            t.expectEqual(H.hire(b, item)?.state, .ready)
            // A role of old under a proposal's name: that yes did not make it, ready as it is.
            try b.store.update("core-exec-team/qa") { _ in RoleStanding(id: "core-exec-team/qa", state: .ready, operation: RoleOperation(id: "o"), updatedAt: b.now) }
            let qa = H.propose(b, payload.replacingOccurrences(of: "growth", with: "ops").replacingOccurrences(of: "Growth", with: "Ops"))
            try H.store(b).append(RegistroEvent(at: b.now, .answered(item: qa, option: "add", text: nil, seq: nil, device: "mac")))
            try Store.open(b.paths).write { try $0.insert(RoleHireDesk.Hire(item: qa, role: "qa", project: b.project, answeredAt: b.now, proposal: H.entry(b, qa)!.item.proposal!, tries: 1, state: .failed, reason: "why", updatedAt: b.now)) }
            try H.desk(b).say(H.hire(b, qa)!, Store.open(b.paths))
            H.desk(b).round()
            t.expectEqual(H.hire(b, qa)?.state, .failed)
            t.expectEqual(H.entry(b, qa)?.isOpen, true)
        },
        bench("said not ready once, and it was: the same yes again closes the item as ready, without another hello; a role that another wrote word for word is not made by it") { t, b in
            let item = H.propose(b)
            H.press(b, item)
            t.expectEqual(b.probe.calls, ["hello"])
            // As a killed lampd of before left it.
            let again = twice(b, "Design")
            H.press(b, again)
            try back(b, again) { $0.state = .failed; $0.reason = "its test was cut short" }
            let entry = H.entry(b, again)!
            try H.store(b).append(RegistroEvent(at: b.now, .reopened(item: again, by: "lampd")))
            try H.store(b).append(RegistroEvent(at: b.now, .said(item: again, message: ItemMessage(id: H.hire(b, again)!.messageId, by: "agent", name: "lampd", text: "not ready", at: b.now), back: true)))
            guard H.entry(b, again)?.isOpen == true else { return t.fail("not open: \(entry)") }
            b.later(60)
            H.press(b, again)
            t.expectEqual(H.hire(b, again)?.state, .ready, H.hire(b, again)?.reason ?? "")
            t.expectEqual(stage(b, again), .ready)
            t.expectEqual(b.probe.calls.count, 2)
        },
        bench("hook.sh: killed as the program was being told: that what came of it is not known is said, once, and it is not told again; killed before, it is told by the round, once") { t, b in
            try program(b, "exit 0")
            H.desk(b).round()
            struct Killed: Error {}
            let item = H.propose(b)
            var desk = H.desk(b)
            var hook: String?
            desk.told = { hook = H.hire(b, item)?.hook?.rawValue }
            try answered(b, item); desk.run(item)
            t.expectEqual(hook, "telling", "kept before it is told")
            t.expectEqual(H.hire(b, item)?.hook, .done)
            t.expectEqual(b.probe.read("hired"), "hired\n")
            // While it ran.
            let second = twice(b, "Design")
            H.press(b, second)
            try back(b, second) { $0.hook = .telling }
            let said = H.words(b, second)
            try FileManager.default.removeItem(atPath: b.paths.registroFile)
            try rewrite(b, second, ready: true)
            for _ in 0..<3 { H.desk(b).round() }
            t.expectEqual(H.words(b, second), ["Your program for new roles was being told when this machine stopped: what came of it is not known, and it is not told again."], said.joined())
            t.expectEqual(b.probe.read("hired"), "hired\nhired\n")
            // Between the word that it is ready and the program.
            try back(b, second) { $0.hook = nil }
            try FileManager.default.removeItem(atPath: b.paths.registroFile)
            try rewrite(b, second, ready: true)
            for _ in 0..<3 { H.desk(b).round() }
            t.expectEqual(H.words(b, second), ["Your program for new roles was told."])
            t.expectEqual(b.probe.read("hired"), "hired\nhired\nhired\n")
            t.expectEqual(H.hire(b, second)?.hook, .done)
            // Not said ready yet: nothing is told.
            try back(b, second) { $0.hook = nil }
            try FileManager.default.removeItem(atPath: b.paths.registroFile)
            try rewrite(b, second, ready: false)
            try H.desk(b).settle(Store.open(b.paths))
            t.expectEqual(b.probe.read("hired"), "hired\nhired\nhired\n")
        },
        bench("verify3: a program that is not executable, or a folder, is said as that; one that cannot be started too") { t, b in
            try program(b, "exit 0")
            for (path, said) in [(b.probe.root + "/plain", "Your program for new roles is not executable: nothing was told."), (b.probe.root, "Your program for new roles is not executable: nothing was told."),
                                 ("hired", "Your program for new roles is not executable: nothing was told.")] {
                RoleFilesSuite.put(b.probe.root + "/plain", Data("x".utf8))
                _ = try TeamCommand.updateTeams(b.paths) { $0.projects[b.project]?.onHired = path; $0.projects[b.project]?.roles?.append("growth") }
                let item = H.propose(b)
                let proposal = try RoleProposal.read(Data(payload.utf8), project: "x").get()
                RoleHiredHook(paths: b.paths, now: { b.now }).call(.init(item: item, role: "growth", project: b.project, answeredAt: b.now, proposal: proposal, tries: 1, state: .ready, reason: nil, updatedAt: b.now)) { _ in }
                t.expectEqual(H.words(b, item), [said], path)
                _ = H.store(b); try H.store(b).append(RegistroEvent(at: b.now, .withdrawn(item: item, by: "x")))
            }
        },
        bench("verify3: three finishes of one draft at once make one proposal, one yes, one role") { t, b in
            _ = draft(b, ["new", "--name", "Growth", "--id", "d"])
            _ = draft(b, ["set", "--id", "d"], input: #"{"tokens":1,"reportsTo":"cto"}"#)
            final class Said: @unchecked Sendable { let lock = NSLock(); var all: [TeamCommand.Output] = []; func add(_ o: TeamCommand.Output) { lock.lock(); all.append(o); lock.unlock() } }
            let box = Said(), group = DispatchGroup()
            for _ in 0..<3 { group.enter(); DispatchQueue.global().async { box.add(draft(b, ["finish", "--id", "d"])); group.leave() } }
            group.wait()
            let said = box.all
            let made = H.store(b).state().all.filter { $0.item.proposal?.role == "growth" }
            t.expectEqual(made.count, 1)
            t.expectEqual(made.first.flatMap { stage(b, $0.item.id) }, .ready, said.map(\.text).joined(separator: " | "))
            t.expectEqual(b.probe.calls, ["hello"])
            t.expectEqual(said.filter { $0.text.contains("tested and ready") }.count >= 1, true, said.map(\.text).joined(separator: " | "))
            t.expectEqual(said.filter { $0.text.contains("could not be carried out") }.count, 0, said.map(\.text).joined(separator: " | "))
        },
        bench("told once: a hire whose program was told is not told again, whoever asks") { t, b in
            try program(b, "exit 0")
            let item = H.propose(b)
            H.press(b, item)
            t.expectEqual(b.probe.read("hired"), "hired\n")
            try H.desk(b).tell(H.hire(b, item)!, Store.open(b.paths))
            t.expectEqual(b.probe.read("hired"), "hired\n")
        },
        bench("two drafts in the same words finish as one proposal") { t, b in
            for id in ["d", "e"] {
                _ = draft(b, ["new", "--name", "Growth", "--id", id])
                _ = draft(b, ["set", "--id", id], input: #"{"role":"growth","tokens":1,"reportsTo":"cto"}"#)
            }
            let first = try RoleDrafts(paths: b.paths, now: { b.now }).finish("d")
            t.expectEqual(try RoleDrafts(paths: b.paths, now: { b.now }).finish("e"), first)
            t.expectEqual(H.store(b).state().all.filter { $0.item.proposal?.role == "growth" }.count, 1)
            let written = try String(contentsOfFile: b.paths.registroFile, encoding: .utf8).components(separatedBy: "\n").filter { $0.contains("\"created\"") && $0.contains(first) }
            t.expectEqual(written.count, 1, "written once, not again under its own name")
        },
        TestCase("verify3 by the real binary: three role draft finish at once make one proposal, one yes, one role") { t in
            let b = Bench()
            defer { b.remove() }
            b.probe.fake(stdout: [RoleProbeSuite.initLine, RoleProbeSuite.hello])
            _ = draft(b, ["new", "--name", "Growth", "--id", "d"])
            _ = draft(b, ["set", "--id", "d"], input: #"{"tokens":1,"reportsTo":"cto"}"#)
            guard let binary = ProcessInfo.processInfo.environment["LAMPD_BIN"] else { return t.fail("no LAMPD_BIN") }
            let all = (0..<3).map { _ in RoleKillSuite.lampd(binary, ["role", "draft", "finish", "--id", "d"], b) }
            for p in all { p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try? p.run() }
            for p in all { p.waitUntilExit() }
            for _ in 0..<2 { H.desk(b).round() }
            let made = H.store(b).state().all.filter { $0.item.proposal?.role == "growth" }
            t.expectEqual(made.count, 1)
            t.expectEqual(made.first.flatMap { stage(b, $0.item.id) }, .ready)
            t.expectEqual(b.probe.calls, ["hello"])
        },
        bench("a program that does not end is said as that, and the role stays ready") { t, b in
            try program(b, "sleep 30")
            let item = H.propose(b)
            var hook = RoleHiredHook(paths: b.paths, now: { b.now })
            hook.deadline = 1
            _ = try TeamCommand.updateTeams(b.paths) { $0.projects[b.project]?.roles?.append("growth") }
            let proposal = try RoleProposal.read(Data(payload.utf8), project: "x").get()
            hook.call(.init(item: item, role: "growth", project: b.project, answeredAt: b.now, proposal: proposal, tries: 1, state: .ready, reason: nil, updatedAt: b.now)) { _ in }
            t.expectEqual(H.words(b, item), ["Your program for new roles did not end in 1 seconds."])
        },
        bench("trial.sh: a draft finished, its proposal written and the process gone before its yes: finished again, that yes is said, once; answered otherwise meanwhile, it is not") { t, b in
            func finish(_ id: String) -> TeamCommand.Output { draft(b, ["finish", "--id", id]) }
            for id in ["d", "e"] {
                _ = draft(b, ["new", "--name", id == "d" ? "Growth" : "Design", "--id", id])
                _ = draft(b, ["set", "--id", id], input: #"{"tokens":1,"reportsTo":"cto"}"#)
                _ = try RoleDrafts(paths: b.paths, now: { b.now }).finish(id)
            }
            let items = try ["d", "e"].map { try RoleDrafts(paths: b.paths).get($0).item! }
            t.expectEqual(items.map { stage(b, $0) }, [.proposed, .proposed])
            let out = finish("d")
            t.expectEqual(out.code, 0, out.text)
            t.expectEqual(stage(b, items[0]), .ready)
            t.expect(finish("d").text.contains("is no longer available"))
            t.expectEqual(b.probe.calls, ["hello"])
            H.press(b, items[1], RoleProposal.notNow)
            let no = finish("e")
            t.expect(no.code == 2 && no.text.contains("is no longer available"), no.text)
            t.expectNil(b.role("design"))
        },
        bench("a cap that was closed at a role's end is no cap of its new yes") { t, b in
            H.press(b, H.propose(b))
            try Store.open(b.paths).write { try $0.query("UPDATE budgetPolicies SET closed = 1") }
            // Said, and not passed over: a cap that is only to be read holds nothing.
            t.expect((try? Store.open(b.paths).write { tx in try RoleCaps.hired(b.project, "growth", 9, by: "person", in: tx) }) == nil)
            t.expectEqual(try caps(b).count, 1)
        },
        bench("a role made: the same words waiting in another item are taken back, other words are not, and one closed already is left as it was") { t, b in
            let twin = String(H.propose(b, role: "cto").prefix { $0 != " " })
            let mine = H.propose(b)
            let other = H.propose(b, RoleSetupSuite.other("Design"))
            let closed = "closed"
            var item = H.entry(b, twin)!.item
            item.id = closed; item.identityKey = nil; item.idempotencyKey = nil
            try H.store(b).append([RegistroEvent(at: b.now, .created(item)), RegistroEvent(at: b.now, .closed(item: closed, reason: .archived, by: "x"))])
            H.press(b, mine)
            t.expectEqual(stage(b, twin), .withdrawn)
            t.expectEqual(stage(b, other), .proposed)
            let lines = try String(contentsOfFile: b.paths.registroFile, encoding: .utf8).components(separatedBy: "\n").filter { $0.contains("withdrawn") }
            t.expectEqual(lines.count, 1); t.expect(lines.first?.contains(twin) == true, lines.joined())
        },
    ]

    /// The Registro with one hire's item, answered; said ready, or not yet.
    static func rewrite(_ b: Bench, _ item: String, ready: Bool) throws {
        let hire = H.hire(b, item)!
        let made = hire.proposal.item(id: item, project: b.project, by: "ceo", account: "a", now: b.now)
        var events = [RegistroEvent(at: b.now, .created(made)), RegistroEvent(at: b.now, .answered(item: item, option: "add", text: nil, seq: nil, device: "mac"))]
        if ready { events.append(RegistroEvent(at: b.now, .resolved(item: item, by: RoleProposal.maker, result: "ready"))) }
        try H.store(b).append(events)
    }
}
