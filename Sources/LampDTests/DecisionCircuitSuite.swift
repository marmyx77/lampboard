import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Decisions over the real `lampd`: proposed, signed, chosen, their effects done once and said
/// (A-D01 to A-D11, A-D13). Cases of Paperclip's `decisions-service.test.ts`,
/// `decision-target-work.test.ts` and `decision-signing.test.ts`.
enum DecisionCircuitSuite {

    typealias Q = RequestCircuitSuite

    static let teams = #"{"shop":{"mode":"flat","roles":["ceo","qa"]},"blog":{"mode":"flat","roles":["ed"]}}"#

    static func desk(_ lampd: RealLampD) -> DecisionDesk { DecisionDesk(paths: Q.desk(lampd).paths, environment: [:]) }
    static func row(_ lampd: RealLampD, _ item: String) -> Engine.Decision? { try? Q.store(lampd)?.read { try $0.get(Engine.Decision.self, item) } }
    static func runs(_ lampd: RealLampD, _ item: String) -> [Engine.DecisionEffectRun] {
        (try? Q.store(lampd)?.read { try $0.all(Engine.DecisionEffectRun.self, where: "item = ?", [.text(item)], order: "n") }) ?? []
    }
    static func work(_ lampd: RealLampD, _ item: String) -> Engine.Work? { try? Q.store(lampd)?.read { try $0.get(Engine.Work.self, item) } }
    static func sql(_ lampd: RealLampD, _ text: String) { try? Q.store(lampd)?.write { tx in _ = try tx.query(text) } }

    /// A home with two teams and, of shop, an item that is work.
    static func home(_ t: Assertions) -> RealLampD? {
        guard let lampd = RealLampD(t) else { return nil }
        let file = Q.desk(lampd).paths.teamsFile
        try? FileManager.default.createDirectory(atPath: (file as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        _ = FileManager.default.createFile(atPath: file, contents: Data(teams.utf8))
        for id in ["target", "other"] { piece(lampd, id) }
        return lampd
    }

    /// An item of a project that is a piece of work.
    static func piece(_ lampd: RealLampD, _ id: String, project: String = "shop", state: WorkState = .todo, under: String? = nil) {
        lampd.run(["item", "new", "--project", project, "--kind", "question", "--title", "The \(id)", "--id", id])
        try? Q.store(lampd)?.write { tx in
            try tx.insert(Engine.Work(item: id, project: project, role: "ceo", state: state, at: Date()))
            if let under { try tx.insert(Engine.ItemLink(item: id, parent: under, project: project, at: Date())) }
        }
    }

    static func say(_ staleness: String = "lenient", item: String = "target", text: String = "hello") -> String {
        #"{"type":"say_on_item","item":"\#(item)","staleness":"\#(staleness)","text":"\#(text)"}"#
    }
    static func ask(_ effects: String, style: String = "default", more: String = "", top: String = "") -> String {
        #"{"kind":"decision","parallel":true\#(top),"payload":{"version":1,"title":"Choose?","body":"Body","options":[{"id":"yes","label":"Yes","style":"\#(style)","effects":[\#(effects)]}]\#(more)}}"#
    }
    static func propose(_ lampd: RealLampD, _ id: String, _ request: String, role: String? = nil) -> RealLampD.Out { Q.file(lampd, id, request, role: role) }
    static func choose(_ lampd: RealLampD, _ id: String, _ option: String = "yes", inputs: String = "{}") -> RealLampD.Out {
        Q.respond(lampd, id, #"{"optionId":"\#(option)","inputs":\#(inputs)}"#)
    }
    static func said(_ lampd: RealLampD, _ item: String) -> [String] { Q.state(lampd)[item]?.thread.map(\.message.text) ?? [] }
    static func expireNow(_ lampd: RealLampD, _ id: String) { sql(lampd, "UPDATE decisions SET expiresAt = '2020-01-01T00:00:00.000Z' WHERE item = '\(id)'") }

    static func task(_ lampd: RealLampD, _ record: TaskRecord) { try? Q.store(lampd)?.write { tx in try tx.write(record) } }

    static let suite = TestSuite("lampd: decisions", proposing + choosing + effects)

    static let proposing: [TestCase] = [

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › returns the existing decision for concurrent idempotent creates
        TestCase("the same key at once, and after, is one decision; another under it is refused") { t in
            guard let lampd = home(t) else { return }
            let text = ask(say(), top: #","idempotencyKey":"concurrent-create""#), said = Q.Said()
            DispatchQueue.concurrentPerform(iterations: 6) { n in said.add(propose(lampd, "d\(n)", text).out.trimmed) }
            t.expectEqual(Set(said.all).count, 1, "\(said.all)")
            let rows = try? Q.store(lampd)?.read { try $0.all(Engine.Decision.self) }
            t.expectEqual(rows?.count, 1)
            t.expectEqual(propose(lampd, "more", text).out.trimmed, said.all[0])
            t.expect(propose(lampd, "more", ask(say(text: "else"), top: #","idempotencyKey":"concurrent-create""#)).err.contains("already asked something else"), "another")
        },

        TestCase("fifty open ones of one agent, a role or a conversation; the fifty-first is refused with the number; an answered one makes room") { t in
            guard let lampd = home(t) else { return }
            t.expectEqual(propose(lampd, "first", ask(say())).code, 0)
            try? Q.store(lampd)?.write { tx in
                guard let one = try tx.get(Engine.Decision.self, "first"), let request = try tx.get(Engine.Request.self, "first") else { return }
                for n in 1..<50 {
                    var (a, b) = (request, one)
                    a.item = "c\(n)"
                    b.item = "c\(n)"
                    try tx.insert(a)
                    try tx.insert(b)
                }
            }
            let out = propose(lampd, "more", ask(say()))
            t.expect(out.code == 1 && out.err.contains("50 decisions of this conversation are open: 50 at most"), out.err)
            t.expectNil(Q.row(lampd, "more"))
            t.expectNil(Q.state(lampd)["more"], "nothing of it is written")
            t.expectEqual(propose(lampd, "qa", ask(say()), role: "qa").code, 0, "another's are its own")
            t.expectEqual(choose(lampd, "first").code, 0)
            t.expectEqual(propose(lampd, "more", ask(say())).code, 0)
        },

        TestCase("a week when nobody says, thirty days at most, and never in the past") { t in
            guard let lampd = home(t) else { return }
            t.expectEqual(propose(lampd, "d", ask(say())).code, 0)
            t.expect(abs((row(lampd, "d")?.expiresAt.timeIntervalSinceNow ?? 0) - Decision.defaultLife) < 60, "a week")
            func until(_ seconds: TimeInterval) -> String { ask(say(), more: #","expiresAt":"\#(ISO8601DateFormatter().string(from: Date().addingTimeInterval(seconds)))""#) }
            t.expectEqual(propose(lampd, "soon", until(3600)).code, 0)
            for (id, seconds) in [("late", Decision.longestLife + 60), ("past", -60)] { t.expect(propose(lampd, id, until(seconds)).err.contains("within 30 days"), id) }
        },

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › rejects mutation proposals from an origin actor with read-only access
        TestCase("refused when its proposer may not do it now: another project's item, one that is not there, a role that is none or is gone, STOP") { t in
            guard let lampd = home(t) else { return }
            piece(lampd, "theirs", project: "blog")
            func refused(_ effect: String, _ sentence: String, style: String = "default") {
                let out = propose(lampd, "d", ask(effect, style: style))
                t.expect(out.code == 1 && out.err.contains(sentence), "\(sentence): \(out.err)")
                t.expectNil(row(lampd, "d"))
            }
            refused(say(item: "theirs"), "another project")
            refused(say(item: "nope"), "nope is not there")
            refused(#"{"type":"give","item":"target","staleness":"strict","role":"cfo"}"#, "shop has no role cfo")
            refused(#"{"type":"create_task","item":"target","staleness":"strict","draft":{"title":"x","role":"qa","waitsFor":["theirs"]}}"#, "another project")
            sql(lampd, "INSERT INTO itemLinks VALUES ('theirs', 'target', 'shop', '2026-01-01T00:00:00.000Z')")
            refused(#"{"type":"stop_tree","item":"target","staleness":"strict","reason":"x"}"#, "another project", style: "destructive")
            try? Q.store(lampd)?.write { tx in try tx.insert(Engine.Role(project: "shop", role: "qa", state: .terminated, at: Date())) }
            refused(#"{"type":"give","item":"target","staleness":"strict","role":"qa"}"#, "shop/qa is terminated")
            t.expectEqual(lampd.run(["stop"]).code, 0)
            refused(say(), "STOP is on")
        },

        TestCase("signed with what it was about; the page says what each choice does; an app that knows no forms has its plain choices") { t in
            guard let lampd = home(t) else { return }
            t.expectEqual(propose(lampd, "d", ask(say(text: "Go on"))).code, 0)
            guard let row = row(lampd, "d"), let request = Q.row(lampd, "d") else { return t.fail("not written") }
            t.expect(row.signature.hasPrefix("decision-spec-v1.") && row.signature.utf8.count == 17 + 64, row.signature)
            t.expectEqual((try? desk(lampd).signing.verify(DecisionDesk.spec(row, request.payload), row.signature)), true)
            t.expect(Q.state(lampd)["d"]?.item.detail?.contains("Says on target: Go on") == true, "what it does")
            t.expectEqual(Q.state(lampd)["d"]?.item.options.map(\.id), ["yes"])
            t.expectEqual(ItemSnapshot.read(row.snapshots)["target"]?.status, "todo")
            let file = Q.desk(lampd).paths.stateDirectory + "/secrets/decision-signing.key"
            func mode(_ path: String) -> Int? { (try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions] as? Int }
            t.expectEqual([mode(file), mode((file as NSString).deletingLastPathComponent)], [0o600, 0o700])
        },

        // theirs: server/src/services/decision-signing.test.ts › does not manufacture a replacement key when the legacy volume is missing
        // theirs: server/src/services/decision-signing.test.ts › preserves decision signatures after the original key moves to environment storage
        TestCase("the key: never made where a signature is verified, the same when it moves to the environment, refused when it is short, open ones closed, a link refused") { t in
            guard let lampd = home(t) else { return }
            let paths = Q.desk(lampd).paths, file = paths.stateDirectory + "/secrets/decision-signing.key", spec = Engine.JSON.object(["id": .string("kept"), "action": .string("approve")])
            func signing(_ environment: [String: String] = [:]) -> DecisionSigning { DecisionSigning(paths: paths, environment: environment) }
            t.expectEqual(try? signing().verify(spec, "x"), nil, "with no key there is no yes and no no")
            t.expect(!FileManager.default.fileExists(atPath: file), "and none is made")
            guard let signature = try? signing().sign(spec) else { return t.fail("not signed") }
            t.expectEqual(try? signing().verify(spec, signature), true)
            t.expectEqual(try? signing().verify(.object(["action": .string("approve"), "id": .string("other")]), signature), false)
            t.expectEqual(try? signing().verify(spec, signature + "0"), false)
            let key = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
            try? FileManager.default.removeItem(atPath: file)
            t.expectEqual(try? signing([DecisionSigning.variable: key]).verify(spec, signature), true, "moved")
            t.expectEqual(try? signing([DecisionSigning.variable: "short"]).sign(spec), nil)
            t.expectEqual(try? signing([DecisionSigning.variable: String(repeating: "k", count: 32)]).verify(spec, signature), false, "another key")
            _ = FileManager.default.createFile(atPath: file, contents: Data("short".utf8), attributes: [.posixPermissions: 0o600])
            t.expectEqual(try? signing().sign(spec), nil, "a short file is not taken, and not written over")
            t.expectEqual(try? String(contentsOfFile: file, encoding: .utf8), "short")
            _ = FileManager.default.createFile(atPath: file, contents: Data(key.utf8), attributes: [.posixPermissions: 0o644])
            t.expectEqual(try? signing().verify(spec, signature), true)
            t.expectEqual((try? FileManager.default.attributesOfItem(atPath: file))?[.posixPermissions] as? Int, 0o600, "closed")
            try? FileManager.default.moveItem(atPath: file, toPath: file + ".kept")
            try? FileManager.default.createSymbolicLink(atPath: file, withDestinationPath: file + ".kept")
            t.expectEqual(try? signing().verify(spec, signature), nil, "a link is not a key")
            try? FileManager.default.removeItem(atPath: file)
            let made = Q.Said()
            DispatchQueue.concurrentPerform(iterations: 8) { _ in made.add((try? signing().sign(spec)) ?? "none") }
            t.expectEqual(Set(made.all).count, 1, "made once by eight at once")
        },

        TestCase("a bundle: all of it in one write or none, its own title and summary, each answered by itself in one visit") { t in
            guard let lampd = home(t) else { return }
            func one(_ effect: String) -> String { ask(effect).replacingOccurrences(of: #","parallel":true"#, with: "") }
            func bundle(_ list: [String], title: String = #""Clean up""#) -> RealLampD.Out {
                lampd.run(["item", "new", "--project", "shop", "--session", Q.agent, "--bundle", "-"], input: #"{"title":\#(title),"summary":"Five small ones","decisions":[\#(list.joined(separator: ","))]}"#)
            }
            let out = bundle((0..<5).map { one(say(text: "n\($0)")) })
            t.expectEqual(out.code, 0, out.err)
            let ids = out.out.split(separator: "\n").map(String.init)
            t.expectEqual(ids.count, 6)
            t.expectEqual(Set(ids.dropFirst().compactMap { row(lampd, $0)?.bundle }), [ids[0]])
            t.expectEqual(ids.dropFirst().map { Q.state(lampd)[$0]?.isOpen }, Array(repeating: true, count: 5), "none takes another's place")
            guard case .object(let fields)? = RequestRoadsSuite.facts(RequestRoadsSuite.source(lampd), ids[1])?.bundle else { return t.fail("no bundle in the facts") }
            t.expectEqual(fields, ["id": .string(ids[0]), "title": .string("Clean up"), "summary": .string("Five small ones")])
            for id in ids.dropFirst() { t.expectEqual(choose(lampd, id).code, 0, id) }
            t.expectEqual(Set(said(lampd, "target")), Set((0..<5).map { "n\($0)" }), "each done")
            let before = Q.state(lampd).all.count
            for (list, sentence) in [([one(say()), one(say(item: "nope"))], "none of them: nope is not there"), ([], "one to 50"), (Array(repeating: one(say()), count: 51), "one to 50"), ([one(say()), Q.confirm], "decisions[1] is not written"),
                                     ([one(say()), one(#"{"type":"give"}"#)], "decisions[1] is not written")] {
                let out = bundle(list)
                t.expect(out.code == 1 && out.err.contains(sentence), "\(sentence): \(out.err)")
            }
            t.expect(bundle([one(say())], title: "null").err.contains("title: is needed"), "its title")
            t.expectEqual(Q.state(lampd).all.count, before, "none of those is written")
        },
    ]

    static let choosing: [TestCase] = [

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › executes once, replays stored outcome, and attributes executor audit to the decider
        TestCase("done once, said with what came of each, by whom; the same choice again is said already, another is refused") { t in
            guard let lampd = home(t) else { return }
            t.expectEqual(propose(lampd, "d", ask(say(text: "On {{input.note}}"), more: #","inputs":[{"id":"note","label":"Note"}]"#)).code, 0)
            let first = choose(lampd, "d", inputs: #"{"note":"Monday"}"#)
            t.expect(first.code == 0 && first.out.contains("1 of 1 done"), first.out + first.err)
            let replay = choose(lampd, "d", inputs: #"{"note":"Monday"}"#)
            t.expect(replay.code == 0 && replay.out.contains("said already"), replay.out + replay.err)
            for other in [choose(lampd, "d", inputs: #"{"note":"Friday"}"#), choose(lampd, "d", "no")] { t.expect(other.code == 1 && other.err.contains("answered already"), other.err) }
            t.expectEqual(said(lampd, "target"), ["On Monday"])
            let message = Q.state(lampd)["target"]?.thread.first?.message
            t.expectEqual([message?.by, message?.name], ["agent", "shop"], "its proposer's words, never the person's")
            t.expectEqual([row(lampd, "d")?.state.rawValue, row(lampd, "d")?.decidedBy, row(lampd, "d")?.chosen], ["succeeded", "iphone", "yes"])
            t.expectEqual(runs(lampd, "d").map { "\($0.n) \($0.type) \($0.status.rawValue)" }, ["0 say_on_item executed"])
            let entry = Q.state(lampd)["d"]
            t.expectEqual([entry?.closed?.reason.rawValue, entry?.closedBy], ["answered", "iphone"])
            t.expect(entry.flatMap { AnswerCourier.message($0) }?.contains("- Says on target: On {{input.note}}: done") == true, entry.flatMap { AnswerCourier.message($0) } ?? "")
            let answers = RegistroStore(paths: Q.desk(lampd).paths).load().events.filter { if case .answered(let item, _, _, _, _, _) = $0.change { return item == "d" }; return false }
            t.expectEqual(answers.count, 1, "its agent is told once, at the end")
            t.expectEqual(Q.result(lampd, "d")["execution"] as? String, "succeeded")
        },

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › records a failed effect and continues independent later effects
        TestCase("one that fails stops no other: «1 of 2 done», with why, and what it had begun is undone") { t in
            guard let lampd = home(t) else { return }
            let fails = #"{"type":"set_status","item":"target","staleness":"lenient","status":"in_progress","comment":"never said"}"#
            t.expectEqual(propose(lampd, "d", ask(fails + "," + say(text: "still runs"))).code, 0)
            let out = choose(lampd, "d")
            t.expect(out.out.contains("1 of 2 done") && out.out.contains("not done: only a run takes work in progress"), out.out)
            t.expectEqual(row(lampd, "d")?.state, .partial)
            t.expectEqual(runs(lampd, "d").map { [$0.status.rawValue, $0.error ?? "-"] }, [["failed", "effect_execution_failed"], ["executed", "-"]])
            t.expectEqual(said(lampd, "target"), ["still runs"])
            t.expectEqual(propose(lampd, "e", ask(fails)).code, 0)
            t.expect(choose(lampd, "e").out.contains("0 of 1 done"), "none")
            t.expectEqual(row(lampd, "e")?.state, .failed)
        },

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › skips strict stale targets and fails closed on intersection denial
        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › fails closed when the origin actor retains read access but loses mutation access
        TestCase("a strict one is not done on what moved, and says so; a right lost since is a no, read when it is done") { t in
            guard let lampd = home(t) else { return }
            t.expectEqual(propose(lampd, "stale", ask(say("strict"))).code, 0)
            t.expectEqual(propose(lampd, "lenient", ask(say("lenient", text: "all the same"))).code, 0)
            lampd.run(["item", "say", "--item", "target", "--text", "A word since", "--device", "iphone"])
            t.expect(choose(lampd, "stale").out.contains("not done: it changed since it was proposed"), "stale")
            t.expectEqual(runs(lampd, "stale").map { [$0.status.rawValue, $0.error ?? "-"] }, [["skipped", "target_changed"]])
            t.expectEqual(row(lampd, "stale")?.state, .failed)
            t.expectEqual(choose(lampd, "lenient").code, 0)
            t.expectEqual(said(lampd, "target"), ["A word since", "all the same"])
            // A role's, whose rights are its own: gone between the proposal and the yes.
            t.expectEqual(propose(lampd, "denied", ask(say(text: "never")), role: "qa").code, 0)
            try? Q.store(lampd)?.write { tx in try tx.insert(Engine.Role(project: "shop", role: "qa", state: .paused, at: Date())) }
            let out = choose(lampd, "denied")
            t.expect(out.out.contains("not done: shop/qa is paused"), out.out)
            t.expectEqual(runs(lampd, "denied").map { [$0.status.rawValue, $0.error ?? "-"] }, [["failed", "deny_decision_intersection"]])
            t.expect(!said(lampd, "target").contains("never"), "nothing is said")
        },

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › fails closed when the configured signing secret is removed after proposal
        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › signs and verifies with an auto-generated key when no secret is configured
        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › rejects a direct dismissal when the signed decision spec was tampered with
        TestCase("altered in the file — an option, what it was about, its proposer, its time — nothing of it is done: not chosen, not set aside, not by a plain button; nor with its key gone") { t in
            guard let lampd = home(t) else { return }
            for (id, change) in [("option", "UPDATE requests SET payload = replace(payload, 'hello', 'altered') WHERE item = 'option'"), ("shot", "UPDATE decisions SET snapshots = replace(snapshots, 'todo', 'done') WHERE item = 'shot'"),
                                 ("who", "UPDATE decisions SET role = 'ceo' WHERE item = 'who'"), ("time", "UPDATE decisions SET expiresAt = '2099-01-01T00:00:00.000Z' WHERE item = 'time'")] {
                t.expectEqual(propose(lampd, id, ask(say())).code, 0)
                sql(lampd, change)
                for out in [choose(lampd, id), lampd.run(["item", "skip", "--item", id, "--device", "iphone"])] { t.expect(out.code == 1 && out.err.contains("was altered"), "\(id): \(out.err)\(out.out)") }
                t.expectEqual([row(lampd, id)?.state.rawValue, Q.row(lampd, id)?.state.rawValue], ["open", "pending"], id)
            }
            lampd.run(["item", "answer", "--item", "option", "--option", "yes", "--device", "mac"])
            _ = try? Q.desk(lampd).reconcile(Q.state(lampd), now: Date())
            t.expectEqual(row(lampd, "option")?.state, .cancelled, "pressed on a plain page")
            t.expectEqual(propose(lampd, "key", ask(say())).code, 0)
            try? FileManager.default.removeItem(atPath: Q.desk(lampd).paths.stateDirectory + "/secrets/decision-signing.key")
            t.expect(choose(lampd, "key").err.contains("or its key is gone"), "its key")
            t.expectEqual(said(lampd, "target"), [])
        },

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › expires a decision atomically instead of executing after its deadline
        TestCase("past its time nothing is done: it expires there, it is not Done, and it opens again") { t in
            guard let lampd = home(t) else { return }
            t.expectEqual(propose(lampd, "d", ask(say(), more: #","expiresAt":"\#(ISO8601DateFormatter().string(from: Date().addingTimeInterval(1.5)))""#)).code, 0)
            Thread.sleep(forTimeInterval: 2.2)
            let out = choose(lampd, "d")
            t.expect(out.code == 1 && out.err.contains("expired at"), out.err)
            t.expectEqual([row(lampd, "d")?.state.rawValue, Q.row(lampd, "d")?.state.rawValue, Q.state(lampd)["d"]?.closed?.reason.rawValue], ["expired", "expired", "lapsed"])
            t.expectEqual(said(lampd, "target"), [])
            let inbox = ItemReach.inbox(paths: Q.desk(lampd).paths, state: Q.state(lampd), now: Date(), heartbeat: Date())
            t.expectEqual(inbox.rows.first { $0.id == "d" }?.place?.view, "expired")
            t.expectEqual(lampd.run(["item", "reopen", "--item", "d"]).code, 0)
            t.expect(choose(lampd, "d").code == 1, "opened again it is a question in words: its effects were of another time")
            t.expectEqual(said(lampd, "target"), [])
        },

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › wakes the origin agent after a direct dismissal
        TestCase("set aside: the option that does nothing when there is one, a no with its reason either way; its agent is told, and it counts as a no") { t in
            guard let lampd = home(t) else { return }
            t.expectEqual(propose(lampd, "empty", ask(say(), more: "").replacingOccurrences(of: #"]}]"#, with: #"]},{"id":"no","label":"No","effects":[]}]"#)).code, 0)
            t.expectEqual(propose(lampd, "bare", ask(say())).code, 0)
            for (id, option) in [("empty", "no"), ("bare", "dismissed")] {
                t.expectEqual(lampd.run(["item", "skip", "--item", id, "--reason", "Not this time", "--device", "iphone"]).code, 0, id)
                t.expectEqual([row(lampd, id)?.state.rawValue, row(lampd, id)?.chosen, row(lampd, id)?.reason], ["dismissed", option, "Not this time"])
                t.expectEqual(Q.row(lampd, id)?.state, .cancelled)
                t.expectEqual(AnswerCourier.messages(Q.state(lampd), now: Date(), only: [id]).map { $0.word.message.text }, ["Dismissed: nothing of it is done. Do not propose it again as it is.\nReason: Not this time"])
                t.expect(lampd.run(["item", "skip", "--item", id]).err.contains("already"), "once")
            }
            t.expectEqual(said(lampd, "target"), [])
            let stats = ItemStats.make(RegistroStore(paths: Q.desk(lampd).paths).load().events, filter: .init(project: "shop"))
            t.expectEqual(stats.total.rejected, 2, "\(stats.total)")
        },

        TestCase("a plain button is the same choice: its effects are done, and what came of them is said beside the answer") { t in
            guard let lampd = home(t) else { return }
            t.expectEqual(propose(lampd, "d", ask(say(text: "By a button"))).code, 0)
            t.expectEqual(lampd.run(["item", "answer", "--item", "d", "--option", "yes", "--device", "mac"]).code, 0)
            t.expectEqual(lampd.run(["round"]).code, 0)
            t.expectEqual(said(lampd, "target"), ["By a button"])
            t.expectEqual([row(lampd, "d")?.state.rawValue, Q.row(lampd, "d")?.state.rawValue, row(lampd, "d")?.decidedBy], ["succeeded", "answered", "mac"])
            t.expectEqual(AnswerCourier.messages(Q.state(lampd), now: Date(), only: ["d"]).map { $0.word.message.text.contains("1 of 1 done") }, [true])
            t.expectEqual(lampd.run(["round"]).code, 0)
            t.expectEqual(said(lampd, "target"), ["By a button"], "once")
            t.expectEqual(propose(lampd, "w", ask(say(text: "never"))).code, 0)
            t.expectEqual(lampd.run(["item", "withdraw", "--item", "w"], session: Q.agent).code, 0)
            t.expectEqual(lampd.run(["round"]).code, 0)
            t.expectEqual(row(lampd, "w")?.state, .cancelled, "withdrawn by its agent")
        },

        TestCase("STOP holds a choice: nothing is taken and nothing done until the person resumes") { t in
            guard let lampd = home(t) else { return }
            t.expectEqual(propose(lampd, "d", ask(say())).code, 0)
            t.expectEqual(lampd.run(["stop"]).code, 0)
            t.expect(choose(lampd, "d").err.contains("STOP is on"), "held")
            t.expectEqual(row(lampd, "d")?.state, .open)
            t.expectEqual(lampd.run(["resume"]).code, 0)
            t.expectEqual(choose(lampd, "d").code, 0)
        },

        TestCase("an agent chooses nothing: from inside a conversation it is refused, as every answer of the person's is") { t in
            guard let lampd = home(t) else { return }
            t.expectEqual(propose(lampd, "d", ask(say())).code, 0)
            let out = lampd.run(["item", "respond", "--item", "d", "--response", #"{"optionId":"yes"}"#], session: Q.agent)
            t.expect(out.code == 1 && out.err.contains("is the person's"), out.err)
            t.expectEqual(row(lampd, "d")?.state, .open)
        },

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › loads target staleness in a bounded query for the open-decision list
        TestCase("the list says which of its items moved, before the tap, and no longer when it is answered") { t in
            guard let lampd = home(t) else { return }
            for id in ["a", "b"] { t.expectEqual(propose(lampd, id, ask(say("strict"))).code, 0) }
            let source = RequestRoadsSuite.source(lampd)
            t.expectEqual(["a", "b"].map { RequestRoadsSuite.facts(source, $0)?.changed }, [nil, nil])
            lampd.run(["item", "say", "--item", "target", "--text", "Since", "--device", "iphone"])
            t.expectEqual(["a", "b"].map { RequestRoadsSuite.facts(source, $0)?.changed }, [["target"], ["target"]])
            t.expectEqual(choose(lampd, "a").code, 0)
            t.expectEqual(RequestRoadsSuite.facts(source, "a")?.changed, nil)
        },
    ]

    static let effects: [TestCase] = [

        TestCase("give and unblock: both objects changed by one yes, and said; the second finds the first's change its own") { t in
            guard let lampd = home(t) else { return }
            let spec = TaskSpec(id: "t1", adapter: .claude, folder: "/w/shop", instructions: "x")
            task(lampd, TaskRecord(id: "t1", spec: spec, origin: .auto, team: .init(project: "shop", role: "ceo"), status: .deferred, waitingOn: ["other", "kept"], at: Date()))
            sql(lampd, "UPDATE executions SET item = 'target' WHERE id = 't1'")
            let give = #"{"type":"give","item":"target","staleness":"strict","role":"qa","comment":"Yours now"}"#
            let free = #"{"type":"unblock","item":"target","staleness":"strict","removes":["other"]}"#
            t.expectEqual(propose(lampd, "d", ask(give + "," + free)).code, 0)
            let out = choose(lampd, "d")
            t.expect(out.out.contains("2 of 2 done"), out.out + out.err)
            t.expectEqual(Q.state(lampd)["target"]?.givenTo, "shop/qa")
            t.expectEqual(work(lampd, "target")?.role, "qa")
            t.expectEqual(said(lampd, "target"), ["Yours now"])
            t.expectEqual(TaskLedger(paths: Q.desk(lampd).paths).snapshot().tasks["t1"]?.waitingOn, ["kept"], "what else it waits for stays")
            t.expect(out.out.contains("no conversation of shop/qa is known yet"), "what the gift will meet is said: \(out.out)")
            // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › removes inbound blockers without replacing them with outgoing relations
            t.expectEqual(propose(lampd, "e", ask(#"{"type":"unblock","item":"target","staleness":"lenient","removes":["kept"]}"#)).code, 1, "an item that is not there")
            lampd.run(["item", "new", "--project", "shop", "--kind", "question", "--title", "Kept", "--id", "kept"])
            t.expectEqual(propose(lampd, "e", ask(#"{"type":"unblock","item":"target","staleness":"lenient","removes":["kept"]}"#)).code, 0)
            t.expect(choose(lampd, "e").out.contains("ready, and not started: nothing starts t1 by itself"), "nothing starts by itself")
            t.expectEqual(TaskLedger(paths: Q.desk(lampd).paths).snapshot().tasks["t1"]?.status, .ready)
            t.expectEqual(propose(lampd, "f", ask(#"{"type":"unblock","item":"target","staleness":"lenient","removes":["kept"]}"#)).code, 0)
            t.expect(choose(lampd, "f").out.contains("not done: nothing of target waits for kept"), "nothing to do is said")
        },

        TestCase("a task made: an item, its work and its place under another, given to its role; named by the choice, so that twice is once") { t in
            guard let lampd = home(t) else { return }
            let make = #"{"type":"create_task","item":"target","staleness":"lenient","draft":{"title":"Check {{input.what}}","description":"As agreed","role":"qa","waitsFor":["other"]}}"#
            t.expectEqual(propose(lampd, "d", ask(make, more: #","inputs":[{"id":"what","label":"What","required":true}]"#)).code, 0)
            t.expectEqual(choose(lampd, "d", inputs: #"{"what":"prices"}"#).code, 0)
            let entry = Q.state(lampd)["t-d-0"]
            t.expectEqual([entry?.item.title, entry?.item.detail, entry?.givenTo, entry?.item.owner.role, entry?.item.kind.rawValue], ["Check prices", "As agreed", "shop/qa", "qa", "decided"])
            t.expectEqual([work(lampd, "t-d-0")?.state, work(lampd, "t-d-0")?.role.map { _ in WorkState.todo }], [.blocked, .todo])
            let under = try? Q.store(lampd)?.read { try DecisionDesk.under("target", $0) }
            t.expectEqual(under, ["t-d-0"])
            let inbox = RegistroInboxJSON.payload(ItemReach.inbox(paths: Q.desk(lampd).paths, state: Q.state(lampd), now: Date(), heartbeat: Date()))
            t.expectEqual(inbox.counts?.todo, 2, "the two questions of the fixture: a task for a role is not the person's to do")
        },

        TestCase("a status set: work goes where its table lets it; done is the person's word and closes the item; a run's is not taken from it") { t in
            guard let lampd = home(t) else { return }
            func set(_ id: String, _ status: String, item: String = "target") -> String {
                t.expectEqual(propose(lampd, id, ask(#"{"type":"set_status","item":"\#(item)","staleness":"lenient","status":"\#(status)"}"#)).code, 0, id)
                return choose(lampd, id).out
            }
            t.expect(set("a", "blocked").contains("1 of 1 done"), "blocked")
            t.expect(set("b", "done").contains("1 of 1 done"), "done")
            t.expectEqual(work(lampd, "target")?.state, .done)
            t.expectEqual([Q.state(lampd)["target"]?.closed?.reason.rawValue, Q.state(lampd)["target"]?.closedBy], ["done", "iphone"])
            t.expect(set("c", "cancelled", item: "other").contains("1 of 1 done"), "cancelled")
            t.expectEqual(Q.state(lampd)["other"]?.closed?.reason, .superseded)
            t.expect(set("d", "todo").contains("1 of 1 done"), "again")
            t.expectEqual(work(lampd, "target")?.state, .todo)
            t.expect(set("e", "backlog").contains("does not go back"), "backlog")
            lampd.run(["item", "new", "--project", "shop", "--kind", "question", "--title", "Plain", "--id", "plain"])
            t.expect(set("f", "done", item: "plain").contains("is not work a role has"), "no work")
            RequestTargetSuite.run(lampd, "r", .running)
            sql(lampd, "UPDATE work SET run = 'r#1', state = 'in_progress' WHERE item = 'target'")
            t.expect(set("g", "done").contains("a run has target: stop it first"), "held")
        },

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › bounds cyclic issue traversal for snapshots and cancel-tree execution
        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › rejects strict effects when secondary targets or cancellation scope change
        TestCase("a tree stopped: as it was shown, the deepest first, a ring once; one more under it and nothing is stopped; what runs is said, not touched") { t in
            guard let lampd = home(t) else { return }
            piece(lampd, "child", under: "target")
            piece(lampd, "leaf", under: "child")
            sql(lampd, "INSERT INTO itemLinks VALUES ('target', 'leaf', 'shop', '2026-01-01T00:00:00.000Z')")
            let stop = #"{"type":"stop_tree","item":"target","staleness":"strict","reason":"cleanup"}"#
            t.expectEqual(propose(lampd, "stale", ask(stop, style: "destructive")).code, 0)
            t.expectEqual(ItemSnapshot.read(row(lampd, "stale")?.snapshots ?? .null)["target"]?.under, ["child", "leaf"], "each once")
            piece(lampd, "new", under: "leaf")
            t.expect(choose(lampd, "stale").out.contains("it changed since"), "one more under it")
            t.expectEqual(["target", "child", "leaf", "new"].map { work(lampd, $0)?.state }, [.todo, .todo, .todo, .todo])
            RequestTargetSuite.run(lampd, "r", .running)
            sql(lampd, "UPDATE executions SET item = 'leaf', project = 'shop', role = 'ceo' WHERE id = 'r'")
            let spec = TaskSpec(id: "t1", adapter: .claude, folder: "/w/shop", instructions: "x")
            task(lampd, TaskRecord(id: "t1", spec: spec, origin: .auto, status: .deferred, waitingOn: ["other"], at: Date()))
            sql(lampd, "UPDATE executions SET item = 'child' WHERE id = 't1'")
            t.expectEqual(propose(lampd, "d", ask(stop, style: "destructive")).code, 0)
            let out = choose(lampd, "d")
            t.expect(out.out.contains("1 of 1 done") && out.out.contains("still running, to be stopped by hand: r#1"), out.out + out.err)
            t.expectEqual(["target", "child", "leaf", "new"].map { work(lampd, $0)?.state }, [.cancelled, .cancelled, .cancelled, .cancelled])
            t.expectEqual(["target", "child", "leaf", "new"].map { Q.state(lampd)[$0]?.isOpen }, [false, false, false, false])
            if case .object(let fields)? = runs(lampd, "d").first?.result { t.expectEqual(fields["stopped"], .array(["new", "leaf", "child", "target"].map(Engine.JSON.string))) }
            t.expectEqual(TaskLedger(paths: Q.desk(lampd).paths).snapshot().tasks["t1"]?.status, .failed, "what waited does not start again")
            t.expectEqual(Q.state(lampd)["other"]?.isOpen, true, "and no other")
        },

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › never expands a lenient cancellation beyond the signed descendant scope
        TestCase("a signed row that says lenient stops what was signed and no more; one with no scope stops nothing") { t in
            guard let lampd = home(t) else { return }
            piece(lampd, "child", under: "target")
            let stop = #"{"type":"stop_tree","item":"target","staleness":"strict","reason":"cleanup"}"#
            for id in ["d", "e"] { t.expectEqual(propose(lampd, id, ask(stop, style: "destructive")).code, 0) }
            func sign(_ id: String) {
                try? Q.store(lampd)?.write { tx in
                    guard let row = try tx.get(Engine.Decision.self, id), let request = try tx.get(Engine.Request.self, id) else { return }
                    _ = try tx.query("UPDATE decisions SET signature = ? WHERE item = ?", [.text(try desk(lampd).signing.sign(DecisionDesk.spec(row, request.payload))), .text(id)])
                }
            }
            sql(lampd, #"UPDATE decisions SET snapshots = json_remove(snapshots, '$.target.under') WHERE item = 'e'"#)
            sign("e")
            t.expect(choose(lampd, "e").out.contains("0 of 1 done"), "no scope")
            t.expectEqual(runs(lampd, "e").first?.error, "invalid_signed_cancellation_scope")
            sql(lampd, #"UPDATE requests SET payload = replace(payload, '"strict"', '"lenient"') WHERE item = 'd'"#)
            sign("d")
            piece(lampd, "unseen", under: "target")
            // Read back, our own reader refuses a lenient stop: nothing is done, where theirs stops the signed scope.
            t.expect(choose(lampd, "d").code == 1, "not its own form")
            t.expectEqual(["target", "child", "unseen"].map { work(lampd, $0)?.state }, [.todo, .todo, .todo])
        },

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › resumes claimed effects exactly once after a simulated crash without a client idempotency key
        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › recovers stale running decisions from the effect worker
        TestCase("left half done by a process that is gone: the next look does what is left, once, and not before its grace; a row with no decider or no option is settled, not looped") { t in
            guard let lampd = home(t) else { return }
            let two = say(text: "one") + "," + say(text: "two")
            for id in ["d", "e", "f", "g"] { t.expectEqual(propose(lampd, id, ask(two)).code, 0) }
            func half(_ id: String, chosen: String = "'yes'", by: String = "'iphone'") {
                sql(lampd, "UPDATE requests SET state = 'answered', result = '{\"version\":1,\"outcome\":\"decided\",\"optionId\":\"yes\",\"inputs\":{}}' WHERE item = '\(id)'")
                // As the person's answer writes it, its proof with it: a row written otherwise is not done (D04).
                let at = "2020-01-01T00:00:00.000Z", option = chosen.trimmingCharacters(in: CharacterSet(charactersIn: "'"))
                let proof = by == "NULL" ? "NULL" : row(lampd, id).flatMap { row in
                    try? desk(lampd).signing.sign(DecisionDesk.choice(id, Decision.Choice(option: option, inputs: [:]), device: "iphone", at: EngineRowCodec.date(at) ?? Date(), spec: row.signature), create: false)
                }.map { "'\($0)'" } ?? "NULL"
                sql(lampd, "UPDATE decisions SET state = 'running', chosen = \(chosen), decidedBy = \(by), decidedAt = '\(at)', proof = \(proof), inputs = '{}', updatedAt = '\(at)' WHERE item = '\(id)'")
            }
            half("d")
            try? Q.store(lampd)?.write { tx in try tx.insert(Engine.DecisionEffectRun(item: "d", n: 0, type: "say_on_item", target: "target", status: .executed, at: Date())) }
            half("e")
            half("f", by: "NULL")
            half("g", chosen: "'gone'")
            sql(lampd, "UPDATE decisions SET updatedAt = '\(EngineRowCodec.stamp(Date().addingTimeInterval(-20)))' WHERE item = 'e'")
            let first = try? desk(lampd).recover(now: Date())
            t.expectEqual(first?.finished.sorted(), ["d", "f", "g"])
            t.expectEqual(said(lampd, "target"), ["two"], "the first was done already")
            t.expectEqual(["d", "f", "g"].map { row(lampd, $0)?.state }, [.succeeded, .failed, .failed])
            t.expect(row(lampd, "f")?.reason?.contains("no proof") == true && row(lampd, "g")?.reason?.contains("not one of its own") == true, "why")
            t.expectEqual(try? desk(lampd).recover(now: Date()).finished, [])
            // Theirs: the person's own retry goes on with it at once.
            t.expect(choose(lampd, "e").out.contains("said already"), "the same choice again")
            t.expectEqual(row(lampd, "e")?.state, .succeeded)
            t.expectEqual(said(lampd, "target"), ["two", "one", "two"])
        },
    ]
}
