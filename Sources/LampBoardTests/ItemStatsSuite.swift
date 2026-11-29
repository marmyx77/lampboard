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

        TestCase("telemetry :495: expired by a rule, with no identifier of what it was about") { t in
            let events = [asked("q1"), R.ev(1, .closed(item: "q1", reason: .expiredHeld, by: "lampd"))]
            t.expectEqual(last(events)?.status, .expired)
            t.expectEqual(last(events)?.resolver, .rule)
            clean(events, t)
        },

        TestCase("telemetry :567: joined to another is withdrawn, with no pointer to it") { t in
            let events = [asked("q1"), asked("q2"), R.ev(1, .joined(item: "q1", into: "q2", by: "iphone"))]
            t.expectEqual(last(events)?.reason, .superseded)
            t.expectEqual(last(events)?.status, .withdrawn)
            clean(events, t)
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
            t.expectEqual(stats.total, .init(proposed: 4, accepted: 2, rejected: 1, expired: 1))
            t.expectEqual(stats.groups, [
                .init(rule: "cleanup.stale", counts: .init(proposed: 1, expired: 1), choices: []),
                .init(rule: "routing.assign", counts: .init(proposed: 3, accepted: 2, rejected: 1), choices: [.init(option: "assign", count: 2)]),
            ])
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
