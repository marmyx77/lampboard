import Foundation
import LampBoardCore
import TestKit

/// Put away, put off, taken back, by when, nothing new: what the events make of an item.
enum InboxHideSuite {

    typealias R = RegistroSuite
    typealias M = InboxModelSuite
    static let day = 24.0 * 60
    static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()
    static let options = [ItemOption(id: "a", label: "Keep it"), ItemOption(id: "b", label: "Change it")]
    static func question(_ title: String = "Which of the two?", _ options: [ItemOption] = options, edition: Int? = 1) -> RegistroItem {
        var item = R.item("q", .question, identity: "q", options: options)
        item.title = title
        item.edition = edition
        return item
    }
    static func ev(_ at: Double, _ change: RegistroEvent.Change) -> RegistroEvent { R.ev(at, change) }
    static func state(_ events: [RegistroEvent]) -> RegistroState { RegistroState(events: events) }
    static let asked = ev(0, .created(question()))
    static let away = ev(1, .archived(item: "q", by: "mac"))
    static func again(_ at: Double, _ item: RegistroItem) -> RegistroEvent {
        var item = item
        item.id = "q\(Int(at))"
        return ev(at, .created(item))
    }
    static func page(_ events: [RegistroEvent], _ view: String, _ now: Double) -> [RegistroInboxJSON.RowPayload] {
        DonePage.of(DoneQuery(view: view), state: state(events), context: .init(now: R.at(now), heartbeat: R.at(now))).rows
    }

    static let suite = TestSuite("Put away, and what brings it back", [

        TestCase("The fingerprint is what is asked, and nothing that merely happens to it") { t in
            let print = state([asked])["q"]!.fingerprint
            t.expectEqual(print.count, 32, "32 hex")
            let quiet: [(String, [RegistroEvent])] = [
                ("seen", [ev(2, .seen(item: "q", device: "mac"))]), ("said again", [again(2, question())]), ("given", [ev(2, .given(item: "q", to: "exit/docs"))]),
                ("the person's words", [M.you("m", 2)]), ("read from its conversation", [M.agent("r", 2, read: true)]),
                ("put off", [ev(2, .snoozed(item: "q", until: R.at(90)))]), ("ticked", [ev(2, .ticked(item: "q", step: 0, on: true, by: "mac"))]),
                ("a note", [ev(2, .directorNote(item: "q", text: "Mine"))]), ("by when", [ev(2, .triaged(item: "q", decideBy: "today", by: "mac"))]),
                ("not read", [ev(2, .unread(item: "q", device: "mac"))])]
            for (what, events) in quiet { t.expectEqual(state([asked] + events)["q"]!.fingerprint, print, what) }
            let loud: [(String, [RegistroEvent])] = [
                ("another question", [again(2, question("Which of the three?"))]), ("another option", [again(2, question("Which of the two?", options + [ItemOption(id: "c", label: "Both")]))]),
                ("its agent wrote", [M.agent("r", 2)]), ("its deadline fell", [ev(2, .deadline(item: "q", outcome: .held))])]
            for (what, events) in loud { t.expect(state([asked] + events)["q"]!.fingerprint != print, what) }
            // A problem's probes a hundred times over: the same; back: not.
            let down = [ev(0, .created(R.item("q", .problem, identity: "q", every: 300)))] + (1...5).map { ev(Double($0) * 5, .probe(identityKey: "q", ok: false)) }
            let more = down + (6...105).map { ev(Double($0) * 5, .probe(identityKey: "q", ok: false)) }
            t.expectEqual(state(down)["q"]!.fingerprint, state(more)["q"]!.fingerprint)
            t.expect(state(more + [ev(600, .probe(identityKey: "q", ok: true))])["q"]!.fingerprint != state(more)["q"]!.fingerprint, "its check passes")
        },

        // theirs: server/src/__tests__/attention-current-cards.test.ts › attention current cards › returns a hidden card only when its content changes or it comes to the viewer
        // theirs: server/src/__tests__/inbox-dismissals.test.ts › inbox dismissals › honors dismissal timestamps and resurfaces approvals with newer activity
        TestCase("Archived it is in no list and closes nothing; it is back the day it changes, and not before") { t in
            t.expectEqual(M.place([asked, away], 2), "nowhere", "not carried: an older app never sees it in To do")
            t.expect(state([asked, away])["q"]!.isOpen, "still open, still the agent's question")
            t.expectEqual(page([asked, away], "archived", 2).map(\.id), ["q"])
            t.expectEqual(page([asked, away], "done", 2).count, 0, "not decided, so not in Done's own list")
            t.expectEqual(RegistroInboxJSON.payload(M.inbox([asked, away], 2)).counts?.todo, 0, "out of the badge")
            t.expectEqual(M.inbox([asked, away], 2).pending, 0, "and counted nowhere else")
            t.expectEqual(M.place([asked, away, again(40 * day, question())], 41 * day), "nowhere", "the same words again")
            t.expectEqual(M.place([asked, away, M.you("m", 5)], 6), "nowhere", "their own words do not bring it back")
            let back = [asked, away, again(2 * day, question("Which of the two, by Friday?"))]
            t.expectEqual(M.place(back, 2 * day + 1), "todo/decide")
            t.expectEqual(M.row(back, 2 * day + 1)?.facts?.cameBackAt, R.at(2 * day), "and says so")
            t.expectEqual(M.place([asked, away, M.agent("r", 5)], 6), "todo/decide", "its agent wrote to the person")
            t.expectEqual(M.place([asked, away, ev(3, .restored(item: "q", by: "mac"))], 4), "todo/decide")
            t.expectEqual(page([asked, away, ev(3, .restored(item: "q", by: "mac"))], "archived", 4).count, 0)
        },

        TestCase("An answer still reaches it, and nothing said on it is lost") { t in
            let answered = [asked, away, M.answered(5)]
            t.expectEqual(M.place(answered, 6), "waiting/agent")
            t.expectEqual(state(answered)["q"]!.archive, nil)
            let opened = answered + [ev(7, .changed(item: "q", by: "mac"))]
            t.expectEqual(M.place(opened, 8), "todo/decide", "taken back, it is in front of them, not away")
            // Words that did not arrive are never away with it.
            let stuck = [asked, M.you("m", 0.5)] + [ev(0.6, .carried(item: "q", message: "m", session: "s1", outcome: .sending, detail: nil)), away]
            t.expectEqual(M.place(stuck, 3 * 60), "waiting/stuck")
        },

        // theirs: server/src/__tests__/attention-current-cards.test.ts › attention current cards › brings a hidden card back only on an important change
        // theirs: server/src/__tests__/attention-service-blockers-and-feed.test.ts › attention service › hides snoozed attention rows until snoozedUntil passes, then returns them unconditionally
        // theirs: server/src/__tests__/inbox-dismissals.test.ts › inbox dismissals › snoozes and restores dismissal records through the route
        TestCase("Put off: back at its time, or before when what it asks changes") { t in
            let off = ev(1, .snoozed(item: "q", until: R.at(3 * day)))
            t.expectEqual(M.place([asked, off], 2), "waiting/later")
            t.expectEqual(M.place([asked, off, again(day, question())], day + 1), "waiting/later", "the same again")
            t.expectEqual(M.place([asked, off], 3 * day + 1), "todo/decide")
            let changed = [asked, off, again(day, question("Which of the two?", [options[0]]))]
            t.expectEqual(M.place(changed, day + 1), "todo/decide", "the options changed on Saturday")
            t.expectEqual(M.place([asked, off, M.agent("r", day)], day + 1), "todo/decide", "its agent wrote")
            t.expectEqual(M.place([asked, off, ev(2, .woken(item: "q", by: "mac"))], 3), "todo/decide")
            t.expectEqual(M.place([asked, off, ev(2, .snoozed(item: "q", until: R.at(9 * day)))], 4 * day), "waiting/later", "put off again replaces both")
            t.expectEqual(M.place([asked, off, away], 2), "nowhere", "archived instead")
            t.expectEqual(M.place([asked, away, ev(2, .snoozed(item: "q", until: R.at(3 * day)))], 3), "waiting/later", "put off instead")
        },

        // theirs: server/src/__tests__/attention-current-cards.test.ts › attention stale and change rules (PAP-749 task 2a) › applies the closed-task, decision, 30-day and 7-day rules in order
        TestCase("Nothing new in it: the first of four reasons, by the last important change") { t in
            let now = R.at(0)
            func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86400) }
            func stale(closed: Bool = false, created: Double = 1, expires: Double? = nil, changed: Double = 1, owned: Bool = true) -> ItemStale? {
                ItemStale.of(taskClosed: closed, createdAt: ago(created), expires: expires.map { ago(-$0) }, changedAt: ago(changed), owned: owned, now: now)
            }
            t.expectEqual(stale(), nil)
            t.expectEqual(stale(closed: true), .taskClosed)
            t.expectEqual(stale(closed: true, changed: 60), .taskClosed)
            t.expectEqual(stale(changed: 29), nil)
            t.expectEqual(stale(changed: 30), .aged)
            t.expectEqual(stale(created: 60, changed: 2), nil, "the clock is the last change, not the birth")
            t.expectEqual(stale(changed: 6, owned: false), nil)
            t.expectEqual(stale(changed: 7, owned: false), .unowned)
            t.expectEqual(stale(changed: 31, owned: false), .aged)
            t.expectEqual(stale(created: 5.95, expires: 1, changed: 5.95), .expiring, "85 % of its time")
            t.expectEqual(stale(created: 3.5, expires: 3.5, changed: 3.5), nil)
        },

        TestCase("A-A05 on the item's page: its deadline is its own time (Expires soon), and work that waited on it all closed is «Task closed»; a deadline far off is nothing") { t in
            var due = question()
            due.deadline = R.at(10 * day)
            let events = [ev(0, .created(due))]
            func facts(_ now: Double, closed: Bool = false) -> ItemFacts? {
                var context = RegistroInbox.Context(now: R.at(now), heartbeat: R.at(now))
                context.taskClosed = { _ in closed }
                return RegistroInbox(state: state(events), context: context).rows.first { $0.id == "q" }?.facts
            }
            t.expectNil(facts(day)?.stale, "a tenth of its time")
            t.expectEqual(facts(8.5 * day)?.stale, "expiring", "85 % of its time")
            t.expectEqual(facts(day, closed: true)?.stale, "task_closed")
            t.expectEqual(facts(8.5 * day, closed: true)?.stale, "task_closed", "the first that holds")
        },

        TestCase("Aged a month it is out of the badge, still answerable, and still in To do") { t in
            let row = M.row([asked], 31 * day)!
            t.expectEqual(row.facts?.stale, "aged")
            t.expect(row.isQuiet && row.view == .todo && row.facts?.verbs.contains("answer") == true, "row.isQuiet && row.view == .todo && row.facts?.verbs.contains('answer') == true")
            t.expectEqual(RegistroInboxJSON.payload(M.inbox([asked], 31 * day)).counts?.todo, 0)
            t.expectEqual(RegistroInboxJSON.payload(M.inbox([asked], 29 * day)).counts?.todo, 1)
            t.expectEqual(M.row([asked, M.agent("r", 20 * day)], 31 * day)?.facts?.stale, nil, "its agent wrote since")
        },

        // theirs: server/src/__tests__/approval-retention-work.test.ts › approval retention work › is quiet with no approvals and archives unseen durable approvals at their actual deadline
        // theirs: server/src/__tests__/approval-retention-work.test.ts › approval retention work › disarms on revision and moves the deadline when resubmitted
        // theirs: server/src/__tests__/approval-retention-work.test.ts › approval retention work › honors keep and wakes when an old approval is unkept
        // theirs: server/src/__tests__/approval-retention-work.test.ts › approval retention work › disarms on manual archive and reactivates on revive
        TestCase("Ninety days with nothing new: put away by itself, not answered, its agent told; never a problem, never a kept one") { t in
            func due(_ events: [RegistroEvent], _ now: Double) -> [RegistroEvent] { RegistroSweep.due(state(events), now: R.at(now)) }
            t.expect(due([asked], 90 * day - 1).isEmpty, "due([asked], 90 * day - 1).isEmpty")
            let swept = due([asked], 90 * day)
            t.expectEqual(swept.last?.change, .archived(item: "q", by: "lampd"))
            let after = state([asked] + swept)["q"]!
            t.expect(after.isOpen && after.answer == nil && after.archive?.by == "lampd", "not a yes and not a no")
            t.expectEqual(after.thread.last?.message.what, "outcome", "its agent is told")
            t.expect(due([asked] + swept, 91 * day).isEmpty, "once")
            t.expect(due([asked, ev(5, .kept(item: "q", by: "mac"))], 400 * day).isEmpty, "kept")
            t.expect(due([asked, again(60 * day, question("Another?"))], 100 * day).isEmpty, "asked anew, its time starts over")
            t.expect(!due([asked, again(60 * day, question("Another?"))], 150 * day).isEmpty, "!due([asked, again(60 * day, question('Another?'))], 150 * day).isEmpty")
            t.expect(due([asked, away], 200 * day).isEmpty, "already away")
            let back = [asked] + swept + [ev(95 * day, .restored(item: "q", by: "mac"))]
            t.expect(due(back, 100 * day).isEmpty, "brought back, it has its ninety days again")
            t.expect(!due(back, 186 * day).isEmpty, "!due(back, 186 * day).isEmpty")
            t.expect(due([asked, ev(1, .snoozed(item: "q", until: R.at(300 * day)))], 200 * day).isEmpty, "put off")
            for kind in [ItemKind.problem, .blocked, .decided, .delivered, .readyToTry] {
                let item = R.item("q", kind, identity: "q", every: kind == .problem ? 300 : nil)
                t.expect(!due([ev(0, .created(item))], 400 * day).contains { if case .archived = $0.change { return true }; return false }, "\(kind.rawValue)")
            }
            var dated = question()
            dated.deadline = R.at(500 * day)
            t.expect(due([ev(0, .created(dated))], 400 * day).isEmpty, "one with a deadline")
            let many = (0..<250).map { i -> RegistroEvent in
                var item = question("Question \(i)?")
                item.id = "m\(i)"
                item.identityKey = "m\(i)"
                return ev(0, .created(item))
            }
            t.expectEqual(due(many, 90 * day).count, 200, "a hundred at once, each told")
        },

        // theirs: server/src/__tests__/decision-queues-routes.test.ts › decision queues routes › records agent decide-by, preserves override history, and exposes the board override attribution
        // theirs: server/src/__tests__/decision-queues-routes.test.ts › decision queues routes › serializes concurrent partial triage updates without losing state or reusing a version
        TestCase("By when: an agent says it, the person's stands, and both are there to be read") { t in
            let said = [asked, ev(1, .triaged(item: "q", decideBy: "this_week", by: "agent:events"))]
            let row = M.row(said, 2)!
            t.expectEqual(row.facts?.decideBy?.by, "this_week")
            t.expectEqual(InboxWhen(row).said, "events set it: this week")
            let mine = said + [ev(3, .triaged(item: "q", decideBy: "2026-12-04", by: "mac"))]
            t.expectEqual(M.row(mine, 4)?.facts?.decideBy?.by, "2026-12-04")
            let after = mine + [ev(5, .triaged(item: "q", decideBy: "today", by: "agent:events"))]
            t.expectEqual(M.row(after, 6)?.facts?.decideBy?.by, "2026-12-04", "an agent after the person does not move it")
            t.expectEqual(M.row(after, 6)?.facts?.agentSaid?.by, "today")
            t.expectEqual(InboxWhen(M.row(after, 6)!).said, "events said today, you changed it")
            t.expectEqual(state(after)["q"]!.triage.map(\.by), ["this_week", "today", "2026-12-04"], "nothing is lost")
        },

        // theirs: server/src/__tests__/attention-service-blockers-and-feed.test.ts › attention service › keeps this-week deadlines in the current UTC week
        TestCase("Today ends at midnight and this week on Sunday, in the person's own zone") { t in
            for zone in ["UTC", "Europe/Rome", "America/Los_Angeles", "Pacific/Auckland"] {
                var calendar = Calendar(identifier: .gregorian)
                calendar.timeZone = TimeZone(identifier: zone)!
                func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
                    calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
                }
                func due(_ by: String, _ day: Date) -> Date? { ItemTriage(by: by, at: day, who: "mac").due(calendar: calendar) }
                // A Sunday: this week is that day.
                let sunday = at(2026, 11, 29, 22, 30)
                t.expect(abs(due("today", sunday)!.timeIntervalSince(at(2026, 11, 30))) < 0.01, zone)
                t.expect(abs(due("this_week", sunday)!.timeIntervalSince(at(2026, 11, 30))) < 0.01, zone)
                t.expect(abs(due("this_week", at(2026, 11, 30, 0, 5))!.timeIntervalSince(at(2026, 12, 7))) < 0.01, "from a Monday, \(zone)")
                t.expect(abs(due("2026-12-04", sunday)!.timeIntervalSince(at(2026, 12, 5))) < 0.01, zone)
                t.expectEqual(due("whenever", sunday), nil)
            }
            for bad in ["", "tomorrow", "2026-2-4", "2026-02-31", "04-12-2026", "2026-12-04T10:00"] { t.expect(!ItemTriage.isWhen(bad), bad) }
        },

        TestCase("Withdrawn: closed for everyone, no yes and no no, its agent told, and it opens again") { t in
            let taken = [asked, ev(2, .said(item: "q", message: ItemMessage(id: "w", by: "you", text: "No longer needed", at: R.at(2), device: "mac", what: ItemMessage.withdrawn), back: nil)),
                         ev(2, .closed(item: "q", reason: .withdrawn, by: "mac"))]
            t.expectEqual(M.place(taken, 3), "done/closed")
            t.expectEqual(M.row(taken, 3).map { ItemWords(now: R.at(3), calendar: utc).closed($0) }?.hasSuffix(": \"No longer needed\""), true)
            t.expectEqual(state(taken)["q"]!.answer, nil)
            t.expectEqual(M.row(taken, 3).flatMap { DoneOutcome.of($0) }, .withdrawn)
            t.expectEqual(M.row([asked, M.agent("r", 1)] + taken, 3)?.facts?.result, nil, "what its agent said before is not what came of it")
            t.expectEqual(M.place(taken + [ev(4, .reopened(item: "q", by: "mac"))], 5), "todo/decide")
        },

        TestCase("What cannot be withdrawn says what to do instead") { t in
            let form = RegistroInbox(state: state([asked]), context: .init(now: R.at(1), heartbeat: R.at(1), request: { _ in
                RequestFacts(kind: "request_confirmation", state: "pending")
            }))
            let row = RegistroInboxJSON.payload(form).rows.first { $0.id == "q" }
            t.expect(row?.facts?.verbs.contains("withdraw") == false, "a request is not withdrawn: it is skipped")
            t.expectEqual(row?.facts?.noWithdraw, ItemFacts.requestWithdraw)
            func why(_ kind: ItemKind, _ options: [ItemOption] = []) -> String? {
                state([ev(0, .created(R.item("q", kind, identity: "q", options: options, every: kind == .problem ? 300 : nil)))])["q"]!.withdrawRefusal
            }
            t.expectEqual(why(.question, options), nil)
            t.expectEqual(why(.blocked), nil)
            t.expectEqual(why(.question, [ItemOption(id: "a", label: "Sign", onlyYou: true)]), "It needs your answer. Choose one above.")
            t.expectEqual(why(.roleProposal), "A proposed role is answered, not withdrawn. Choose No.")
            for kind in ItemKind.allCases where ![.question, .blocked].contains(kind) { t.expect(why(kind)?.isEmpty == false, kind.rawValue) }
        },

        TestCase("The dot: new today, or back because it changed, until it is looked at on any device; and marked again") { t in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "UTC")!
            func new(_ events: [RegistroEvent], _ now: Double) -> Bool? { M.row(events, now)?.isNew(now: R.at(now), calendar: calendar) }
            t.expectEqual(new([asked], 1), true)
            t.expectEqual(new([asked, ev(2, .seen(item: "q", device: "phone"))], 3), false, "looked at on the phone")
            t.expectEqual(new([asked, ev(2, .seen(item: "q", device: "phone")), ev(3, .unread(item: "q", device: "mac"))], 4), true)
            t.expectEqual(new([asked, ev(2, .seen(item: "q", device: "phone")), ev(3, .unread(item: "q", device: "mac")), ev(4, .seen(item: "q", device: "mac"))], 5), false)
            t.expectEqual(new([asked], 3 * day), false, "not today's")
            let back = [asked, ev(2, .seen(item: "q", device: "mac")), ev(3, .archived(item: "q", by: "mac")), again(2 * day, question("Another?"))]
            t.expectEqual(new(back, 2 * day + 1), true)
            // Marked unread, the moment it was first seen stands: a deadline counts from it.
            t.expectEqual(state([asked, ev(2, .seen(item: "q", device: "mac")), ev(3, .unread(item: "q", device: "mac"))])["q"]!.seenAt, R.at(2))
        },

        TestCase("A line of an older lampd reads as it did, and these read back as they were written") { t in
            let encoder = JSONEncoder(), decoder = JSONDecoder()
            for change: RegistroEvent.Change in [.archived(item: "q", by: "mac"), .restored(item: "q", by: "mac"), .kept(item: "q", by: "mac"),
                                                 .triaged(item: "q", decideBy: "today", by: "mac"), .unread(item: "q", device: "mac")] {
                let event = ev(1, change)
                t.expectEqual(try? decoder.decode(RegistroEvent.self, from: encoder.encode(event)), event)
            }
            let old = #"{"item":"q","verb":"give","to":"exit/docs"}"#
            t.expectEqual((try? decoder.decode(RegistroAction.self, from: Data(old.utf8)))?.holder, nil)
        },

        TestCase("What a row says of this carries little: two hundred questions grow the line by under 12 KB") { t in
            let many = (0..<200).map { i -> RegistroEvent in
                var item = question("Question \(i)?")
                (item.id, item.identityKey) = ("m\(i)", "m\(i)")
                return ev(0, .created(item))
            }
            let rows = RegistroInboxJSON.payload(M.inbox(many, 1)).rows
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let mine = rows.compactMap { $0.facts }.map { facts -> Int in
                var bare = facts
                (bare.source, bare.seenAt, bare.changedAt, bare.cameBackAt, bare.archivesAt, bare.stale, bare.decideBy) = (nil, nil, nil, nil, nil, nil, nil)
                bare.verbs = facts.verbs.filter { !["archive", "keep", "unread", "decide_by", "withdraw"].contains($0) }
                return (try! encoder.encode(facts)).count - (try! encoder.encode(bare)).count
            }
            t.expect(mine.reduce(0, +) < 12 * 1024, "\(mine.reduce(0, +)) bytes")
            t.expectEqual(rows.first?.facts?.changedAt, nil, "said only when it is not when it opened")
            t.expectEqual(rows.first?.facts?.archivesAt, nil, "said only within its last two months")
        },

        // theirs: server/src/__tests__/issue-blocker-attention.test.ts › issue blocker attention › redacts external wait details from blocked inbox payloads and search
        TestCase("What a machine said of a failure shows no key of it; an agent's own words are as they were") { t in
            let key = "sk-live-" + "0123456789abcdef0123456789abcdef"
            func shown(_ via: String) -> RegistroInboxJSON.RowPayload? {
                var item = R.item("q", .question, via: via, options: options)
                item.detail = "exit 137, api_key=" + key
                item.source.text = "curl -H 'Authorization: Bearer " + key + "'"
                return M.row([ev(0, .created(item))], 1)
            }
            let run = shown("lampd")
            t.expect(run?.detail?.contains(key) == false && run?.detail?.contains("exit 137") == true, run?.detail ?? "")
            t.expect(run?.facts?.filed?.contains(key) == false, run?.facts?.filed ?? "")
            t.expect(shown("lampd item")?.facts?.filed?.contains(key) == false, "as filed, whoever wrote it")
        },

        TestCase("lampd's card of what holds work says which work and how much, from its own identity and words") { t in
            var card = R.item("blocker-keys-1", .question, identity: "attention:blocker:keys")
            card.title = "Payment keys holds 4 pieces of work"
            let facts = M.row([ev(0, .created(card))], 1, "blocker-keys-1")?.facts
            t.expectEqual(facts?.blocks, "keys")
            t.expectEqual(facts?.holds, 4)
            var one = card
            one.title = "Payment keys holds 1 piece of work"
            t.expectEqual(M.row([ev(0, .created(one))], 1, "blocker-keys-1")?.facts?.holds, 1)
        },

        TestCase("Somebody's work that is stopped: in no list of the person's, asked by the page, yours first") { t in
            func blocked(_ id: String, _ waiting: WaitingReason, _ at: Double) -> RegistroEvent {
                var item = R.item(id, .blocked)
                item.waiting = waiting
                return ev(at, .created(item))
            }
            let events = [blocked("q", .dependency, 0), blocked("p", .credential, 1)]
            t.expectEqual(M.place(events, 2), "nowhere")
            let rows = page(events, "blocked", 120)
            t.expectEqual(Set(rows.map(\.id)), ["q", "p"])
            var looking = InboxList.Looking()
            looking.view = .waiting
            let list = InboxList(rows: [], pages: rows, looking: looking, now: R.at(120))
            t.expectEqual(list.sections.map { "\($0.title) \($0.note)" }, ["Blocked, somebody is on it 2"])
            t.expectEqual(list.listed.map(\.id), ["p", "q"])
            t.expectEqual(list.line(list.listed[0]).strong, "Waits for you: a key")
            t.expect(list.line(list.listed[0]).alarm && !list.line(list.listed[1]).alarm, "list.line(list.listed[0]).alarm && !list.line(list.listed[1]).alarm")
            t.expectEqual(list.line(list.listed[1]).strong, "Waits for other work")
            t.expectEqual(list.line(list.listed[1]).right, "stopped 2 h")
            t.expectEqual(list.tabs[1].count, 2, "counted as listed: the tab says what it lists (A-U08)")
        },
    ])
}
