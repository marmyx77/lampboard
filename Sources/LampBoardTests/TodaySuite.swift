import LampBoardCore
import Foundation
import TestKit

/// The Today page (D4, §20): readings that never ring, what the agents did
/// since yesterday, where the person left off — and never a green line.
enum TodaySuite {

    static let utc = TimeZone(identifier: "UTC")!
    /// Saturday 28 November 2026, 05:45 UTC.
    static let morning = Date(timeIntervalSince1970: 1_795_844_700)
    static func hours(_ h: Double) -> Date { morning.addingTimeInterval(h * 3600) }

    static let digest = TodayReading(
        title: "Morning digest", kind: "digest",
        text: "Rates: the central bank holds, and signals one cut before summer. Three sources agree on the hold.\n\n"
            + "Chip export rules widened to two more countries from January. Affects cloud regions in both.\n\n"
            + "Is a new open model the best at coding? Weights released under a permissive licence.",
        link: "https://example.com/digest")
    static let episode = TodayReading(title: "Daily episode", kind: "episode", text: "14 min, the day in brief",
                                      link: "https://example.com/episode.mp3")
    static let weather = TodayReading(title: "Weather", kind: "weather", text: "8° rain from 15:00 · 11° at most", link: nil)

    /// An item of the Registro, born at `at`.
    static func item(_ id: String, _ kind: ItemKind, project: String = "shop", at: Date, verified: Bool = false,
                     every: TimeInterval? = nil) -> RegistroItem {
        RegistroItem(id: id, kind: kind, title: id, owner: ItemOwner(project: project), account: "personal",
                     author: "agent", source: ItemSource(text: id, via: kind == .problem ? "probe" : "ask_person"),
                     createdAt: at, identityKey: kind == .problem ? id : nil, probeEvery: every, verified: verified)
    }

    /// The Inbox as the apps receive it, made by the Registro's own fold from
    /// events: `needsYou` questions, `broken` problems past their grace, and
    /// whatever else is given.
    static func inbox(needsYou: Int = 0, broken: Int = 0, cantCheck: Bool = false,
                      events more: [RegistroEvent] = []) -> RegistroInboxJSON.Payload {
        var events: [RegistroEvent] = []
        for n in 0..<needsYou { events.append(RegistroEvent(at: hours(-1), .created(item("ask\(n)", .question, at: hours(-1))))) }
        for n in 0..<broken {
            let id = "down\(n)"
            events.append(RegistroEvent(at: hours(-1), .created(item(id, .problem, at: hours(-1), every: 300))))
            events.append(RegistroEvent(at: hours(-0.9), .probe(identityKey: id, ok: false)))
            events.append(RegistroEvent(at: hours(-0.02), .probe(identityKey: id, ok: false)))
        }
        let state = RegistroState(events: events + more)
        return RegistroInboxJSON.payload(RegistroInbox(state: state, context: .init(now: morning, heartbeat: cantCheck ? nil : morning)))
    }

    static func born(_ item: RegistroItem) -> RegistroEvent { RegistroEvent(at: item.createdAt, .created(item)) }

    static func page(_ readings: [TodayReading], inbox: RegistroInboxJSON.Payload? = nil,
                     sessions: [Today.Session] = [], now: Date = morning) -> Today {
        Today(.init(now: now, timeZone: utc, readings: readings, inbox: inbox, sessions: sessions))
    }

    static func json(_ text: String) -> Data { Data(text.utf8) }

    static let suite = TestSuite("Today", [

        // MARK: The readings file

        TestCase("readings: a well-formed file is read whole, a null link kept as none") { t in
            let parsed = TodayReadings.parse(json("""
            [{"title":"Morning digest","kind":"digest","text":"One. Two.","link":"https://example.com/d"},
             {"title":"Weather","kind":"Weather","text":"8°","link":null}]
            """))
            t.expectEqual(parsed.readings.count, 2)
            t.expectEqual(parsed.skipped, 0)
            t.expectEqual(parsed.readings[1].kind, "weather", "the kind is a lower-case word")
            t.expectNil(parsed.readings[1].link)
        },

        TestCase("readings: a malformed entry is skipped and counted, the rest kept") { t in
            let parsed = TodayReadings.parse(json("""
            [{"title":"Good","kind":"digest","text":"x","link":null},
             {"kind":"digest","text":"no title"},
             {"title":"Number","kind":"digest","text":3},
             {"title":"Script","kind":"digest","text":"x","link":"javascript:alert(1)"},
             {"title":"File","kind":"digest","text":"x","link":"file:///etc/passwd"},
             {"title":"Odd link","kind":"digest","text":"x","link":42},
             {"title":"Odd kind","kind":"a kind","text":"x"},
             "not an object"]
            """))
            t.expectEqual(parsed.readings.map(\.title), ["Good"])
            t.expectEqual(parsed.skipped, 7)
        },

        TestCase("readings: a file that is not an array is no readings, and nothing counted") { t in
            t.expectEqual(TodayReadings.parse(json("{\"title\":\"x\"}")), TodayReadings.Parsed())
            t.expectEqual(TodayReadings.parse(json("not json")), TodayReadings.Parsed())
            t.expectEqual(TodayReadings.parse(Data()), TodayReadings.Parsed())
        },

        TestCase("readings: past the cap, the entries are skipped and counted") { t in
            let one = #"{"title":"t","kind":"digest","text":"x","link":null}"#
            let parsed = TodayReadings.parse(json("[" + Array(repeating: one, count: TodayReadings.maxEntries + 2).joined(separator: ",") + "]"))
            t.expectEqual(parsed.readings.count, TodayReadings.maxEntries)
            t.expectEqual(parsed.skipped, 2)
        },

        TestCase("readings: the day's file is named in the machine's time zone") { t in
            t.expectEqual(TodayReadings.fileName(for: morning, timeZone: utc), "2026-11-28.json")
            let late = Date(timeIntervalSince1970: 1_795_909_800)   // 23:50 UTC on the 28th
            t.expectEqual(TodayReadings.fileName(for: late, timeZone: utc), "2026-11-28.json")
            t.expectEqual(TodayReadings.fileName(for: late, timeZone: TimeZone(identifier: "Europe/Rome")!), "2026-11-29.json")
        },

        // MARK: The page

        TestCase("page: a morning with a digest, an episode and the weather, as the mock draws it") { t in
            let today = page([digest, episode, weather], inbox: inbox())
            t.expectEqual(today.date, "Saturday 28 November")
            t.expectEqual(today.headline, "Good morning. Three things to read, nothing to do here.")
            t.expectEqual(today.weather?.text, "8° rain from 15:00 · 11° at most")
            t.expectEqual(today.toRead.map(\.text), [
                "Rates: the central bank holds, and signals one cut before summer",
                "Chip export rules widened to two more countries from January",
                "Is a new open model the best at coding?",
            ])
            t.expectEqual(today.toRead.first?.more, "Three sources agree on the hold.")
            t.expectEqual(today.toRead.first?.meta, "Digest")
            t.expectEqual(today.toReadSource, "from your digest")
            t.expectEqual(today.digestLink, "https://example.com/digest")
            t.expectEqual(today.listen, Today.Line(text: "Listen · 14 min", link: "https://example.com/episode.mp3"))
            t.expectEqual(today.count, 3)
            t.expectEqual(today.columnLine, "Digest · a 14-min episode · weather")
        },

        TestCase("page: what waits is pointed at, never shown: the Inbox's own headline") { t in
            let today = page([digest], inbox: inbox(needsYou: 2, broken: 1))
            t.expectEqual(today.headline, "Good morning. Three things to read; the Inbox has 2 to decide, 1 with nobody on it.")
            let none = page([], inbox: inbox(needsYou: 1), now: hours(8))
            t.expectEqual(none.headline, "Good afternoon. The Inbox has 1 to decide.")
        },

        TestCase("page: an Inbox that can't check is said, never «nothing to do»") { t in
            let today = page([digest], inbox: inbox(cantCheck: true))
            t.expectEqual(today.headline, "Good morning. Three things to read; the Inbox can't check.")
            t.expect(!page([digest], inbox: inbox(needsYou: 3, cantCheck: true)).headline.contains("nothing"), "!page([digest], inbox: inbox(needsYou: 3, cantCheck: true)).headline.contains(nothing)")
        },

        TestCase("page: a day without readings draws no section and no green line") { t in
            let today = page([], inbox: inbox())
            t.expectEqual(today.headline, "Good morning.")
            t.expect(today.toRead.isEmpty, "today.toRead.isEmpty")
            t.expectNil(today.weather)
            t.expectNil(today.listen)
            t.expectNil(today.digestLink)
            t.expect(today.sinceYesterday.isEmpty, "today.sinceYesterday.isEmpty")
            t.expect(today.leftOff.isEmpty, "today.leftOff.isEmpty")
            t.expectEqual(today.count, 0)
            t.expectEqual(today.columnLine, "Nothing to read today")
            let unknown = page([], inbox: nil, now: hours(15))
            t.expectEqual(unknown.headline, "Good evening.", "no Inbox at all: nothing claimed about it")
        },

        TestCase("page: an episode with no link yet has no Listen; another kind is a thing to read") { t in
            let pending = TodayReading(title: "Daily episode", kind: "episode", text: "9 min", link: nil)
            let article = TodayReading(title: "A long read on ports", kind: "article", text: "Why harbours\nmove.", link: nil)
            let today = page([pending, article])
            t.expectNil(today.listen)
            t.expectEqual(today.toRead, [Today.Line(text: "A long read on ports", meta: "Article", more: "Why harbours move.")])
            t.expectEqual(today.toReadSource, "from your readings")
            t.expectEqual(today.columnLine, "1 to read")
            t.expectEqual(today.headline, "Good morning. One thing to read, nothing to do here.")
        },

        TestCase("page: an episode's minutes are read from its words, or left out") { t in
            t.expectEqual(page([TodayReading(title: "E", kind: "episode", text: "A 9-min episode", link: "https://example.com/e")]).listen?.text,
                          "Listen · 9 min")
            t.expectEqual(page([TodayReading(title: "E", kind: "episode", text: "Today's news", link: "https://example.com/e")]).listen?.text,
                          "Listen")
            t.expectEqual(page([TodayReading(title: "E", kind: "episode", text: "Today's news", link: "https://example.com/e")]).columnLine,
                          "an episode")
        },

        TestCase("page: a digest in one block keeps its lines; a long sentence is cut at a word") { t in
            let long = String(repeating: "word ", count: 60) + "end. Then more."
            let today = page([TodayReading(title: "D", kind: "digest", text: "First line here\nSecond line here\n\n", link: nil),
                              TodayReading(title: "D2", kind: "digest", text: long, link: nil)])
            t.expectEqual(Array(today.toRead.map(\.text).prefix(2)), ["First line here", "Second line here"])
            let cut = today.toRead[2]
            t.expect(cut.text.hasSuffix("…"), "cut.text.hasSuffix(…)")
            t.expect(cut.text.count <= 161, "one line on the page")
            t.expect(cut.more?.hasSuffix("Then more.") == true, "the rest a touch away")
        },

        // MARK: Since yesterday, from the Registro

        TestCase("since yesterday: the Inbox's FYI of the last day, newest first, never what waits") { t in
            let events = [
                born(item("old", .delivered, at: hours(-30), verified: true)),
                born(item("draft", .readyToTry, project: "blog", at: hours(-6))),
                born(item("cap", .decided, at: hours(-2))),
                born(item("post", .delivered, at: hours(-1))),
                born(item("gone", .delivered, at: hours(-1), verified: true)),
                RegistroEvent(at: hours(-0.5), .closed(item: "gone", reason: .archived, by: "you")),
            ]
            let today = page([], inbox: inbox(needsYou: 1, broken: 1, events: events))
            t.expectEqual(today.sinceYesterday.map(\.text), ["post", "cap", "draft"])
            t.expectEqual(today.sinceYesterday.map(\.meta), ["shop · delivered, not verified", "shop · decided", "blog · ready to try"])
            t.expectEqual(today.headline, "Good morning. The Inbox has 1 to decide, 1 with nobody on it.")
        },

        TestCase("since yesterday: built from the Registro's own fold, through the Inbox") { t in
            let t0 = hours(-3)
            let item = RegistroItem(id: "ship", kind: .delivered, title: "Checkout shipped", owner: ItemOwner(project: "shop"),
                                    account: "personal", author: "agent", source: ItemSource(text: "shipped", via: "report"),
                                    createdAt: t0, verified: true)
            let ask = RegistroItem(id: "q", kind: .question, title: "Publish?", owner: ItemOwner(project: "blog"),
                                   account: "personal", author: "agent", source: ItemSource(text: "?", via: "ask_person"),
                                   createdAt: t0)
            let state = RegistroState(events: [RegistroEvent(at: t0, .created(item)), RegistroEvent(at: t0, .created(ask))])
            let payload = RegistroInboxJSON.payload(RegistroInbox(state: state, context: .init(now: morning, heartbeat: morning)))
            let today = page([], inbox: payload)
            t.expectEqual(today.sinceYesterday.map(\.text), ["Checkout shipped"])
            t.expectEqual(today.headline, "Good morning. The Inbox has 1 to decide.")
        },

        // MARK: Where you left off

        TestCase("left off: the last day's sessions with words, not working, latest first, three at most") { t in
            let sessions = [
                Today.Session(id: "a", name: "blog", status: "ready", lastWords: "the draft is in posts/launch.md", at: hours(-6)),
                Today.Session(id: "b", name: "shop", status: "idle", lastWords: "refunds tested;\nthe webhook retry is next", at: hours(-8.5)),
                Today.Session(id: "c", name: "site", status: "working", lastWords: "running", at: hours(-0.1)),
                Today.Session(id: "d", name: "old", status: "idle", lastWords: "last week", at: hours(-30)),
                Today.Session(id: "e", name: "mute", status: "idle", lastWords: "  ", at: hours(-1)),
                Today.Session(id: "f", name: "notes", status: "idle", lastWords: "saved", at: hours(-10)),
                Today.Session(id: "g", name: "more", status: "idle", lastWords: "one more", at: hours(-11)),
            ]
            let today = page([], sessions: sessions)
            t.expectEqual(today.leftOff.map(\.name), ["blog", "shop", "notes"])
            t.expectEqual(today.leftOff[1].words, "Left at: \"refunds tested; the webhook retry is next\"")
            t.expectEqual(today.leftOff[0].time, "23:45")
        },

        // MARK: What travels

        TestCase("travel: the payload round-trips, versioned; the latest day wins a merge") { t in
            let payload = TodayJSON.Payload(day: "2026-11-28", readings: [digest, weather], skipped: 1)
            let data = Data(TodayJSON.encode(payload).utf8)
            t.expectEqual(try? JSONDecoder().decode(TodayJSON.Payload.self, from: data), payload)
            t.expect(TodayJSON.encode(payload).contains("\"version\":1"), "TodayJSON.encode(payload).contains(version:1)")
            let yesterday = TodayJSON.Payload(day: "2026-11-27", readings: [episode])
            let newer = TodayJSON.Payload(version: TodayJSON.version + 1, day: "2026-11-29", readings: [episode])
            let merged = TodayJSON.merge(["node": payload, "mac": yesterday, "future": newer])
            t.expectEqual(merged?.day, "2026-11-28")
            t.expectEqual(merged?.readings, [digest, weather])
            t.expectEqual(merged?.skipped, 1)
            t.expectNil(TodayJSON.merge([:]))
        },

        TestCase("travel: v1 carries today as a request and a reply of its own") { t in
            let request = try? V1Codec.encode(V1ClientMessage(id: 4, .today))
            if case .success(let message)? = request.map(V1Codec.decodeRequest) {
                t.expectEqual(message.request, .today)
                t.expectEqual(message.id, 4)
            } else {
                t.fail("the today request does not decode")
            }
            let payload = TodayJSON.Payload(day: "2026-11-28", readings: [weather])
            let reply = try? V1Codec.encode(V1ServerMessage(re: 4, .today(payload)))
            t.expectEqual(reply.flatMap { try? V1Codec.decodeReply($0) }, V1ServerMessage(re: 4, .today(payload)))
        },

        TestCase("travel: the Mac's link carries today beside the Inbox; a line without it reads as before") { t in
            let payload = TodayJSON.Payload(day: "2026-11-28", readings: [weather])
            let line = MacNodeLink.encode(NodeToMac(today: payload, at: morning))
            t.expectEqual(line.flatMap { MacNodeLink.decode(NodeToMac.self, $0) }?.today, payload)
            let old = MacNodeLink.encode(NodeToMac(serving: true, at: morning))
            t.expectNil(old.flatMap { MacNodeLink.decode(NodeToMac.self, $0) }?.today)
        },
    ])
}
