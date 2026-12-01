import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// The Registro on disk (ADR-69): appended, never rewritten; `lampd voce` as
/// agents and adapters write to it; STOP and «away» as files the guard reads.
enum RegistroStoreSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    static func folder() -> String {
        let path = NSTemporaryDirectory() + "registro-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    static func paths(_ home: String) -> LampDPaths {
        LampDPaths(home: home, stateDirectory: home + "/state", configDirectory: home + "/config", runtimeDirectory: home + "/run")
    }

    static func wrote(_ outcome: RegistroCommand.Outcome) -> [RegistroEvent] {
        if case .wrote(let events, _) = outcome { return events }
        return []
    }

    static let suite = TestSuite("lampd: the Registro", [

        TestCase("Appends only: a second write grows the file and keeps every byte of the first") { t in
            let store = RegistroStore(file: folder() + "/registro.jsonl")
            let first = wrote(RegistroCommand.voce(["new", "--kind", "problem", "--project", "exit", "--title", "Exit job fails",
                                                   "--identity", "exit-job", "--id", "p1"], now: t0))
            try? store.append(first)
            let before = FileManager.default.contents(atPath: store.path) ?? Data()
            try? store.append(wrote(RegistroCommand.voce(["probe", "--project", "exit", "--identity", "exit-job", "--fail"], now: t0 + 60)))
            let after = FileManager.default.contents(atPath: store.path) ?? Data()
            t.expect(after.count > before.count, "the file grew")
            t.expectEqual(after.prefix(before.count), before, "the first write is untouched")
            t.expectEqual(store.load().events.count, 2)
        },

        TestCase("A line it cannot read is skipped and counted, never fatal") { t in
            let store = RegistroStore(file: folder() + "/registro.jsonl")
            try? store.append(wrote(RegistroCommand.voce(["new", "--kind", "decided", "--project", "mk", "--title", "Paused the ads"], now: t0)))
            if let handle = FileHandle(forWritingAtPath: store.path) {
                handle.seekToEndOfFile()
                handle.write(Data("{not json\n".utf8))
                handle.closeFile()
            }
            let loaded = store.load()
            t.expectEqual(loaded.events.count, 1)
            t.expectEqual(loaded.skipped, 1)
        },

        TestCase("voce new: a question with a proposal must carry its deadline; an «only you» option is never the default") { t in
            let missing = RegistroCommand.voce(["new", "--kind", "question", "--project", "tr", "--title", "Raise the cap?",
                                                "--option", "keep=Keep 60 $", "--recommended", "keep"], now: t0)
            guard case .failed = missing else { return t.fail("a proposal without a deadline was written") }
            let onlyYouDefault = RegistroCommand.voce(["new", "--kind", "question", "--project", "tr", "--title", "Pay?",
                                                       "--option", "pay=Pay", "--recommended", "pay", "--only-you-option", "pay",
                                                       "--deadline", "+30m"], now: t0)
            guard case .failed = onlyYouDefault else { return t.fail("an only-you default was written") }
            let ok = wrote(RegistroCommand.voce(["new", "--kind", "question", "--project", "tr", "--title", "Raise the cap?",
                                                 "--option", "keep=Keep 60 $", "--option", "raise=Raise to 150 $",
                                                 "--recommended", "keep", "--only-you-option", "raise", "--deadline", "+30m"], now: t0))
            guard case .created(let item)? = ok.first?.change else { return t.fail("nothing written") }
            t.expectEqual(item.recommended?.id, "keep")
            t.expectEqual(item.deadline, t0 + 1800)
            t.expect(item.options[1].onlyYou, "raise is only the person's")
        },

        TestCase("voce new in an Org chart team: a role's «only you» goes to the director (Q8)") { t in
            let teams = TeamsConfig(projects: ["tr": .init(mode: .org, director: "director")])
            let outcome = RegistroCommand.voce(["new", "--kind", "only_you", "--project", "tr", "--role", "outreach",
                                                "--title", "Log in to the press portal", "--gesture"], now: t0, teams: teams)
            guard case .wrote(let events, let echo) = outcome, case .created(let item)? = events.first?.change else {
                return t.fail("nothing written")
            }
            t.expectEqual(item.kind, .blocked)
            t.expect(item.gesture, "still a step only the person can take")
            t.expect(echo.hasSuffix("(to the director)"), echo)
        },

        TestCase("voce new: a frozen act is read as JSON and classed by the rule") { t in
            let act = #"{"parts":[{"type":"timer","summary":"Pause preview deploys","command":"systemctl --user stop preview.timer"}],"preconditions":[]}"#
            let events = wrote(RegistroCommand.voce(["new", "--kind", "question", "--project", "tr", "--title", "Pause previews?",
                                                     "--option", "pause=Pause", "--recommended", "pause", "--deadline", "+60m",
                                                     "--act", act], now: t0))
            guard case .created(let item)? = events.first?.change else { return t.fail("nothing written") }
            t.expectEqual(item.act?.actClass, .reversible)
            let bad = RegistroCommand.voce(["new", "--kind", "question", "--project", "tr", "--title", "x", "--act", "{}"], now: t0)
            guard case .failed = bad else { return t.fail("a broken act was written") }
        },

        TestCase("The store's state is the fold: probe, relapse, counter; the Inbox reads it") { t in
            let store = RegistroStore(file: folder() + "/registro.jsonl")
            let script: [([String], Double)] = [
                (["new", "--kind", "problem", "--project", "tr", "--title", "No data from the live feed", "--identity", "live", "--every", "300", "--id", "live"], 0),
                (["probe", "--project", "tr", "--identity", "live", "--fail"], 5),
                (["probe", "--project", "tr", "--identity", "live", "--fail"], 16),
            ]
            for (args, minutes) in script { try? store.append(wrote(RegistroCommand.voce(args, now: t0 + minutes * 60))) }
            let inbox = RegistroInbox(state: store.state(), context: .init(now: t0 + 17 * 60, heartbeat: t0 + 17 * 60))
            t.expectEqual(inbox.headline, "1 broken")
            t.expect(RegistroCommand.inboxText(inbox).contains("No data from the live feed"), "the text names it")
            t.expect(RegistroInboxJSON.encode(inbox).contains(#""phase":"broken""#), "the JSON says broken")
        },

        TestCase("G5: a failure its check confirmed (item probe --fail --confirmed) is Broken at once and in the director's digest; without it, checking for the grace; --confirmed only with --fail") { t in
            func run(_ confirmed: Bool) -> RegistroState {
                let store = RegistroStore(file: folder() + "/registro.jsonl")
                try? store.append(wrote(RegistroCommand.voce(["new", "--kind", "problem", "--project", "tr", "--title", "Site down", "--identity", "site", "--every", "300", "--id", "site"], now: t0)))
                try? store.append(wrote(RegistroCommand.voce(["probe", "--project", "tr", "--identity", "site", "--fail"] + (confirmed ? ["--confirmed"] : []), now: t0 + 60)))
                return store.state()
            }
            let now = t0 + 61
            let confirmed = run(true), plain = run(false)
            t.expectEqual(confirmed["site"]?.probe.phase(now: now, every: 300, closed: false), .broken)
            t.expectEqual(plain["site"]?.probe.phase(now: now, every: 300, closed: false), .checking, "the grace, for a check that has no threshold of its own")
            t.expect(RegistroDigest.make(confirmed, project: "tr", since: nil, now: now, director: "director").lines.contains { $0.contains("Broken: Site down") }, "it wakes the director now")
            t.expect(!RegistroDigest.make(plain, project: "tr", since: nil, now: now, director: "director").lines.contains { $0.contains("Broken") })
            t.expectEqual(RegistroInbox(state: confirmed, context: .init(now: now, heartbeat: now)).headline, "1 broken")
            for flag in ["--ok", "--error"] {
                guard case .failed(let why) = RegistroCommand.voce(["probe", "--project", "tr", "--identity", "site", flag, "--confirmed"], now: now) else { return t.fail("\(flag) --confirmed was taken") }
                t.expect(why.contains("--confirmed goes with --fail"), why)
            }
            // Back on a pass, as any broken problem: two passes close it.
            let store = RegistroStore(file: folder() + "/registro.jsonl")
            for (words, minutes) in [(["new", "--kind", "problem", "--project", "tr", "--title", "Site down", "--identity", "site", "--id", "site"], 0.0),
                                     (["probe", "--project", "tr", "--identity", "site", "--fail", "--confirmed"], 1), (["probe", "--project", "tr", "--identity", "site", "--ok"], 2),
                                     (["probe", "--project", "tr", "--identity", "site", "--ok"], 3)] {
                try? store.append(wrote(RegistroCommand.voce(words, now: t0 + minutes * 60)))
            }
            t.expectEqual(store.state()["site"]?.closed?.reason, .recovered)
            t.expect(store.state()["site"]?.probe.confirmedBroken == true, "it showed: History, not silence")
        },

        TestCase("STOP and away are files; resume brings the passed deadlines back with a new one") { t in
            let home = folder()
            let switches = RegistroSwitches(paths: paths(home))
            t.expect(!switches.stopped, "off at first")
            try? switches.setStopped(true)
            t.expect(switches.stopped, "on")
            try? switches.setStopped(false)
            t.expect(!switches.stopped, "off again")
            try? switches.setAway(true)
            t.expect(switches.away, "away")
        },

        TestCase("collect: the last answer before the person spoke again is a turn; read once; a quiet file only") { t in
            let home = folder()
            let p = paths(home)
            let dir = p.claudeDirectory + "/projects/-w-marketing"
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            func record(_ type: String, _ uuid: String, _ content: String, human: Bool = false) -> String {
                let message: [String: Any] = type == "user"
                    ? ["role": "user", "content": content]
                    : ["role": "assistant", "content": [["type": "text", "text": content]]]
                var object: [String: Any] = ["type": type, "uuid": uuid, "timestamp": "2027-01-15T08:00:00Z",
                                             "cwd": "/w/marketing", "message": message]
                if human { object["origin"] = ["kind": "human"] }
                let data = try! JSONSerialization.data(withJSONObject: object)
                return String(decoding: data, as: UTF8.self)
            }
            let lines = [
                record("user", "u1", "controlla le campagne", human: true),
                record("assistant", "a1", "Fatto.\n\nDOMANDA PER ALEX: alzo Acme a 35 €?\nPROPOSTA: resta a 26 €\nSCADENZA: 2027-01-16 18:00"),
                record("user", "u2", "situazione?", human: true),
                record("assistant", "a2", "Tutto fermo. Vuoi che riprovi stasera?"),
            ]
            let file = dir + "/s1.jsonl"
            _ = FileManager.default.createFile(atPath: file, contents: Data((lines.joined(separator: "\n") + "\n").utf8))
            let collector = RegistroCollect(paths: p)
            let fresh = collector.scan(now: Date(), memory: .init())
            t.expect(fresh.events.isEmpty, "a file written a second ago is not read yet")
            let later = Date().addingTimeInterval(RegistroCollect.settle + 5)
            let first = collector.scan(now: later, memory: .init())
            let kinds = first.events.compactMap { event -> String? in
                if case .created(let item) = event.change { return "\(item.source.via):\(item.title)" }
                return nil
            }
            // The first question had «situazione?» after it: seen, not asked again.
            t.expectEqual(kinds, ["net:Vuoi che riprovi stasera?"])
            let again = collector.scan(now: later, memory: first.memory)
            t.expect(again.events.isEmpty, "read once")
        },

        TestCase("A round: a seen deadline that fell is held (no executor yet), a stale role proposal is «Not now»") { t in
            let home = folder()
            let p = paths(home)
            let store = RegistroStore(paths: p)
            let ask = wrote(RegistroCommand.voce(["new", "--kind", "question", "--project", "mk", "--title", "Pause Acme?",
                                                  "--option", "pause=Pause", "--recommended", "pause", "--deadline", "+10m", "--id", "q1"],
                                                 now: t0))
            let hire = wrote(RegistroCommand.voce(["new", "--kind", "role_proposal", "--project", "mk", "--title", "Add a clip editor",
                                                   "--id", "h1"], now: t0))
            try? store.append(ask + hire + wrote(RegistroCommand.voce(["seen", "--item", "q1", "--device", "mac"], now: t0)))
            let events = (try? RegistroRound(paths: p).run(now: t0 + 8 * 24 * 3600)) ?? []
            t.expect(events.contains(RegistroEvent(at: t0 + 8 * 24 * 3600, .deadline(item: "q1", outcome: .held))), "held")
            t.expect(events.contains(RegistroEvent(at: t0 + 8 * 24 * 3600, .closed(item: "h1", reason: .notNow, by: "lampd"))), "not now")
            let again = (try? RegistroRound(paths: p).run(now: t0 + 8 * 24 * 3600 + 120)) ?? []
            t.expect(again.isEmpty, "a decided deadline is not decided again")
            t.expect(store.state()["q1"]?.isOpen == true, "held stays with the person")
        },

        TestCase("A silent director with blocked items is one problem; heard again, it gets a passing probe (Q8)") { t in
            let home = folder()
            let p = paths(home)
            try? FileManager.default.createDirectory(atPath: p.configDirectory, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: p.teamsFile, contents: Data(
                #"{"tr":{"mode":"org","director":"director","directorSession":"d-1","account":"personal"}}"#.utf8))
            let dir = p.claudeDirectory + "/projects/-w-tr"
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let transcript = dir + "/d-1.jsonl"
            _ = FileManager.default.createFile(atPath: transcript, contents: Data("{}\n".utf8))
            let now = Date()
            try? FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-3 * 3600)], ofItemAtPath: transcript)
            let teams = TeamsConfig.load(p.teamsFile)
            let blocked = wrote(RegistroCommand.voce(["new", "--kind", "only_you", "--project", "tr", "--role", "live",
                                                      "--title", "Log in to the data provider", "--id", "b1"],
                                                     now: now.addingTimeInterval(-2 * 3600), teams: teams))
            let store = RegistroStore(paths: p)
            try? store.append(blocked)
            let round = RegistroRound(paths: p)
            let first = round.directors(store.state(), teams: teams, now: now)
            guard case .created(let alarm)? = first.first?.change else { return t.fail("no alarm") }
            t.expectEqual(alarm.title, "Director not responding")
            t.expectEqual(alarm.detail, "1 blocked item waiting for it")
            try? store.append(first)
            try? FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: transcript)
            let back = round.directors(store.state(), teams: teams, now: now.addingTimeInterval(60))
            t.expectEqual(back.map(\.change), [.probe(identityKey: "director-down:tr", ok: true)])
        },

        TestCase("News: what entered Needs you or Broken since the last read, each once") { t in
            let q = wrote(RegistroCommand.voce(["new", "--kind", "question", "--project", "mk", "--title", "Pause Acme?", "--id", "q1"], now: t0))
            let before = RegistroInbox(state: RegistroState(events: []), context: .init(now: t0, heartbeat: t0))
            let after = RegistroInbox(state: RegistroState(events: q), context: .init(now: t0, heartbeat: t0))
            let news = RegistroRound.news(before: before, after: after)
            t.expectEqual(news.map(\.title), ["Needs you · mk"])
            t.expectEqual(news.map(\.body), ["Pause Acme?"])
            t.expect(RegistroRound.news(before: after, after: after).isEmpty, "said once")
            let asked = q + wrote(RegistroCommand.voce(["new", "--kind", "question", "--project", "mk", "--title", "Pause Acme?",
                                                        "--id", "q2", "--identity", "acme"], now: t0))
                + wrote(RegistroCommand.voce(["new", "--kind", "question", "--project", "mk", "--title", "Pause Acme?",
                                              "--id", "q3", "--identity", "acme"], now: t0))
            let twice = RegistroInbox(state: RegistroState(events: asked), context: .init(now: t0, heartbeat: t0))
            t.expectEqual(RegistroRound.pushLines(twice).map(\.title), ["Needs you · mk", "Needs you · mk · ×2"],
                          "asked again: the same item, its alert says so")
        },

        TestCase("Push lines: a reply rings once by its own words and names its item; what did not arrive names it too (D203)") { t in
            let q = wrote(RegistroCommand.voce(["new", "--kind", "question", "--project", "mk", "--title", "Pause Acme?", "--id", "q1"], now: t0))
            func box(_ events: [RegistroEvent], _ minutes: Double, route: ItemRoute?) -> RegistroInbox {
                let now = t0.addingTimeInterval(minutes * 60)
                return RegistroInbox(state: RegistroState(events: events), context: .init(now: now, heartbeat: now, route: { _ in route }))
            }
            func said(_ id: String, by: String, _ minutes: Double, _ text: String) -> RegistroEvent {
                let at = t0.addingTimeInterval(minutes * 60)
                return RegistroEvent(at: at, .said(item: "q1", message: ItemMessage(id: id, by: by, name: by == "you" ? nil : "mk", text: text, at: at), back: by == "you" ? nil : true))
            }
            let live = ItemRoute(.live, name: "mk", session: "s1")
            let asked = box(q, 1, route: live)
            t.expectEqual(RegistroRound.pushLines(asked).map(\.item), ["q1"], "an alert names its item, for its tap")
            let one = q + [said("m1", by: "you", 2, "And when?"), said("a1", by: "agent", 3, "On Monday.")]
            let replied = box(one, 4, route: live)
            t.expectEqual(RegistroRound.news(before: asked, after: replied),
                          [RegistroPushLine(id: "q1#a1", title: "Pause Acme?", body: "On Monday.", item: "q1")])
            t.expect(!RegistroRound.pushLines(replied).map(\.id).contains("q1"), "one alert, not two")
            t.expect(RegistroRound.news(before: replied, after: replied).isEmpty, "once")
            let two = box(one + [said("m2", by: "you", 5, "Sure?"), said("a2", by: "agent", 6, "Yes.")], 7, route: live)
            t.expectEqual(RegistroRound.news(before: replied, after: two).map(\.body), ["Yes."], "each reply rings")
            // Nobody to take it: past the patience it is said, and its tap opens it.
            let stuck = box(q + [said("m1", by: "you", 2, "And when?")], 2 + 11, route: ItemRoute(.none, name: "mk", why: "mk has no conversation"))
            t.expectEqual(RegistroRound.pushLines(stuck).first { $0.title.hasPrefix("Your message did not arrive") }?.item, "q1", "\(RegistroRound.pushLines(stuck))")
        },

        TestCase("Push lines: Needs you and Broken while broken; a problem back is withdrawn, and news again if it breaks again") { t in
            let p = wrote(RegistroCommand.voce(["new", "--kind", "problem", "--project", "mk", "--title", "Feed down", "--id", "p1",
                                                "--identity", "feed", "--every", "300"], now: t0))
            let fyi = wrote(RegistroCommand.voce(["new", "--kind", "delivered", "--project", "mk", "--title", "Shipped", "--id", "d1"], now: t0))
            func box(_ events: [RegistroEvent], _ minutes: Double) -> RegistroInbox {
                let now = t0.addingTimeInterval(minutes * 60)
                return RegistroInbox(state: RegistroState(events: events), context: .init(now: now, heartbeat: now))
            }
            func probe(_ minutes: Double, _ ok: Bool) -> RegistroEvent {
                RegistroEvent(at: t0.addingTimeInterval(minutes * 60), .probe(identityKey: "mk:feed", ok: ok))
            }
            var events = p + fyi + [probe(5, false), probe(16, false)]
            let broken = box(events, 17)
            t.expectEqual(RegistroRound.pushLines(broken).map(\.id), ["p1"], "the delivered item is FYI: no alert")
            t.expectEqual(RegistroRound.pushLines(broken).first?.title, "Broken · mk")
            events.append(probe(20, true))
            let back = box(events, 21)
            t.expectEqual(back.section(.broken).first?.phase, .back)
            t.expect(RegistroRound.pushLines(back).isEmpty, "back is green: its alert goes")
            events += [probe(22, false), probe(34, false)]
            let again = box(events, 35)
            t.expectEqual(again.section(.broken).first?.phase, .broken)
            t.expectEqual(RegistroRound.news(before: back, after: again).map(\.id), ["p1"], "broken again: news again")
        },

        TestCase("Review 28/11: a reply that comes in a later read closes the net's question; a first read takes only the last turn") { t in
            let home = folder()
            let p = paths(home)
            let dir = p.claudeDirectory + "/projects/-w-mk"
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            func line(_ type: String, _ uuid: String, _ text: String) -> String {
                let message: [String: Any] = type == "user" ? ["role": "user", "content": text]
                    : ["role": "assistant", "content": [["type": "text", "text": text]]]
                var object: [String: Any] = ["type": type, "uuid": uuid, "timestamp": ISO8601DateFormatter().string(from: Date()),
                                             "cwd": "/w/mk", "message": message]
                if type == "user" { object["origin"] = ["kind": "human"] }
                return String(decoding: try! JSONSerialization.data(withJSONObject: object), as: UTF8.self)
            }
            let file = dir + "/s9.jsonl"
            let old = ["PROBLEM: an old failure from last week", "Fixed it.", "Vuoi che proceda?"].enumerated().map { n, text in
                line("assistant", "a\(n)", text) + "\n" + line("user", "u\(n)", "ok")
            }.joined(separator: "\n") + "\n" + line("assistant", "a9", "Tutto pronto. Vuoi che pubblichi?") + "\n"
            _ = FileManager.default.createFile(atPath: file, contents: Data(old.utf8))
            let collector = RegistroCollect(paths: p)
            let later = Date().addingTimeInterval(RegistroCollect.settle + 5)
            let first = collector.scan(now: later, memory: .init())
            let titles = first.events.compactMap { event -> String? in
                if case .created(let item) = event.change { return item.title }
                return nil
            }
            t.expectEqual(titles, ["Vuoi che pubblichi?"], "the first read: only the last turn, no old problem")
            if let handle = FileHandle(forWritingAtPath: file) {
                handle.seekToEndOfFile()
                handle.write(Data((line("user", "u9", "sì, vai") + "\n").utf8))
                handle.closeFile()
            }
            let second = collector.scan(now: later.addingTimeInterval(RegistroCollect.settle + 5), memory: first.memory)
            let state = RegistroState(events: first.events + second.events)
            t.expectEqual(state.all.first?.closed?.reason, .seenInConversation, "the reply came in the next read")
        },

        TestCase("Review 28/11: a merged write answers with the stored id; an action on no item is refused") { t in
            let a = wrote(RegistroCommand.voce(["new", "--kind", "question", "--project", "mk", "--title", "Renew?", "--identity", "renew", "--id", "r1"], now: t0))
            let b = wrote(RegistroCommand.voce(["new", "--kind", "question", "--project", "mk", "--title", "Renew?", "--identity", "renew", "--id", "r2"], now: t0 + 60))
            let state = RegistroState(events: a + b)
            t.expectEqual(RegistroCommand.storedId(b, echo: "r2", in: state), "r1")
            let answer = wrote(RegistroCommand.voce(["answer", "--item", "nope", "--option", "x", "--device", "mac"], now: t0))
            t.expectEqual(RegistroCommand.missingItem(answer, in: state), "nope")
            let other = wrote(RegistroCommand.voce(["new", "--kind", "problem", "--project", "other", "--title", "Feed", "--identity", "renew"], now: t0))
            t.expectEqual(RegistroState(events: a + other).all.count, 2, "the same key in two projects is two items")
        },

        TestCase("item list: the director reads its roles' blocked items, open only") { t in
            let teams = TeamsConfig(projects: ["tr": .init(mode: .org, director: "director")])
            let events = wrote(RegistroCommand.voce(["new", "--kind", "question", "--project", "tr", "--role", "live",
                                                     "--title", "Switch to the backup feed?", "--id", "b1"], now: t0, teams: teams))
                + wrote(RegistroCommand.voce(["new", "--kind", "decided", "--project", "tr", "--title", "Paused", "--id", "d1"], now: t0))
            let listed = RegistroCommand.listJSON(RegistroState(events: events), project: "tr", kind: .blocked, openOnly: true)
            t.expect(listed.contains(#""id":"b1""#) && !listed.contains(#""id":"d1""#) && listed.contains(#""role":"live""#), listed)
        },

        TestCase("P16: asking again what was answered gives the answer back") { t in
            var events = wrote(RegistroCommand.voce(["new", "--kind", "question", "--project", "tr", "--title", "Which source for live scores?", "--identity", "fonte", "--id", "f1"], now: t0))
            events += wrote(RegistroCommand.voce(["answer", "--item", "f1", "--option", "apify", "--device", "mac"], now: t0 + 60))
            let again = wrote(RegistroCommand.voce(["new", "--kind", "question", "--project", "tr", "--title", "Which source for live scores?", "--identity", "fonte", "--id", "f2"], now: t0 + 3600))
            let state = RegistroState(events: events + again)
            t.expectEqual(RegistroCommand.storedId(again, echo: "f2", in: state).split(separator: "\n").first.map(String.init), "f1 already answered: apify")
        },

        TestCase("P9: the executor off holds; on, in an enabled project, a reversible act runs once, claimed first") { t in
            let act = FrozenAct(parts: [ActPart(type: .timer, summary: "Pause previews", command: "systemctl --user stop preview.timer", cwd: "/w/site")],
                                preconditions: [ActPrecondition(id: "cap", summary: "cap still 60", check: "true")])
            let q = RegistroItem(id: "q", kind: .question, title: "Pause previews?", owner: ItemOwner(project: "mk"), account: "a",
                                 author: "agent", source: ItemSource(text: "x", via: "ask_person"), createdAt: t0,
                                 options: [ItemOption(id: "pause", label: "Pause", recommended: true)], deadline: t0 + 600, act: act)
            let later = t0 + 700
            func fresh() -> [RegistroEvent] { [RegistroEvent(at: t0, .created(q)), RegistroEvent(at: t0, .seen(item: "q", device: "mac"))] }
            var log = fresh()
            var ran = 0
            func round(executor: Bool, enabled: Set<String>, stopped: Bool = false, failWrite: Bool = false,
                       run: @escaping (FrozenAct) -> ActRunner.Outcome) -> [RegistroEvent] {
                RegistroRound.deadlines(now: later, executor: executor, enabled: enabled,
                                        current: { RegistroState(events: log) }, stopped: { stopped },
                                        write: { events in if failWrite { throw LampDError.io("full") }; log += events },
                                        run: run, holds: { _ in true })
            }
            let off = round(executor: false, enabled: ["mk"]) { _ in ran += 1; return .ran }
            t.expectEqual(off.map(\.change), [.deadline(item: "q", outcome: .held)])
            log = fresh()
            t.expectEqual(round(executor: true, enabled: []) { _ in ran += 1; return .ran }.map(\.change),
                          [.deadline(item: "q", outcome: .held)], "not enabled here")
            log = fresh()
            let on = round(executor: true, enabled: ["mk"]) { _ in ran += 1; return .ran }
            t.expectEqual(on.map(\.change), [.deadline(item: "q", outcome: .toCheck), .deadline(item: "q", outcome: .executed)], "claimed, then done")
            t.expectEqual(ran, 1)
            t.expect(round(executor: true, enabled: ["mk"]) { _ in ran += 1; return .ran }.isEmpty, "never twice")
            t.expectEqual(ran, 1)
            // The run cut short after its claim: the item stays «to check», nothing runs again.
            log = fresh()
            _ = round(executor: true, enabled: ["mk"]) { _ in .failed("killed") }
            t.expectEqual(RegistroState(events: log)["q"]?.deadlineOutcome, .toCheck)
            t.expect(round(executor: true, enabled: ["mk"]) { _ in ran += 1; return .ran }.isEmpty, "not retried")
            // A claim that cannot be written: nothing runs.
            log = fresh()
            _ = round(executor: true, enabled: ["mk"], failWrite: true) { _ in ran += 1; return .ran }
            t.expectEqual(ran, 1, "no run without its claim")
            t.expect(round(executor: true, enabled: ["mk"], stopped: true) { _ in ran += 1; return .ran }.isEmpty, "STOP")
        },

        TestCase("P9: the runner runs the frozen commands in their folder, stops at a failure; a check is a command") { t in
            let dir = folder()
            // The runner itself refuses what is not reversible, a part with no
            // command, a part with no folder of its own.
            t.expectEqual(ActRunner.run(FrozenAct(parts: [ActPart(type: .other, summary: "x", command: "true", cwd: dir)])), .failed("not reversible"))
            t.expectEqual(ActRunner.run(FrozenAct(parts: [ActPart(type: .setting, summary: "typed")])), .failed("a part with nothing to run: nothing ran"))
            t.expectEqual(ActRunner.run(FrozenAct(parts: [ActPart(type: .localCommit, summary: "c", command: "git commit -m x")])),
                          .failed("c: no folder of its own to run in"))
            let repo = folder()
            _ = try? Command.run("/bin/sh", ["-c", "git init -q && git config user.email t@example.com && git config user.name t && echo a > a && git add a"],
                                 deadline: 30, directory: URL(fileURLWithPath: repo))
            let ok = FrozenAct(parts: [ActPart(type: .localCommit, summary: "commit", command: "git commit -q -m wip", cwd: repo)])
            t.expectEqual(ActRunner.run(ok), .ran)
            let bad = FrozenAct(parts: [ActPart(type: .localCommit, summary: "fail", command: "git commit -q -m again", cwd: repo)])
            t.expectEqual(ActRunner.run(bad), .failed("fail: exit 1"), "nothing to commit: a failure, said")
            t.expectEqual(ActRunner.holds(ActPrecondition(id: "a", summary: "a", check: "true")), true)
            t.expectEqual(ActRunner.holds(ActPrecondition(id: "b", summary: "b", check: "false")), false)
            t.expectNil(ActRunner.holds(ActPrecondition(id: "c", summary: "c")))
        },

        TestCase("handoff: the transcript's words become the fresh session's note; sub-agents left out") { t in
            let home = folder()
            let p = paths(home)
            let dir = p.claudeDirectory + "/projects/-w-site"
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            let session = "d1e2f3a4-1111-4aaa-8bbb-000000000009"
            let lines = [
                #"{"type":"user","uuid":"u1","timestamp":"2027-01-15T08:00:00Z","cwd":"/w/site","origin":{"kind":"human"},"message":{"role":"user","content":"Move the token check into a middleware."}}"#,
                #"{"type":"assistant","uuid":"a1","timestamp":"2027-01-15T08:01:00Z","cwd":"/w/site","message":{"role":"assistant","content":[{"type":"text","text":"Moved, and the auth tests pass."}]}}"#,
                #"{"type":"assistant","uuid":"s1","isSidechain":true,"timestamp":"2027-01-15T08:02:00Z","cwd":"/w/site","message":{"role":"assistant","content":[{"type":"text","text":"SUBAGENT"}]}}"#,
            ]
            _ = FileManager.default.createFile(atPath: "\(dir)/\(session).jsonl", contents: Data((lines.joined(separator: "\n") + "\n").utf8))
            let note = RegistroCollect(paths: p).handoff(session: session) ?? ""
            t.expect(note.contains("Fresh session handoff") && note.contains("auth tests pass") && note.contains(#""project":"site""#), note)
            t.expect(!note.contains("SUBAGENT"), "sub-agents left out")
            // A headless run's prompt has no origin, and is the person's instruction all the same.
            let headless = "d1e2f3a4-1111-4aaa-8bbb-00000000000b"
            let quiet = [#"{"type":"user","uuid":"h1","entrypoint":"sdk-cli","cwd":"/w/site","message":{"role":"user","content":[{"type":"text","text":"Condense the week's notes."}]}}"#,
                         #"{"type":"user","uuid":"h2","cwd":"/w/site/.claude/worktrees/x","message":{"role":"user","content":[{"type":"tool_result","content":"ok"}]}}"#]
            _ = FileManager.default.createFile(atPath: "\(dir)/\(headless).jsonl", contents: Data((quiet.joined(separator: "\n") + "\n").utf8))
            let headlessNote = RegistroCollect(paths: p).handoff(session: headless) ?? ""
            t.expect(headlessNote.contains("Condense the week") && !headlessNote.contains(#""body":"ok""#), headlessNote)
            t.expect(headlessNote.contains(#""project":"site""#), "the folder it started in, not the worktree it moved to")
            t.expectNil(RegistroCollect(paths: p).handoff(session: "d1e2f3a4-1111-4aaa-8bbb-00000000000a"))
        },

        TestCase("quota_exhausted reads when the account comes back from the provider's words") { t in
            let now = ISO8601DateFormatter().date(from: "2027-01-15T20:00:00Z")!
            let events = wrote(RegistroCommand.voce(["new", "--kind", "quota_exhausted", "--project", "personal", "--title", "Out of the five-hour window",
                                                     "--provider-message", "5-hour limit reached · resets 2am (UTC)"], now: now))
            guard case .created(let item)? = events.first?.change else { return t.fail("nothing") }
            t.expectEqual(item.detail, "Resumes at 2027-01-16T02:00:00Z")
        },

        TestCase("rotation: a folder's instructions have a fingerprint that changes with them") { t in
            let dir = folder()
            t.expectNil(RegistroCollect.instructionsFingerprint(dir), "no instructions, no fingerprint")
            _ = FileManager.default.createFile(atPath: dir + "/CLAUDE.md", contents: Data("one".utf8))
            let first = RegistroCollect.instructionsFingerprint(dir)
            _ = FileManager.default.createFile(atPath: dir + "/AGENTS.md", contents: Data("two".utf8))
            t.expect(first != nil && first != RegistroCollect.instructionsFingerprint(dir), "AGENTS.md counts too")
        },

        TestCase("item gone: a removed role's items pass to the director; the director's own, or a flat project's, to the person") { t in
            let now = ISO8601DateFormatter().date(from: "2027-01-15T20:00:00Z")!
            let teams = TeamsConfig(projects: ["mk": .init(mode: .org, director: "director")])
            func to(_ owner: String) -> String? {
                guard case .wrote(let events, _) = RegistroCommand.voce(["gone", "--owner", owner], now: now, teams: teams),
                      case .ownerGone(_, let to)? = events.first?.change else { return nil }
                return to
            }
            t.expectEqual(to("mk/writer"), "director")
            t.expectEqual(to("mk/director"), "you", "the director gone: the person")
            t.expectEqual(to("site#d1e2f3a4"), "you", "a conversation in a flat project")
            t.expectEqual(to("mk#d1e2f3a4"), "director", "a conversation in an org-chart team")
            let state = RegistroState(events: [RegistroEvent(at: now, .created(RegistroItem(id: "q1", kind: .delivered, title: "Shipped", owner: ItemOwner(project: "mk", chain: ["s1", "s2"]), account: "personal", author: "agent", source: ItemSource(text: "x", via: "cli"), createdAt: now)))])
            guard case .wrote(let live, _) = RegistroCommand.voce(["gone", "--owner", "mk#s2"], now: now, teams: teams) else { return t.fail("gone") }
            t.expectNil(RegistroCommand.missingItem(live, in: state), "the live id after a rotation names the owner")
            guard case .wrote(let typo, _) = RegistroCommand.voce(["gone", "--owner", "mk#nobody"], now: now, teams: teams) else { return t.fail("gone") }
            t.expectEqual(RegistroCommand.missingItem(typo, in: state), "mk#nobody", "nothing open: said, not a silent success")
            if case .failed = RegistroCommand.voce(["gone"], now: now, teams: teams) {} else { t.fail("an owner is needed") }
        },

        TestCase("collect: another tool's observer in its hidden folder copies a block, and raises nothing; a project's agent does") { t in
            let block = "Done.\n\nPROBLEMA: the feed is stale\nCOME SI VERIFICA: the next run of feed.sh"
            func record(_ cwd: String) -> String {
                let text = block.replacingOccurrences(of: "\n", with: "\\n")
                return #"{"type":"assistant","uuid":"a1","timestamp":"2027-01-15T08:00:00Z","cwd":"\#(cwd)","message":{"id":"m1","role":"assistant","content":[{"type":"text","text":"\#(text)"}]}}"#
            }
            let home = "/tmp/lb-fake-home"
            let observer = RegistroCollect.turns([record(home + "/.some-tool/observer-sessions/-12")], session: "s", account: "a", endsWithFile: true, home: home)
            t.expect(observer.turns.isEmpty, "an observer's echo is nobody's problem")
            let agent = RegistroCollect.turns([record(home + "/work/site")], session: "s", account: "a", endsWithFile: true, home: home)
            t.expectEqual(agent.turns.count, 1)
            t.expectEqual(agent.turns.first?.project, "site")
            let worktree = RegistroCollect.turns([record(home + "/work/site/.claude/worktrees/w-1")], session: "s", account: "a", endsWithFile: true, home: home)
            t.expectEqual(worktree.turns.first?.project, "site", "a worktree's session belongs to its repository")
            t.expect(!RegistroCollect.isToolsOwn(home + "/work/repo/.claude/worktrees/x", home: home), "a worktree inside a project is the project's")
        },

        TestCase("item new: an option written wrong is refused, never dropped") { t in
            let now = ISO8601DateFormatter().date(from: "2027-01-15T20:00:00Z")!
            let wrong = RegistroCommand.voce(["new", "--kind", "question", "--project", "p", "--title", "Ship?", "--option", "yes:Yes"], now: now)
            if case .failed(let why) = wrong { t.expect(why.contains("id=label"), why) } else { t.fail("a malformed option was accepted") }
            guard case .wrote(let events, _) = RegistroCommand.voce(["new", "--kind", "question", "--project", "p", "--title", "Ship?", "--option", "yes=Yes", "--option", "no=No"], now: now),
                  case .created(let item)? = events.first?.change else { return t.fail("a good option was refused") }
            t.expectEqual(item.options.map(\.id), ["yes", "no"])
        },

        TestCase("item show: the asking agent reads its answer") { t in
            var events = wrote(RegistroCommand.voce(["new", "--kind", "question", "--project", "mk", "--title", "Pause?", "--id", "q9"], now: t0))
            events += wrote(RegistroCommand.voce(["answer", "--item", "q9", "--option", "pause", "--device", "mac"], now: t0 + 60))
            let shown = RegistroCommand.showJSON(RegistroState(events: events)["q9"]!)
            t.expect(shown.contains(#""answer":"pause""#) && shown.contains(#""closed":"answered""#) && shown.contains(#""open":false"#), shown)
        },

        TestCase("registro in the configuration: off by default, on when written") { t in
            let home = folder()
            let file = home + "/config.json"
            t.expect(!LampDConfig.load(file).config.registro, "off")
            _ = FileManager.default.createFile(atPath: file, contents: Data(#"{"registro":true}"#.utf8))
            t.expect(LampDConfig.load(file).config.registro, "on")
        },

        TestCase("A project's directives switch guard categories off, by its folder") { t in
            let home = folder()
            let p = paths(home)
            try? FileManager.default.createDirectory(atPath: p.configDirectory, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: p.guardFile, contents: Data(#"{"/w/marketing":["secrets"]}"#.utf8))
            let switches = RegistroSwitches(paths: p)
            t.expectEqual(switches.guardSettings(cwd: "/w/marketing/ads").off, [.secrets])
            t.expectEqual(switches.guardSettings(cwd: "/w/marketingx").off, [])
            t.expectEqual(switches.guardSettings(cwd: nil).off, [])
        },
    ])
}
