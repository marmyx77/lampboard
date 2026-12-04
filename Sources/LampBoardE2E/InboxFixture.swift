import Foundation
import LampBoardCore

/// The approved mock's seventeen open items and its five others, in shape and in
/// number, with names of nobody: what each kind asks, in every form the mock draws.
enum InboxFixture {

    static let director = GiveTarget(id: "shop/director", name: "director", live: true)
    static let keeper = GiveTarget(id: "node/keeper", name: "keeper", live: true)

    /// The director runs, marketing's conversation does not, the node and the mail have none.
    static let routes: [String: ItemRoute] = [
        "shop": ItemRoute(.live, name: "director", session: "d1e2f3a4-2222-4aaa-8bbb-000000000009", folder: "/work/shop"),
        "blog": ItemRoute(.rest, name: "blog", session: "d1e2f3a4-2222-4aaa-8bbb-000000000008", folder: "/work/blog"),
        "node": ItemRoute(.none, name: "node", why: "node has no conversation"),
        "mail": ItemRoute(.none, name: "mail", folder: "/work/mail", why: "mail has no conversation"),
    ]
    static let targets: [String: [GiveTarget]] = ["shop": [director, GiveTarget(id: "shop/builder", name: "builder", live: false)], "node": [keeper], "mail": [keeper],
                                                  "blog": [GiveTarget(id: "blog/writer", name: "writer", live: false)]]

    static func item(_ id: String, _ kind: ItemKind, _ project: String, _ title: String, _ detail: String, _ change: (inout RegistroItem) -> Void = { _ in }) -> RegistroItem {
        var item = RegistroItem(id: id, kind: kind, title: title, detail: detail,
                                owner: ItemOwner(project: project, role: project == "shop" ? "director" : nil), account: "personal", author: "agent",
                                source: ItemSource(text: "As it was filed: " + title, via: "lampd item"), createdAt: Date())
        item.edition = 1
        change(&item)
        return item
    }

    static func options(_ pairs: [(String, String, String)], proposed: Bool = true) -> [ItemOption] {
        pairs.enumerated().map { ItemOption(id: $1.0, label: $1.1, recommended: proposed && $0 == 0, detail: $1.2) }
    }

    static func problem(_ id: String, _ title: String, _ detail: String, project: String = "node", _ change: (inout RegistroItem) -> Void = { _ in }) -> RegistroItem {
        item(id, .problem, project, title, detail) {
            $0.identityKey = id
            $0.probeEvery = 1800
            $0.suggested = "node/keeper"
            $0.ifNothing = "When it is full, builds stop writing."
            change(&$0)
        }
    }

    static func fill(_ machine: InboxMachine) {
        machine.routes = routes
        machine.targets = targets
        let token = ItemLink("https://example.com/tokens", title: "the tokens")
        let visit = ItemWindow("15:00-22:00 after the final")
        for item in [
            item("spend", .question, "shop", "Hosting: cap at 60 $ or accept 115 $?", "Cycle to 26 December: 114 $ forecast against 60 $.") {
                $0.options = options([("cap", "Cap at 60 $", "The director cuts the extra logs"), ("ok", "Accept 115 $", "Everything stays on")])
                $0.estimate = 1
                $0.ifNothing = "It goes on at 3.82 $ a day."
                $0.why = "It is a spend."
            },
            item("prs", .question, "blog", "New page: merge or close?", "Two requests have not moved since 7 October.") {
                $0.options = options([("m", "Merge both", "The new page goes live"), ("c", "Close them", "Today's page stays")], proposed: false)
                $0.estimate = 3
                $0.link = ItemLink("https://example.com/pull/442", title: "#442")
                $0.links = [ItemLink("https://example.com/pull/443", title: "#443")!]
            },
            item("trial", .question, "blog", "Who measures the trials?", "47 trials since September.") {
                $0.options = options([("mk", "The blog measures them", "It counts once a day")], proposed: false)
                $0.prior = ItemPrior(item: "x", text: "trials do not come here", at: Date().addingTimeInterval(-86400))
                $0.estimate = 1
            },
            item("vtok", .onlyYou, "shop", "Replace the hosting token", "It was printed in a log.") {
                $0.steps = [ItemStep(text: "Create a token", link: token), ItemStep(text: "Save it", note: "Hidden", command: "gh secret set TOKEN"),
                            ItemStep(text: "Put it in the local file", command: "nano ~/.config/shop.env"), ItemStep(text: "Revoke the old one", link: token)]
                $0.check = "test -f token-old-refused"
                $0.closesWhen = "the old token no longer answers"
                $0.estimate = 5
                $0.notBetween = visit
                $0.related = ["chk"]
                $0.visit = ["chk": "to the host"]
            },
            item("chk", .onlyYou, "shop", "Replace the checks' secret", "Printed with the token.") {
                $0.steps = [ItemStep(text: "Make a random value", command: "openssl rand -hex 32"), ItemStep(text: "Save it", command: "gh secret set CHECK")]
                $0.check = "test -f health"
                $0.estimate = 6
            },
            item("mig", .onlyYou, "shop", "Run migrations 23 and 24", "You already said yes to 23.") {
                $0.steps = [ItemStep(text: "In the project folder", command: "make migrate")]
                $0.check = "test -f tables"
                $0.estimate = 2
                $0.notBetween = visit
            },
            item("gsc", .onlyYou, "shop", "Send two search screenshots", "No hurry.") {
                $0.slots = ["Indexing, Pages: the reasons", "Settings, Crawl stats"]
                $0.link = ItemLink("https://example.com/search", title: "Search Console")
                $0.estimate = 3
            },
            item("names", .onlyYou, "shop", "Set the names never to show", "Comma separated.") {
                $0.steps = [ItemStep(text: "Type them in the terminal", command: "read -rs N")]
                $0.check = "test -f names"
                $0.estimate = 2
            },
            item("login", .onlyYou, "blog", "Log the dashboard in again", "It has no account.") {
                $0.steps = [ItemStep(text: "On the node, once", note: "Use the work account", command: "claude auth login")]
                $0.estimate = 2
            },
            item("ads", .onlyYou, "blog", "Answer 12 decisions", "They have waited a week.") {
                $0.steps = [ItemStep(text: "Open the dashboard and answer", link: ItemLink("https://example.com/board", title: "dashboard"))]
                $0.estimate = 10
            },
            item("gmail", .onlyYou, "mail", "Connect the mail again", "The permission expired.") {
                $0.steps = [ItemStep(text: "Get the link and authorise", command: "authorise --link")]
                $0.estimate = 2
            },
            item("feed", .question, "shop", "Paid live feed: do we pay it?", "It expired on 17 November.") {
                $0.options = options([("no", "Drop it", "Scores stay on the backup")])
                $0.identityKey = "feed"
            },
            item("d1", .question, "shop", "Test: answer from your phone", "A test of the phone's path.") { $0.options = options([("y", "Yes, I see it", "")]) },
            item("yt", .delivered, "shop", "Covers reminder: merged", "No check has seen it work yet.") { $0.link = ItemLink("https://example.com/1095", title: "#1095") },
            item("told", .decided, "shop", "Paid feed: no longer asked", "Decided after your message."),
            item("d2", .question, "shop", "Excluding a keyword", "It had waited since 23 November."),
            item("d3", .question, "shop", "Borders and title bar: keep them?", "The differences left."),
        ] { machine.add(item) }
        let old = Date().addingTimeInterval(-8 * 3600)
        for item in [problem("night", "The night run stopped", "Its restore stage failed."), problem("disk", "The node's disk is at 98%", "25 GB are left."),
                     problem("mac", "The laptop sends nothing", "It is on."), problem("oom", "Out of memory: 11 killed", "All one container.")] {
            machine.add(item, at: old)
            machine.settle((old, .probe(identityKey: item.id, ok: false)), (old.addingTimeInterval(1800), .probe(identityKey: item.id, ok: false)),
                           (Date(), .probe(identityKey: item.id, ok: false)))
        }
        // One cause: two more signs of the night's.
        for sign in ["night-check", "night-service"] {
            machine.add(problem(sign, "The \(sign) is red", ""), at: old)
            machine.settle((old, .joined(item: sign, into: "night", by: "agent")))
        }
        // Answered twenty minutes ago, to nobody: it did not arrive.
        let then = Date().addingTimeInterval(-1200)
        machine.settle((then, .answered(item: "feed", option: nil, text: "We dropped it long ago, why is it still here?", seq: nil, device: "mac")))
        // Answered, picked up, reminded, and no word back.
        let days = Date().addingTimeInterval(-3 * 86400)
        machine.settle((days, .answered(item: "d1", option: "y", text: nil, seq: nil, device: "phone")),
                       (days, .delivery(item: "d1", session: "s", outcome: .sending, detail: nil)),
                       (days, .delivery(item: "d1", session: "s", outcome: .delivered, detail: nil)),
                       (days.addingTimeInterval(60), .picked(item: "d1", session: "s")), (days.addingTimeInterval(7300), .nudged(item: "d1", session: "s")))
        let now = Date()
        machine.settle((now, .resolved(item: "d2", by: "director", result: "A duplicate of an open item.")),
                       (now, .answered(item: "d3", option: nil, text: "keep them", seq: nil, device: "mac")),
                       (now, .resolved(item: "d3", by: "director", result: "Kept.")))
    }
}

extension InboxMachine {
    /// Events at their own times, said to nobody yet.
    func settle(_ pairs: (Date, RegistroEvent.Change)...) {
        for (at, change) in pairs { append(RegistroEvent(at: at, change)) }
    }
}
