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

    static let suite = TestSuite("lampd: the faults that lived", bundles + signed + effects + more)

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

    static let more: [TestCase] = [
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
            defer { close(fd) }
            Thread.detachNewThread {
                while let connection = UnixSocket.accept(fd) {
                    _ = UnixSocket.readSome(connection)
                    _ = UnixSocket.sendAll(connection, Array("HTTP/1.0 500 Oops\r\n\r\n".utf8))
                    close(connection)
                }
            }
            t.expectEqual(LiveProductReader.service("http://127.0.0.1:\(port)/"), .some(LiveProduct.Service(isRunning: true, isHealthy: false)))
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
}
