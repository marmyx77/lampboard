import Foundation
import LampBoardCore

/// The demo's Inbox: one invented machine's Registro (build.example.com), with
/// a row of each kind the Inbox draws — broken, a question with a default, one
/// with a step only the person can take, one with no options, FYI, History.
/// What the person does to a row is kept in the demo's world; no network, ever.
enum DemoInbox {
    /// The machine that keeps it: a Linux machine runs `lampd`, a Mac does not.
    static let machine = DemoMachine.build

    /// The day's readings the demo machine leaves for the Today tab (D4).
    static let readings = [
        TodayReading(title: "Morning digest", kind: "digest",
                     text: "The harbour reopens on Monday. Two cranes are back in service.\n\n"
                         + "A bridge closes for a week from Tuesday. Detours are signed.\n\n"
                         + "The library extends its hours. Open until ten on weekdays.",
                     link: "https://example.com/digest"),
        TodayReading(title: "Daily episode", kind: "episode", text: "12 min, the day in brief", link: "https://example.com/episode"),
        TodayReading(title: "Weather", kind: "weather", text: "8° rain from 15:00 · 11° at most", link: nil),
    ]

    /// A row the person answered, cleared or put off.
    struct Gone: Equatable {
        let at: TimeInterval
        let toHistory: Bool
    }

    /// What an item's page draws (`ItemFacts`), as `lampd` would send it.
    private static func facts(owner: String, opened: Date, verbs: [String], more: [String: Any] = [:]) -> [String: Any] {
        ["openedAt": iso(opened), "owner": "\(owner)/director", "ownerName": "director", "verbs": verbs, "hand": false,
         "give": [["id": "\(owner)/director", "name": "director", "live": true], ["id": "\(owner)/builder", "name": "builder", "live": false]]]
            .merging(more) { _, new in new }
    }

    /// - Parameter asked: «I did it» was said of the broken backup: its check says not yet.
    static func payload(start: Date, elapsed: TimeInterval, gone: [String: Gone], asked: Bool = false) -> RegistroInboxJSON.Payload? {
        let now = start.addingTimeInterval(elapsed)
        var rows: [[String: Any]] = []
        func row(_ id: String, _ section: String, _ mark: String, _ title: String, project: String, time: Date,
                 kind: String, extra: [String: Any] = [:]) {
            var value: [String: Any] = [
                "id": id, "section": section, "mark": mark, "title": title, "project": project, "account": "demo",
                "count": 1, "time": iso(time), "maybeAnswered": false, "directorUnseen": false, "kind": kind, "via": "cli",
                "facts": facts(owner: project, opened: section == "needsYou" ? now.addingTimeInterval(-40 * 60) : time,
                               verbs: section == "fyi" ? ["accept_unverified"] : ["answer", "done", "snooze", "give"]),
            ]
            value.merge(extra) { _, new in new }
            if let left = gone[id] {
                guard left.toHistory else { return }
                value["section"] = "history"
                value["mark"] = "grey"
                value["time"] = iso(start.addingTimeInterval(left.at))
                value["closeReason"] = "answered"
                value["deadline"] = nil
            }
            rows.append(value)
        }
        row("backup", "broken", "red", "Nightly backup not written since 06:10", project: "infra",
            time: now.addingTimeInterval(-3.5 * 3600), kind: "problem", extra: [
                "phase": "broken", "count": 2, "detail": "The backup disk answers, and the job is signed out.",
                "facts": facts(owner: "infra", opened: now.addingTimeInterval(-3.5 * 3600), verbs: ["did", "snooze", "give"], more: [
                    "hand": true, "why": "The sign-in is yours.", "step": "backup login --name infra",
                    "check": ["last": iso(now.addingTimeInterval(-240)), "ok": false, "every": 300, "good": 0, "needed": 2, "notYet": asked],
                    "timeline": [["at": iso(now.addingTimeInterval(-3.5 * 3600)), "text": "Reported"],
                                 ["at": iso(now.addingTimeInterval(-3.2 * 3600)), "text": "Still failing after the wait: Broken", "tone": "bad"]],
                ]),
            ])
        let deadline = now.addingTimeInterval(2 * 3600)
        row("merge", "needsYou", "amber", "Merge the search rewrite into main?", project: "search", time: deadline,
            kind: "question", extra: [
                "deadline": iso(deadline),
                "detail": "The benchmark is 12% faster; two flaky tests were skipped.",
                "options": [["id": "merge", "label": "Merge", "recommended": true, "onlyYou": false],
                            ["id": "wait", "label": "Wait for the benchmark", "recommended": false, "onlyYou": false]],
            ])
        row("renew", "needsYou", "amber", "Renew example.com for another year?", project: "site",
            time: now.addingTimeInterval(-40 * 60), kind: "only_you", extra: [
                "options": [["id": "renew", "label": "Renew for 12 €", "recommended": false, "onlyYou": true],
                            ["id": "lapse", "label": "Let it lapse", "recommended": false, "onlyYou": false]],
            ])
        row("key", "needsYou", "amber", "Rotate the staging key on the dashboard", project: "api",
            time: now.addingTimeInterval(-25 * 60), kind: "only_you", extra: [
                "facts": facts(owner: "api", opened: now.addingTimeInterval(-25 * 60), verbs: ["answer", "done", "snooze", "did", "give"], more: [
                    "hand": true, "why": "Keys are yours by rule: no agent holds them.", "step": "keys rotate staging --verify",
                    "link": ["url": "https://example.com/keys", "title": "the dashboard"],
                    "session": ["id": "demo-api-00002", "live": true, "name": "Retry policy"],
                ]),
            ])
        row("docs", "fyi", "grey", "Shipped the docs, version 2.4", project: "docs",
            time: now.addingTimeInterval(-90 * 60), kind: "delivered", extra: ["verified": false])
        row("logo", "history", "grey", "Picked the new logo", project: "site",
            time: now.addingTimeInterval(-26 * 3600), kind: "question", extra: ["closeReason": "answered"])

        let open = rows.filter { ($0["section"] as? String) != "history" }
        let needsYou = open.filter { ($0["section"] as? String) == "needsYou" }.count
        let broken = open.filter { ($0["section"] as? String) == "broken" }.count
        let ordered = ["broken", "needsYou", "fyi", "history"].flatMap { section in
            rows.filter { ($0["section"] as? String) == section }
        }
        let body: [String: Any] = [
            "headline": InboxBoard.headline(needsYou: needsYou, broken: broken), "needsYou": needsYou, "broken": broken,
            "cantCheck": false, "heartbeat": iso(now), "rows": ordered,
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(RegistroInboxJSON.Payload.self, from: data)
    }

    private static func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
}
