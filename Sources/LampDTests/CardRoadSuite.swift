import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// A card from its screen to its effect: the row a machine sends over the Mac's link, the
/// card drawn from it, what is marked and pressed on it, the very line the Mac writes, the
/// real `lampd mac-link` that reads it, and what came of it — once (D345).
enum CardRoadSuite {

    typealias Q = RequestCircuitSuite
    typealias D = DecisionCircuitSuite

    /// One sitting of the Mac's link: these lines in, what the machine says out.
    static func link(_ lampd: RealLampD, _ lines: [MacToNode] = []) -> [NodeToMac] {
        let input = lines.compactMap { MacNodeLink.encode($0) }.joined(separator: "\n") + "\n"
        return lampd.run(["mac-link"], input: input).out.split(separator: "\n").compactMap { MacNodeLink.decode(NodeToMac.self, String($0)) }
    }

    /// The item as the Mac has it, in a sitting of its own. Under load a sitting can end before its
    /// inbox line is out: sittings are opened again until one holds the row, for up to twenty seconds.
    static func sent(_ lampd: RealLampD, _ id: String, within: TimeInterval = 20) -> (row: RegistroInboxJSON.RowPayload, can: Set<String>)? {
        let deadline = Date().addingTimeInterval(within)
        repeat {
            if let payload = link(lampd).last(where: { $0.inbox != nil })?.inbox, let row = InboxList.rows(payload).first(where: { $0.id == id }) {
                return (row, Set(payload.can ?? []))
            }
            Thread.sleep(forTimeInterval: 0.2)
        } while Date() < deadline
        return nil
    }

    /// The card, pressed as a hand presses it; what leaves, as the Mac's drafts make it.
    static func press(_ t: Assertions, _ lampd: RealLampD, _ id: String, fields: [(CardField, String)] = [], _ acts: [CardAct], _ line: UInt = #line) -> MacToNode? {
        guard let (row, can) = sent(lampd, id) else { t.fail("\(id) is not in the Inbox, line \(line)"); return nil }
        var draft = fields.reduce(CardDraft()) { $0.writing($1.1, in: $1.0) }
        for act in acts {
            guard let card = RequestCard(row, draft: draft, here: .init(can: can, name: "ceo", now: Date())) else { t.fail("no card, line \(line)"); return nil }
            switch card.press(act) {
            case .draft(let next, _)?: draft = fields.reduce(next) { $0.writing($1.1, in: $1.0) }
            case .say(let kind, let text, let response)?:
                let say = InboxSay(kind, text: text, pressed: Date(), to: "ceo", version: row.facts?.version, response: response)
                guard let action = say.action(item: id, on: row, can: can, files: []), action.problem == nil else { t.fail("nothing to send, line \(line)"); return nil }
                return MacToNode(item: action, at: Date())
            case .now(let response, _)?: return MacToNode(item: RegistroAction(item: id, verb: .respond, response: response), at: Date())
            default: t.fail("\(act) came to nothing, line \(line)"); return nil
            }
        }
        t.fail("nothing left, line \(line)")
        return nil
    }

    static func refusals(_ answers: [NodeToMac]) -> [ItemRefusal] { answers.compactMap(\.refused) }

    static let suite = TestSuite("lampd: a card, from its screen to its effect", [

        TestCase("a destructive choice with a word it needs: no plain button for it, opened and typed on its card, done once by the real lampd, sent twice done once") { t in
            guard let lampd = D.home(t) else { return }
            let more = #","inputs":[{"id":"why","label":"Why","required":true}]"#
            let effects = #"{"type":"stop_tree","item":"target","staleness":"strict","reason":"{{input.why}}"},"# + D.say(item: "other", text: "Dropped: {{input.why}}")
            t.expectEqual(D.propose(lampd, "d1", D.ask(effects, style: "destructive", more: more)).code, 0)
            guard let (row, _) = sent(lampd, "d1") else { return t.fail("not sent to the Mac") }
            t.expectEqual(row.options?.count ?? 0, 0, "no plain button answers it")
            guard let line = press(t, lampd, "d1", fields: [(.word("why"), "Nobody uses it"), (.typed, "stop")], [.option("yes"), .go("yes")]) else { return }
            t.expectEqual(D.runs(lampd, "d1").count, 0, "nothing before it leaves")
            t.expectEqual(refusals(link(lampd, [line])).map(\.why), [])
            t.expectEqual(D.row(lampd, "d1")?.state, .succeeded)
            t.expectEqual(D.runs(lampd, "d1").map(\.status), [.executed, .executed])
            t.expectEqual(D.said(lampd, "other").filter { $0.contains("Dropped: Nobody uses it") }.count, 1, "said once, with the person's word")
            let before = D.said(lampd, "target").count
            _ = link(lampd, [line, line])
            t.expectEqual(D.runs(lampd, "d1").count, 2, "the same line again does nothing twice")
            t.expectEqual(D.said(lampd, "target").count, before)
            t.expectEqual(D.said(lampd, "other").filter { $0.contains("Dropped: Nobody uses it") }.count, 1)
            let after = sent(lampd, "d1")?.row ?? link(lampd).compactMap(\.inbox).flatMap(InboxList.rows).first { $0.id == "d1" }
            let card = after.flatMap { RequestCard($0, here: .init(can: Set(RegistroInboxJSON.can), name: "ceo", now: Date())) }
            t.expectEqual(card?.outcomes?.head, "All done", "and the card says what came of it")
        },

        TestCase("a choice with nothing typed, or without its word, writes no line at all") { t in
            guard let lampd = D.home(t) else { return }
            let more = #","inputs":[{"id":"why","label":"Why","required":true}]"#
            _ = D.propose(lampd, "d1", D.ask(#"{"type":"stop_tree","item":"target","staleness":"strict","reason":"x"}"#, style: "destructive", more: more))
            guard let (row, can) = sent(lampd, "d1") else { return t.fail("not sent") }
            for draft in [CardDraft().writing("stop", in: .typed), CardDraft().writing("x", in: .word("why"))] {
                let open = draft.with { $0.option = "yes" }
                let result = RequestCard(row, draft: open, here: .init(can: can, name: "ceo", now: Date()))?.press(.go("yes"))
                if case .say? = result { t.fail("it left: \(String(describing: result))") }
            }
        },

        TestCase("a form of questions, a list, a verdict at a time, work proposed, a no with its reason: each card's line is taken, and stands as it was marked") { t in
            guard let lampd = RealLampD(t) else { return }
            _ = Q.file(lampd, "q", RequestFixtures.form)
            if let line = press(t, lampd, "q", fields: [(.word("c"), "20")], [.propose, .send]) { t.expectEqual(refusals(link(lampd, [line])).map(\.why), []) }
            t.expectEqual(Q.row(lampd, "q")?.state, .answered)
            _ = Q.file(lampd, "l", RequestFixtures.list)
            if let line = press(t, lampd, "l", [.mark("a"), .mark("c"), .yes]) { t.expectEqual(refusals(link(lampd, [line])).map(\.why), []) }
            t.expectEqual(Q.result(lampd, "l")["selectedOptionIds"] as? [String], ["b", "c"])
            _ = Q.file(lampd, "v", RequestFixtures.verdicts)
            if let line = press(t, lampd, "v", [.verdict("x", .approve), .sendVerdicts]) { t.expectEqual(refusals(link(lampd, [line])).map(\.why), []) }
            t.expectEqual(Q.row(lampd, "v")?.state, .pending, "the rest stays")
            if let line = press(t, lampd, "v", fields: [(.reason("y"), "Creased")], [.verdict("y", .reject), .sendVerdicts]) { t.expectEqual(refusals(link(lampd, [line])).map(\.why), []) }
            t.expectEqual(Q.row(lampd, "v")?.state, .answered)
            _ = Q.file(lampd, "w", RequestFixtures.tasks)
            if let line = press(t, lampd, "w", [.mark("one"), .yes]) { t.expectEqual(refusals(link(lampd, [line])).map(\.why), []) }
            t.expectEqual(Q.result(lampd, "w")["selectedClientKeys"] as? [String], ["two"])
            _ = Q.file(lampd, "n", RequestFixtures.confirm)
            if let line = press(t, lampd, "n", fields: [(.why, "Too late")], [.refuse(.no), .sendNo]) { t.expectEqual(refusals(link(lampd, [line])).map(\.why), []) }
            t.expectEqual(Q.result(lampd, "n")["reason"] as? String, "Too late")
        },

        TestCase("answered already from elsewhere: the line is refused with who and what, and the first answer stands") { t in
            guard let lampd = RealLampD(t) else { return }
            _ = Q.file(lampd, "n", RequestFixtures.confirm)
            guard let late = press(t, lampd, "n", fields: [(.why, "Too late")], [.refuse(.no), .sendNo]) else { return }
            t.expectEqual(Q.respond(lampd, "n", #"{"decision":"accept"}"#).code, 0)
            let refused = refusals(link(lampd, [late])).first
            t.expectEqual(refused?.code, .alreadyAnswered)
            t.expectEqual(Q.row(lampd, "n")?.state, .accepted, "the first stands")
            guard let refused, let row = link(lampd).compactMap(\.inbox).last.map(InboxList.rows)?.first(where: { $0.id == "n" }),
                  let card = RequestCard(row, here: .init(can: Set(RegistroInboxJSON.can), name: "ceo", now: Date())) else { return t.fail("not said") }
            t.expect(card.note(refused).title.hasPrefix("Already answered"), card.note(refused).title)
        },

        TestCase("skipped, set aside and sent back from a card: the engine's own outcomes, and the card says each") { t in
            guard let lampd = RealLampD(t) else { return }
            func card(_ id: String) -> RequestCard? {
                link(lampd).compactMap(\.inbox).last.map(InboxList.rows)?.first { $0.id == id }.flatMap { RequestCard($0, here: .init(can: Set(RegistroInboxJSON.can), name: "ceo", now: Date())) }
            }
            for id in ["s", "a"] { _ = Q.file(lampd, id, RequestFixtures.confirm.replacingOccurrences(of: "Rename?", with: "Rename \(id)?").replacingOccurrences(of: #""payload""#, with: #""parallel":true,"payload""#)) }
            if let line = press(t, lampd, "s", [.skip]) { _ = link(lampd, [line]) }
            t.expectEqual(RequestEnding(card("s")?.facts, name: "ceo")?.word, "Skipped")
            if let line = press(t, lampd, "a", [.setAside]) { _ = link(lampd, [line]) }
            t.expectEqual(card("a")?.notes.map(\.title), ["You can still answer"])
            t.expectEqual(card("a")?.isOpen, true, "and it can be")
        },
    ])
}

enum RequestFixtures {
    static let form = #"{"kind":"ask_user_questions","payload":{"version":1,"questionSet":{"schema":"lampboard.question_set.v1","questions":[{"id":"a","prompt":"Which?","required":true,"answerMode":"single_select","options":[{"id":"x","label":"X","recommended":true},{"id":"y","label":"Y"}]},{"id":"c","prompt":"Seconds?","required":true,"answerMode":"text","textValidation":{"inputType":"integer","minimum":5,"maximum":120}}]}}}"#
    static let list = #"{"kind":"request_checkbox_confirmation","payload":{"version":1,"prompt":"Which?","options":[{"id":"a","label":"A"},{"id":"b","label":"B"},{"id":"c","label":"C"}],"defaultSelectedOptionIds":["a","b"],"minSelected":1}}"#
    static let verdicts = #"{"kind":"request_item_verdicts","payload":{"version":1,"prompt":"Keep?","items":[{"id":"x","label":"X"},{"id":"y","label":"Y"}]}}"#
    static let tasks = #"{"kind":"suggest_tasks","title":"Two tasks","payload":{"version":1,"tasks":[{"clientKey":"one","title":"One"},{"clientKey":"two","title":"Two"}]}}"#
    static let confirm = #"{"kind":"request_confirmation","payload":{"version":1,"prompt":"Rename?","rejectRequiresReason":true}}"#
}
