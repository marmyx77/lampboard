import Foundation
import LampBoardCore
import TestKit

/// The list as it is looked at: groups, orders, filters, what is put away here, the menu to
/// close. Paperclip's cases of ui/src/lib/attention.test.ts and attention-close.test.ts.
enum InboxDeskSuite {

    typealias Row = RegistroInboxJSON.RowPayload
    static let utc = InboxHideSuite.utc
    /// A Sunday, at noon.
    static let now = utc.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 12))!
    static func ago(_ hours: Double) -> Date { now.addingTimeInterval(-hours * 3600) }
    static let can: Set<String> = ["say", "done", "archive"]

    static func row(_ id: String, kind: ItemKind = .question, project: String = "shop", agent: String = "coder", born: Double = 1, by when: String? = nil,
                    deadline: Date? = nil, stale: ItemStale? = nil, mark: String = "amber", detail: String? = nil, source: String? = nil,
                    verbs: [String] = ["answer", "archive", "keep", "unread", "decide_by", "withdraw", "snooze", "give", "say", "close"]) -> Row {
        let ask: ItemAsk = kind == .problem ? .know : kind == .onlyYou ? .do : .decide
        let group: ItemPlace.Group = ask == .decide ? .decide : ask == .do ? .do : .know
        let facts: [String: Any] = ["openedAt": ago(born).timeIntervalSince1970, "owner": "\(project)/\(agent)", "ownerName": agent, "verbs": verbs, "hand": false]
        let json: [String: Any] = ["id": "lab/" + id, "section": "needsYou", "mark": mark, "title": "Title of \(id)", "project": project, "account": "personal", "count": 1,
                                   "time": ago(born).timeIntervalSince1970, "maybeAnswered": false, "directorUnseen": false, "via": "ask_person", "kind": kind.rawValue,
                                   "options": [["id": "y", "label": "Yes", "recommended": true, "onlyYou": false]], "facts": facts]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        var row = try! decoder.decode(Row.self, from: JSONSerialization.data(withJSONObject: json))
        row.deadline = deadline
        row.detail = detail
        row.place = ItemPlace(ask, .todo, group)
        row.facts?.route = ItemRoute(.live, name: agent, session: "s1")
        row.facts?.decideBy = when.map { ItemTriage(by: $0, at: ago(0.1), who: "mac") }
        row.facts?.stale = stale?.rawValue
        row.facts?.changedAt = ago(born)
        row.facts?.source = source
        return row
    }

    static func done(_ id: String, _ reason: CloseReason, by: String? = "mac", settled: String = "person", name: String? = nil, born: Double = 5, answer: String? = nil,
                     result: String? = nil, at: Double = 1) -> Row {
        var out = row(id, born: born)
        out.section = "history"
        out.closeReason = reason.rawValue
        out.time = ago(at)
        out.facts?.closedBy = by
        out.facts?.answer = answer
        out.facts?.result = result
        let json: [String: Any] = ["by": settled, "at": ago(at).timeIntervalSince1970].merging(name.map { ["name": $0] } ?? [:]) { a, _ in a }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        out.facts?.settled = try! decoder.decode(ItemFacts.Settled.self, from: JSONSerialization.data(withJSONObject: json))
        out.place = ItemPlace(.decide, .done, reason == .answered ? .answered : .closed)
        return out
    }

    static func list(_ rows: [Row], pages: [Row] = [], hides: InboxHides = InboxHides(), _ change: (inout InboxList.Looking) -> Void = { _ in }) -> InboxList {
        var looking = InboxList.Looking()
        change(&looking)
        return InboxList(rows: rows, pages: pages, hides: hides, looking: looking, now: now, calendar: utc)
    }
    static func ids(_ list: InboxList) -> [String] { list.listed.map { String($0.id.dropFirst(4)) } }
    static func heads(_ list: InboxList) -> [String] { list.sections.map { "\($0.title) \($0.rows.count)" } }

    static func item(_ row: Row, can: Set<String> = can, device: ItemPage.Device = .mac) -> InboxItem {
        InboxItem(row, here: .init(now: now, calendar: utc, can: can, device: device))
    }

    static let suite = TestSuite("The list as it is looked at", [

        // theirs: ui/src/lib/attention.test.ts › buildDeskShelves › adds the 'Decide now' shelf only for items with a due decide-by, and never double-buckets them
        // theirs: ui/src/lib/attention.test.ts › buildDeskShelves › groups by arrival with no shelf when nothing has a due deadline
        // theirs: ui/src/lib/attention.test.ts › buildDeskShelves › returns no shelves for an empty desk
        TestCase("Decide now holds what has a deadline, once; the rest by what it asks") { t in
            let rows = [row("a"), row("b", by: "today"), row("c", kind: .onlyYou), row("d", kind: .problem, mark: "red"), row("e", by: "whenever"), row("f", by: "2026-12-04")]
            t.expectEqual(heads(list(rows)), ["Decide now 2", "Decide 2", "Do 1", "Nobody is on it 1"])
            t.expectEqual(list(rows).sections.map(\.note), ["with a deadline", "2", "1", "1"])
            t.expectEqual(ids(list(rows)).count, 6, "each once")
            t.expectEqual(heads(list([row("a")])), ["Decide 1"])
            t.expectEqual(list([]).empty, "Nothing to do.")
        },

        // theirs: server/src/__tests__/attention-service-blockers-and-feed.test.ts › attention service › enriches, filters, paginates, snoozes, and ranks the decide-now feed
        // theirs: ui/src/lib/attention.test.ts › sortAttentionItems › puts newest first by default
        // theirs: ui/src/lib/attention.test.ts › sortAttentionItems › reverses to oldest first
        // theirs: ui/src/lib/attention.test.ts › sortAttentionItems › breaks activity ties by rank (lower rank wins) regardless of order
        // theirs: ui/src/lib/attention.test.ts › sortAttentionItems › does not mutate the input array
        TestCase("The order: deadline first, then what is urgent, then the newest; or only by age; ties as they came") { t in
            let rows = [row("old", born: 9), row("new", born: 1), row("red", born: 5, mark: "red"), row("friday", born: 2, by: "2026-12-04"), row("today", born: 3, by: "today")]
            let groups = InboxGroups(now: now, calendar: utc)
            func order(_ o: InboxView.Order) -> [String] { groups.ordered(rows, o).map { String($0.id.dropFirst(4)) } }
            t.expectEqual(order(.due), ["today", "friday", "red", "new", "old"])
            t.expectEqual(order(.newest), ["new", "friday", "today", "red", "old"])
            t.expectEqual(order(.oldest), ["old", "red", "today", "friday", "new"])
            t.expectEqual(rows.map(\.id).first, "lab/old")
            let same = [row("x", born: 4), row("y", born: 4)]
            for o in InboxView.Order.allCases { t.expectEqual(groups.ordered(same, o).map(\.id), ["lab/x", "lab/y"], o.rawValue) }
            var other = row("z", born: 0.5)
            other.account = "work"
            t.expectEqual(groups.ordered([other] + same, .newest).last?.id, "lab/z", "the person's own account first")
        },

        // theirs: ui/src/lib/attention.test.ts › attentionDateBucket › buckets by rolling calendar-day windows relative to now
        // theirs: ui/src/lib/attention.test.ts › groupAttentionItems › groups by date into fixed Today/Yesterday/This week/Earlier order
        // theirs: ui/src/lib/attention.test.ts › groupAttentionItems › groups by severity in escalation order regardless of input order
        // theirs: ui/src/lib/attention.test.ts › groupAttentionItems › groups by project, keeping a 'No project' bucket for unassigned rows
        // theirs: ui/src/lib/attention.test.ts › groupAttentionItems › groups by type using source labels
        // theirs: ui/src/lib/attention.test.ts › groupAttentionItems › leaves None as one unlabeled group that preserves caller sort order
        // theirs: ui/src/lib/attention.test.ts › groupAttentionItems › returns no groups for an empty list
        TestCase("Seven ways to group it") { t in
            let rows = [row("a", born: 13), row("b", born: 1, mark: "red"), row("c", born: 100, by: "whenever"), row("d", project: "docs", agent: "writer", born: 200), row("e", born: 37)]
            func by(_ g: InboxView.Grouping) -> [String] { heads(list(rows) { $0.desk.grouping = g }) }
            t.expectEqual(by(.when), ["Today 1", "Yesterday 1", "Last 7 days 2", "Older 1"], "whole days, not hours: 13 hours before noon is yesterday")
            t.expectEqual(by(.level), ["Urgent 1", "Normal 3", "Low 1"])
            t.expectEqual(Set(by(.project)), ["shop 4", "docs 1"])
            t.expectEqual(Set(by(.agent)), ["coder 4", "writer 1"])
            t.expectEqual(by(.source), ["Question 5"])
            t.expectEqual(by(.none), ["Everything 5"])
            t.expectEqual(heads(list([]) { $0.desk.grouping = .none }), [])
        },

        // theirs: ui/src/lib/attention.test.ts › filterAttentionItems › returns everything when no filters are active
        // theirs: ui/src/lib/attention.test.ts › filterAttentionItems › searches visible decision context case-insensitively and combines it with filters
        // theirs: ui/src/lib/attention.test.ts › filterAttentionItems › filters by source kind
        // theirs: ui/src/lib/attention.test.ts › filterAttentionItems › filters by severity
        // theirs: ui/src/lib/attention.test.ts › filterAttentionItems › ANDs across dimensions
        TestCase("Filters together with the words, each a chip, and one press shows everything; the badge counts all the same") { t in
            let rows = [row("a", detail: "The Teapot"), row("b", project: "docs", agent: "writer"), row("c", mark: "red"), row("d", project: "docs", mark: "red", source: "lim")]
            t.expectEqual(ids(list(rows)).count, 4)
            t.expectEqual(ids(list(rows) { $0.query = "teapot TITLE" }), ["a"])
            t.expectEqual(ids(list(rows) { $0.query = "writer" }), ["b"], "its agent too")
            t.expectEqual(Set(ids(list(rows) { $0.desk.urgent = true })), ["c", "d"])
            t.expectEqual(ids(list(rows) { $0.desk.urgent = true; $0.desk.project = "docs" }), ["d"])
            t.expectEqual(ids(list(rows) { $0.desk.source = .limit }), ["d"])
            t.expectEqual(ids(list(rows) { $0.desk.agent = "writer" }), ["b"])
            let none = list(rows) { $0.desk.project = "shop"; $0.query = "zebra" }
            t.expectEqual(none.empty, "Nothing matches.")
            t.expectEqual(none.todoCount, 4, "the badge is not what is looked for")
            t.expectEqual(none.tabs.first?.count, 4)
            var desk = InboxView()
            (desk.project, desk.source, desk.urgent, desk.agent, desk.outcome, desk.queue) = ("shop", .question, true, "coder", .answered, .questions)
            t.expectEqual(desk.chips(.todo).map(\.title), ["Project: shop", "From: Question", "Urgent only", "Agent: coder", "Questions"])
            t.expectEqual(desk.chips(.done).map(\.title), ["Project: shop", "From: Question", "Agent: coder", "Outcome: Answered"])
            t.expectEqual(desk.count(.todo), 4)
            for chip in desk.chips(.todo) { t.expect(!desk.without(chip.id).chips(.todo).contains(chip), chip.id) }
            t.expectEqual(desk.clear.chips(.todo), [])
        },

        // theirs: ui/src/lib/attention.test.ts › attention group-by persistence › round-trips explicit grouped choices and treats stale values as None
        // theirs: ui/src/lib/coordinator-attention.test.ts › coordinator attention › reads anything unreadable as its default, field by field
        TestCase("Remembered; what a reader does not know is its default, field by field") { t in
            var desk = InboxView()
            (desk.grouping, desk.order, desk.project, desk.folded, desk.urgent) = (.agent, .oldest, "shop", ["now"], true)
            let data = try! JSONEncoder().encode(desk)
            t.expectEqual(try? JSONDecoder().decode(InboxView.self, from: data), desk)
            let odd = #"{"grouping":"weekday","order":7,"project":"shop","urgent":"yes","folded":["do"],"more":1}"#
            let read = try? JSONDecoder().decode(InboxView.self, from: Data(odd.utf8))
            t.expectEqual(read?.grouping, .kind)
            t.expectEqual(read?.order, .due)
            t.expectEqual(read?.project, "shop")
            t.expectEqual(read?.urgent, false)
            t.expectEqual(read?.folded, ["do"])
            t.expectEqual(try? JSONDecoder().decode(InboxView.self, from: Data("{}".utf8)), InboxView())
        },

        // theirs: ui/src/lib/attention.test.ts › planAttentionRenderRows › allocates the budget across groups in document order
        // theirs: ui/src/lib/attention.test.ts › planAttentionRenderRows › renders everything and reports no more rows when the budget covers the feed
        // theirs: ui/src/lib/attention.test.ts › planAttentionRenderRows › collapsed groups and closed curtains consume no budget and never truncate
        // theirs: server/src/__tests__/attention-service-blockers-and-feed.test.ts › attention service › returns a complete queue snapshot beyond the normal page limit
        TestCase("Fifty are drawn, then fifty more, none missing; a folded group costs nothing") { t in
            let plan = InboxGroups.reveal([("a", 3, false), ("b", 4, false), ("c", 2, false)], limit: 5)
            t.expectEqual(plan.shown, ["a": 3, "b": 2, "c": 0])
            t.expect(plan.more, "plan.more")
            t.expect(!InboxGroups.reveal([("a", 3, false)], limit: 5).more, "!InboxGroups.reveal([('a', 3, false)], limit: 5).more")
            let folded = InboxGroups.reveal([("a", 30, true), ("b", 4, false)], limit: 5)
            t.expectEqual(folded.shown, ["a": 0, "b": 4])
            t.expect(!folded.more, "!folded.more")
            let rows = (0..<300).map { (i: Int) -> Row in row("r\(i)", kind: i % 2 == 0 ? .question : .onlyYou, born: Double(i)) }
            var seen = 0, limit = InboxList.page
            while true {
                let list = InboxDeskSuite.list(rows) { $0.limit = limit }
                t.expectEqual(list.sections.reduce(0) { $0 + $1.rows.count }, min(limit, 300))
                seen = Set(ids(list)).count
                t.expectEqual(list.todoCount, 300, "counted before anything is cut")
                guard list.hasMore else { break }
                limit += InboxList.page
            }
            t.expectEqual(seen, 300)
            let shut = list(rows) { $0.desk.folded = ["decide"] }
            t.expectEqual(shut.sections.map { "\($0.title) \($0.note) \($0.open)" }, ["Decide 150 false", "Do 150 true"])
            t.expectEqual(ids(shut).count, 50, "the keys skip what is folded")
        },

        // theirs: server/src/__tests__/decision-queues-routes.test.ts › decision queues routes › materializes data-backed starter queues from plan, question, and pull-request signals
        // theirs: server/src/__tests__/approval-queue-seeding-work.test.ts › approval queue seeding work › wakes when a work product creates the first PR match
        TestCase("Three kept views, filled by what the items are") { t in
            var pr = row("pr")
            pr.facts?.link = ItemLink("https://example.com/shop/pull/12")
            let plain = row("plain"), role = row("role", kind: .roleProposal, source: "appr")
            let rows = [pr, plain, role]
            t.expectEqual(ids(list(rows) { $0.desk.queue = .pullRequests }), ["pr"])
            t.expectEqual(ids(list(rows) { $0.desk.queue = .approvals }), ["role"])
            t.expectEqual(Set(ids(list(rows) { $0.desk.queue = .questions })), ["pr", "plain"])
            t.expectEqual(InboxView.Queue.allCases.map { list(rows).count(of: $0) }, [1, 1, 2])
        },

        // theirs: ui/src/lib/attention.test.ts › source labels › labels every catalog source kind
        TestCase("Where it comes from: every kind has a source, the engine's own by its identity, a form by what it asks") { t in
            t.expectEqual(AttentionSource.allCases.map(\.label), ["Question", "Approval", "Decision", "Review", "Failed run", "Blocker", "Cut short", "Cap", "Role error",
                                                                  "Account limit", "Machine"])
            func of(_ kind: ItemKind, _ identity: String? = nil, _ request: String? = nil) -> AttentionSource {
                AttentionSource.of(RegistroState(events: [RegistroSuite.ev(0, .created(RegistroSuite.item("q", kind, identity: identity)))])["q"]!, request: request)
            }
            t.expectEqual(of(.question), .question)
            t.expectEqual(of(.question, "exit:executor:nightly"), .failedRun)
            t.expectEqual(of(.problem, "director-down:exit"), .roleError)
            t.expectEqual(of(.problem, "attention:blocker:shop-keys"), .blocker, "lampd's own card of what holds work")
            t.expectEqual(of(.problem, "attention:role-error:shop/support"), .roleError)
            t.expectEqual(of(.question, "executor:failed:t1"), .failedRun)
            t.expectEqual(of(.problem), .machine)
            t.expectEqual(of(.quotaExhausted), .limit)
            t.expectEqual(of(.question, nil, "decision"), .decision)
            t.expectEqual(of(.question, nil, "request_confirmation"), .approval)
            t.expectEqual(of(.delivered), .review)
            for kind in ItemKind.allCases { t.expect(!of(kind).label.isEmpty, kind.rawValue) }
        },

        // theirs: ui/src/lib/attention-close.test.ts › attention close helpers › splits stale cards from current ones, keeping order
        // theirs: ui/src/lib/attention-close.test.ts › attention close helpers › withdraws in bulk only cards with a real withdraw that are not required gates
        TestCase("Nothing new in these: folded at the foot, out of the badge, each with why; withdrawn together only where that is right") { t in
            let rows = [row("live"), row("s1", born: 31 * 24, stale: .aged), row("s2", born: 200, stale: .unowned, verbs: ["answer", "say"]), row("s3", born: 100, stale: .expiring)]
            let shut = list(rows)
            t.expectEqual(heads(shut), ["Decide 1", "Nothing new in these · 3 3"])
            t.expectEqual(ids(shut), ["live"])
            t.expectEqual(shut.todoCount, 1)
            let open = list(rows) { $0.staleOpen = true }
            t.expectEqual(Set(ids(open)), ["live", "s1", "s2", "s3"])
            t.expectEqual(open.line(rows[1]).strong, "Unchanged for 31 days")
            t.expectEqual(open.line(rows[2]).strong, "Nobody on it for 8 days")
            let plan = InboxClose.plan(open.sections.last!.rows) { _ in true }
            t.expectEqual(plan.withdraws.map(\.id), ["lab/s1"])
            t.expectEqual(Set(plan.stays.map(\.id)), ["lab/s2", "lab/s3"], "one that needs its answer never leaves in bulk")
            t.expectEqual(plan.title, "Withdraw 1 of 3")
            t.expectEqual(InboxClose.Plan.said(withdrawn: 2, first: 1, left: 1), "2 withdrawn, 1 closed by somebody first, 1 left: it needs your answer")
            t.expectEqual(InboxClose.plan(open.sections.last!.rows) { _ in false }.withdraws.count, 0, "an older lampd takes none")
        },

        // theirs: ui/src/lib/attention-close.test.ts › attention close helpers › offers withdraw only where the server lists it, and transfer only for interactions
        // theirs: server/src/__tests__/attention-close.test.ts › attentionCloseModes (PAP-749 task 2b) › offers withdraw only where the source has a real withdraw or cancel
        TestCase("The menu to close, per item: what can be done, and what to do instead; nothing of the page is lost in it") { t in
            func titles(_ row: Row, can: Set<String> = can, device: ItemPage.Device = .mac) -> [String] {
                InboxClose(item(row, can: can, device: device)).entries.filter { $0 != .line }.map(\.title)
            }
            t.expectEqual(titles(row("a")), ["Archive until it changes", "Not now…", "I already decided this", "Not mine", "Close it", "Withdraw…"])
            var give = row("b")
            give.facts?.give = [GiveTarget(id: "shop/docs", name: "docs", live: true)]
            t.expect(titles(give).contains("Give to an agent…"), "titles(give).contains('Give to an agent…')")
            var hire = row("hire", kind: .roleProposal, verbs: ["answer", "archive", "say"])
            hire.facts?.noWithdraw = "A proposed role is answered, not withdrawn. Choose No."
            t.expectEqual(InboxClose(item(hire)).entries.last, .noWithdraw("A proposed role is answered, not withdrawn. Choose No."))
            t.expect(!titles(row("d", deadline: now.addingTimeInterval(9000))).contains("Not now…"), "not put past its deadline")
            t.expectEqual(titles(row("a"), can: ["say", "done"]), [], "an older lampd: no menu")
            // Where there is a menu its buttons are in it; where there is none they are where they were.
            func buttons(_ row: Row, can: Set<String> = can, device: ItemPage.Device = .mac) -> [String] { item(row, can: can, device: device).actions.map(\.title) }
            t.expect(!buttons(row("a")).contains("Not now…") && !buttons(row("a")).contains("More"), "!buttons(row('a')).contains('Not now…') && !buttons(row('a')).contains('More')")
            t.expect(buttons(row("a"), can: ["say", "done"]).contains("Not now…") && buttons(row("a"), can: ["say", "done"]).contains("More"), "buttons(row('a'), can: ['say', 'done']).contains('Not now…') && buttons(row('a'), can: ['say', 'done']).contai")
            t.expect(buttons(row("a"), device: .phone).contains("Not now…") && buttons(row("a"), device: .phone).contains("More"), "the phone has no menu yet")
            for button in item(give).more where button.act != .popGive { t.expect(titles(give).contains(button.title), button.title) }
            t.expectEqual(InboxClose.withdrawTitle(item(row("a"))), "Withdraw it. Closed for everyone, coder is told.")
        },

        TestCase("A gift says who had the item when it was read; to an older lampd it says nothing of it") { t in
            var held = row("a")
            let say = InboxSay(.give, text: "Please take this one.", choice: "shop/docs", pressed: now, to: "docs")
            t.expectEqual(say.action(item: "a", on: held, can: can, files: [])?.holder, "")
            held.facts?.holder = "shop/writer"
            t.expectEqual(say.action(item: "a", on: held, can: can, files: [])?.holder, "shop/writer")
            t.expectEqual(say.action(item: "a", on: held, can: ["say"], files: [])?.holder, nil)
        },

        // theirs: ui/src/lib/attention-views.test.ts › attention views › answers Why me? for your own card from the audience reason
        TestCase("Why it is here, in one line; the first that holds") { t in
            t.expectEqual(InboxClose.why(row("a")), "Sent to you.")
            t.expectEqual(InboxClose.why(row("a", kind: .roleProposal)), "New roles are always yours.")
            t.expectEqual(InboxClose.why(row("a", kind: .onlyYou)), "Only you can do it.")
            t.expectEqual(InboxClose.why(row("a", kind: .problem)), "Nobody is responsible for it.")
            t.expectEqual(InboxClose.why(row("a", born: 200, stale: .unowned)), "Nobody took it in 7 days, so it came to you.")
            var mine = row("a")
            mine.facts?.why = "It changes a public address."
            t.expectEqual(InboxClose.why(mine), "It changes a public address.", "its agent's own")
            mine.facts?.cameBackAt = now
            t.expectEqual(InboxClose.why(mine), "It changed, so it is back.")
            t.expectEqual(InboxClose.why(done("a", .answered)), nil)
        },

        // theirs: ui/src/lib/inboxArchiveCache.test.ts › inbox archive cache › restores only the failed archive during overlapping optimistic removals
        // theirs: ui/src/lib/inboxArchiveCache.test.ts › inbox archive cache › filters locally archived issues until confirmed grace expires
        // theirs: ui/src/lib/inboxArchiveCache.test.ts › inbox archive cache › does not let a completed archive release a newer operation's hide flag
        // theirs: ui/src/lib/inboxArchiveCache.test.ts › inbox archive cache › does not expire an in-flight archive before post-settle bounding starts
        TestCase("Put away here: gone at once with Undo in its place, sent after its seconds, and a refused one is back alone") { t in
            let a = row("a"), b = row("b")
            var hides = InboxHides()
            hides.put(a.id, .archive, now: now)
            hides.put(b.id, .withdraw, text: "Old", now: now)
            t.expectEqual(list([a, b], hides: hides).todoCount, 0, "out of the badge at once")
            t.expectEqual(list([a, b], hides: hides).sections.first?.rows.count, 2, "each in its place, for its Undo")
            t.expectEqual(ids(list([a, b], hides: hides)), [], "and none to be chosen")
            t.expectEqual([hides.tomb(a.id), hides.tomb(b.id)], ["Archived", "Withdrawn"])
            t.expect(hides.due(now + 4.9).isEmpty, "hides.due(now + 4.9).isEmpty")
            var undone = hides
            t.expect(undone.undo(a.id), "undone.undo(a.id)")
            t.expectEqual(undone.due(now + 5).map(\.id), [b.id], "nothing of an undone one leaves")
            t.expectEqual(hides.due(now + 5).map(\.id), [a.id, b.id])
            hides.left(a.id, now: now + 5)
            hides.left(b.id, now: now + 5)
            t.expect(!hides.undo(a.id), "it has left")
            t.expectEqual(hides.tomb(a.id), nil)
            hides.fail(b.id, "Its agent has it.")
            t.expect(!hides.hides(b.id) && hides.hides(a.id), "only that one is back")
            t.expectEqual(hides.refused, [b.id: "Its agent has it."])
            // In flight an hour later, with payloads that still show it: hidden, whatever the time.
            hides.heard([a, b], now: now + 3600)
            t.expect(hides.hides(a.id), "hides.hides(a.id)")
            // Its machine does not carry it any more: hidden five seconds against an older payload.
            hides.heard([b], now: now + 3601)
            hides.heard([a, b], now: now + 3602)
            t.expect(hides.hides(a.id), "a late older payload does not bring it back")
            hides.tick(now + 3607)
            t.expect(!hides.hides(a.id), "!hides.hides(a.id)")
            // Pressed again while the first is in flight: the newer stands.
            var twice = InboxHides()
            twice.put(a.id, .archive, now: now)
            twice.left(a.id, now: now + 5)
            twice.put(a.id, .withdraw, now: now + 6)
            twice.heard([], now: now + 7)
            t.expectEqual(twice.tomb(a.id), "Withdrawn", "what came of the first does not free the second")
            t.expectEqual(twice.due(now + 11).map(\.id), [a.id])
            // It changed after it was put away: it is the machine's to show.
            var back = a
            back.facts?.cameBackAt = now + 60
            var changed = InboxHides()
            changed.put(a.id, .archive, now: now)
            changed.left(a.id, now: now + 5)
            changed.heard([back], now: now + 61)
            t.expect(!changed.hides(a.id), "!changed.hides(a.id)")
            // Back in the very second it left: the machine's date is that second, whole.
            var quick = InboxHides()
            quick.put(a.id, .archive, now: now)
            quick.left(a.id, now: now + 5.7)
            quick.heard([], now: now + 5.8)
            var same = a
            same.facts?.cameBackAt = now + 5
            quick.heard([same], now: now + 6.2)
            t.expect(!quick.hides(a.id), "back in the second it left")
            t.expectEqual(quick.nextRelease, nil)
            var later = InboxHides()
            later.put(a.id, .archive, now: now)
            later.left(a.id, now: now + 5)
            later.heard([], now: now + 6)
            t.expectEqual(later.nextRelease, now + 6 + InboxHides.grace, "a timer knows when it lets go")
        },

        // theirs: server/src/__tests__/attention-receipts.test.ts › attention receipts › makes no receipt when the person closes their own card
        // theirs: server/src/__tests__/attention-receipts.test.ts › attention receipts › tells Dotta when Scott withdraws her card: one receipt with the reason, the task unread in Mine, Handled for me
        TestCase("Settled without the person: told once over the list, put away for good, never in the badge") { t in
            let rows = [done("mine", .answered, answer: "Yes"), done("theirs", .resolved, by: "agent:director", settled: "agent", name: "director", result: "Kept 30 days"),
                        done("rule", .notNow, by: "lampd", settled: "rule"), done("back", .superseded, by: "agent:docs", settled: "agent", name: "docs"),
                        done("old", .resolved, settled: "agent", name: "x", at: 8 * 24), done("word", .done)]
            let list = InboxDeskSuite.list(rows)
            t.expectEqual(Set(list.receipts.map { String($0.id.dropFirst(4)) }), ["theirs", "rule", "back"])
            t.expectEqual(list.receipts.first { $0.id == "lab/theirs" }?.text, "director settled \"Title of theirs\" for you")
            t.expectEqual(list.receipts.first { $0.id == "lab/theirs" }?.small, "Kept 30 days, at 11:00")
            t.expectEqual(list.receipts.first { $0.id == "lab/back" }?.text, "docs withdrew \"Title of back\" for you")
            t.expectEqual(list.todoCount, 0)
            t.expectEqual(InboxDeskSuite.list(rows) { $0.desk.told = ["lab/theirs"] }.receipts.count, 2)
            t.expectEqual(InboxDeskSuite.list(rows) { $0.query = "kept" }.receipts.count, 0, "not while something is looked for")
            let many = (0..<30).map { done("m\($0)", .resolved, settled: "agent", name: "x", at: Double($0)) }
            t.expectEqual(InboxDeskSuite.list(many).receipts.count, 20)
        },

        // theirs: ui/src/lib/coordinator-attention.test.ts › coordinator attention › offers Withdrawn, Expired and Closed with task as separate outcome filters
        // theirs: server/src/__tests__/attention-close.test.ts › attentionCloseModes (PAP-749 task 2b) › labels withdrawn, skipped and task-closed history rows by their result outcome
        TestCase("Done: its outcome, its words, its four places, and the archived never among the decided") { t in
            var away = row("away")
            away.place = ItemPlace(.decide, .archived, .archived)
            away.facts?.archivedAt = ago(1)
            away.facts?.archivedBy = "mac"
            var gone = done("gone", .taskClosed, by: "lampd", settled: "rule")
            gone.place = ItemPlace(.decide, .expired, .expired)
            let rows = [done("yes", .answered, answer: "Yes"), done("no", .answered, answer: "No"), done("w", .withdrawn)]
            func look(_ change: (inout InboxList.Looking) -> Void) -> InboxList { list(rows, pages: [away, gone]) { $0.view = .done; change(&$0) } }
            t.expectEqual(Set(ids(look { _ in })), ["yes", "no", "w"])
            t.expectEqual(ids(look { $0.place = .archived }), ["away"])
            t.expectEqual(ids(look { $0.place = .expired }), ["gone"])
            let line = look { $0.place = .archived }.line(away)
            t.expect(line.grey && line.gone, "line.grey && line.gone")
            t.expectEqual(line.under, "Put away by you, comes back if it changes")
            away.facts?.archivedBy = "lampd"
            t.expectEqual(look { _ in }.line(away).under, "Put away by itself: nothing for 90 days")
            t.expectEqual(ids(look { $0.desk.outcome = .withdrawn }), ["w"])
            t.expectEqual(ids(look { $0.desk.outcome = .declined }), ["no"])
            t.expectEqual(ids(look { $0.desk.outcome = .approved }), ["yes"])
            t.expectEqual(look { $0.query = "zebra" }.empty, "Nothing matches.")
            t.expectEqual(look { $0.place = .archived; $0.query = "away" }.listed.count, 1, "what is put away is found by its words")
            var outcomes: [DoneOutcome: [CloseReason]] = [:]
            for reason in [CloseReason.answered, .done, .resolved, .superseded, .recovered, .expiredExecuted, .expiredHeld, .notNow, .archived, .acceptedUnverified, .verified,
                           .undone, .seenInConversation, .given, .taskClosed, .staleTarget, .lapsed, .withdrawn] {
                outcomes[DoneOutcome.of(done("x", reason))!, default: []].append(reason)
            }
            t.expectEqual(outcomes[.expired], [.expiredExecuted, .expiredHeld, .notNow, .taskClosed, .staleTarget, .lapsed])
            t.expectEqual(outcomes[.withdrawn], [.superseded, .withdrawn])
        },

        // Ours (A-A30): no case of Paperclip's at dadbc495 pages the run history; its page is RunHistory's.
        TestCase("Done › Runs: the runs that went wrong, why, what came of it, by the page, a project's alone") { t in
            func run(_ id: String, _ task: String, _ state: RunState, _ minutes: Double, family: String? = nil) -> RunHistory.Run {
                RunHistory.Run(id: id, task: task, state: state, errorFamily: family, at: now.addingTimeInterval(minutes * 60))
            }
            let runs = [run("a#1", "a", .failed, -60), run("a#2", "a", .succeeded, -30), run("b#1", "b", .failed, -20, family: "provider_quota"),
                        run("c#1", "c", .failed, -10), run("d#1", "d", .succeeded, -5)]
            let titles = ["a": "Search index", "b": "Nightly tests", "c": "Price import"], projects = ["a": "docs", "b": "shop", "c": "shop"]
            let page = RunLines.page(runs, tasks: ["c": "done"], titles: titles, projects: projects, query: DoneQuery(limit: 2, view: RunLines.view))
            t.expectEqual(page.rows.map(\.title), ["Price import", "Nightly tests"])
            t.expectEqual(page.rows.map { $0.facts?.result ?? "" }, ["Failed run · Task completed", "Provider usage limit · Run recorded"])
            t.expectEqual(page.rows.first?.view, .runs)
            let next = RunLines.page(runs, tasks: [:], titles: titles, projects: projects, query: DoneQuery(before: page.next, limit: 2, view: RunLines.view))
            t.expectEqual(next.rows.map { $0.facts?.result ?? "" }, ["Failed run · Work resumed"], "none twice, none missing")
            t.expectEqual(RunLines.page(runs, tasks: [:], titles: titles, projects: projects, query: DoneQuery(project: "docs", view: RunLines.view)).rows.map(\.title), ["Search index"])
            t.expectEqual(DoneQuery(view: RunLines.view).problem, nil)
            let shown = list([], pages: page.rows) { $0.view = .done; $0.place = .runs }
            t.expectEqual(shown.listed.map(\.title), ["Price import", "Nightly tests"])
            t.expectEqual(shown.line(page.rows[0]).under, "Failed run · Task completed")
        },

        TestCase("Holds N tasks: said on its row, and what holds the most comes first after the deadlines") { t in
            var keys = row("keys", kind: .onlyYou, born: 26)
            keys.facts?.holds = 4
            var mugs = row("mugs", kind: .onlyYou, born: 5)
            mugs.facts?.holds = 1
            let list = list([mugs, row("plain", kind: .onlyYou, born: 1), keys])
            t.expectEqual(ids(list), ["keys", "mugs", "plain"])
            t.expect(list.line(keys).under.hasSuffix("· holds 4 tasks"), list.line(keys).under)
            t.expect(list.line(mugs).under.hasSuffix("· holds 1 task"), list.line(mugs).under)
        },

        TestCase("lampd's card of what holds work is drawn on its work's own row, once; with no row of its own the card is the row") { t in
            let leaf = row("keys", kind: .onlyYou, born: 26)
            var card = row("blocker-keys-1", kind: .problem, born: 1, mark: "red")
            card.title = "Payment keys holds 4 pieces of work"
            card.facts?.blocks = "keys"
            card.facts?.holds = 4
            var lone = row("blocker-old-1", kind: .problem, born: 2, mark: "red")
            lone.facts?.blocks = "a-task-with-no-row"
            lone.facts?.holds = 2
            let list = list([row("plain", kind: .onlyYou, born: 1), leaf, card, lone])
            t.expectEqual(Set(ids(list)), ["plain", "keys", "blocker-old-1"], "the card goes into its row")
            t.expectEqual(list.held["lab/keys"], 4)
            t.expect(!list.line(leaf).under.contains("holds"), "said once: by its box, not by the row")
            t.expectEqual(ids(list).first, "keys", "and it weighs as the card says")
            t.expectEqual(list.todoCount, 3)
            card.detail = "Checkout on the phone, Subscriptions,  Receipts, Beta 0.9.5"
            let again = InboxDeskSuite.list([leaf, card])
            t.expectEqual(again.holding(leaf)?.count, 4)
            t.expectEqual(again.holding(leaf)?.waits, ["Checkout on the phone", "Subscriptions", "Receipts", "Beta 0.9.5"])
            t.expect(again.holding(card) == nil, "a card is not its own work")
        },

        // theirs: ui/src/lib/attention-obligations.test.ts › folds evidence into its lead and keeps every other card
        // theirs: ui/src/lib/attention-obligations.test.ts › keeps evidence as its own card when its lead is not in the list
        TestCase("One obligation, one row: what comes with a lead is drawn under it and counted once; a lead not in the list leaves its rows alone") { t in
            func joined(_ json: String) -> ItemObligation { try! JSONDecoder().decode(ItemObligation.self, from: Data(json.utf8)) }
            var run = row("run", kind: .problem, born: 1, mark: "red")
            run.facts?.obligation = joined(#"{"lead":"run","evidence":[{"id":"blk","label":"Blocked by this run","title":"Release waits"}]}"#)
            var blk = row("blk", kind: .problem, born: 2, mark: "red")
            blk.facts?.obligation = joined(#"{"lead":"run","evidence":[]}"#)
            var orphan = row("other", kind: .problem, born: 3, mark: "red")
            orphan.facts?.obligation = joined(#"{"lead":"gone","evidence":[]}"#)
            let list = list([run, blk, orphan, row("plain")])
            t.expectEqual(Set(ids(list)), ["run", "other", "plain"])
            t.expectEqual(list.todoCount, 3, "counted once")
            var own = run
            own.account = "-"
            t.expect(!InboxDeskSuite.list([own]).line(own).under.contains("·  -") && !InboxDeskSuite.list([own]).line(own).under.hasSuffix(" · -"), "lampd's own cards name no account")
            t.expectEqual(list.rows.first { $0.id == "lab/run" }?.facts?.obligation?.evidence.map(\.title), ["Release waits"])
            t.expectEqual(list.comesWith(run).map(\.title), ["Release waits"])
            t.expectEqual(list.comesWith(blk).count, 0, "only on its lead")
            var words = run
            words.facts?.obligation = joined(#"{"lead":"run","evidence":[{"id":"blk","label":"Blocked by this run","title":"Release of the docs holds 1 piece of work","detail":"Release of the docs"},{"id":"r2","label":"Also failed","title":"Nightly","detail":"exit 1"}]}"#)
            t.expectEqual(InboxList.comesLines(words).map { $0.title + " | " + $0.detail },
                          ["Release of the docs waits for it | Blocker, goes on when it passes", "Nightly | Also failed, exit 1"], "the mock's words, from lane 8's facts")
            // A form the app draws: under it, its first line, never the terminal's instructions for a form no app draws (A-A22).
            let detail = "· Card draft — the front\n· Card back\n\nNo app draws this yet: answer it in a terminal, with «…» filled in, or say it in words.\n"
                + "One verdict each: approve, reject: lampd item respond --item 'rv' --response '{}'"
            func evidence(_ label: String, _ title: String, _ detail: String) -> ItemObligation {
                let one: [String: Any] = ["lead": "run", "evidence": [["id": "rv", "label": label, "title": title, "detail": detail]]]
                return try! JSONDecoder().decode(ItemObligation.self, from: try! JSONSerialization.data(withJSONObject: one))
            }
            words.facts?.obligation = evidence("Task waiting on this approval", "Judge the loyalty card draft", detail)
            t.expectEqual(InboxList.comesLines(words).map { $0.title + " | " + $0.detail }, ["Judge the loyalty card draft | Task waiting on this approval, Card draft — the front"])
            words.facts?.obligation = evidence("Task in review", "Judge it", "No app draws this yet: answer it in a terminal.\nlampd item respond --item 'rv'")
            t.expectEqual(InboxList.comesLines(words).map(\.detail), ["Task in review"], "nothing but the label when the rest is the terminal's")
            words.facts?.source = "run"; words.facts?.filed = "exit 137 · page /guides/large"
            t.expectEqual(InboxList.machineSaid(words), "exit 137 · page /guides/large")
            t.expectEqual(InboxList.machineSaid(row("plain")), nil, "only a failed run or a role error")
            var merged = blk
            merged.facts?.obligation = joined(#"{"lead":"lab/run","evidence":[]}"#)
            t.expect(!ids(InboxDeskSuite.list([run, merged])).contains("blk"), "a lead its merge already named by machine")
            // A card that is both evidence of a run and what holds a row's work: under the run, and counted on the row.
            var both = row("card", kind: .problem, born: 4, mark: "red")
            both.facts?.blocks = "plain"
            both.facts?.holds = 3
            both.facts?.obligation = joined(#"{"lead":"run","evidence":[]}"#)
            let twice = InboxDeskSuite.list([run, both, row("plain")])
            t.expectEqual(Set(ids(twice)), ["run", "plain"])
            t.expectEqual(twice.held["lab/plain"], 3, "its count is on its work's row all the same")
        },

        TestCase("A limit goes on by itself: in Waiting, and not counted") { t in
            let limit = row("lim", kind: .quotaExhausted, source: "lim")
            var known = limit
            known.place = ItemPlace(.know, .todo, .know)
            t.expectEqual(list([known]).todoCount, 0)
            t.expectEqual(list([known]).sections.count, 0)
            let waiting = list([known]) { $0.view = .waiting }
            t.expectEqual(waiting.sections.map { "\($0.title) · \($0.note)" }, ["Goes on by itself · not counted"])
            var hand = known
            hand.place = ItemPlace(.do, .todo, .do)
            t.expectEqual(list([hand]).todoCount, 1, "one that asks a hand is the person's")
        },

        // theirs: ui/src/lib/inboxOrderPin.test.ts › reconcileInboxOrderPin › restores an archived row to its original position within the tombstone grace window
        TestCase("The list does not move under the hand, by its own sections") { t in
            let rows = (0..<6).map { row("r\($0)", born: Double($0)) }
            let first = list(rows)
            var looking = InboxList.Looking()
            looking.limit = 50
            func held(_ rows: [Row]) -> InboxList { InboxList(rows: rows, looking: looking, now: now, calendar: utc, pin: first.pin) }
            var changed = rows
            changed[5].facts?.openedAt = now + 1
            t.expectEqual(ids(list(changed)).first, "r5", "not held, it would come first")
            t.expectEqual(ids(held(changed)), ids(first))
            let new = row("new", born: 0)
            t.expectEqual(ids(held(changed + [new])).filter { $0 != "new" }, ids(first), "a new one moves none of the others")
            t.expectEqual(ids(held(rows.filter { $0.id != "lab/r2" })), ["r0", "r1", "r3", "r4", "r5"])
        },

        TestCase("While the pointer is on the list, what arrives waits: no row under the pointer moves, «N new» counts it, and it comes once the pointer leaves") { t in
            // Mac round, 04/12 (item 54): a new item came into Decide as the person clicked, and the click opened the row above the one aimed at.
            let rows = [row("q0", born: 3), row("q1", born: 2)] + (0..<4).map { row("d\($0)", kind: .onlyYou, born: Double(4 + $0)) }
            var looking = InboxList.Looking()
            looking.chosen = "lab/q0"
            let first = InboxList(rows: rows, looking: looking, now: now, calendar: utc, pin: nil)
            let came = rows + [row("new", born: 0.5)]
            let free = InboxList(rows: came, looking: looking, now: now, calendar: utc, pin: first.pin)
            t.expect(ids(free) != ids(first) && ids(free).contains("new"), "with the pointer away it takes its place: \(ids(free))")
            let hand = InboxList(rows: came, looking: looking, now: now, calendar: utc, pin: first.pin, steady: true)
            t.expectEqual(ids(hand), ids(first), "under the pointer every row is where it was drawn")
            t.expectEqual(hand.arrived, ["lab/new"], "and the list knows one is waiting")
            // A section all of whose rows are new does not push the others down with its heading either.
            let doing = Array(rows.dropFirst(2))
            let only = InboxList(rows: doing, looking: InboxList.Looking(), now: now, calendar: utc, pin: nil)
            let other = InboxList(rows: doing + [row("new", born: 0.5)], looking: InboxList.Looking(), now: now, calendar: utc, pin: only.pin, steady: true)
            t.expectEqual(other.sections.map(\.id), only.sections.map(\.id), "no new heading under the pointer")
            t.expectEqual(ids(other), ids(only))
            // The item shown is never held back, wherever it comes from.
            var shown = looking
            shown.chosen = "lab/new"
            t.expect(ids(InboxList(rows: came, looking: shown, now: now, calendar: utc, pin: first.pin, steady: true)).contains("new"), "the item shown is drawn")
            // The pointer leaves: it comes, and the rows already drawn keep their order.
            let after = InboxList(rows: came, looking: looking, now: now + 1, calendar: utc, pin: hand.pin)
            t.expect(ids(after).contains("new"), "\(ids(after))")
            t.expectEqual(ids(after).filter { $0 != "new" }, ids(first))
            t.expectEqual(after.arrived, [])
        },

        TestCase("Five hundred rows, looked at every way, inside a frame") { t in
            let rows = (0..<500).map { (i: Int) -> Row in
                let kind: ItemKind = i % 3 == 0 ? .onlyYou : .question
                return row("r\(i)", kind: kind, project: "p\(i % 9)", born: Double(i) / 3, by: i % 11 == 0 ? "today" : nil, detail: "Detail of \(i)")
            }
            var worst = 0.0
            for grouping in InboxView.Grouping.allCases {
                let start = Date()
                for _ in 0..<5 { t.expect(list(rows) { $0.desk.grouping = grouping; $0.query = "detail"; $0.limit = 500 }.listed.count == 500, "list(rows) { $0.desk.grouping = grouping; $0.query = 'detail'; $0.limit = 500 }.listed.count == 500") }
                worst = max(worst, Date().timeIntervalSince(start) / 5)
            }
            // A debug build on a shared machine: the screen's own budget is measured on the Mac.
            t.expect(worst < 0.5, "\(worst) s for one")
        },
    ])
}
