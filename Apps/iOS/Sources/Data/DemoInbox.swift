import Foundation
import LampBoardCore

/// The demo's Inbox: one invented machine's Registro (build.example.com), with an
/// item in every state the Inbox draws, of invented projects. The approved mock's
/// own items, in shape and in number (inbox-mock v3).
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

    /// The demo session an item's conversation opens.
    static let conversation = "demo-api-00002"

    /// The director runs, the blog's conversation does not, the node and the mail have none.
    static let routes: [String: ItemRoute] = [
        "shop": ItemRoute(.live, name: "director", session: conversation, folder: "~/work/api"),
        "blog": ItemRoute(.rest, name: "blog", session: "d1e2f3a4-2222-4aaa-8bbb-000000000008", folder: "~/work/blog"),
        "site": ItemRoute(.live, name: "site", session: "demo-docs-0001", folder: "~/work/docs-site"),
        "node": ItemRoute(.none, name: "node", why: "node has no conversation"),
        "mail": ItemRoute(.none, name: "mail", why: "mail has no conversation"),
    ]
    static let keeper = GiveTarget(id: "node/keeper", name: "keeper", live: true)
    static let targets: [String: [GiveTarget]] = [
        "shop": [GiveTarget(id: "shop/director", name: "director", live: true), GiveTarget(id: "shop/builder", name: "builder", live: false)],
        "blog": [GiveTarget(id: "blog/writer", name: "writer", live: false)], "node": [keeper], "mail": [keeper],
    ]

    /// What an agent answers to each option, to words, and to a gift.
    static let results: [String: [String: String]] = [
        "spend": ["cap": "Done: the extra logs are off and the home page writes less. I will write tomorrow only if the forecast is over 60 $.",
                  "ok": "Recorded: 115 $ for this cycle. The alarm's threshold moved; I will not ask again before 26 December."],
        "prs": ["m": "Merged #442 and #443. I opened the new page and sent the test form: it works.", "c": "Closed. The check no longer looks for them."],
        "trial": ["mk": "Mine. First count tomorrow at 08:40, in Today."],
    ]
    static let words: [String: String] = [
        "feed": "You are right: it was decided. I removed the alarm and wrote the decision down. I will not ask again.",
        "gsc": "Got both. I will read the reasons and write only if I need you.",
        "trial": "Closed: the 28 November decision stands. The check no longer opens this item.",
    ]
    static let given: [String: String] = [
        "vtok": "I can do step 2 as soon as you have the token. The others need your login.",
        "chk": "I do 1, 2 and 4. The firewall, step 3, is yours.",
        "disk": "I can free 53 GB of caches, which rebuild themselves. Shall I?",
    ]

    static func item(_ id: String, _ kind: ItemKind, _ project: String, _ title: String, _ detail: String, at: Date,
                     _ change: (inout RegistroItem) -> Void = { _ in }) -> RegistroItem {
        var item = RegistroItem(id: id, kind: kind, title: title, detail: detail,
                                owner: ItemOwner(project: project, role: project == "shop" ? "director" : nil), account: "personal", author: "agent",
                                source: ItemSource(text: "As it was filed: " + title, via: "lampd item"), createdAt: at)
        item.edition = 1
        change(&item)
        return item
    }

    private static func options(_ pairs: [(String, String, String)], proposed: Bool = true) -> [ItemOption] {
        pairs.enumerated().map { ItemOption(id: $1.0, label: $1.1, recommended: proposed && $0 == 0, detail: $1.2) }
    }

    /// The whole Registro, as it stood when the demo began.
    /// lampd's own cards (lane 8): a failed run leading the blocked work it holds, and a card of
    /// what holds work drawn on the token's row.
    static func lampdCards(start: Date) -> [RegistroEvent] {
        let at = start.addingTimeInterval(-3 * 3600)
        func card(_ id: String, _ title: String, _ detail: String, _ identity: String, said: String? = nil) -> RegistroEvent {
            var item = RegistroItem(id: id, kind: .problem, title: title, detail: detail, owner: ItemOwner(project: "node", role: "builder"), account: "-",
                                    author: "lampd", source: ItemSource(text: said ?? title, via: ItemSource.executor), createdAt: at, identityKey: identity)
            item.why = "All its tries are used up."
            return RegistroEvent(at: at, .created(item))
        }
        return [card("run", "Search index failed 3 times", "Out of memory each time, at the same page.", "executor:failed:node/builder",
                     said: "exit 137 · page /guides/large · key ••••••"),
                card("rel", "Release of the docs holds 1 piece of work", "Release of the docs", "attention:blocker:rel-task"),
                card("idx", "Search page of the guides holds 1 piece of work", "Search page of the guides", "attention:blocker:idx-task"),
                card("vcard", "Replace the hosting token holds 3 pieces of work", "Deploy of the API, Nightly backup, Status page", "attention:blocker:vtok")]
    }

    static func events(start: Date) -> [RegistroEvent] {
        var out: [RegistroEvent] = []
        func ago(_ hours: Double) -> Date { start.addingTimeInterval(-hours * 3600) }
        func add(_ hours: Double, _ id: String, _ kind: ItemKind, _ project: String, _ title: String, _ detail: String,
                 _ change: (inout RegistroItem) -> Void = { _ in }) {
            let at = ago(hours)
            out.append(RegistroEvent(at: at, .created(item(id, kind, project, title, detail, at: at, change))))
        }
        func then(_ at: Date, _ change: RegistroEvent.Change) { out.append(RegistroEvent(at: at, change)) }
        let tokens = ItemLink("https://example.com/tokens", title: "the tokens"), visit = ItemWindow("15:00-22:00 after the final")

        add(17, "prs", .question, "blog", "The new landing page: merge or close?", "Requests #442 and #443 have not moved since 7 October.") {
            $0.options = options([("m", "Merge both", "The new page and its form go live"), ("c", "Close them", "Today's page stays")], proposed: false)
            $0.estimate = 3
            $0.ifNothing = "The ads keep landing on the old page."
            $0.why = "It changes a public page."
            $0.link = ItemLink("https://example.com/pull/442", title: "#442")
            $0.links = [ItemLink("https://example.com/pull/443", title: "#443")].compactMap { $0 }
        }
        add(17, "trial", .question, "blog", "Who measures the trials?", "47 trials since mid September. None is marked as activated or paying.") {
            $0.options = options([("mk", "blog measures them", "It counts activations and payments once a day")], proposed: false)
            $0.prior = ItemPrior(item: "x", text: "trials do not come here, they stay in the channel.", at: start.addingTimeInterval(-86400))
            $0.estimate = 1
            $0.ifNothing = "Nobody knows whether the ads bring customers."
            $0.why = "No agent owns it."
        }
        add(13, "spend", .question, "shop", "Hosting: cap at 60 $ or accept 115 $?", "Cycle to 26 December: 114 $ forecast against a 60 $ target. Spent so far: 9.53 $.") {
            $0.options = options([("cap", "Cap at 60 $", "The director cuts the extra logs and the home page's writes"), ("ok", "Accept 115 $", "Everything stays on, the alarm closes")])
            $0.estimate = 1
            $0.ifNothing = "It goes on at 3.82 $ a day and the cost alarm stays on. The site is not at risk."
            $0.identityKey = "spend"
            $0.why = "It is a spend."
        }
        add(21, "login", .onlyYou, "blog", "Log the dashboard in again", "The agent that refreshes ads and bank, on the node, has no account any more.") {
            $0.steps = [ItemStep(text: "On the node, once", note: "Use the work account", command: "CLAUDE_CONFIG_DIR=~/.claude-board claude auth login")]
            $0.check = "claude auth status"
            $0.closesWhen = "claude auth status"
            $0.estimate = 2
            $0.ifNothing = "Both dashboards stay frozen."
            $0.why = "It is your login."
        }
        add(17, "ads", .onlyYou, "blog", "Answer 12 ads decisions", "They have waited for more than a week.") {
            $0.steps = [ItemStep(text: "Open the ads dashboard and answer", link: ItemLink("https://example.com/board", title: "dashboard"))]
            $0.check = "test -f answered"
            $0.closesWhen = "none older than 7 days"
            $0.estimate = 10
            $0.ifNothing = "The agents cannot act on those ads."
            $0.why = "The decisions are yours."
        }
        add(9, "mig", .onlyYou, "shop", "Run migrations 0023 and 0024", "You already said yes to 0023.") {
            $0.steps = [ItemStep(text: "In the project folder",
                                 command: "set -a && . ./.env.local && set +a && for f in 0023_checks 0024_rankings; do psql \"$DATABASE_URL\" -f migrations/$f.sql; done")]
            $0.check = "test -f tables"
            $0.closesWhen = "both tables exist"
            $0.estimate = 2
            $0.notBetween = visit
            $0.ifNothing = "The ranking check cannot store its result."
            $0.why = "It touches the production database."
        }
        add(9, "gsc", .onlyYou, "shop", "Send two search console screenshots", "No hurry, one visit. Clicks went from 13 to 84 a day in five days.") {
            $0.slots = ["Indexing, Pages: the reasons", "Settings, Crawl stats"]
            $0.link = ItemLink("https://example.com/search", title: "the search console")
            $0.estimate = 3
            $0.ifNothing = "We cannot say why some pages are skipped."
            $0.why = "The search console is on your account."
        }
        add(9, "gmail", .onlyYou, "mail", "Connect the mail again", "The permission expired on 1 November.") {
            $0.steps = [ItemStep(text: "Get the link and authorise", command: "scripts/authorise.py --link")]
            $0.check = "test -f mail"
            $0.closesWhen = "the next mail read passes"
            $0.estimate = 2
            $0.ifNothing = "No new mail is read."
            $0.why = "It is your login."
        }
        add(1, "vtok", .onlyYou, "shop", "Replace the hosting token", "It was printed in clear in a log on 1 November.") {
            $0.steps = [ItemStep(text: "Create a new token in the second account", link: tokens),
                        ItemStep(text: "Save it", note: "It asks for it hidden", command: "gh secret set HOSTING_TOKEN"),
                        ItemStep(text: "Put it in the local file too", command: "${EDITOR:-nano} ~/.config/shop/hosting.env"),
                        ItemStep(text: "Revoke the old one", note: "After the director has seen a good deploy", link: tokens)]
            $0.check = "test -f token-old-refused"
            $0.closesWhen = "the old token no longer answers"
            $0.estimate = 5
            $0.notBetween = visit
            $0.related = ["chk"]
            $0.visit = ["chk": "to the host"]
            $0.ifNothing = "Whoever saw it can act on the site's hosting."
            $0.why = "It needs your login."
        }
        add(1, "chk", .onlyYou, "shop", "Replace our checks' secret", "It was printed in clear on 1 November, with the hosting token.") {
            $0.steps = [ItemStep(text: "Make a random value", command: "openssl rand -hex 32"), ItemStep(text: "Save it", command: "gh secret set CHECK_TOKEN"),
                        ItemStep(text: "The firewall: rule \"Site health\", same value", link: ItemLink("https://example.com/firewall", title: "the firewall")),
                        ItemStep(text: "Same value in the local file", command: "${EDITOR:-nano} ~/.config/shop/check.env")]
            $0.check = "test -f health"
            $0.closesWhen = "Site health passes with the new value"
            $0.estimate = 6
            $0.notBetween = visit
            $0.ifNothing = "Whoever has it passes the site's firewall."
            $0.why = "It needs your login."
        }
        add(1, "names", .onlyYou, "shop", "Set the names never to show", "Comma separated. They do not show while you type.") {
            $0.steps = [ItemStep(text: "Type them in the terminal", command: "read -rs N; printf '%s' \"$N\" | gh secret set HIDDEN_NAMES")]
            $0.check = "test -f names"
            $0.closesWhen = "the secret exists"
            $0.estimate = 2
            $0.ifNothing = "Site health cannot check that they stay off the site."
            $0.why = "Only you know the names."
        }
        add(13, "feed", .question, "shop", "Paid live feed: do we pay it?", "It expired on 17 November. Scores come from the backup.") {
            $0.options = options([("no", "Drop it", "Scores stay on the backup"), ("pay", "Pay it", "20 $ a month")])
            $0.ifNothing = "The hub keeps calling it and the alarm stays red."
            $0.why = "It was a spend."
        }
        add(75, "d1", .question, "site", "Test: answer from your phone", "A test of the phone's path.") {
            $0.options = options([("y", "Yes, I see it", "")], proposed: false)
        }
        add(1, "yt", .delivered, "shop", "Covers reminder: merged", "#1095 is merged. No check has seen it work yet.") {
            $0.link = ItemLink("https://example.com/pull/1095", title: "#1095")
        }
        add(1.2, "told", .decided, "shop", "Paid live feed: no longer asked", "Decided by the director after your message.")
        add(40, "d2", .question, "site", "Excluding one of the keywords", "The proposal had waited since 23 November.")
        add(4, "d3", .question, "site", "Borders and title bar: keep them?", "The differences left between app and mock.")
        for (id, title, detail, left, suggested) in [
            ("night", "The night run stopped", "Its \"restore\" stage failed at 01:13.", "The nightly copy stays a day behind.", "node/keeper"),
            ("disk", "The node's disk is at 98%", "25 GB are left. The threshold is 70%.", "When it is full the builds stop writing.", "node/keeper"),
            ("mac", "The laptop does not feed the memory", "It is on, but has sent no sessions since 26 November.", "Sessions made there are not remembered.", "node/keeper"),
            ("oom", "Out of memory: 11 processes killed", "All of one database, in the last 24 hours.", "If they were sessions, they do not come back by themselves.", "node/keeper"),
        ] {
            let hours = id == "night" ? 8.0 : 2.0, at = ago(hours)
            add(hours, id, .problem, "node", title, detail) {
                $0.identityKey = id
                $0.probeEvery = 1800
                $0.suggested = suggested
                $0.ifNothing = left
            }
            then(at, .probe(identityKey: id, ok: false))
            then(at.addingTimeInterval(1800), .probe(identityKey: id, ok: false))
            then(start.addingTimeInterval(-240), .probe(identityKey: id, ok: false))
        }
        // One cause: two more signs of the night's.
        for sign in ["night-check", "night-service"] {
            add(8, sign, .problem, "node", "The \(sign) is red", "") {
                $0.identityKey = sign
                $0.probeEvery = 1800
            }
            then(ago(8), .joined(item: sign, into: "night", by: "agent"))
        }
        // Answered twenty minutes ago, and it did not arrive.
        then(start.addingTimeInterval(-1260), .answered(item: "feed", option: nil, text: "We decided long ago to drop it, why is it still to decide?", seq: nil, device: "mac"))
        // Answered, picked up, reminded, and no word back.
        let days = ago(72)
        then(days, .answered(item: "d1", option: "y", text: nil, seq: nil, device: "phone"))
        for outcome in [DeliveryOutcome.sending, .delivered] { then(days, .delivery(item: "d1", session: "s", outcome: outcome, detail: nil)) }
        then(days.addingTimeInterval(60), .picked(item: "d1", session: "s"))
        then(days.addingTimeInterval(7300), .nudged(item: "d1", session: "s"))
        then(ago(24.2), .answered(item: "d2", option: nil, text: "Keep it out", seq: nil, device: "phone"))
        then(ago(24.1), .resolved(item: "d2", by: "site", result: "Closed by the agent: duplicate of an open item."))
        then(ago(2), .answered(item: "d3", option: nil, text: "keep them", seq: nil, device: "mac"))
        then(ago(1.9), .resolved(item: "d3", by: "site", result: "Settled by site, which read your answer in the session."))
        return out.enumerated().sorted { ($0.element.at, $0.offset) < ($1.element.at, $1.offset) }.map(\.element)
    }
}
