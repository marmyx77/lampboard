import Foundation
import LampBoardCore
import TestKit

/// The team pages and the Usage page (mocks 4 and 5) on an instance of their own,
/// under a fake home: what the machine «test» says is drawn, what is pressed is asked
/// of it, and nothing is shown as done before it says so.
enum HubCrewE2ESuite {

    static let now = Date()

    static func live(_ folder: String) -> TeamLive {
        func role(_ slug: String, _ boss: String?) -> TeamLive.Role { .init(slug: slug, name: slug, reportsTo: boss, agent: "claude", how: "wakes by task") }
        return TeamLive(project: "shop", folder: folder, name: "shop", mode: .org, director: "director", account: "work@example.com",
                        roles: [role("director", nil), role("coder", "director"), role("qa", "coder")],
                        proposals: [.init(item: "i1", role: "growth", name: "growth", why: "w", tokens: 250_000, instructions: "Grow.", by: "director")], at: now)
    }

    static var run: CrewRun {
        CrewRun(run: "t#1", task: "t", title: "Checkout retry", state: .running, startedAt: now - 480, wokenBy: "director, by task", wokenAt: now - 480)
    }

    static func crew(holds: [RoleHold] = [.manual, .budget], stopAsked: Date? = nil) -> (CrewTeam, [CrewRolePage]) {
        var coder = CrewRole(slug: "coder")
        coder.run = run
        coder.run?.stopAskedAt = stopAsked
        coder.run?.stopBy = stopAsked == nil ? nil : "mac"
        let qa = CrewRole(slug: "qa", state: .paused, holds: holds)
        var page = CrewRolePage(project: "shop", at: now, role: coder, line: [.init(title: "Price rules", why: "After the run in progress", task: "q1")], may: ["propose": true])
        page.messages = [.init(wake: "w1", text: "Use the new list", by: "you", at: now)]
        return (CrewTeam(project: "shop", at: now, roles: [CrewRole(slug: "director", runsHere: true), coder, qa],
                         drafts: [CrewDraft(id: "d1", revision: 1, fields: ["name": .string("returns")], savedAt: now)]),
                [page, CrewRolePage(project: "shop", at: now, role: qa), CrewRolePage(project: "shop", at: now, role: CrewRole(slug: "director", runsHere: true))])
    }

    static var caps: SpendCaps {
        let policy = BudgetPolicy(id: "c1", scope: .role("shop", "qa"), metric: .tokens, window: .week, zone: "UTC", amount: 600_000)
        var card = SpendCaps.Card(policy: policy, observed: BudgetObserved(ledger: 600_000, windowStart: now - 86_400, windowEnd: now + 86_400), state: "reached", suggested: 900_000)
        card.incident = "i9"
        card.stopped = ["Refund test"]
        return SpendCaps(at: now, cards: [card], scopes: ["project:shop", "role:shop/qa"])
    }

    static func json<T: Encodable>(_ value: T) -> Any {
        (try? V1Codec.encoder().encode(value)).flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? NSNull()
    }

    static func suite(binaryURL: URL, port: UInt16) -> TestSuite {
        let app = AppUnderTest(binaryURL: binaryURL, port: port)
        app.headless = false
        let home = app.home.path
        let shop = "/tmp/lbcrew-e2e-\(app.home.lastPathComponent)/shop"

        app.beforeLaunch = { _ in
            for folder in [home + "/.lampboard", shop] { try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try? encoder.encode(TeamsWire([live(shop)])).write(to: URL(fileURLWithPath: home + "/.lampboard/test-teams.json"))
        }

        func ready() -> Bool {
            if app.isRunning { return true }
            guard (try? app.start()) != nil else { return false }
            return wait(10) { app.raw(method: "POST", path: AppConfig.hubOpenPath, body: #"{"session":"inbox"}"#).status == 204 }
        }
        func wish(_ object: [String: Any]) -> Int {
            let body = (try? JSONSerialization.data(withJSONObject: object)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
            return app.raw(method: "POST", path: AppConfig.hubFilesPath, body: body).status
        }
        func teams() -> [String: Any] {
            let body = app.raw(method: "GET", path: AppConfig.hubPath).body
            return (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])?["teams"] as? [String: Any] ?? [:]
        }
        func shown() -> [String: Any] { teams()["crew"] as? [String: Any] ?? [:] }
        func usage() -> [String: Any] { shown()["usage"] as? [String: Any] ?? [:] }
        func asked() -> [String] { shown()["asked"] as? [String] ?? [] }
        func give(_ holds: [RoleHold] = [.manual, .budget], stopAsked: Date? = nil) {
            let (team, pages) = crew(holds: holds, stopAsked: stopAsked)
            _ = wish(["crew": ["team": json(team), "pages": pages.map { json($0) }, "offline": false, "refuse": "", "silent": [String]()] as [String: Any]])
        }
        func page(_ id: String, _ more: [String: Any] = [:]) { _ = wish(["rolePage": ["root": shop, "id": id].merging(more) { _, b in b }]) }
        func click(_ on: String) { _ = wish(["click": ["on": on]]) }
        func sent() -> [String] { shown()["sent"] as? [String] ?? [] }
        func held() -> Int {
            let body = app.raw(method: "GET", path: AppConfig.hubPath).body
            return (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])?["mainLongestMs"] as? Int ?? 9_999
        }

        return TestSuite("Hub: the team pages and Usage", [

            TestCase("a role's page says its state, its run and what is in line, as the machine says them") { a in
                guard ready() else { return a.fail("no instance") }
                give()
                page("coder")
                a.expect(wait(6) { (shown()["state"] as? [String: String])?["text"] == "working · Checkout retry" }, "\(shown())")
                a.expect((shown()["card"] as? [String])?.first?.hasPrefix("Woken by director at ") == true, "\(shown()["card"] ?? "")")
                a.expectEqual(shown()["line"] as? [String], ["Price rules | After the run in progress"])
                a.expectEqual(shown()["messages"] as? [String], ["you: Use the new list"])
                page("qa")
                a.expect(wait(6) { shown()["holds"] as? [String] == ["Paused by you", "Cap reached"] }, "\(shown())")
            },

            TestCase("an act is asked of the machine and read again; one it refuses is said and nothing is shown as done") { a in
                guard ready() else { return a.fail("no instance") }
                give()
                page("coder")
                a.expect(wait(6) { shown()["state"] != nil }, "\(shown())")
                _ = wish(["roleAct": ["root": shop, "role": "coder", "verb": "stop", "task": "t"]])
                a.expect(wait(6) { asked().contains("stop shop/coder t") }, "\(asked())")
                a.expectEqual((shown()["state"] as? [String: String])?["text"], "working · Checkout retry", "the machine still says it works")
                give(stopAsked: Date())
                a.expect(wait(8) { (shown()["state"] as? [String: String])?["text"] == "stopping…" }, "\(shown())")
                // A team's line goes to the machine «test» whole, as it would go down `lampd mac-link`.
                _ = wish(["teamAct": ["root": shop, "verb": "role_pause", "role": "qa"]])
                a.expect(wait(6) { (shown()["sent"] as? [String])?.contains { $0.contains("role_pause") && $0.contains("\"qa\"") } == true }, "\(shown()["sent"] ?? "")")
                _ = wish(["crew": ["refuse": "qa was changed meanwhile"]])
                _ = wish(["roleAct": ["root": shop, "role": "qa", "verb": "resume"]])
                a.expect(wait(6) { shown()["refused"] as? String == "qa was changed meanwhile" }, "\(shown())")
                give()
            },

            TestCase("a machine that does not answer: what was last read stays, said old; nothing is sent as if it were there") { a in
                guard ready() else { return a.fail("no instance") }
                give()
                page("qa")
                page("coder")
                a.expect(wait(8) { (shown()["state"] as? [String: String])?["text"] == "working · Checkout retry" }, "\(shown())")
                _ = wish(["crew": ["offline": true]])
                _ = wish(["roleAct": ["root": shop, "role": "coder", "verb": "pause"]])
                a.expect(wait(6) { (shown()["refused"] as? String)?.contains("does not answer") == true }, "\(shown())")
                a.expect(wait(8) { (shown()["problem"] as? String)?.contains("does not answer") == true }, "\(shown())")
                a.expectEqual((shown()["state"] as? [String: String])?["text"], "working · Checkout retry", "as last read")
                give()
            },

            TestCase("the Usage link is red with one stopped; its page has the cap, and a raise goes with its incident") { a in
                guard ready() else { return a.fail("no instance") }
                _ = wish(["spend": ["caps": json(caps)]])
                a.expect(wait(6) { usage()["link"] as? String == "Usage · 1 stopped" }, "\(usage())")
                _ = wish(["usagePage": ["tab": "caps"]])
                a.expect(wait(6) { teams()["page"] as? String == "usage" }, "\(teams()["page"] ?? "")")
                a.expect(wait(6) { (usage()["cards"] as? [String]) == ["qa | Reached, stopped | 600k of 600k tokens a week"] }, "\(usage())")
                _ = wish(["capAct": ["verb": "raise", "incident": "i9", "amount": "900000"]])
                a.expect(wait(6) { (usage()["asked"] as? [String])?.contains("raise") == true }, "\(usage())")
                _ = wish(["crew": ["refuse": "less than what is spent"]])
                _ = wish(["capAct": ["verb": "raise", "incident": "i9", "amount": "1"]])
                a.expect(wait(6) { usage()["refused"] as? String == "less than what is spent" }, "\(usage())")
                _ = wish(["crew": ["refuse": ""]])
            },

            // D404, E-W21: what wakes a role is the machine's clock and switch, drawn as it says them.
            TestCase("a role's Wakes: its clock's next ring, its caps of the day, and why it does not start; the team's switch says what lampd does") { a in
                guard ready() else { return a.fail("no instance") }
                var (team, pages) = crew()
                team.rolesRun = false
                team.engineOn = true
                var clock = CrewClock(setting: .init(every: 15, onlyWithWork: true, dailyRuns: 5, dailyCents: 100), next: now + 600, last: now - 300, runsToday: 2, centsToday: 12)
                pages[0].clock = clock
                pages[0].startsBy = "Only the director starts by itself: turn on «Roles start by themselves» on the team's page"
                _ = wish(["crew": ["team": json(team), "pages": pages.map { json($0) }, "offline": false, "refuse": "", "silent": [String]()] as [String: Any]])
                // The team's page reads the team, and its switch.
                _ = wish(["projectPage": ["root": shop]])
                Thread.sleep(forTimeInterval: 1.5)
                page("coder")
                a.expect(wait(8) { (shown()["wakes"] as? [String: String])?["clock"]?.hasPrefix("Every 15 min · only with work of its own · next ") == true }, "\(shown()["wakes"] ?? "")")
                a.expectEqual((shown()["wakes"] as? [String: String])?["today"], "2 of 5 runs, 12 of 100 cents")
                a.expect((shown()["wakes"] as? [String: String])?["startsBy"]?.contains("Roles start by themselves") == true, "\(shown()["wakes"] ?? "")")
                a.expect(wait(8) { shown()["rolesRun"] as? String == "Only the director starts by itself; the other roles' wakes wait." }, "\(shown()["rolesRun"] ?? "")")
                clock.cappedUntil = now + 3600
                pages[0].clock = clock
                _ = wish(["crew": ["pages": pages.map { json($0) }] as [String: Any]])
                page("coder")
                a.expect(wait(8) { (shown()["wakes"] as? [String: String])?["today"]?.contains("nothing starts it before") == true }, "\(shown()["wakes"] ?? "")")
                // A pause for a picture of the page, when one is asked for.
                if let seconds = ProcessInfo.processInfo.environment["LAMPBOARD_E2E_PICTURE_PAUSE"].flatMap(Double.init) {
                    _ = wish(["projectPage": ["root": shop]]); Thread.sleep(forTimeInterval: seconds / 2)
                    page("coder"); Thread.sleep(forTimeInterval: seconds / 2)
                }
                give()
            },

            // Clicks of real events, not wishes: what the person presses is what goes (verifier five).
            TestCase("clicked: the Log's Tools, Errors and Load earlier ask what they say; a proposal's «Add it to the team» sends its yes") { a in
                guard ready() else { return a.fail("no instance") }
                give()
                let at = now - 300
                let entries = (1...14).map { n in RunLogEntry(seq: n, at: at + Double(n), kind: n % 4 == 0 ? .tool : .say, text: "line \(n)", tool: n % 4 == 0 ? "Read" : nil) }
                _ = wish(["crew": ["log": json(RunLogPage(run: "t#1", attempt: 1, state: .complete, entries: entries, asOf: now, keptDays: 30))]])
                page("coder", ["tab": "log"])
                a.expect(wait(8) { asked().contains { $0.hasPrefix("log shop/coder t#1 show=all") } }, "\(asked())")
                click("log show Tools")
                a.expect(wait(8) { asked().contains { $0.contains("show=tools") } }, "Tools clicked: \(asked().suffix(4))")
                click("log show Errors")
                a.expect(wait(8) { asked().contains { $0.contains("show=errors") } }, "Errors clicked: \(asked().suffix(4))")
                click("log show All")
                a.expect(wait(8) { asked().last { $0.hasPrefix("log ") }?.contains("show=all") == true }, "All clicked: \(asked().suffix(4))")
                click("log Load earlier")
                a.expect(wait(8) { asked().contains { $0.contains("before=5") } }, "Load earlier clicked: \(asked().suffix(4))")
                page("proposal:i1")
                a.expect(wait(6) { (teams()["page"] as? String)?.hasSuffix("#proposal:i1") == true }, "\(teams())")
                Thread.sleep(forTimeInterval: 1)
                click("proposal Add it to the team")
                a.expect(wait(8) { sent().contains { $0.contains("\"i1\"") && $0.contains("\"add\"") } }, "Add clicked: \(sent())")
            },

            // hub-stress's budget (D161): no step of real use holds the main thread past 400 ms.
            TestCase("each team page and each tab of Usage answers within the Hub's budget, step by step") { a in
                guard ready() else { return a.fail("no instance") }
                give()
                _ = wish(["spend": ["caps": json(caps)]])
                let steps: [(String, [String: Any])] = [
                    ("the team", ["projectPage": ["root": shop]]),
                    ("coder", ["rolePage": ["root": shop, "id": "coder"]]),
                    ("coder's log", ["rolePage": ["root": shop, "id": "coder", "tab": "log"]]),
                    ("coder's settings", ["rolePage": ["root": shop, "id": "coder", "tab": "settings"]]),
                    ("coder's history", ["rolePage": ["root": shop, "id": "coder", "tab": "history"]]),
                    ("qa", ["rolePage": ["root": shop, "id": "qa"]]),
                    ("Usage", ["usagePage": ["tab": "overview"]]),
                    ("caps", ["usagePage": ["tab": "caps"]]),
                    ("accounts", ["usagePage": ["tab": "accounts"]]),
                    ("not counted", ["usagePage": ["tab": "gaps"]]),
                    ("the team again", ["projectPage": ["root": shop]]),
                ]
                for (what, step) in steps {
                    a.expectEqual(wish(["resetWatch": true]), 204)
                    a.expectEqual(wish(step), 204, what)
                    Thread.sleep(forTimeInterval: 1.5)
                    a.expect(held() < 400, "\(what): main thread held \(held()) ms")
                }
            },

            TestCase("a proposed role, a role being set up, the team as a picture") { a in
                guard ready() else { return a.fail("no instance") }
                give()
                page("proposal:i1")
                a.expect(wait(6) { (teams()["page"] as? String)?.hasSuffix("#proposal:i1") == true }, "\(teams())")
                page("draft:d1")
                a.expect(wait(6) { (teams()["page"] as? String)?.hasSuffix("#draft:d1") == true }, "\(teams())")
                _ = wish(["projectPage": ["root": shop]])
                a.expect(wait(6) { (teams()["page"] as? String)?.hasPrefix("project:") == true }, "\(teams())")
                _ = wish(["teamPicture": ["root": shop]])
                let file = home + "/.lampboard/test-team.png"
                a.expect(wait(6) { (FileManager.default.contents(atPath: file)?.count ?? 0) > 5_000 }, "a picture of it")
            },
        ])
    }

    private static func wait(_ seconds: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.2)
        }
        return condition()
    }
}
