import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// A case for each fault of verifier three's that lived on the real `lampd` (A-D02, D04, D05, D07,
/// D08, D11, A-W07, A-I15): named by its switch, so that the fault is red here.
enum SurvivorCircuitSuite {

    typealias Q = RequestCircuitSuite
    typealias C = DecisionCircuitSuite

    static func status(_ lampd: RealLampD, _ id: String) -> [String] { C.runs(lampd, id).map { $0.status.rawValue } }
    static func insert<R: EngineRow>(_ lampd: RealLampD, _ row: R) {
        do { try Q.store(lampd)?.write { try $0.insert(row) } } catch { print("not inserted: \(error)") }
    }
    static func execution(_ lampd: RealLampD, _ id: String, item: String, status: String, waitingOn: [String] = []) {
        let spec = TaskSpec(id: id, adapter: .claude, folder: "/w/shop", instructions: "x"), now = Date()
        insert(lampd, Engine.Execution(id: id, item: item, origin: "auto", status: status, waitingOn: waitingOn, spec: spec, createdAt: now, updatedAt: now))
    }
    static func chosen(_ lampd: RealLampD, _ id: String, _ effect: String, style: String = "default", more: String = "") -> [String] {
        _ = C.propose(lampd, id, C.ask(effect, style: style, more: more))
        _ = C.choose(lampd, id)
        return status(lampd, id)
    }

    static let suite = TestSuite("lampd: the faults that lived", bundles + signed + effects + races + more)

    /// A choice made, left as a process that is gone leaves it: running, with its proof.
    static func running(_ lampd: RealLampD, _ id: String, _ effects: String) {
        _ = C.propose(lampd, id, C.ask(effects))
        let at = "2020-01-01T00:00:00.000Z"
        let proof = C.row(lampd, id).flatMap { row in try? C.desk(lampd).signing.sign(DecisionDesk.choice(id, Decision.Choice(option: "yes", inputs: [:]), device: "iphone", at: EngineRowCodec.date(at) ?? Date(), spec: row.signature), create: false) } ?? ""
        C.sql(lampd, "UPDATE requests SET state = 'answered', result = '{\"version\":1,\"outcome\":\"decided\",\"optionId\":\"yes\",\"inputs\":{}}' WHERE item = '\(id)'")
        C.sql(lampd, "UPDATE decisions SET state = 'running', chosen = 'yes', decidedBy = 'iphone', decidedAt = '\(at)', proof = '\(proof)', inputs = '{}', updatedAt = '\(at)' WHERE item = '\(id)'")
    }
    /// The first effect says on its item, the second is strict about it: done in order it is skipped.
    static let pair = C.say("lenient", text: "first") + "," + C.say("strict", text: "second")
    static func waitFor(_ path: String, _ seconds: Double = 20) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if FileManager.default.fileExists(atPath: path) { return true }; usleep(20_000) }
        return false
    }

    static let races: [TestCase] = [
        TestCase("D07_flush0: killed between an effect's write and its lines, the next process reads them before anything else") { t in
            guard let lampd = C.home(t) else { return }
            running(lampd, "d", pair)
            let killed = StoreChild.finish(StoreChild.spawn(["decide", lampd.home, "d", "kill", StoreFault.outboxBeforeAppend.rawValue, "1"]))
            t.expect(killed.signalled, "killed: \(killed)")
            t.expectEqual(status(lampd, "d"), ["executed"], "the case needs the first one written and its line not yet")
            let next = StoreChild.finish(StoreChild.spawn(["decide", lampd.home, "d"]))
            t.expectEqual(status(lampd, "d"), ["executed", "skipped"], "what the first one said is read before the second")
            t.expectEqual(C.said(lampd, "target").filter { $0 == "first" }.count, 1, "once")
        },

        TestCase("D07_lock: a choice is gone on with by one process at a time: another waits until the first is over") { t in
            guard let lampd = C.home(t) else { return }
            running(lampd, "d", pair)
            let first = StoreChild.spawn(["decide", lampd.home, "d", "pause", StoreFault.committed.rawValue, "1"])
            guard waitFor(lampd.home + "/paused") else { first.terminate(); return t.fail("the first did not reach its pause") }
            t.expectEqual(status(lampd, "d"), ["executed"])
            let second = StoreChild.spawn(["decide", lampd.home, "d"])
            usleep(2_000_000)
            t.expectEqual(status(lampd, "d"), ["executed"], "the second has done nothing while the first holds it")
            _ = FileManager.default.createFile(atPath: lampd.home + "/release", contents: nil)
            _ = StoreChild.finish(first)
            _ = StoreChild.finish(second)
            t.expectEqual(status(lampd, "d"), ["executed", "skipped"])
        },

        TestCase("D07_flush: in one process, each effect reads what the one before it said") { t in
            guard let lampd = C.home(t) else { return }
            running(lampd, "d", pair)
            _ = StoreChild.finish(StoreChild.spawn(["decide", lampd.home, "d"]))
            t.expectEqual(status(lampd, "d"), ["executed", "skipped"])
        },

        TestCase("D07: fifty processes at one choice, some killed at a moment of theirs: every effect once, and in order") { t in
            guard let lampd = C.home(t) else { return }
            running(lampd, "d", pair)
            let points: [StoreFault] = [.begun, .firstStatement, .beforeCommit, .committed, .outboxBeforeAppend, .outboxAppended]
            var all: [Process] = []
            for n in 0..<50 {
                all.append(n % 3 == 0 ? StoreChild.spawn(["decide", lampd.home, "d", "kill", points[n % points.count].rawValue, "\(1 + n % 2)"]) : StoreChild.spawn(["decide", lampd.home, "d"]))
            }
            for process in all { _ = StoreChild.finish(process) }
            _ = StoreChild.finish(StoreChild.spawn(["decide", lampd.home, "d"]))
            t.expectEqual(status(lampd, "d"), ["executed", "skipped"])
            t.expectEqual(C.said(lampd, "target").filter { $0 == "first" || $0 == "second" }, ["first"])
        },
    ]


    static let bundles: [TestCase] = [
        TestCase("B_par, B_run: a bundle from a run: each of it beside the others, and each the run's") { t in
            guard let lampd = C.home(t) else { return }
            RequestTargetSuite.run(lampd, "t9", .running)
            func one(_ text: String) -> String { C.ask(C.say(text: text)).replacingOccurrences(of: #","parallel":true"#, with: "") }
            let input = #"{"title":"Two","summary":"S","decisions":[\#(one("a")),\#(one("b"))]}"#
            let out = RealLampD.run("/bin/bash", ["-c", "LAMPBOARD_RUN_PROJECT=shop LAMPBOARD_RUN_ID='t9#1' exec '\(lampd.binary)' item new --project shop --bundle -"], home: lampd.home, input: input)
            let ids = out.out.split(separator: "\n").map(String.init).dropFirst()
            t.expectEqual(ids.count, 2, out.err)
            for id in ids {
                t.expectEqual(Q.row(lampd, id)?.sourceRun, "t9#1", id)
                t.expect(RequestDesk.request(Q.row(lampd, id)!)?.parallel == true, id)
            }
            t.expectEqual(ids.filter { Q.row(lampd, $0)?.state == .pending }.count, 2, "neither takes the other's place")
        },
    ]

    static let signed: [TestCase] = [
        TestCase("D04_proj, D04_sess, D04_run, D04_run2: whose it was is signed: a row given another project, conversation or run is not done") { t in
            for column in ["project = 'blog'", "session = 'x'", "run = 'r#1'", "role = 'qa'"] {
                guard let lampd = C.home(t) else { return }
                t.expectEqual(C.propose(lampd, "d", C.ask(C.say(text: "moved: \(column)"))).code, 0)
                let at = "2020-01-01T00:00:00.000Z"
                let proof = C.row(lampd, "d").flatMap { row in try? C.desk(lampd).signing.sign(DecisionDesk.choice("d", Decision.Choice(option: "yes", inputs: [:]), device: "iphone", at: EngineRowCodec.date(at) ?? Date(), spec: row.signature), create: false) } ?? ""
                C.sql(lampd, "UPDATE decisions SET state = 'running', chosen = 'yes', decidedBy = 'iphone', decidedAt = '\(at)', proof = '\(proof)', inputs = '{}', updatedAt = '\(at)', \(column) WHERE item = 'd'")
                _ = try? C.desk(lampd).recover(now: Date())
                t.expect(!C.said(lampd, "target").contains { $0.contains("moved") }, column)
                t.expectEqual(C.row(lampd, "d")?.state, .failed, column)
            }
        },

        TestCase("S_empty: an empty signature is no signature") { t in
            guard let lampd = RealLampD(t) else { return }
            let signing = DecisionSigning(paths: Q.desk(lampd).paths, environment: [DecisionSigning.variable: String(repeating: "k", count: 40)])
            t.expectEqual(try? signing.verify(.string("x"), ""), false)
            t.expectEqual(try? signing.verify(.string("x"), try signing.sign(.string("x"))), true)
        },

        TestCase("D05_anyp, D05_origin: fifty open in another project leave this one free; a run's decision is its role's, whatever its item says") { t in
            guard let lampd = C.home(t) else { return }
            for n in 0..<50 {
                insert(lampd, Engine.Request(item: "b\(n)", project: "blog", kind: .decision, payload: Q.json(#"{"kind":"decision"}"#), resolver: "person", at: Date()))
                insert(lampd, Engine.Decision(item: "b\(n)", project: "blog", role: nil, session: Q.agent, run: nil, ruleKey: nil, bundle: nil, snapshots: .object([:]), signature: "s",
                                              tellsOrigin: false, expiresAt: Date().addingTimeInterval(3600), at: Date()))
            }
            t.expectEqual((try? Q.store(lampd)?.read { try $0.query("SELECT count(*) AS n FROM decisions WHERE project = 'blog' AND state = 'open'") })??.first?["n"]?.int, 50, "the case needs fifty open")
            t.expectEqual(C.propose(lampd, "d", C.ask(C.say(text: "free"))).code, 0, "another project's do not count")
            RequestTargetSuite.run(lampd, "t9", .running)
            let call = "LAMPBOARD_RUN_PROJECT=shop LAMPBOARD_RUN_ROLE=qa LAMPBOARD_RUN_ID='t9#1' exec '\(lampd.binary)' item new --project shop --id e --request -"
            let out = RealLampD.run("/bin/bash", ["-c", call], home: lampd.home, input: C.ask(C.say(text: "by qa")))
            t.expectEqual(out.code, 0, out.err)
            t.expectEqual(C.row(lampd, "e")?.role, "qa")
        },

        TestCase("D07_iso: one choice that cannot be gone on with stops no other") { t in
            guard let lampd = C.home(t) else { return }
            for id in ["d", "e"] {
                t.expectEqual(C.propose(lampd, id, C.ask(C.say(text: "of \(id)"))).code, 0)
                let at = "2020-01-01T00:00:00.000Z"
                let proof = C.row(lampd, id).flatMap { row in try? C.desk(lampd).signing.sign(DecisionDesk.choice(id, Decision.Choice(option: "yes", inputs: [:]), device: "iphone", at: EngineRowCodec.date(at) ?? Date(), spec: row.signature), create: false) } ?? ""
                C.sql(lampd, "UPDATE decisions SET state = 'running', chosen = 'yes', decidedBy = 'iphone', decidedAt = '\(at)', proof = '\(proof)', inputs = '{}', updatedAt = '\(at)' WHERE item = '\(id)'")
            }
            C.sql(lampd, "UPDATE requests SET payload = 'not json' WHERE item = 'd'")
            let done = try? C.desk(lampd).recover(now: Date())
            t.expect(done?.finished.contains("e") == true, "\(String(describing: done))")
            t.expect(C.said(lampd, "target").contains("of e"), "\(C.said(lampd, "target"))")
        },

        TestCase("D08_exact: at its very second it is over") { t in
            guard let lampd = C.home(t) else { return }
            t.expectEqual(C.propose(lampd, "d", C.ask(C.say(text: "late"))).code, 0)
            guard let until = C.row(lampd, "d")?.expiresAt else { return t.fail("no row") }
            t.expect((try? C.desk(lampd).refusal("d", now: until)) != nil, "at its second")
        },
    ]

    static let effects: [TestCase] = [
        TestCase("E_cid: a task whose id is there already is not made again") { t in
            guard let lampd = C.home(t) else { return }
            let make = #"{"type":"create_task","item":"target","staleness":"lenient","draft":{"title":"Later","role":"ceo"}}"#
            _ = C.propose(lampd, "d", C.ask(make))
            lampd.run(["item", "new", "--project", "shop", "--kind", "question", "--title", "Already", "--id", "t-d-0"])
            _ = C.choose(lampd, "d")
            t.expectEqual(status(lampd, "d"), ["failed"])
            t.expectEqual(Q.state(lampd)["t-d-0"]?.item.title, "Already")
        },

        TestCase("E_cpar: what is made goes under the parent it names") { t in
            guard let lampd = C.home(t) else { return }
            let make = #"{"type":"create_task","item":"target","staleness":"lenient","draft":{"title":"Later","role":"ceo","parent":"other"}}"#
            t.expectEqual(chosen(lampd, "d", make), ["executed"])
            let parent = try? Q.store(lampd)?.read { try $0.get(Engine.ItemLink.self, "t-d-0") }?.parent
            t.expectEqual(parent, "other")
        },

        TestCase("E_gopen, E_grun: nothing closed is given, nor what a run has") { t in
            guard let lampd = C.home(t) else { return }
            let give = #"{"type":"give","item":"target","staleness":"lenient","role":"qa"}"#
            RequestTargetSuite.run(lampd, "r", .running)
            C.sql(lampd, "UPDATE work SET run = '\(Engine.Run.id("r", 1))' WHERE item = 'target'")
            t.expect(C.work(lampd, "target")?.run != nil, "the case needs a run on it")
            t.expectEqual(chosen(lampd, "d", give), ["failed"], "a run has it")
            C.sql(lampd, "UPDATE work SET run = NULL WHERE item = 'target'")
            try? RegistroStore(paths: Q.desk(lampd).paths).append([RegistroEvent(at: Date(), .closed(item: "target", reason: .done, by: "lampd"))])
            t.expectEqual(chosen(lampd, "e", give), ["failed"], "closed")
            t.expectNil(Q.state(lampd)["target"]?.givenTo)
        },

        TestCase("E_rel, E_sdone, E_ssus: in progress back to todo is a release; a tree's done work stays done; what waited or was put off is stopped") { t in
            guard let lampd = C.home(t) else { return }
            C.sql(lampd, "UPDATE work SET state = 'in_progress' WHERE item = 'other'")
            t.expectEqual(chosen(lampd, "d", #"{"type":"set_status","item":"other","staleness":"lenient","status":"todo"}"#), ["executed"])
            t.expectEqual(C.work(lampd, "other")?.state, .todo)
            C.piece(lampd, "child", state: .done, under: "target")
            execution(lampd, "x1", item: "target", status: "suspended")
            execution(lampd, "x2", item: "target", status: "deferred", waitingOn: ["y"])
            _ = chosen(lampd, "s", #"{"type":"stop_tree","item":"target","staleness":"strict","reason":"Stop"}"#, style: "destructive")
            t.expectEqual(C.work(lampd, "child")?.state, .done)
            let records = TaskLedger(paths: Q.desk(lampd).paths).snapshot().tasks
            t.expectEqual([records["x1"]?.status, records["x2"]?.status], [.failed, .failed])
        },

        TestCase("E_udef: unblock frees what was deferred for it, and nothing that is not waiting") { t in
            guard let lampd = C.home(t) else { return }
            execution(lampd, "x1", item: "target", status: "ready", waitingOn: ["other"])
            t.expectEqual(chosen(lampd, "d", #"{"type":"unblock","item":"target","staleness":"lenient","removes":["other"]}"#), ["failed"])
            t.expectEqual(TaskLedger(paths: Q.desk(lampd).paths).snapshot().tasks["x1"]?.waitingOn, ["other"])
        },

        TestCase("E_ownlen: a strict effect after a lenient one of the same choice sees what the lenient one changed") { t in
            guard let lampd = C.home(t) else { return }
            let two = C.say("lenient", text: "first") + "," + C.say("strict", text: "second")
            t.expectEqual(chosen(lampd, "d", two), ["executed", "skipped"])
        },
    ]

    static func close(_ lampd: RealLampD, _ item: String) {
        try? RegistroStore(paths: Q.desk(lampd).paths).append([RegistroEvent(at: Date(), .closed(item: item, reason: .done, by: "iphone"))])
    }

    static let more: [TestCase] = [
        TestCase("E_ownany: what another choice did on the item is not this one's own: a strict effect after one of its own that was skipped is skipped") { t in
            guard let lampd = C.home(t) else { return }
            _ = C.propose(lampd, "d", C.ask(C.say("strict", text: "a") + "," + C.say("strict", text: "b")))
            t.expectEqual(chosen(lampd, "x", C.say(text: "meanwhile")), ["executed"])
            _ = C.choose(lampd, "d")
            t.expectEqual(status(lampd, "d"), ["skipped", "skipped"])
        },

        TestCase("I11_open: a word on an item that is closed overtakes no question of it") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(RequestRightsSuite.new(lampd, "c", #"{"kind":"request_confirmation","payload":{"version":1,"prompt":"Publish?","supersedeOnUserComment":true}}"#).code, 0)
            let word = ItemMessage(id: "m-w", by: "you", text: "Do it differently", at: Date().addingTimeInterval(2), device: "iphone")
            // The word, then the item closed: what is closed is no question to overtake.
            try? RegistroStore(paths: Q.desk(lampd).paths).append([RegistroEvent(at: Date().addingTimeInterval(2), .said(item: "c", message: word, back: nil)),
                                                                    RegistroEvent(at: Date().addingTimeInterval(3), .closed(item: "c", reason: .done, by: "iphone"))])
            t.expect(Q.state(lampd)["c"]?.isOpen == false, "the case needs it closed")
            let over = try? Q.desk(lampd).supersede(Q.state(lampd), now: Date())
            t.expectEqual(over, [])
            t.expectEqual(Q.row(lampd, "c")?.state, .pending)
        },

        TestCase("I13_closed: a newer question of the same agent that is closed does not hold back the answer of the first") { t in
            guard let lampd = RealLampD(t) else { return }
            typealias Rr = RequestRightsSuite
            t.expectEqual(Rr.new(lampd, "p", Rr.keyed()).code, 0)
            t.expectEqual(Q.respond(lampd, "p", #"{"decision":"accept"}"#).code, 0)
            t.expectEqual(Rr.new(lampd, "newer", Rr.keyed(prompt: "Another?", key: "k2")).code, 0)
            close(lampd, "newer")
            t.expectEqual(Rr.new(lampd, "again", Rr.keyed()).out.trimmed, "p", "the first's answer")
        },

        TestCase("X_open: a choice whose item is closed is not expired by the sweep: its close settles it") { t in
            guard let lampd = C.home(t) else { return }
            t.expectEqual(C.propose(lampd, "d", C.ask(C.say(text: "late"))).code, 0)
            C.expireNow(lampd, "d")
            close(lampd, "d")
            let swept = try? C.desk(lampd).sweep(now: Date())
            t.expectEqual(swept?.expired, [])
        },

        TestCase("U01: what it is about moved: the row says the version it is at now and when, and goes back to nothing when it is as it was") { t in
            guard let lampd = RealLampD(t) else { return }
            let folder = RequestTargetSuite.folder(lampd)
            RequestTargetSuite.write("v1", folder + "/PLAN.md")
            t.expectEqual(Q.file(lampd, "p", RequestTargetSuite.confirm(RequestTargetSuite.file(folder))).code, 0)
            RequestTargetSuite.write("v2, longer", folder + "/PLAN.md")
            lampd.run(["round"])
            let moved = RequestTargetSuite.bound(lampd, "p")?.whole
            t.expectEqual([moved?.isChanged == true ? "changed" : "same", moved?.target.revision, moved?.now], ["changed", RequestTargetSuite.sha("v1"), RequestTargetSuite.sha("v2, longer")])
            t.expect(moved?.nowStamp?.hasPrefix("10 ") == true, moved?.nowStamp ?? "no time")
            RequestTargetSuite.write("v1", folder + "/PLAN.md")
            lampd.run(["round"])
            let back = RequestTargetSuite.bound(lampd, "p")?.whole
            t.expect(back?.isChanged == false && back?.now == nil && back?.nowStamp == nil, "\(String(describing: back))")
        },

        TestCase("L_500: a service that answers 500 is not healthy") { t in
            guard let fd = LoopbackTCP.listen(port: 0), let port = LoopbackTCP.boundAddress(fd)?.port else { return t.fail("no port") }
            defer { shut(fd) }
            Thread.detachNewThread {
                while let connection = UnixSocket.accept(fd) {
                    _ = UnixSocket.readSome(connection)
                    _ = UnixSocket.sendAll(connection, Array("HTTP/1.0 500 Oops\r\n\r\n".utf8))
                    shut(connection)
                }
            }
            t.expectEqual(LiveProductReader.service("http://127.0.0.1:\(port)/"), .some(LiveProduct.Service(isRunning: true, isHealthy: false)))
        },

        TestCase("I15_gone: the director a gone owner's question passed to takes it back; another role does not") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(Q.file(lampd, "c", Q.confirm, role: "qa").code, 0)
            try? RegistroStore(paths: Q.desk(lampd).paths).append([RegistroEvent(at: Date(), .ownerGone(owner: "shop/qa", to: "ceo"))])
            RequestTargetSuite.run(lampd, "t9", .running)
            func by(_ role: String) -> RealLampD.Out {
                RealLampD.run("/bin/bash", ["-c", "LAMPBOARD_RUN_PROJECT=shop LAMPBOARD_RUN_ROLE=\(role) LAMPBOARD_RUN_ID='t9#1' exec '\(lampd.binary)' item withdraw --item c --by \(role)"], home: lampd.home)
            }
            t.expectEqual(by("ed").code, 1, "another role")
            let out = by("ceo")
            t.expectEqual(out.code, 0, out.err)
            t.expectEqual(Q.result(lampd, "c")["outcome"] as? String, "withdrawn")
        },

        TestCase("I19_kind: past a word it has not read, a question is refused; a problem is not a question and is written") { t in
            guard let lampd = RealLampD(t) else { return }
            typealias Rr = RequestRightsSuite
            t.expectEqual(Rr.new(lampd, "a", Q.question("q", "First?")).code, 0)
            _ = Rr.say(lampd, "a", "Use the blue one")
            let problem = lampd.run(["item", "new", "--project", "shop", "--kind", "problem", "--title", "The build fails", "--id", "p1", "--session", Q.agent], session: Q.agent)
            t.expectEqual(problem.code, 0, problem.err)
            t.expect(Q.state(lampd)["p1"] != nil, "written")
        },

        TestCase("Pl_open, Pl_sup2: a plan's card whose item is closed is no card; the one of this version takes the place of the older open ones") { t in
            typealias P = PlanReviewSuite.Plan
            guard let p = P(t), let first = p.created(p.run(1, "v1")) else { return t.fail("none") }
            close(p.lampd, first)
            let next = p.run(2, nil)
            t.expect(p.created(next).map { $0 != first } == true, "a new card: \(String(describing: next))")
            guard let q = P(t), let card = q.created(q.run(1, "v1")) else { return t.fail("none") }
            q.own("mine", key: "mine-v1")
            t.expectEqual(q.cards(.pending).count, 2, "the case needs two open")
            _ = q.run(2, nil)
            t.expectEqual(q.cards(.pending).map(\.item), [q.cards(.pending).last?.item].compactMap { $0 }, "one is left")
            t.expect(q.cards(.pending).count == 1 && [card, "mine"].contains(q.cards(.pending)[0].item), "\(q.cards(.pending).map(\.item))")
        },

        TestCase("I15_open: what is closed is not taken back") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(Q.file(lampd, "c", Q.confirm).code, 0)
            // Closed on its item, and not yet settled by a round: its row still waits.
            try? RegistroStore(paths: Q.desk(lampd).paths).append([RegistroEvent(at: Date(), .closed(item: "c", reason: .done, by: "iphone"))])
            let out = lampd.run(["item", "withdraw", "--item", "c"], session: Q.agent)
            t.expect(out.code != 0, out.out)
            t.expect(Q.result(lampd, "c")["outcome"] as? String != "withdrawn", "not taken back")
        },
    ]

    /// A descriptor closed on Linux and on a Mac alike.
    static func shut(_ fd: Int32) {
        #if canImport(Glibc)
        _ = Glibc.close(fd)
        #else
        _ = Darwin.close(fd)
        #endif
    }
}
