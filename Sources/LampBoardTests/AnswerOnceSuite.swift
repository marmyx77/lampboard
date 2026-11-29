import LampBoardCore
import Foundation
import TestKit

/// One question from one turn is one item, and one answer is its answer (D206):
/// the loops bench of 29 November 2026, scenarios Q1, Q2k, Q3 and Q6.
enum AnswerOnceSuite {

    typealias R = RegistroSuite

    static let ask = "I looked at it.\nQUESTION FOR YOU: Which colour?\nPROPOSAL: Use blue\nDEADLINE: 2027-01-16 09:00"

    /// The turn as one road reads it: `road` is that road's own id of it.
    static func turn(_ text: String = ask, road: String, said: String? = "msg_1", session: String = "s1", minutes: Double) -> TurnCapture.Turn {
        TurnCapture.Turn(session: session, project: "exit", account: "default", messageId: road, text: text, at: R.at(minutes), providerId: said)
    }

    static func answered(_ item: String, _ minutes: Double, _ text: String = "blue", device: String = "mac") -> RegistroEvent {
        R.ev(minutes, .answered(item: item, option: nil, text: text, seq: nil, device: device))
    }

    static func option(_ id: String, _ label: String) -> ItemOption { ItemOption(id: id, label: label) }

    static let suite = TestSuite("One question, one answer", [

        TestCase("Q1: the executor reads a turn, the person answers, the net reads the same turn: the answer stands, whatever the turn's ids") { t in
            for said in [("msg_1", "msg_1"), ("msg_1", nil), (nil, nil)] as [(String?, String?)] {
                let first = TurnCapture.events(from: turn(road: "run", said: said.0, minutes: 1))
                guard case .created(let item)? = first.first?.change else { return t.fail("not caught") }
                // The file's record is stamped a moment before the run's end.
                let again = TurnCapture.events(from: turn(road: "uuid:text", said: said.1, minutes: 0.9))
                let state = RegistroState(events: first + [answered(item.id, 2)] + again)
                t.expectEqual(state.all.count, 1, "\(said)")
                t.expectEqual(state[item.id]?.closed?.reason, .answered, "\(said): not opened again")
                t.expectEqual(state[item.id]?.answer, "blue")
                t.expectEqual(state[item.id]?.count, 1, "\(said): asked once")
                // Before any answer it is one asking too.
                t.expectEqual(RegistroState(events: first + again).all.map(\.count), [1], "\(said): not ×2")
            }
        },

        TestCase("Q1: the net first, the executor after the answer: the provider's id says it is the same turn") { t in
            let net = TurnCapture.events(from: turn(road: "uuid:text", minutes: 1))
            guard case .created(let item)? = net.first?.change else { return t.fail("not caught") }
            let late = TurnCapture.events(from: turn(road: "run", minutes: 5))
            let state = RegistroState(events: net + [answered(item.id, 2)] + late)
            t.expectEqual(state.all.map { [$0.count, $0.isOpen ? 1 : 0] }, [[1, 0]])
        },

        TestCase("Q1: the same words said after the answer, or the next day, are a new question") { t in
            for minutes in [3.0, 1440.0] {
                let first = TurnCapture.events(from: turn(road: "run", minutes: 1))
                guard case .created(let item)? = first.first?.change else { return t.fail("not caught") }
                let anew = TurnCapture.events(from: turn(road: "uuid2:text", said: "msg_2", minutes: minutes))
                let state = RegistroState(events: first + [answered(item.id, 2)] + anew)
                t.expectEqual(state[item.id]?.isOpen, true, "\(minutes)")
                t.expectEqual(state[item.id]?.count, 2)
                t.expectNil(state[item.id]?.answer)
            }
            let two = TurnCapture.events(from: turn("QUESTION FOR YOU: Which colour?", road: "a", minutes: 1))
                + TurnCapture.events(from: turn("QUESTION FOR YOU: Which size?", road: "b", minutes: 1))
            t.expectEqual(RegistroState(events: two).all.count, 2, "two questions of one message are two")
        },

        TestCase("Q1: another conversation's same words do not void an answer still on its way: a question of its own") { t in
            let first = TurnCapture.events(from: turn(road: "run", minutes: 1))
            guard case .created(let item)? = first.first?.change else { return t.fail("not caught") }
            let other = TurnCapture.events(from: turn(road: "other", said: "msg_9", session: "s9", minutes: 3))
            let going = RegistroState(events: first + [answered(item.id, 2)] + other)
            t.expectEqual(going.all.map(\.isOpen), [false, true])
            t.expectEqual(going[item.id]?.answer, "blue", "still to carry")
            // A fork of the conversation copies its records under another id: the same message.
            let fork = TurnCapture.events(from: turn(road: "other", session: "s9", minutes: 1))
            t.expectEqual(RegistroState(events: first + [answered(item.id, 2)] + fork).all.map { [$0.isOpen ? 1 : 0, $0.count] }, [[0, 1]], "a fork")
            let arrived = R.ev(2.5, .delivery(item: item.id, session: "s1", outcome: .delivered, detail: nil))
            let state = RegistroState(events: first + [answered(item.id, 2), arrived] + other)
            t.expectEqual(state.all.map(\.isOpen), [true], "one that arrived: the same item, as ever")
        },

        TestCase("Q1: what a session asked properly is judged when its words were said: answered before they are read, it was asked all the same") { t in
            let proper = R.item("p", .question, chain: ["s1"], via: "lampd item", options: [option("a", "Blue")], created: R.at(0))
            let state = RegistroState(events: [R.ev(0, .created(proper)), answered("p", 2)])
            t.expect(state.asked(by: "s1", at: R.at(1)).any, "open then")
            t.expectEqual(state.asked(by: "s1", at: R.at(1)).words, ["p"])
            t.expect(!state.asked(by: "s1", at: R.at(3)).any, "answered before: what it asks now is new")
            t.expect(!state.asked(by: "s2", at: R.at(1)).any, "another's")
            t.expect(!state.asked(by: "s1", at: R.at(31)).any, "long ago")
            var said = turn("Done. QUESTION\nQUESTION FOR YOU: P?", road: "a", minutes: 1)
            said.asked = ["p"]
            t.expect(TurnCapture.events(from: said).isEmpty, "the same words in a block")
            said.asked = ["something else"]
            t.expectEqual(TurnCapture.events(from: said).count, 1, "other words are another question")
        },

        TestCase("Q3: a second answer is refused with the first one said; the same device's retry is not") { t in
            let q = R.item("q", .question, options: [option("a", "Sixty"), option("b", "Eighty")])
            let open = RegistroState(events: [R.ev(0, .created(q))])["q"]
            func why(_ e: RegistroState.Entry?, _ o: String?, _ device: String, text: String? = nil, stuck: Bool = false, _ m: Double = 2) -> String? {
                e?.answerRefusal(option: o, text: text, seq: nil, device: device, stuck: stuck, at: R.at(m))
            }
            t.expectNil(why(open, "a", "mac"))
            t.expect(why(open, "z", "mac")?.contains("\"Sixty\" or \"Eighty\"") == true, "not one of its options: \(why(open, "z", "mac") ?? "-")")
            t.expectNil(why(open, nil, "mac", text: "seventy"), "words of one's own")
            let done = RegistroState(events: [R.ev(0, .created(q)), R.ev(1, .answered(item: "q", option: "a", text: nil, seq: nil, device: "mac"))])["q"]
            t.expectEqual(why(done, "b", "phone"), "already answered \"Sixty\" from Mac: that answer stands")
            t.expect(why(done, "a", "phone") != nil, "another device's, even the same")
            t.expect(why(done, "b", "mac") != nil, "another answer from the same device")
            t.expectNil(why(done, "a", "mac"), "the retry")
            t.expectNil(why(done, "b", "phone", stuck: true, 20), "it did not arrive, and the page offers to answer again")
            t.expect(why(done, "b", "phone", stuck: false, 20) != nil, "on its way: it stands")
            let gone = RegistroState(events: [R.ev(0, .created(q)), R.ev(1, .withdrawn(item: "q", by: "agent"))])["q"]
            t.expectEqual(why(gone, "a", "mac"), "q is closed already: withdrawn")
        },

        TestCase("Q6: a question put off and asked with other options comes back with them, and a press on the old page is not its answer") { t in
            let q = R.item("q", .question, identity: "exit:cap", options: [option("a", "Sixty"), option("b", "No")])
            let parked = RegistroState(events: [R.ev(0, .created(q)), R.ev(1, .snoozed(item: "q", until: R.at(600)))])
            var same = R.item("q2", .question, identity: "exit:cap", options: [option("b", "no."), option("a", "SIXTY")])
            guard let entry = parked["q"] else { return t.fail("no item") }
            t.expectNil(same.askedAnew(over: entry), "the same options in another order ask nothing new")
            same.options = []
            t.expectNil(same.askedAnew(over: entry), "nothing said of them")
            let other = R.item("q3", .question, identity: "exit:cap", options: [option("a", "Eighty"), option("b", "No")])
            guard let anew = other.askedAnew(over: entry) else { return t.fail("not asked anew") }
            t.expectEqual(anew.options.map(\.id), ["a@2", "b@2"])
            t.expectEqual(anew.options.map(\.agentId), ["a", "b"])
            t.expectEqual(anew.saying, other.saying, "its retry is the same write")
            let events = [R.ev(0, .created(q)), R.ev(1, .snoozed(item: "q", until: R.at(600))),
                          R.ev(2, .withdrawn(item: "q", by: "agent")), R.ev(2, .created(anew))]
            let back = RegistroState(events: events)
            t.expectEqual(R.inbox(events, now: 3).rows.filter { $0.section == .needsYou }.map(\.id), ["q"], "in front of the person")
            t.expectEqual(back["q"]?.item.options.map(\.label), ["Eighty", "No"])
            t.expect(back["q"]?.answerRefusal(option: "a", text: nil, seq: nil, device: "mac", stuck: false, at: R.at(3)) != nil, "the old page's")
            let taken = RegistroState(events: events + [R.ev(4, .answered(item: "q", option: "a@2", text: nil, seq: nil, device: "mac"))])
            t.expectEqual(taken["q"]?.agentAnswer, "a", "the agent's own id")
            guard let closed = taken["q"] else { return }
            t.expectNil(other.askedAnew(over: closed), "an answered one is not asked over")
        },

        TestCase("D207: what is blocked without a reason is its director's while the director is started for it, and said by it once it wrote") { t in
            typealias W = TeamWorkSuite
            let events = W.created(W.item("u", .blocked, role: "qa"))
            func verdict(_ events: [RegistroEvent], directed: Bool) -> AssignedWork.Verdict? {
                AssignedWork.check(RegistroState(events: events), project: "shop", facts: .init(now: W.at(10), directed: directed)).first?.verdict
            }
            t.expectEqual(verdict(events, directed: false), .violation(.unknownBlock), "nobody is started for it")
            t.expectEqual(verdict(events, directed: true), .waiting(.review))
            let noted = events + [RegistroEvent(at: W.at(5), .directorNote(item: "u", text: "Use staging."))]
            t.expectEqual(verdict(noted, directed: false), .waiting(.review), "its director said what to do")
        },
    ])
}
