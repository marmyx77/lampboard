import Foundation
import LampBoardCore

/// The demo's invented projects, as the approved mock 8 draws them (example.com).
enum DemoPocketData {

    static func at(_ day: Date, _ hour: Int, _ minute: Int, days: Int = 0) -> Date {
        let start = Calendar.current.startOfDay(for: day)
        let moved = Calendar.current.date(byAdding: .day, value: days, to: start) ?? start
        return Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: moved) ?? moved
    }

    /// Over which row of the demo's column each project's name is drawn.
    @MainActor static let rows: [(String, String)] = [
        ("shop", DemoTimeline.key(.build, "api")), ("docs-site", DemoTimeline.key(.mac, "docs-site")), ("events", DemoTimeline.key(.mac, "events")),
    ]
    /// The last has nothing: no goal, no team.
    static let names = ["shop", "docs-site", "events", "invoices"]

    static let goals: [String: Pocket.Goal] = [
        "shop": .init(text: "Sell enough to pay for one more person", measure: "orders a week", current: 143, target: 200, by: "2027-03-31", owner: "director",
                      readings: [.init(143, "Today 08:00, counted by writer"), .init(138, "22 Nov"), .init(121, "15 Nov")],
                      work: [.init("Checkout retry", "coder"), .init("Winter sale page", "design"), .init("Weekly sales note", "recurring, writer")]),
        "docs-site": .init(text: "No question answered twice by hand", measure: "answered by the docs", current: 71, target: 90, by: "2027-06-30", state: .planned, owner: "docs"),
        "events": .init(text: "Everybody gets a seat confirmation in a minute", measure: "in a minute", current: 100, target: 100, state: .achieved, owner: "events",
                        readings: [.init(100, "reached on 12 Nov")]),
    ]

    static func roles(day: Date, how: Set<String>) -> [Pocket.Role] {
        if how.contains("empty") { return [] }
        let session = "demo-api-00002"
        var coder = Pocket.Run(id: "checkout#2", task: "checkout", title: "Checkout retry, tests", started: at(day, 9, 19), live: "npm test: 42 passed, 1 skipped")
        if how.contains("quiet") {
            coder.quiet = 16 * 60
            coder.critical = true
        }
        let changed = at(day, 8, 12)
        return [
            .init("director", machine: "lab", run: .init(id: "sort#1", task: "sort", title: "Sorting today's work", started: at(day, 9, 24), live: "Read 4 notes from coder"),
                  cap: .init(limit: 400, spent: 180), session: session, files: 3, changed: changed),
            .init("coder", boss: "director", machine: "lab", run: coder, cap: .init(limit: 1500, spent: 1210),
                  line: [.init("Price rules, -20%", "after this one", task: "price"), .init("Remove the old importer", "second", task: "importer")], session: session, files: 3, changed: changed),
            .init("qa", boss: "coder", machine: "lab", holds: [.manual, .cap], cap: .init(limit: 600, spent: 600, reached: true, incident: "cap-qa"),
                  line: [.init("Refund test", "waits: qa is paused", task: "refund")], session: session, files: 3, changed: changed),
            .init("writer", boss: "director", machine: "lab", needs: "7 product photos", cap: .init(limit: 300, spent: 92), session: session, files: 3, changed: changed),
            .init("photos", boss: "writer", machine: "lab", life: .failed(.init("Claude on lab is not logged in", signIn: true)),
                  line: [.init("Cut out 7 photos", "waits for the test", task: "cut")], session: session, files: 3, changed: changed),
            .init("design", boss: "director", machine: "desk", life: .testing(passed: ["Folder", "Program", "Account", "Model"], now: "says hello"), session: session, files: 3, changed: changed),
            .init("growth", boss: "director", machine: "lab", life: .proposed(.init(item: "add-growth", why: "Sales come from 3 pages and nobody looks at why people leave.",
                                                                                    does: "Proposes one test a week", reportsTo: "director", agent: "Claude Code", wakes: "Monday 08:00",
                                                                                    cap: 250, by: "director"))),
            .init("support", boss: "director", machine: "lab", life: .stopped(runs: 3, why: "The service said 500.", again: at(day, 9, 41)), session: session, files: 3, changed: changed),
        ]
    }

    static let routines: [Pocket.Routine] = [
        .init("weekly", "Weekly sales note", when: "Every Friday at 17:00", zone: "Rome time", next: "Fri 4 Dec"),
        .init("refund", "A refund came in", when: "When something calls it", next: "4 this week"),
        .init("reviews", "Read reviews", when: "Every day at 08:00", zone: "Rome time", paused: true),
    ]

    static let conversations: [String: [PocketConversation]] = [
        "docs-site": [.init(id: "docs", name: "docs", text: "42 pages built", lamp: .idle, mark: "D", session: "demo-docs-0001"),
                      .init(id: "links", name: "links check", text: "Last run 08:40", lamp: .idle, mark: "L", session: "demo-docs-0001"),
                      .init(id: "index", name: "search index", text: "3 h ago", lamp: .idle, mark: "L", session: "demo-search-05")],
        "events": [.init(id: "events", name: "events", text: "Off-by-one-hour fix", lamp: .working, mark: "D", session: "demo-events-03"),
                   .init(id: "calendar", name: "calendar sync", text: "Yesterday", lamp: .idle, mark: "D", session: "demo-events-03"),
                   .init(id: "reminders", name: "reminders", text: "Retries", lamp: .working, mark: "L", session: "demo-evtz-0010")],
        "invoices": [.init(id: "invoices", name: "invoices", text: "Answer to read", lamp: .ready, mark: "L", session: "demo-billing-6"),
                     .init(id: "rates", name: "tax rates", text: "2 d ago", lamp: .idle, mark: "L", session: "demo-billing-6")],
    ]

    // MARK: - Usage

    static let card = Pocket.Usage(period: .week, tokens: 2460, runs: 114, paid: 4_100_000)
    static let nothing = Pocket.Usage(period: .week, tokens: 0, runs: 0, paid: 0)

    static func usage(_ period: Pocket.Period, day: Date, many: Bool) -> Pocket.Usage {
        let part: Double
        switch period {
        case .fiveHours: part = 0.06
        case .day: part = 0.14
        case .week: part = 1
        case .month: part = 3.6
        }
        func of(_ list: [(String, String, Int)]) -> [Pocket.Spent] { list.map { .init($0.0, $0.1, Int((Double($0.2) * part).rounded())) } }
        let extra = many ? (0..<9).map { ("session \($0 + 1)", "shop", 60 - $0 * 5) } : []
        let days = [470, 720, 660, 980, 830, 260, 410].enumerated().map { Pocket.Day(at(day, 0, 0, days: $0.offset - 6), $0.element) }
        return Pocket.Usage(
            period: period, tokens: Int((3620 * part).rounded()), runs: Int((214 * part).rounded()), paid: Int(4_100_000 * part), days: days,
            by: [.role: of([("coder", "shop", 1210), ("qa", "shop", 600), ("director", "shop", 380), ("events", "events", 340), ("ios", "mobile-app", 300)] + extra),
                 .project: of([("shop", "5 roles", 2460), ("events", "2 sessions", 420), ("mobile-app", "3 sessions", 390)] + extra),
                 .model: of([("opus", "Claude", 2240), ("sonnet", "Claude", 1228), ("default", "Codex", 92)] + extra),
                 .task: of([("Checkout retry", "with 2 sub-tasks, 1 h 52 min", 640), ("Price rules", "41 min", 220)] + extra)],
            accounts: [.init("work@example.com", limits: [.init("work@example.com, 5 hours", percent: 62, again: "12:10"), .init("This week", percent: 48, again: "Thursday"),
                                                          .init("Biggest model", percent: 81, again: "Thursday")], fee: "90 $ a month"),
                       .init("personal@example.com", loggedIn: false)],
            gaps: [.init("Price import, Friday 18:02", "No receipt, at least 40k"), .init("Photos, today 08:31", "No price for its model"), .init("Reindex, today 09:20", "Arrives within 15 min")])
    }

    // MARK: - What is only read

    static let earlier = [PocketLogLine(id: 0, time: "09:18:40", kind: .words, text: "Task given by director")]
    static let log: [PocketLogLine] = [
        .init(id: 1, time: "09:19:40", kind: .tool, text: "Read src/checkout/retry.ts"), .init(id: 2, time: "09:20:58", kind: .tool, text: "Bash npm test"),
        .init(id: 3, time: "09:21:37", kind: .error, text: "1 failed: waits 20 s between tries"), .init(id: 4, time: "09:22:05", kind: .words, text: "The clock was not faked. Fixing it."),
        .init(id: 5, time: "09:24:12", kind: .tool, text: "Bash npm test"), .init(id: 6, time: "09:25:20", kind: .words, text: "42 passed, 1 skipped"),
    ]

    static func instructions(_ role: String) -> PocketFile {
        PocketFile(text: "# \(role)\nYou write the checkout of example.com.\nTests first. Ask before a new dependency.\nSay what you did in three lines.", note: "style.md, examples/checkout.md. Changed on the Mac.")
    }

    static let runs: [PocketEntry] = [
        .init(id: 0, title: "Basket totals", text: "Yesterday 17:40", tag: "finished", tone: .good), .init(id: 1, title: "Nightly tests", text: "Yesterday 09:12", tag: "stopped by you"),
        .init(id: 2, title: "Price import", text: "Friday 18:02", tag: "cap reached", tone: .warn), .init(id: 3, title: "Old importer", text: "Thursday 03:10", tag: "lab restarted", tone: .warn),
    ]
    static let changes: [PocketEntry] = [
        .init(id: 0, title: "Model: sonnet to opus", text: "you, today 08:12"), .init(id: 1, title: "Wakes by task, was every hour", text: "director asked, you said yes"),
        .init(id: 2, title: "Added to the team", text: "you, 12 November"),
    ]
    static let history: [PocketEntry] = [
        .init(id: 0, title: "Finished", text: "Fri 27, 17:00"), .init(id: 1, title: "Skipped: lab was off", text: "Fri 20, 17:00"), .init(id: 2, title: "Failed, then passed", text: "Fri 13, 17:00"),
    ]
}
