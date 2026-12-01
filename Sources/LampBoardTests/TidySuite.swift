import Foundation
import LampBoardCore
import TestKit

/// Agents putting away the person's cards (D420, A-A14, A-A32): the policy and its typed
/// denials, the pins of a proposal, the buckets of a scan, a card put away with who and why and
/// back when it changes. Paperclip's cases at dadbc495, as they apply to one person.
enum TidySuite {

    typealias R = RegistroSuite

    static func state(_ events: [RegistroEvent]) -> RegistroState { RegistroState(events: events) }
    static let asked = R.ev(0, .created(R.item("c1", .question, project: "shop", options: [ItemOption(id: "y", label: "Yes")])))

    static let suite = TestSuite("Tidy: agents put away the person's cards, under their word (D420)", [

        // theirs: server/src/__tests__/inbox-archive-routes.test.ts › inbox archive routes › returns stable typed denials for unresolved, disabled, allowlist, and low-trust actors
        TestCase("A-A32: open as it comes; disabled, an allowlist without it and an agent nobody can name are refused with their codes") { t in
            t.expectEqual(InboxTidy.Policy.standard.mode, .open, "theirs is open by default, and so is ours (D420)")
            t.expectNil(InboxTidy.refusal(.role("shop/ceo"), under: .standard))
            t.expectNil(InboxTidy.refusal(.conversation, under: .standard))
            t.expectEqual(InboxTidy.refusal(.unknown, under: .standard), .notAllowed, "theirs refuses a low-trust agent whatever the mode")
            t.expectEqual(InboxTidy.refusal(.role("shop/ceo"), under: InboxTidy.Policy(mode: .disabled)), .disabled)
            t.expectEqual(InboxTidy.refusal(.role("shop/ceo"), under: InboxTidy.Policy(mode: .allowlist)), .notAllowed)
            t.expectNil(InboxTidy.refusal(.role("shop/ceo"), under: InboxTidy.Policy(mode: .allowlist, allowed: ["shop/ceo"])))
            t.expectEqual(InboxTidy.refusal(.conversation, under: InboxTidy.Policy(mode: .allowlist, allowed: ["shop/ceo"])), .notAllowed)
            t.expectEqual(InboxTidy.Denial.disabled.rawValue, "inbox_management_disabled")
            t.expectEqual(InboxTidy.Denial.notAllowed.rawValue, "inbox_agent_not_allowed")
            t.expectEqual(InboxTidy.Denial.stale.rawValue, "archive_proposal_stale")
            t.expect(InboxTidy.Denial.disabled.line.hasPrefix("inbox_management_disabled: This person has turned off"), InboxTidy.Denial.disabled.line)
        },

        // theirs: server/src/__tests__/inbox-agent-policy-routes.test.ts › inbox agent policy routes › rejects agent IDs outside allowlist mode
        TestCase("A-A32: names are kept only in an allowlist, once each, in order; what cannot be read is the standard one") { t in
            t.expectEqual(InboxTidy.Policy(mode: .open, allowed: ["shop/ceo"]).allowed, [])
            t.expectEqual(InboxTidy.Policy(mode: .allowlist, allowed: ["shop/qa", " shop/ceo", "shop/qa", ""]).allowed, ["shop/ceo", "shop/qa"])
            let kept = InboxTidy.Policy(mode: .allowlist, allowed: ["shop/qa"])
            t.expectEqual(InboxTidy.Policy.read(kept.json), kept)
            t.expectEqual(InboxTidy.Policy.read("{not json"), .standard)
            t.expectEqual(InboxTidy.Policy.read(nil), .standard)
        },

        // theirs: server/src/__tests__/inbox-archive-routes.test.ts › inbox archive routes › archives for the responsible user with agent/run attribution and resurfaces after new activity
        TestCase("A-A32: put away by an agent with its run, why and road; out of the Inbox; back on new activity with no name left on it") { t in
            var events = [asked, R.ev(1, .tidied(item: "c1", by: "agent:shop/ceo", run: "t1#2", why: "Fixed", how: "open"))]
            let away = state(events)["c1"]?.archive
            t.expectEqual([away?.by, away?.run, away?.why, away?.how], ["agent:shop/ceo", "t1#2", "Fixed", "open"])
            t.expect(away?.byAgent == true, "an agent's")
            t.expect(state(events)["c1"]?.log.contains { $0.text == "Archived by shop/ceo: Fixed" } == true, "\(state(events)["c1"]?.log.map(\.text) ?? [])")
            t.expect(R.inbox(events, now: 2).rows.isEmpty, "not in the Inbox")
            let row = DonePage.of(DoneQuery(view: "archived"), state: state(events), context: .init(now: R.at(2), heartbeat: R.at(2))).rows.first { $0.id == "c1" }
            t.expectEqual(row.map { ItemWords(now: R.at(2)).putAway($0) }, "Put away by shop/ceo, comes back if it changes", "the Archived list says whose")
            let message = ItemMessage(id: "m1", by: "agent", name: "ceo", text: "It broke again", at: R.at(3))
            events.append(R.ev(3, .said(item: "c1", message: message, back: nil)))
            t.expectNil(state(events)["c1"]?.archive, "back by itself")
            t.expectEqual(R.inbox(events, now: 4).rows.map(\.id), ["c1"])
        },

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › binds bulk archive acceptance to the exact signed, versioned manifest
        TestCase("A-A14: a card's pin moves with what it asks, with anything that happens to it, and when it is put away; not when nothing happens") { t in
            let before = state([asked])["c1"]!
            let pinned = ItemSnapshot(before, work: nil, pinned: true)
            t.expect(pinned.print != nil && pinned.activity != nil, "pinned")
            t.expect(!ItemSnapshot(before, work: nil, pinned: true).moved(from: pinned), "the same")
            let message = ItemMessage(id: "m1", by: "agent", name: "ceo", text: "News", at: R.at(3))
            t.expect(ItemSnapshot(state([asked, R.ev(3, .said(item: "c1", message: message, back: nil))])["c1"]!, work: nil, pinned: true).moved(from: pinned), "a message")
            t.expect(ItemSnapshot(state([asked, R.ev(3, .kept(item: "c1", by: "mac"))])["c1"]!, work: nil, pinned: true).moved(from: pinned), "kept since")
            t.expect(ItemSnapshot(state([asked, R.ev(3, .archived(item: "c1", by: "mac"))])["c1"]!, work: nil, pinned: true).moved(from: pinned), "put away since")
            t.expectEqual(ItemSnapshot(pinned.json), pinned, "read back as it was signed")
            t.expect(!ItemSnapshot(before, work: nil).moved(from: ItemSnapshot(before, work: nil)), "unpinned, as before")
        },

        // theirs: .agents/skills/garden-inbox/scripts/garden-inbox.test.mjs › classifies each archive and keep condition into one bucket
        TestCase("A-A32: each card in one bucket: task closed or problem fixed A, quiet B, quiet and holding work C, else D") { t in
            let entry = state([asked])["c1"]!, later = R.at(70 * 1440)
            func bucket(_ e: RegistroState.Entry, closed: Bool = false, holds: Int = 0, now: Date = later) -> String {
                InboxGarden.classify(e, .init(taskClosed: closed, holds: holds), now: now).bucket.rawValue
            }
            t.expectEqual(bucket(entry, closed: true), "A")
            t.expectEqual(bucket(entry), "B")
            t.expectEqual(bucket(entry, holds: 2), "C")
            t.expectEqual(bucket(entry, now: R.at(10)), "D")
            let kept = state([asked, R.ev(1, .kept(item: "c1", by: "mac"))])["c1"]!
            t.expectEqual(bucket(kept, closed: true), "D")
            let only = state([R.ev(0, .created(R.item("o1", .onlyYou, project: "shop")))])["o1"]!
            t.expectEqual(bucket(only, closed: true), "D", "only you can do it")
        },

        // theirs: .agents/skills/garden-inbox/scripts/garden-inbox.test.mjs › keeps candidates when workspace safety inspection fails
        TestCase("A-A32: what cannot be read is a keep") { t in
            let out = InboxGarden.classify(state([asked])["c1"]!, .init(taskClosed: nil, holds: 0), now: R.at(70 * 1440))
            t.expectEqual(out.bucket, .d)
            t.expectEqual(out.reason.code, "inspection_failed")
        },

        // theirs: .agents/skills/garden-inbox/scripts/garden-inbox.test.mjs › unselected candidates start unchecked and are labelled as previously declined
        TestCase("A-A32: A and B start ticked, unless the person left them out before; C never does") { t in
            let a = R.ev(0, .created(R.item("a", .question, project: "shop"))), b = R.ev(0, .created(R.item("b", .question, project: "shop")))
            let all = InboxGarden.scan(state([a, b]).all, look: { .init(taskClosed: $0.item.id == "a", holds: 0) }, declined: ["b"], now: R.at(70 * 1440))
            t.expectEqual(all.map(\.ticked), [true, false])
            t.expectEqual(all.map(\.declinedBefore), [false, true])
        },

        // theirs: .agents/skills/garden-inbox/scripts/garden-inbox.test.mjs › returns only accepted options from the originating scan
        // theirs: .agents/skills/garden-inbox/scripts/garden-inbox.test.mjs › rejects selected ids that were not offered
        TestCase("A-A32: only what was offered is taken, each once") { t in
            t.expectEqual(try? InboxGarden.accepted(["a"], offered: ["a", "b"]), ["a"])
            t.expectThrows(InboxGarden.NotOffered(why: "c was not an option of the proposal")) { _ = try InboxGarden.accepted(["c"], offered: ["a", "b"]) }
            t.expectThrows(InboxGarden.NotOffered(why: "a is chosen twice")) { _ = try InboxGarden.accepted(["a", "a"], offered: ["a"]) }
        },

        TestCase("A-A14: a proposal's effect is read with its cards, at most fifty, each once, strict; its words say each with why") { t in
            func read(_ cards: String, staleness: String = "strict") -> (Decision?, [String]) {
                let json = #"{"kind":"decision","payload":{"version":1,"title":"Put away?","options":[{"id":"archive","label":"Put them away","style":"destructive","effects":[{"type":"archive_cards","item":"a","staleness":"\#(staleness)","cards":\#(cards)}]}]}}"#
                let parsed = (try? JSONDecoder().decode(Engine.JSON.self, from: Data(json.utf8))) ?? .null
                let (request, problems) = ItemRequest.read(parsed)
                if case .decision(let decision)? = request?.payload { return (decision, []) }
                return (nil, problems.map(\.description))
            }
            let (one, _) = read(#"[{"item":"a","reason":"Old"},{"item":"b","reason":"Fixed","ticked":false}]"#)
            t.expectEqual(one?.items, ["a", "b"])
            t.expectEqual(one?.effects.first?.cards.map(\.ticked), [true, false])
            t.expect(one?.effects.first?.words.contains("a (Old), b (Fixed)") == true, one?.effects.first?.words ?? "")
            t.expectNil(read(#"[{"item":"a","reason":"Old"},{"item":"a","reason":"Old"}]"#).0, "twice")
            t.expectNil(read("[" + (0...50).map { #"{"item":"x\#($0)","reason":"r"}"# }.joined(separator: ",") + "]").0, "fifty-one")
            t.expectNil(read(#"[{"item":"a","reason":"Old"}]"#, staleness: "lenient").0, "strict only")
            t.expectNil(read(#"[{"item":"a"}]"#).0, "a reason each")
        },
    ])
}
