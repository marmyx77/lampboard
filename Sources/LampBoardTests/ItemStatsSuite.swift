import Foundation
import LampBoardCore
import TestKit

/// The audit of what was asked and how it left, and what it counts to (D235).
/// Cases of Paperclip's `issue-thread-interactions-telemetry.test.ts` (by line) and
/// `decisions-service.test.ts`, on the Registro's events.
enum ItemStatsSuite {

    typealias R = RegistroSuite

    static let options = [ItemOption(id: "private-a", label: "Private accept label", recommended: true),
                          ItemOption(id: "private-b", label: "Private reject label")]

    static func asked(_ id: String, _ kind: ItemKind = .question, role: String? = "Backend Engineer", rule: String? = nil,
                      options: [ItemOption] = options, steps: Int = 0) -> RegistroEvent {
        var item = R.item(id, kind, role: role, chain: ["private-session"], options: options)
        item.title = "Private title"
        item.detail = "Private details"
        item.rule = rule
        if steps > 0 { item.steps = (0..<steps).map { ItemStep(text: "Private step \($0)") } }
        return R.ev(0, .created(item))
    }

    static func last(_ events: [RegistroEvent]) -> ItemAudit? { ItemAudit.lines(events).last }

    /// Nothing of an item's content, and no id, is in the audit.
    static func clean(_ events: [RegistroEvent], _ t: Assertions) {
        let encoder = JSONEncoder()
        let text = String(decoding: (try? encoder.encode(ItemAudit.lines(events))) ?? Data(), as: UTF8.self)
        for word in ["Private title", "private", "Private", "q1", "q2", "iphone"] { t.expect(!text.contains(word), "\(word) is in \(text)") }
    }

    static let suite = TestSuite("Item stats", [

        // theirs: server/src/__tests__/issue-thread-interactions-telemetry.test.ts › issueThreadInteractionService telemetry › emits skipped resolution telemetry for composer Skip
        TestCase("telemetry :174: cleared by the person is «rejected», with its reason and who, and no content") { t in
            let events = [asked("q1", role: nil), R.ev(1, .closed(item: "q1", reason: .archived, by: "iphone"))]
            let line = last(events)
            t.expectEqual(line?.kind, .question)
            t.expectEqual(line?.status, .rejected)
            t.expectEqual(line?.resolver, .person)
            t.expectEqual(line?.reason, .archived)
            t.expectEqual(line?.creator, .agent)
            clean(events, t)
        },

        // theirs: server/src/__tests__/issue-thread-interactions-telemetry.test.ts › issueThreadInteractionService telemetry › emits accepted suggested-task telemetry with created and skipped task counts
        TestCase("telemetry :211: a list of steps says how many there were and how many were done") { t in
            let events = [asked("q1", .onlyYou, options: [], steps: 3), R.ev(1, .ticked(item: "q1", step: 0, on: true, by: "iphone")),
                          R.ev(2, .did(item: "q1", by: "iphone"))]
            let line = last(events)
            t.expectEqual(line?.steps, 3)
            t.expectEqual(line?.ticked, 1)
            t.expectEqual(line?.status, .settled)
            t.expectEqual(line?.resolver, .person)
            clean(events, t)
        },

        // theirs: server/src/__tests__/issue-thread-interactions-telemetry.test.ts › issueThreadInteractionService telemetry › emits accepted checkbox telemetry with raw role, target, and counts
        TestCase("telemetry :268: a choice says the role that asked, how many options and how many chosen") { t in
            let events = [asked("q1"), R.ev(1, .answered(item: "q1", option: "private-b", text: nil, seq: nil, device: "iphone"))]
            let line = last(events)
            t.expectEqual(line?.status, .answered)
            t.expectEqual(line?.role, "Backend Engineer")
            t.expectEqual(line?.options, 2)
            t.expectEqual(line?.selected, 1)
            t.expectEqual(line?.asProposed, false)
            clean(events, t)
        },

        // theirs: server/src/__tests__/issue-thread-interactions-telemetry.test.ts › issueThreadInteractionService telemetry › emits rejected confirmation telemetry and omits creator_agent_role for user-created interactions
        TestCase("telemetry :321: settled by an agent says so; with no role the key is absent, and so are the words") { t in
            let events = [asked("q1", role: nil), R.ev(1, .answered(item: "q1", option: nil, text: "Private needs edits", seq: nil, device: "iphone")),
                          R.ev(2, .changed(item: "q1", by: "iphone")),
                          R.ev(3, .said(item: "q1", message: ItemMessage(id: "m", by: "you", text: "Private words", at: R.at(3)), back: nil)),
                          R.ev(4, .resolved(item: "q1", by: "private-agent", result: "Private result"))]
            let line = last(events)
            t.expectEqual(line?.resolver, .agent)
            t.expectEqual(line?.status, .settled)
            t.expectNil(line?.role)
            let text = String(decoding: (try? JSONEncoder().encode(line)) ?? Data(), as: UTF8.self)
            t.expect(!text.contains("\"role\""), "no role, no key")
            clean(events, t)
        },

        // theirs: server/src/__tests__/issue-thread-interactions-telemetry.test.ts › issueThreadInteractionService telemetry › emits answered question telemetry with system resolver and legacy restriction signal
        TestCase("telemetry :371: what a rule did is a rule's, and an answer in words chose no option") { t in
            let events = [asked("q1"), R.ev(1, .deadline(item: "q1", outcome: .executed)),
                          asked("q2"), R.ev(2, .answered(item: "q2", option: nil, text: "Private free text", seq: nil, device: "iphone"))]
            let lines = ItemAudit.lines(events).filter { $0.step == .resolved }
            t.expectEqual(lines.map(\.resolver), [.rule, .person])
            t.expectEqual(lines.map(\.status), [.expired, .answered])
            t.expectEqual(lines.map(\.selected), [0, 0])
            t.expectEqual(lines.last?.asProposed, false)
            clean(events, t)
        },

        // theirs: server/src/__tests__/issue-thread-interactions-telemetry.test.ts › issueThreadInteractionService telemetry › emits expired question telemetry with zero answered question count
        TestCase("telemetry :441: left because a message came into the conversation: withdrawn, with nothing chosen") { t in
            var item = R.item("q1", .question, chain: ["private-session"], via: "net", options: options)
            item.title = "Private title"
            let events = [R.ev(0, .created(item)), R.ev(1, .freeMessage(session: "private-session"))]
            let line = last(events)
            t.expectEqual(line?.reason, .seenInConversation)
            t.expectEqual(line?.status, .withdrawn)
            t.expectEqual(line?.selected, 0)
            clean(events, t)
        },

        // theirs: server/src/__tests__/issue-thread-interactions-telemetry.test.ts › issueThreadInteractionService telemetry › emits expired stale-target telemetry without stale target identifiers
        TestCase("telemetry :495: expired by a rule, with no identifier of what it was about") { t in
            let events = [asked("q1"), R.ev(1, .closed(item: "q1", reason: .expiredHeld, by: "lampd"))]
            t.expectEqual(last(events)?.status, .expired)
            t.expectEqual(last(events)?.resolver, .rule)
            clean(events, t)
        },

        // theirs: server/src/__tests__/issue-thread-interactions-telemetry.test.ts › issueThreadInteractionService telemetry › emits superseded expiration telemetry without comment identifiers
        TestCase("telemetry :567: joined to another is withdrawn, with no pointer to it") { t in
            let events = [asked("q1"), asked("q2"), R.ev(1, .joined(item: "q1", into: "q2", by: "iphone"))]
            t.expectEqual(last(events)?.reason, .superseded)
            t.expectEqual(last(events)?.status, .withdrawn)
            clean(events, t)
        },

        TestCase("who did it, by every road: the person, the person at a terminal, an agent, a rule") { t in
            let roads: [(String, RegistroEvent.Change, ItemAudit.Actor, ItemAudit.Status)] = [
                ("cleared from the phone", .closed(item: "q1", reason: .archived, by: "iphone"), .person, .rejected),
                ("cleared at a terminal", .closed(item: "q1", reason: .archived, by: "lampd item"), .person, .rejected),
                ("cleared, as it was once written", .closed(item: "q1", reason: .notNow, by: "you"), .person, .rejected),
                ("cleared by an agent", .closed(item: "q1", reason: .archived, by: "agent:qa"), .agent, .withdrawn),
                ("cleared by a rule", .closed(item: "q1", reason: .notNow, by: "lampd"), .rule, .expired),
                ("taken back", .withdrawn(item: "q1", by: "qa"), .agent, .withdrawn),
                ("run", .ran(item: "q1", by: "iphone", ok: true, detail: nil), .person, .settled),
                ("settled", .settled(item: "q1", by: "iphone"), .person, .settled),
                ("done", .did(item: "q1", by: "iphone"), .person, .settled),
                ("held to its end", .closed(item: "q1", reason: .expiredHeld, by: "lampd"), .rule, .expired),
            ]
            for (name, change, actor, status) in roads {
                let line = last([asked("q1"), R.ev(1, change)])
                t.expectEqual(line?.resolver, actor, name)
                t.expectEqual(line?.status, status, name)
            }
            let given = [asked("q1"), R.ev(1, .given(item: "q1", to: "exit/qa")), R.ev(2, .handed(item: "q1", session: "s", outcome: .delivered, detail: nil))]
            t.expectEqual(last(given)?.status, .given)
            t.expectEqual(ItemStats.make(given).total.given, 1)
            t.expectEqual(ItemStats.make(given).total.left, 1, "given is one that left")
        },

        TestCase("what lampd asked is a rule's; a problem back by its check is settled, not expired") { t in
            var own = R.item("q1", .problem, identity: "exit:feed", every: 300, author: "lampd")
            own.owner.role = nil
            t.expectEqual(last([R.ev(0, .created(own))])?.creator, .rule)
            t.expectEqual(last([asked("q2")])?.creator, .agent)
            let events = [R.ev(0, .created(own)), R.ev(1, .probe(identityKey: "exit:feed", ok: false)), R.ev(20, .probe(identityKey: "exit:feed", ok: false)),
                          R.ev(25, .probe(identityKey: "exit:feed", ok: true)), R.ev(40, .probe(identityKey: "exit:feed", ok: true)),
                          R.ev(60, .probe(identityKey: "exit:feed", ok: true))]
            let line = ItemAudit.lines(events).first { $0.step == .resolved }
            t.expectEqual(line?.reason, .recovered)
            t.expectEqual(line?.status, .settled)
            t.expectEqual(line?.resolver, .rule)
        },

        TestCase("a date's own moment counts; a role's and a project's numbers are theirs alone") { t in
            let events = [asked("q1"), R.ev(0, .created(R.item("z", .question, project: "sail", role: "Backend Engineer")))]
            t.expectEqual(ItemStats.make(events, filter: .init(since: R.at(0))).total.asked, 2)
            t.expectEqual(ItemStats.make(events, filter: .init(since: R.at(0.1))).total.asked, 0)
            t.expectEqual(ItemStats.make(events, filter: .init(project: "sail")).total.asked, 1)
            t.expectEqual(ItemStats.make(events, filter: .init(role: "nobody")).total.asked, 0)
        },

        TestCase("what was not read by anybody never counts as the person's no") { t in
            for reason in [CloseReason.archived, .notNow] {
                t.expectEqual(ItemAudit.reading(reason, by: .rule), .expired, reason.rawValue)
                t.expectEqual(ItemAudit.reading(reason, by: .person), .rejected, reason.rawValue)
            }
        },

        TestCase("the counts are the events': a hand count of one project, the others left out") { t in
            var other = R.item("z1", .question, project: "sail")
            other.identityKey = "sail:z"
            let again = R.item("p2", .problem, identity: "exit:feed", every: 300)
            let events = [
                asked("q1"), asked("q2"), asked("q3", .onlyYou, options: []), asked("q4"), asked("d1", .decided, options: []),
                R.ev(0, .created(other)), R.ev(0, .created(R.item("p1", .problem, identity: "exit:feed", every: 300))), R.ev(1, .created(again)),
                R.ev(2, .answered(item: "q1", option: "private-a", text: nil, seq: nil, device: "iphone")),
                R.ev(3, .changed(item: "q1", by: "iphone")),
                R.ev(4, .answered(item: "q1", option: "private-b", text: nil, seq: nil, device: "iphone")),
                R.ev(5, .withdrawn(item: "q2", by: "agent")), R.ev(6, .did(item: "q3", by: "iphone")),
                R.ev(7, .closed(item: "d1", reason: .archived, by: "iphone")), R.ev(8, .closed(item: "d1", reason: .undone, by: "iphone")),
                R.ev(9, .answered(item: "z1", option: nil, text: "x", seq: nil, device: "iphone")),
            ]
            let stats = ItemStats.make(events, filter: .init(project: "exit"))
            let c = stats.total
            t.expectEqual([c.asked, c.again, c.reopened, c.answered, c.settled, c.rejected, c.withdrawn, c.reversed, c.overruled],
                          [6, 1, 1, 2, 1, 1, 1, 1, 1])
            t.expectEqual(c.asked + c.reopened - c.left, 2, "q4 and the problem are open")
            t.expectEqual(stats.kinds.map(\.name), ["decided", "only_you", "problem", "question"])
            t.expectEqual(stats.agents.map(\.name), ["exit", "exit/Backend Engineer"])
            t.expectEqual(ItemStats.make(events, filter: .init(project: "exit", since: R.at(5))).total.asked, 0)
            t.expectEqual(ItemStats.make(events, filter: .init(role: "Backend Engineer")).total.asked, 5)
        },

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › groups rule-key stats and separates explicit dismissals from expiry
        TestCase("decisions-service :726: counts by kind of work; a dismissal and an expiry are two things") { t in
            let pick = [ItemOption(id: "assign", label: "Assign", recommended: true), ItemOption(id: "skip", label: "Skip")]
            let events = [
                asked("a", rule: "routing.assign", options: pick), asked("b", rule: "routing.assign", options: pick),
                asked("c", rule: "routing.assign", options: pick), asked("d", rule: "cleanup.stale", options: [ItemOption(id: "clean", label: "Clean")]),
                R.ev(1, .answered(item: "a", option: "assign", text: nil, seq: nil, device: "iphone")),
                R.ev(2, .answered(item: "c", option: "assign", text: nil, seq: nil, device: "iphone")),
                R.ev(3, .closed(item: "b", reason: .notNow, by: "iphone")),
                R.ev(4, .closed(item: "d", reason: .notNow, by: "lampd")),
            ]
            let stats = RuleStats.make(RegistroState(events: events), filter: .init(role: "Backend Engineer"))
            t.expectEqual(stats.filter, .init(role: "Backend Engineer"))
            t.expectEqual(stats.total, .init(proposed: 4, accepted: 2, rejected: 1, expired: 1))
            t.expectEqual(stats.groups, [
                .init(rule: "cleanup.stale", counts: .init(proposed: 1, expired: 1), choices: []),
                .init(rule: "routing.assign", counts: .init(proposed: 3, accepted: 2, rejected: 1), choices: [.init(option: "assign", count: 2)]),
            ])
        },

        TestCase("the person's word by kind: cleared, done, at a terminal as on the phone; an agent's is neither") { t in
            let outcomes: [(ItemKind, CloseReason, String, RuleStats.Outcome?)] = [
                (.decided, .archived, "lampd item", .accepted), (.decided, .archived, "iphone", .accepted), (.decided, .undone, "iphone", .rejected),
                (.question, .archived, "lampd item", .rejected), (.question, .notNow, "lampd item", .rejected), (.question, .done, "iphone", .rejected),
                (.question, .done, "agent:qa", nil), (.question, .archived, "agent:qa", nil), (.question, .superseded, "qa", nil), (.question, .given, "you", nil),
                (.question, .archived, "lampd", .expired), (.onlyYou, .done, "iphone", .accepted), (.onlyYou, .archived, "iphone", .rejected),
                (.onlyYou, .verified, "its check", .accepted), (.roleProposal, .notNow, "lampd", .expired), (.roleProposal, .notNow, "iphone", .rejected),
            ]
            for (kind, reason, by, outcome) in outcomes {
                var entry = RegistroState(events: [asked("a", kind, rule: "copy", options: [])])["a"]!
                entry.closed = (reason, R.at(1))
                entry.closedBy = by
                t.expectEqual(RuleStats.outcome(entry), outcome, "\(kind) \(reason) by \(by)")
            }
        },

        TestCase("the numbers of one project, from a date, with the choices most taken first; proposals are counted") { t in
            var other = R.item("z", .question, project: "sail", role: "Backend Engineer")
            other.rule = "copy"
            var late = R.item("late", .roleProposal, role: "Backend Engineer", created: R.at(60))
            late.rule = "copy"
            let pick = [ItemOption(id: "a", label: "A"), ItemOption(id: "b", label: "B")]
            var events = [R.ev(0, .created(other)), R.ev(60, .created(late))]
            for (n, choice) in ["a", "b", "b"].enumerated() {
                events += [asked("q\(n)", rule: "copy", options: pick), R.ev(1, .answered(item: "q\(n)", option: choice, text: nil, seq: nil, device: "iphone"))]
            }
            let state = RegistroState(events: events)
            let all = RuleStats.make(state, filter: .init(project: "exit"))
            t.expectEqual(all.groups, [.init(rule: "copy", counts: .init(proposed: 4, accepted: 3), choices: [.init(option: "b", count: 2), .init(option: "a", count: 1)])])
            t.expectEqual(RuleStats.make(state).total.proposed, 5)
            t.expectEqual(RuleStats.make(state, filter: .init(since: R.at(60))).total.proposed, 1)
        },

        TestCase("written again with its kind of work, the item keeps the last one said") { t in
            var one = R.item("a", .question, identity: "exit:k"), two = R.item("b", .question, identity: "exit:k"), three = R.item("c", .question, identity: "exit:k")
            one.rule = "copy"
            two.rule = "copy.tone"
            three.rule = nil
            t.expectEqual(RegistroState(events: [R.ev(0, .created(one)), R.ev(1, .created(two)), R.ev(2, .created(three))])["a"]?.item.rule, "copy.tone")
        },

        TestCase("five reversals of a kind of work show on it: undone, and answered against the proposal") { t in
            var events: [RegistroEvent] = []
            for n in 0..<3 {
                events += [asked("u\(n)", .decided, rule: "copy", options: []), R.ev(1, .closed(item: "u\(n)", reason: .archived, by: "iphone")),
                           R.ev(2, .closed(item: "u\(n)", reason: .undone, by: "iphone"))]
            }
            for n in 0..<2 { events += [asked("w\(n)", rule: "copy"), R.ev(1, .answered(item: "w\(n)", option: "private-b", text: nil, seq: nil, device: "iphone"))] }
            events += [asked("ok", rule: "copy"), R.ev(1, .answered(item: "ok", option: "private-a", text: nil, seq: nil, device: "iphone")),
                       asked("none"), asked("open", .delivered, rule: "copy", options: [])]
            let stats = RuleStats.make(RegistroState(events: events))
            t.expectEqual(stats.groups.map(\.rule), ["copy", nil], "what named none is last")
            t.expectEqual(stats.groups.first?.counts, .init(proposed: 6, accepted: 3, rejected: 3, expired: 0, reversed: 5))
        },

        TestCase("a kind of work is a name, not a sentence") { t in
            t.expectNil(ItemRule.problem("routing.assign"))
            for bad in ["", "Pay the invoice?", "Routing", ".x", String(repeating: "a", count: 121), "a\nb"] {
                t.expect(ItemRule.problem(bad) != nil, bad)
            }
        },
    ])
}
