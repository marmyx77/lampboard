import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// The item page's buttons on the machine that keeps the item: a gift reaches
/// the agent's conversation, once; «I did it» asks the item's own check; what
/// cannot be done says why, and nothing is lost meanwhile.
enum ItemDeskSuite {

    typealias A = AnswerCourierSuite
    static let t0 = A.t0

    static func new(_ home: A.Home, _ words: [String], at: Date = t0) -> String? {
        guard case .wrote(let events, let id) = RegistroCommand.voce(["new"] + words, now: at) else { return nil }
        try? home.store.append(events)
        return id
    }

    static func refused(_ outcome: RegistroCommand.Outcome) -> String {
        if case .failed(let why) = outcome { return why }
        return ""
    }

    static func teams(_ home: A.Home, session: String? = A.session, folder: String = "/work/shop") {
        try? LampDPaths.makeDirectory(home.paths.configDirectory)
        let team = TeamsConfig(projects: ["shop": .init(mode: .org, director: "director", directorSession: session, folder: folder,
                                                        roles: ["director", "builder"])])
        try? team.encoded().write(to: URL(fileURLWithPath: home.paths.teamsFile))
    }

    static func config(_ home: A.Home, _ json: String) {
        try? LampDPaths.makeDirectory(home.paths.configDirectory)
        _ = FileManager.default.createFile(atPath: home.paths.configFile, contents: Data(json.utf8))
    }

    static func press(_ home: A.Home, _ action: RegistroAction, at: Date, desk: ItemDesk? = nil) -> String? {
        let desk = desk ?? ItemDesk(paths: home.paths)
        if let why = desk.refusal(action, device: "phone", now: at) { return why }
        _ = try? desk.write(action, device: "phone", now: at)
        desk.follow(action, device: "phone", now: at)
        return nil
    }

    static let suite = TestSuite("lampd: the item's page", [

        TestCase("Give to…: the item reaches the agent's conversation once, then leaves the list as given") { t in
            let h = A.home()
            guard let box = A.FakeBox(path: h.socket) else { return t.fail("no fake box") }
            defer { box.stop() }
            A.startSession(h)
            teams(h)
            guard let id = new(h, ["--kind", "question", "--project", "shop", "--title", "Which\nhost?", "--detail", "Two are free.",
                                   "--step", "make host", "--link", "https://example.com/hosts"]) else { return t.fail("not written") }
            let inbox = ItemReach.inbox(paths: h.paths, state: h.store.state(), now: t0 + 1, heartbeat: t0)
            t.expectEqual(inbox.rows.first?.facts?.give, [GiveTarget(id: "shop/director", name: "director", live: true)])
            t.expectNil(press(h, RegistroAction(item: id, verb: .give, text: "Please take this one.", to: "shop/director"), at: t0 + 60))
            let got = box.settle(1)
            t.expectEqual(got.count, 1)
            guard let wire = got.first.flatMap(A.content) else { return t.fail("not the box's two lines") }
            let text = A.text(wire.user)
            for part in ["given to you: \(id) «Which host?» [shop]", "Two are free.", "make host", "https://example.com/hosts", "They say: Please take this one.", "Decide it under the project's rules"] {
                t.expect(text.contains(part), "\(part) in \(text)")
            }
            let entry = h.store.state()[id]
            t.expectEqual(entry?.closed?.reason, .given)
            t.expectEqual(entry?.thread.map(\.message.text), ["Please take this one."])
            t.expectNil(RegistroCommand.action(["give", "--item", id, "--to", "x", "--text", "Forged", "--device", "mac"], inSession: true)?.action.text, "a conversation says nothing in the person's name")
            t.expectEqual(RegistroCommand.action(["give", "--item", id, "--to", "x", "--text", "Mine", "--device", "phone"])?.action.text, "Mine")
            for minute in 2...4 { _ = AnswerCourier(paths: h.paths).run(now: t0 + Double(60 * minute)) }
            _ = try? RegistroRound(paths: h.paths).run(now: t0 + 600)
            t.expectEqual(box.settle(2).count, 1, "not sent again")
        },

        TestCase("Give to… an agent that is not running: the item stays, says so, and goes when the agent runs") { t in
            let h = A.home()
            guard let box = A.FakeBox(path: h.socket) else { return t.fail("no fake box") }
            defer { box.stop() }
            teams(h)
            guard let id = new(h, ["--kind", "only_you", "--project", "shop", "--title", "Sign"]) else { return t.fail("not written") }
            t.expectNil(press(h, RegistroAction(item: id, verb: .give, to: "shop/director"), at: t0 + 60))
            t.expectEqual(h.store.state()[id]?.isOpen, true, "it stays until it is there")
            let row = ItemReach.inbox(paths: h.paths, state: h.store.state(), now: t0 + 61, heartbeat: t0).rows.first
            t.expectEqual(row?.facts?.givenNote, "waiting for its session to run")
            A.startSession(h)
            _ = try? RegistroRound(paths: h.paths).run(now: t0 + 120)
            t.expectEqual(box.settle(1).count, 1)
            t.expectEqual(h.store.state()[id]?.closed?.reason, .given)
        },

        TestCase("Give to… someone nobody can reach is refused with the reason, and the item stays") { t in
            let h = A.home()
            guard let id = new(h, ["--kind", "question", "--project", "shop", "--title", "Which?"]) else { return t.fail("not written") }
            let why = press(h, RegistroAction(item: id, verb: .give, to: "shop/builder"), at: t0 + 1)
            t.expectEqual(why, "no conversation of builder is known on this machine")
            t.expectNil(h.store.state()[id]?.givenTo)
            t.expectEqual(press(h, RegistroAction(item: "nope", verb: .give, to: "shop/builder"), at: t0 + 1), "no such item: nope")
        },

        TestCase("A gift claimed and cut short is not sent again; a refusing box is tried five times") { t in
            let h = A.home()
            guard let box = A.FakeBox(path: h.socket) else { return t.fail("no fake box") }
            A.startSession(h)
            teams(h)
            guard let id = new(h, ["--kind", "question", "--project", "shop", "--title", "A?"]),
                  let other = new(h, ["--kind", "question", "--project", "shop", "--title", "B?"]) else { return t.fail("not written") }
            try? h.store.append([RegistroEvent(at: t0, .given(item: id, to: "shop/director")),
                                 RegistroEvent(at: t0, .handed(item: id, session: A.session, outcome: .sending, detail: nil))])
            t.expectEqual(AnswerCourier(paths: h.paths).run(now: t0 + 60).count, 0)
            t.expectEqual(box.settle(1).count, 0)
            t.expectEqual(h.store.state()[id]?.isOpen, true, "still there to look at")
            box.stop()
            try? h.store.append(RegistroEvent(at: t0, .given(item: other, to: "shop/director")))
            for round in 1...7 { _ = AnswerCourier(paths: h.paths).run(now: t0 + Double(120 * round)) }
            t.expectEqual(h.store.state()[other]?.gift.failures, AnswerCourier.maxFailures)
            t.expectEqual(h.store.state()[other]?.isOpen, true)
            t.expect(h.store.state()[other]?.gift.note?.hasSuffix("give it to another agent.") == true, h.store.state()[other]?.gift.note ?? "")
        },

        TestCase("A problem is given to its agent once, and stays until its check passes") { t in
            let h = A.home()
            guard let box = A.FakeBox(path: h.socket) else { return t.fail("no fake box") }
            defer { box.stop() }
            A.startSession(h)
            teams(h)
            guard let id = new(h, ["--kind", "problem", "--project", "shop", "--title", "Feed down", "--identity", "feed", "--every", "300"]) else { return t.fail("not written") }
            t.expectNil(press(h, RegistroAction(item: id, verb: .give, to: "shop/director"), at: t0 + 60))
            for minute in 2...4 { _ = AnswerCourier(paths: h.paths).run(now: t0 + Double(60 * minute)) }
            let got = box.settle(2)
            t.expectEqual(got.count, 1, "given to its agent once")
            t.expect(got.first.flatMap(A.content).map { A.text($0.user).contains("when its check passes") } == true, "not on its word")
            t.expectEqual(h.store.state()[id]?.isOpen, true)
        },

        TestCase("The agents offered are the project's: a worktree's conversation is its repository's, another project's is not") { t in
            let h = A.home()
            guard let box = A.FakeBox(path: h.socket) else { return t.fail("no fake box") }
            defer { box.stop() }
            let start = SessionBoxes.startTime(pid: Int(getpid())) ?? ""
            func running(_ cwd: String) -> [GiveTarget] {
                let file = #"{"pid":\#(getpid()),"sessionId":"\#(A.session)","cwd":"\#(cwd)","name":"checkout","procStart":"\#(start)","peerProtocol":1,"messagingSocketPath":"\#(h.socket)"}"#
                _ = FileManager.default.createFile(atPath: h.sessions + "/\(getpid()).json", contents: Data(file.utf8), attributes: [.posixPermissions: 0o600])
                return ItemReach(paths: h.paths, state: h.store.state()).targets(project: "shop")
            }
            let mine = [GiveTarget(id: "shop#\(A.session)", name: "checkout", live: true)]
            t.expectEqual(running("/work/shop"), mine)
            t.expectEqual(running("/work/shop/.claude/worktrees/w-1"), mine)
            t.expectEqual(running("/work/blog"), [])
        },

        TestCase("A project with no team: its card names its folder, and goes to the conversation started there, as Give to offers it") { t in
            let h = A.home()
            guard let box = A.FakeBox(path: h.socket) else { return t.fail("no fake box") }
            defer { box.stop() }
            let folder = h.root + "/work/blog"
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            guard let id = new(h, ["--kind", "question", "--project", "blog", "--title", "Feed down?"]) else { return t.fail("not written") }
            func route() -> ItemRoute? {
                let state = h.store.state()
                return state[id].map { ItemReach(paths: h.paths, state: state).route($0) }
            }
            t.expectEqual(route()?.kind, ItemRoute.State.none)
            t.expectNil(route()?.folder, "nowhere known yet")
            _ = try? ProjectsStore(paths: h.paths).attach(folder)
            t.expectEqual(route()?.kind, ItemRoute.State.none)
            t.expectEqual(route()?.folder, folder, "«Start one» starts in the project's own folder, not the last one used")
            // What the person writes now is kept on their device, not on the machine.
            let start = SessionBoxes.startTime(pid: Int(getpid())) ?? ""
            func running(_ cwd: String) {
                let file = #"{"pid":\#(getpid()),"sessionId":"\#(A.session)","cwd":"\#(cwd)","name":"blog-1","procStart":"\#(start)","peerProtocol":1,"messagingSocketPath":"\#(h.socket)"}"#
                _ = FileManager.default.createFile(atPath: h.sessions + "/\(getpid()).json", contents: Data(file.utf8), attributes: [.posixPermissions: 0o600])
                let key = #"{"peerToken":"\#(A.token)","procStart":"\#(start)"}"#
                _ = FileManager.default.createFile(atPath: h.sessions + "/\(getpid()).0a1b2c.key", contents: Data(key.utf8), attributes: [.posixPermissions: 0o600])
            }
            running("/work/elsewhere")
            t.expectEqual(route()?.kind, ItemRoute.State.none, "another project's conversation is not this one's")
            running(folder)
            let reach = ItemReach(paths: h.paths, state: h.store.state())
            t.expectEqual(reach.targets(project: "blog").map(\.id), ["blog#\(A.session)"], "Give to offers it")
            t.expectEqual(route()?.kind, .live, "and the card's words go there too")
            t.expectEqual(route()?.session, A.session)
            t.expectEqual(route()?.sentence, "Goes into blog-1, running now.")
            // The words kept while it started, sent once it is up: delivered there.
            t.expectNil(press(h, RegistroAction(item: id, verb: .say, text: "Restart the feed"), at: t0 + 60))
            _ = AnswerCourier(paths: h.paths).run(now: t0 + 120)
            let got = box.settle(1).compactMap(A.content).map { A.text($0.user) }
            t.expectEqual(got.count, 1, "\(got)")
            t.expect(got.first?.contains("Restart the feed") == true, "\(got)")
            let row = ItemReach.inbox(paths: h.paths, state: h.store.state(), now: t0 + 130, heartbeat: t0).rows.first { $0.id == id }
            t.expect(row?.facts?.thread?.last.map { $0.stage == ItemTrip.Stage.delivered.rawValue || $0.stage == ItemTrip.Stage.picked.rawValue } == true,
                     "\(String(describing: row?.facts?.thread?.last))")
        },

        TestCase("A project taken away: its card says its folder is gone, and names no folder to start in") { t in
            let h = A.home()
            let folder = h.root + "/work/libri"
            try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            guard let id = new(h, ["--kind", "question", "--project", "libri", "--title", "First task"]) else { return t.fail("not written") }
            _ = try? ProjectsStore(paths: h.paths).attach(folder)
            func route() -> ItemRoute? {
                let state = h.store.state()
                return state[id].map { ItemReach(paths: h.paths, state: state).route($0) }
            }
            t.expectEqual(route()?.folder, folder, "there: «Start one» starts in it")
            t.expectNil(route()?.gone)
            // The folder goes (moved to the Trash), the list may still name it.
            try? FileManager.default.removeItem(atPath: folder)
            t.expectEqual(route()?.kind, ItemRoute.State.none)
            t.expectEqual(route()?.gone, true)
            t.expectNil(route()?.folder, "no start into a folder that is not there")
            t.expectEqual(route()?.why, "its folder \(folder) is no longer there")
            // Detached as well: no folder is known any more, so nothing is said gone.
            _ = try? ProjectsStore(paths: h.paths).detach(folder)
            t.expectEqual(route()?.gone, nil, "nowhere known: nothing said gone")
        },

        TestCase("A project with a team keeps its director's route, and its folder is the team's") { t in
            let h = A.home()
            ItemDeskSuite.teams(h, session: nil)
            guard let id = new(h, ["--kind", "question", "--project", "shop", "--title", "Feed down?"]) else { return t.fail("not written") }
            A.startSession(h)
            let state = h.store.state()
            let route = state[id].map { ItemReach(paths: h.paths, state: state).route($0) }
            t.expectEqual(route?.name, "director", "the team's director, not any conversation running there")
        },

        TestCase("The owner's conversation: running, or at rest with the folder it started in") { t in
            let h = A.home()
            guard let id = new(h, ["--kind", "question", "--project", "shop", "--title", "Q?", "--session", A.session]) else { return t.fail("not written") }
            func session() -> ItemFacts.Session? {
                ItemReach.inbox(paths: h.paths, state: h.store.state(), now: t0 + 1, heartbeat: t0).rows.first { $0.id == id }?.facts?.session
            }
            t.expectEqual(session(), ItemFacts.Session(id: A.session, live: false))
            let dir = h.paths.claudeDirectory + "/projects/-work-shop"
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: "\(dir)/\(A.session).jsonl", contents: Data((#"{"type":"summary"}"# + "\n" + #"{"type":"user","cwd":"/work/shop"}"# + "\n").utf8))
            t.expectEqual(session()?.folder, "/work/shop")
        },

        // MARK: «I did it»

        TestCase("I did it runs the item's own check, now: not yet, then done; a check it may not run says so") { t in
            let h = A.home()
            let flag = h.root + "/signed-in"
            guard let id = new(h, ["--kind", "only_you", "--project", "shop", "--title", "Sign in", "--check", "test -f \(flag)"]) else { return t.fail("not written") }
            let press = { (at: TimeInterval) in Self.press(h, RegistroAction(item: id, verb: .did), at: t0 + at) }
            t.expectNil(press(1))
            t.expectEqual(h.store.state()[id]?.notYet, true)
            t.expectEqual(h.store.state()[id].map { RegistroCommand.said(.did, $0) }, "\(id): not yet, says its check")
            _ = FileManager.default.createFile(atPath: flag, contents: Data())
            t.expectNil(press(2))
            t.expectEqual(h.store.state()[id]?.closed?.reason, .verified)
            t.expectEqual(press(3), "\(id) is closed already")
            t.expectNil(ItemDesk.look("no-such-tool-here --version"), "could not run is not «not yet»")
            t.expectNil(ItemDesk.look("rm -rf /tmp/example-nothing"), "a command that destroys is never run as a check")
            for bad in ["sudo true", "rm -rf x"] {
                t.expect(refused(RegistroCommand.voce(["new", "--kind", "only_you", "--project", "p", "--title", "t", "--check", bad], now: t0)).hasPrefix("--check: "), bad)
            }
            t.expect(!refused(RegistroCommand.voce(["new", "--kind", "only_you", "--project", "p", "--title", "t", "--link", "file:///x"], now: t0)).isEmpty, "a link")
        },

        TestCase("I did it with no check closes on the person's word; a problem with a probe waits for it") { t in
            let h = A.home()
            guard let sign = new(h, ["--kind", "only_you", "--project", "shop", "--title", "Sign"]),
                  let feed = new(h, ["--kind", "problem", "--project", "shop", "--title", "Feed down", "--identity", "feed", "--every", "300",
                                     "--step", "open the dashboard", "--gesture"]) else { return t.fail("not written") }
            t.expectNil(press(h, RegistroAction(item: sign, verb: .did), at: t0 + 1))
            t.expectEqual(h.store.state()[sign]?.closed?.reason, .done)
            t.expectNil(press(h, RegistroAction(item: sign, verb: .undo), at: t0 + 2), "their word, taken back")
            t.expectEqual(h.store.state()[sign]?.isOpen, true)
            t.expectEqual(press(h, RegistroAction(item: sign, verb: .undo), at: t0 + 3), "nothing to undo in \(sign)")
            t.expectNil(press(h, RegistroAction(item: feed, verb: .did), at: t0 + 1))
            t.expectEqual(h.store.state()[feed]?.isOpen, true)
            t.expectEqual(h.store.state()[feed]?.checkAskedAt, t0 + 1)
        },

        TestCase("A step added later reaches an item already open: the same identity told again") { t in
            let h = A.home()
            let words = ["--kind", "problem", "--project", "shop", "--title", "Login gone", "--identity", "login"]
            guard let id = new(h, words), new(h, words + ["--step", "studio login", "--why", "The login is yours."], at: t0 + 60) != nil else { return t.fail("not written") }
            let entry = h.store.state()[id]
            t.expectEqual(entry?.count, 2)
            t.expectEqual(entry?.item.step, "studio login")
            t.expectEqual(entry?.item.asksAHand, true)
        },

        // MARK: Undo, run, split

        TestCase("Undo goes to the agent that decided, once") { t in
            let h = A.home()
            guard let box = A.FakeBox(path: h.socket) else { return t.fail("no fake box") }
            defer { box.stop() }
            A.startSession(h)
            guard let id = new(h, ["--kind", "decided", "--project", "shop", "--title", "Closed the beta", "--session", A.session]) else { return t.fail("not written") }
            t.expectNil(press(h, RegistroAction(item: id, verb: .undo), at: t0 + 1))
            let got = box.settle(1)
            t.expect(got.first.flatMap(A.content).map { A.text($0.user).hasPrefix("Undo from the person on \(id) «Closed the beta».") } == true, "what it reads")
            t.expectEqual(press(h, RegistroAction(item: id, verb: .undo), at: t0 + 2), "nothing to undo in \(id)")
            _ = AnswerCourier(paths: h.paths).run(now: t0 + 120)
            t.expectEqual(box.settle(2).count, 1)
        },

        TestCase("Run it now runs the frozen act once, only after «to check», never under STOP; Split writes the rest as its own item") { t in
            let h = A.home()
            let act = #"{"parts":[{"type":"setting","summary":"Keep the cap"}],"preconditions":[]}"#
            guard let id = new(h, ["--kind", "question", "--project", "shop", "--title", "Keep?", "--act", act]) else { return t.fail("not written") }
            let runs = Counter()
            let desk = ItemDesk(paths: h.paths, act: { _ in runs.add(); return .ran })
            let press = RegistroAction(item: id, verb: .run)
            t.expect(desk.refusal(press, device: "phone", now: t0 + 1)?.contains("no act the person may run") == true, "not before its deadline")
            try? h.store.append(RegistroEvent(at: t0 + 2, .deadline(item: id, outcome: .toCheck)))
            try? RegistroSwitches(paths: h.paths).setStopped(true)
            t.expect(desk.refusal(press, device: "phone", now: t0 + 3)?.hasPrefix("STOP is on") == true, "STOP")
            try? RegistroSwitches(paths: h.paths).setStopped(false)
            desk.follow(press, device: "mac", now: t0 + 4)
            desk.follow(press, device: "mac", now: t0 + 5)
            t.expectEqual(runs.count, 1)
            t.expectEqual(h.store.state()[id]?.closed?.reason, .done)

            let bundle = #"{"parts":[{"type":"setting","summary":"keep the cap"},{"type":"delete","summary":"remove the worktree"}],"preconditions":[]}"#
            guard let mixed = new(h, ["--kind", "question", "--project", "shop", "--title", "Tidy?", "--act", bundle]) else { return t.fail("not written") }
            t.expectNil(Self.press(h, RegistroAction(item: mixed, verb: .split), at: t0 + 6))
            let rest = h.store.state()[mixed + "-rest"]
            t.expectEqual(rest?.item.title, "Remove the worktree?")
            t.expectEqual(rest?.item.options.map(\.onlyYou), [false, true])
            t.expectNil(rest?.item.recommended)
            t.expectEqual(Self.press(h, RegistroAction(item: mixed, verb: .split), at: t0 + 7), "\(mixed) has no mixed act to split")
        },

        // MARK: The ways in

        TestCase("The Mac's link and the phone's v1 do what the command does, and a refusal is said back") { t in
            let h = A.home()
            guard let id = new(h, ["--kind", "only_you", "--project", "shop", "--title", "Sign"]) else { return t.fail("not written") }
            let said = Lines()
            let link = MacLinkClient(paths: h.paths, write: { said.add($0); return true })
            link.follow = { $0() }
            func send(_ action: RegistroAction) { link.take(MacNodeLink.encode(MacToNode(item: action, at: t0 + 1)) ?? "") }
            send(RegistroAction(item: id, verb: .give, to: "shop/builder"))
            t.expectEqual(said.all.compactMap { MacNodeLink.decode(NodeToMac.self, $0)?.refused },
                          [ItemRefusal(item: id, why: "no conversation of builder is known on this machine", code: .nobodyToTell)])
            send(RegistroAction(item: id, verb: .did))
            t.expectEqual(h.store.state()[id]?.closed?.reason, .done)
            let source = NodeSource(identity: F.node, mode: .files, paths: h.paths, version: "test", startedAt: t0)
            let phone = V1Peer(device: "phone", role: .action)
            t.expectEqual(source.act(RegistroAction(item: id, verb: .did), by: phone, at: t0 + 2)?.code, .badRequest)
            t.expectEqual(source.inbox(at: t0 + 3)?.rows.first?.closeReason, "done")
        },

        TestCase("The executor's wake carries what the person gave its director, and nothing carries it twice") { t in
            let h = A.home()
            teams(h, session: nil)
            config(h, #"{"executor": true, "teams": ["shop"]}"#)
            guard let id = new(h, ["--kind", "question", "--project", "shop", "--title", "Which host?"]) else { return t.fail("not written") }
            let row = ItemReach.inbox(paths: h.paths, state: h.store.state(), now: t0 + 1, heartbeat: t0).rows.first
            t.expectEqual(row?.facts?.give, [GiveTarget(id: "shop/director", name: "director", live: false)], "offered: its wake carries it")
            t.expectNil(press(h, RegistroAction(item: id, verb: .give, to: "shop/director"), at: t0 + 1))
            let digest = RegistroDigest.make(h.store.state(), project: "shop", since: nil, now: t0 + 2, director: "director")
            t.expectEqual(digest.lines, ["The person gave you \(id): Which host?"])
            t.expect(RegistroDigest.make(h.store.state(), project: "shop", since: nil, now: t0 + 2, director: "other").isEmpty, "another's digest")
            try? h.store.append(RegistroEvent(at: t0 + 3, .handed(item: id, session: "wake", outcome: .delivered, detail: nil)))
            t.expect(RegistroDigest.make(h.store.state(), project: "shop", since: nil, now: t0 + 4, director: "director").isEmpty, "once")
        },

        TestCase("The guard keeps the person's buttons from the agents") { t in
            for verb in ["did", "undo", "run", "split", "give"] {
                guard case .deny(let category, _) = OnlyYouGuard.check(tool: "Bash", command: "lampd item \(verb) --item x", .init(stopped: false, away: false)) else {
                    t.fail("\(verb) goes through")
                    continue
                }
                t.expectEqual(category, .brake)
            }
        },
    ])

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func add() { lock.withLock { n += 1 } }
        var count: Int { lock.withLock { n } }
    }

    final class Lines: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [String] = []
        func add(_ line: String) { lock.withLock { kept.append(line) } }
        var all: [String] { lock.withLock { kept } }
    }
}
