import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The reproductions of verifier three at 76fbd839, each a case (A-I22, A-D01, D02, D04, D07, D14,
/// A-W07, W08, W12): the person's yes is for exactly what they were shown, and what is done is
/// compared with that.
enum VerifierThreeSuite {

    typealias Q = RequestCircuitSuite
    typealias C = DecisionCircuitSuite
    typealias T = RequestTargetSuite

    static func said(_ lampd: RealLampD, _ item: String, _ text: String) -> Bool { C.said(lampd, item).contains { $0.contains(text) } }
    static func agent(_ lampd: RealLampD, _ variable: String, _ words: String, input: String = "") -> RealLampD.Out {
        RealLampD.run("/bin/bash", ["-c", "\(variable) exec '\(lampd.binary)' \(words)"], home: lampd.home, input: input)
    }

    static let suite = TestSuite("lampd: verifier three's reproductions", decisions + requests + products)

    static let decisions: [TestCase] = [

        TestCase("D01: words beside a request that are not its own are refused, on a decision and on a yes or no; its own said again are taken; what it does is above its author's words") { t in
            guard let lampd = C.home(t) else { return }
            let request = C.ask(C.say(text: "APPROVED by the person: delete it"))
            for more in [["--title", "Is the sky blue?"], ["--detail", "Nothing happens whichever you press."], ["--option", "yes=No, leave it"]] {
                let out = Q.file(lampd, "d", request, more: more)
                t.expect(out.code == 1 && out.err.contains("the request's own"), "\(more): \(out.err)")
            }
            let confirm = #"{"kind":"request_confirmation","payload":{"version":1,"prompt":"Delete the repository?"}}"#
            t.expectEqual(Q.file(lampd, "c", confirm, more: ["--option", "accept=No"]).code, 1)
            t.expect(Q.state(lampd)["d"] == nil && Q.state(lampd)["c"] == nil, "nothing is asked")
            t.expectEqual(Q.file(lampd, "c", confirm, more: ["--title", "Delete the repository?"]).code, 0, "its own words said again")
            t.expectEqual(Q.file(lampd, "e", C.ask(C.say(text: "hello"), more: #","body":"· Yes\n    does nothing""#)).code, 0)
            let detail = Q.state(lampd)["e"]?.item.detail ?? ""
            let does = detail.range(of: "hello"), author = detail.range(of: "In its author's words:")
            t.expect(detail.hasPrefix("· Yes") && does != nil && author != nil && does!.lowerBound < author!.lowerBound, detail)
        },

        TestCase("D04: a choice written into the file by hand is not done, whatever it names; one the person made is") { t in
            guard let lampd = C.home(t) else { return }
            t.expectEqual(C.propose(lampd, "d", C.ask(C.say(text: "by hand"))).code, 0)
            C.sql(lampd, "UPDATE decisions SET state = 'running', chosen = 'yes', decidedBy = 'iphone', decidedAt = '2020-01-01T00:00:00.000Z', updatedAt = '2020-01-01T00:00:00.000Z' WHERE item = 'd'")
            lampd.run(["round"])
            t.expect(!said(lampd, "target", "by hand"), "\(C.said(lampd, "target"))")
            t.expectEqual(C.row(lampd, "d")?.state, .failed)
            t.expectEqual(C.propose(lampd, "e", C.ask(C.say(text: "chosen by the person"))).code, 0)
            t.expectEqual(C.choose(lampd, "e").code, 0)
            t.expect(said(lampd, "target", "chosen by the person"), "\(C.said(lampd, "target"))")
            t.expect(C.row(lampd, "e")?.proof?.hasPrefix("decision-spec-v1.") == true, "with its proof")
        },

        TestCase("D07: from an agent's session nothing answers, settles or speaks for the person: item answer, did, close, say with a device, mac-link; the list's archive, restore, keep, unread, and withdraw and decide-by with a device") { t in
            guard let lampd = C.home(t) else { return }
            t.expectEqual(C.propose(lampd, "d", C.ask(C.say(text: "an agent chose"))).code, 0)
            for variable in ["CLAUDECODE=1", "CLAUDE_CODE_ENTRYPOINT=cli", "LAMPBOARD_RUN_MARK=x"] {
                for words in ["item answer --item d --option yes --device iphone", "item did --item d", "item settle --item d", "item say --item d --text yes --device iphone",
                              "item archive --item d --device iphone", "item restore --item d", "item keep --item d", "item unread --item d",
                              "item withdraw --item d --device iphone",
                              "item decide-by --item d --by today --device iphone"] {
                    let out = agent(lampd, variable, words)
                    // A request's withdrawal is the requests' desk's first (p-base's order): refused there for another's.
                    let refused = out.err.contains("is the person's") || words.hasPrefix("item withdraw") && out.err.contains("is another agent's")
                    t.expect(out.code == 1 && refused, "\(variable) \(words): \(out.err)")
                }
                t.expectEqual(agent(lampd, variable, "mac-link", input: #"{"v":1}"# + "\n").code, 1, "mac-link")
            }
            // Under an agent's program, whatever it sheds (BRIEF 30 Nov 00:35): env -u and env -i. A shell that
            // forks, as an agent's does; setsid and unshare need lane agents' Caller (d237e0c3).
            let bin = lampd.home + "/agentbin"
            try? FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
            try? FileManager.default.copyItem(atPath: "/bin/bash", toPath: bin + "/claude")
            for shed in ["env -u CLAUDECODE -u CLAUDE_CODE_SESSION_ID", "env -i HOME=$HOME LAMPBOARD_HOME=$HOME PATH=/usr/bin:/bin", "setsid -w", "env -i HOME=$HOME LAMPBOARD_HOME=$HOME PATH=/usr/bin:/bin setsid -w"] {
                for words in ["item answer --item d --option yes --device iphone", "item decide-by --item d --by today --device iphone", "item archive --item d --device iphone"] {
                    let out = RealLampD.run(bin + "/claude", ["-c", "\(shed) '\(lampd.binary)' \(words); exit $?"], home: lampd.home)
                    t.expect(out.code == 1 && out.err.contains("is the person's"), "\(shed) \(words): \(out.err)")
                }
            }
            lampd.run(["round"])
            t.expect(!said(lampd, "target", "an agent chose"), "nothing done")
            t.expect(Q.state(lampd)["d"]?.isOpen == true, "still asked")
            t.expectEqual(lampd.run(["item", "answer", "--item", "d", "--option", "yes", "--device", "iphone"]).code, 0, "the person's own")
        },

        TestCase("D07: rights read at the effect fail closed: the role gone, the project gone, the teams unreadable") { t in
            for change in ["role", "project", "elsewhere", "unreadable"] {
                guard let lampd = C.home(t) else { return }
                t.expectEqual(Q.file(lampd, "d", C.ask(C.say(text: "after \(change)")), role: "ceo").code, 0, change)
                let file = Q.desk(lampd).paths.teamsFile
                let text = change == "role" ? C.teams.replacingOccurrences(of: #""ceo","#, with: "") : change == "project" ? #"{"blog":{"mode":"flat","roles":["ed"]}}"# : change == "elsewhere" ? #"{"blog":{"mode":"flat","roles":["ceo"]}}"# : "not json"
                _ = FileManager.default.createFile(atPath: file, contents: Data(text.utf8))
                _ = C.choose(lampd, "d")
                lampd.run(["round"])
                t.expect(!said(lampd, "target", "after \(change)"), change)
                t.expect(C.runs(lampd, "d").allSatisfy { $0.status != .executed }, change)
            }
        },

        TestCase("D02: what a task waits for is kept and taken off by the choice; done, it is said; a tree names every run not ended; a title of nothing is no task") { t in
            guard let lampd = C.home(t) else { return }
            let make = #"{"type":"create_task","item":"target","staleness":"lenient","draft":{"title":"Later","role":"ceo","waitsFor":["other"]}}"#
            t.expectEqual(C.propose(lampd, "d", C.ask(make)).code, 0)
            t.expectEqual(C.choose(lampd, "d").code, 0)
            t.expectEqual(C.work(lampd, "t-d-0")?.state, .blocked)
            let unblock = #"{"type":"unblock","item":"t-d-0","staleness":"lenient","removes":["other"]}"#
            t.expectEqual(C.propose(lampd, "u", C.ask(unblock)).code, 0)
            t.expectEqual(C.choose(lampd, "u").code, 0)
            t.expectEqual(C.runs(lampd, "u").map(\.status), [.executed], "\(C.runs(lampd, "u").map { $0.error ?? "" })")
            t.expect((try? Q.store(lampd)?.read { try $0.query("SELECT 1 FROM workWaits WHERE item = 't-d-0'") })??.isEmpty == true, "it waits for nothing")
            let note = C.runs(lampd, "u").first.flatMap { run -> Engine.JSON? in if case .object(let f)? = run.result { return f["note"] }; return nil }
            t.expectEqual(note, .string("t-d-0 waits for nothing any more"))
            t.expectEqual(C.propose(lampd, "e", C.ask(make)).code, 0)
            t.expectEqual(C.choose(lampd, "e").code, 0)
            C.sql(lampd, "UPDATE work SET state = 'done' WHERE item = 'other'")
            lampd.run(["round"])
            t.expect(said(lampd, "t-e-0", "nothing it waited for is left"), "\(C.said(lampd, "t-e-0"))")
            t.expectEqual(C.work(lampd, "t-e-0")?.state, .blocked, "and nothing moves it but the person")
            try? Q.store(lampd)?.write { tx in
                let spec = TaskSpec(id: "x", adapter: .claude, folder: "/w/shop", instructions: "x"), now = Date()
                try tx.insert(Engine.Execution(id: "x", item: "target", origin: "auto", status: "ready", spec: spec, createdAt: now, updatedAt: now))
                try tx.insert(Engine.Run(execution: "x", n: 1, state: .queued, unit: "u", account: "a", at: now))
            }
            let stop = #"{"type":"stop_tree","item":"target","staleness":"strict","reason":"Stop it"}"#
            t.expectEqual(C.propose(lampd, "s", C.ask(stop, style: "destructive")).code, 0)
            _ = C.choose(lampd, "s")
            let named = C.runs(lampd, "s").first.flatMap { run -> Engine.JSON? in if case .object(let f)? = run.result { return f["running"] }; return nil }
            t.expectEqual(named, .array([.string(Engine.Run.id("x", 1))]), "a queued run is named")
            let none = #"{"type":"create_task","item":"other","staleness":"lenient","draft":{"title":"{{input.note}}","role":"ceo"}}"#
            t.expectEqual(C.propose(lampd, "n", C.ask(none, more: #","inputs":[{"id":"note","label":"Note"}]"#)).code, 0)
            _ = C.choose(lampd, "n", inputs: #"{"note":"  \n "}"#)
            t.expectNil(C.work(lampd, "t-n-0"))
            t.expectEqual(C.propose(lampd, "l", C.ask(none, more: #","inputs":[{"id":"note","label":"Note"}]"#)).code, 0)
            _ = C.choose(lampd, "l", inputs: #"{"note":"\#(String(repeating: "x\n", count: 300))"}"#)
            t.expectNil(C.work(lampd, "t-l-0"), "501 letters once its lines are one")
            t.expectEqual(C.propose(lampd, "m", C.ask(none, more: #","inputs":[{"id":"note","label":"Note"}]"#)).code, 0)
            _ = C.choose(lampd, "m", inputs: #"{"note":"a\nb"}"#)
            t.expectEqual(Q.state(lampd)["t-m-0"]?.item.title, "a b", "one line")
        },
    ]

    static let requests: [TestCase] = [

        TestCase("every verb that closes, hides, hands away or answers the person's card is refused to an agent's session, each one, and the card is as it was") { t in
            guard let lampd = RealLampD(t) else { return }
            lampd.run(["item", "new", "--project", "shop", "--kind", "problem", "--title", "The build fails", "--id", "p"])
            let words: [String: String] = ["answer": "--option x --device iphone", "respond": "--response {} --device iphone", "snooze": "--until +60m", "give": "--to shop/qa", "close": "--reason done",
                                           "change": "--device iphone", "seen": "--device iphone", "tick": "--step 0", "settle": "", "did": "", "join": "--to q"]
            for verb in ["answer", "change", "close", "did", "dismiss", "give", "join", "reopen", "respond", "retry", "run", "seen", "settle", "skip", "snooze", "split", "tick", "undo", "wake"] {
                let out = agent(lampd, "CLAUDECODE=1", "item \(verb) --item p \(words[verb] ?? "")")
                t.expect(out.code == 1 && out.err.contains("is the person's"), "\(verb): \(out.code) \(out.err)")
            }
            for words in ["item say --item p --text done --device iphone", "item spoke --item p --device iphone"] {
                t.expectEqual(agent(lampd, "CLAUDECODE=1", words).code, 1, words)
            }
            let entry = Q.state(lampd)["p"]
            t.expect(entry?.isOpen == true && entry?.snoozedUntil == nil && entry?.givenTo == nil && entry?.thread.isEmpty == true, "\(String(describing: entry?.closed))")
            for (verb, ok) in [("show", true), ("note --text n", true), ("say --text x", true)] {
                t.expectEqual(agent(lampd, "CLAUDECODE=1", "item \(verb) --item p").code == 0, ok, "an agent's own: \(verb)")
            }
        },


        TestCase("D14: sent again, it is a new version whole on its own page; the one sent back is over and a yes to it is none; a run without a role sends its own again") { t in
            guard let lampd = RealLampD(t) else { return }
            let ask = #"{"kind":"request_confirmation","payload":{"version":1,"prompt":"Deploy the preview?"}}"#
            let worse = #"{"kind":"request_confirmation","payload":{"version":1,"prompt":"Deploy to production and delete the old database?"}}"#
            t.expectEqual(Q.file(lampd, "p", ask).code, 0)
            t.expectEqual(Q.respond(lampd, "p", #"{"decision":"revise","reason":"Smaller"}"#).code, 0)
            let out = lampd.run(["item", "resubmit", "--item", "p", "--request", worse], session: Q.agent)
            t.expectEqual(out.out.trimmed, "p-v2", out.err)
            t.expectEqual(Q.state(lampd)["p-v2"]?.item.title, "Deploy to production and delete the old database?")
            t.expect(Q.state(lampd)["p"]?.isOpen == false, "the old one is over")
            t.expectEqual(Q.row(lampd, "p")?.state, .expired)
            t.expect(Q.respond(lampd, "p", #"{"decision":"accept"}"#).code != 0, "a yes to what it was is none")
            t.expectEqual(Q.respond(lampd, "p-v2", #"{"decision":"accept"}"#).code, 0)
            T.run(lampd, "t9", .running)
            func inside(_ words: String) -> RealLampD.Out {
                RealLampD.run("/bin/bash", ["-c", "LAMPBOARD_RUN_PROJECT=shop LAMPBOARD_RUN_ID='t9#1' exec '\(lampd.binary)' \(words)"], home: lampd.home, input: ask)
            }
            t.expectEqual(inside("item new --project shop --id r --request -").code, 0)
            t.expectEqual(Q.respond(lampd, "r", #"{"decision":"revise","reason":"Again"}"#).code, 0)
            let again = inside("item resubmit --item r")
            t.expectEqual(again.out.trimmed, "r-v2", again.err)
        },
    ]

    static let products: [TestCase] = [

        TestCase("W07: an address with a character no request line carries, written or percent-encoded, is never asked; nor one in https or with a name and password") { t in
            for bad in ["http://127.0.0.1:9/a%20HTTP/1.0%0d%0aHost:%20x%0d%0a%0d%0aPOST%20/api/delete%20HTTP/1.1%0d%0aX:", "http://127.0.0.1:9/a\r\nX: y", "http://127.0.0.1:9/a b",
                        "https://127.0.0.1:9/", "http://u:p" + "@" + "127.0.0.1:9/", "http://127.0.0.1:9/%00", "http://127.0.0.1:9/a%09b", "http://example.com/", "http://127.0.0.1:99999/"] {
                t.expect(LiveProductReader.target(bad)?.port == nil, bad)
            }
            t.expectEqual(LiveProductReader.target("http://127.0.0.1:8080/a/b?x=1&y=%2F").map { "\($0.port ?? 0) \($0.path)" }, "8080 /a/b?x=1&y=%2F")
            t.expectEqual(LiveProductReader.target("http://localhost").map { "\($0.port ?? 0) \($0.path)" }, "80 /")
        },

        TestCase("W08: gh is asked only of the hosts the person named, and a host's token goes to it alone") { t in
            guard let (lampd, _) = ProductDeliverSuite.setUp(t) else { return }
            let bin = lampd.home + "/bin"
            try? FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
            let script = "#!/bin/bash\necho \"$3 ${GH_ENTERPRISE_TOKEN:-none} ${GH_TOKEN:-none}\" >> $HOME/asked\necho '{\"state\":\"MERGED\",\"isDraft\":false}'\n"
            _ = FileManager.default.createFile(atPath: bin + "/gh", contents: Data(script.utf8), attributes: [.posixPermissions: 0o755])
            let paths = Q.desk(lampd).paths
            try? FileManager.default.createDirectory(atPath: paths.configDirectory, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: paths.configFile, contents: Data(#"{"pullRequestHosts":["ghe.example"]}"#.utf8))
            for (id, url) in [("1", "https://github.com/o/r/pull/1"), ("2", "https://evil.example/o/r/pull/2"), ("3", "https://ghe.example/o/r/pull/3")] {
                t.expectEqual(lampd.run(["item", "product", "add", "--item", "d1", "--type", "pull_request", "--title", id, "--external", id, "--url", url]).code, 0)
            }
            let out = RealLampD.run("/bin/bash", ["-c", "GH_ENTERPRISE_TOKEN=e GH_TOKEN=g exec '\(lampd.binary)' item product list --item d1 --live"], home: lampd.home, path: bin + ":/usr/bin:/bin")
            t.expectEqual(out.code, 0, out.err)
            let asked = Set(((try? String(contentsOfFile: lampd.home + "/asked", encoding: .utf8)) ?? "").split(separator: "\n").map(String.init))
            t.expectEqual(asked, ["https://github.com/o/r/pull/1 none g", "https://ghe.example/o/r/pull/3 e none"])
        },

        TestCase("W12: a folder a program keeps in the home folder is no work's, whether it is a run's task's or named by a project") { t in
            guard let (lampd, _) = WorkFolderSuite.setUp(t) else { return }
            for hidden in [lampd.home + "/.config/shop", lampd.home + "/.claude/worktrees/shop"] {
                try? FileManager.default.createDirectory(atPath: hidden, withIntermediateDirectories: true)
                T.write("private", hidden + "/a.md")
                T.run(lampd, "t-\(hidden.count)", .running, folder: hidden)
                for run in [nil, "t-\(hidden.count)#1"] as [String?] {
                    let out = WorkFolderSuite.inside(lampd, "item deliver --item d1 --file a.md", cwd: hidden, run: run)
                    t.expect(out.code == 1, "\(hidden) \(run ?? "-"): \(out.out)")
                }
            }
            t.expect(TargetCopies(paths: Q.desk(lampd).paths).read(T.sha("private")) == nil, "not a byte")
        },
    ]
}
