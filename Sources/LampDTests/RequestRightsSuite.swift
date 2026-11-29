import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The rights and the truth of an answer (A-I13, A-I15, A-I19, A-I22, A-I11). Cases of Paperclip's
/// `issue-thread-interactions-service` (svc), `issue-thread-interaction-routes` (routes),
/// `issue-thread-interactions` (unit), `native-confirmation-replay` (replay),
/// `confirmation-comment-resolution` (resolution) and `attention-close`.
enum RequestRightsSuite {

    typealias Q = RequestCircuitSuite

    static func new(_ lampd: RealLampD, _ id: String, _ request: String, session: String? = Q.agent, more: [String] = []) -> RealLampD.Out {
        lampd.run(["item", "new", "--project", "shop", "--id", id, "--request", "-"] + (session.map { ["--session", $0] } ?? []) + more, session: session, input: request)
    }
    static func say(_ lampd: RealLampD, _ id: String, _ text: String) -> String {
        lampd.run(["item", "say", "--item", id, "--text", text, "--device", "iphone"])
        // As its agent finds it.
        return (Q.show(lampd, id)["thread"] as? [[String: Any]])?.last { $0["by"] as? String == "the person" }?["id"] as? String ?? ""
    }
    static func from(_ lampd: RealLampD, _ id: String, _ word: String, _ response: String, session: String = Q.agent) -> RealLampD.Out {
        lampd.run(["item", "respond", "--item", id, "--from-word", word, "--response", response], session: session)
    }
    static func keyed(_ fields: String = "", prompt: String = "Publish?", key: String = "k") -> String {
        #"{"kind":"request_confirmation","idempotencyKey":"\#(key)"\#(fields),"payload":{"version":1,"prompt":"\#(prompt)"}}"#
    }
    static let opted = #","supersedeOnUserComment":true"#

    static let suite = TestSuite("lampd: the rights of an answer", idempotent + withdrawing + stale + relayed + overtaken)

    static let idempotent: [TestCase] = [

        // theirs: server/src/services/native-runtime/native-confirmation-replay.test.ts › native accepted confirmation replay › rejects same-key replay with changed %s
        TestCase("replay :122: every field changed is another request, refused by name; the same at any state is the first one's") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(new(lampd, "first", keyed(#","title":"T","summary":"S","subject":"x""#)).code, 0)
            let base = #","title":"T","summary":"S","subject":"x""#
            t.expectEqual(new(lampd, "again", keyed(base)).out.trimmed, "first")
            for (name, request) in [("title", keyed(base.replacingOccurrences(of: "\"T\"", with: "\"U\""))), ("summary", keyed(base.replacingOccurrences(of: "\"S\"", with: "\"U\""))), ("subject", keyed(base.replacingOccurrences(of: "\"x\"", with: "\"y\""))),
                                    ("no title", keyed(#","summary":"S","subject":"x""#)), ("prompt", keyed(base, prompt: "Print?")), ("parallel", keyed(base + #","parallel":true"#)),
                                    ("continuation", keyed(base + #","continuationPolicy":"wake_assignee""#)), ("source", keyed(base + #","sourceComment":"m-1""#)),
                                    ("kind", #"{"kind":"request_checkbox_confirmation","idempotencyKey":"k"\#(base),"payload":{"version":1,"prompt":"Publish?","options":[{"id":"a","label":"A"}]}}"#),
                                    ("label", #"{"kind":"request_confirmation","idempotencyKey":"k"\#(base),"payload":{"version":1,"prompt":"Publish?","acceptLabel":"Go"}}"#)] {
                let out = new(lampd, "other", request)
                t.expect(out.code == 1 && out.err.contains("the key k already asked something else"), "\(name): \(out.err)\(out.out)")
            }
            t.expectEqual(Q.respond(lampd, "first", #"{"decision":"accept"}"#).code, 0)
            t.expectEqual(new(lampd, "again", keyed(base)).out.trimmed, "first", "answered, it is still the one")
            t.expectEqual(Q.state(lampd).all.count, 1)
        },

        // theirs: server/src/services/native-runtime/native-confirmation-replay.test.ts › native accepted confirmation replay › keeps a different creating agent from replaying another agent's acceptance
        TestCase("replay :154: another agent's key is not its own, whatever it asks; the person's hands may") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(new(lampd, "first", keyed()).code, 0)
            t.expectEqual(Q.respond(lampd, "first", #"{"decision":"accept"}"#).code, 0)
            let out = new(lampd, "theirs", keyed(), session: Q.other)
            t.expect(out.code == 1 && out.err.contains("another agent's"), out.err + out.out)
            t.expect(!out.out.contains("first"), "its yes is not handed over")
            t.expectNil(Q.state(lampd)["theirs"])
            t.expectEqual(new(lampd, "again", keyed(), more: ["--title", "x"]).out.trimmed, "first", "a resumed one, in its own conversation")
        },

        // theirs: server/src/services/native-runtime/native-confirmation-replay.test.ts › native accepted confirmation replay › rechecks accepted replay after a prior read and %s
        // theirs: server/src/services/native-runtime/native-confirmation-replay.test.ts › native accepted confirmation replay › does not let replaying acceptance bypass a revised plan target
        TestCase("replay :192, :234: an accepted one is not handed back when what it was about moved, or a newer one waits") { t in
            guard let lampd = RealLampD(t) else { return }
            let folder = RequestTargetSuite.folder(lampd)
            RequestTargetSuite.write("v1", folder + "/PLAN.md")
            let ask = RequestTargetSuite.confirm(RequestTargetSuite.file(folder), more: #","idempotencyKey":"plan""#)
            t.expectEqual(new(lampd, "p", ask).code, 0)
            t.expectEqual(Q.respond(lampd, "p", #"{"decision":"accept"}"#).code, 0)
            t.expectEqual(new(lampd, "p2", ask).out.trimmed, "p", "of the version there is")
            RequestTargetSuite.write("v2", folder + "/PLAN.md")
            let out = new(lampd, "p2", ask)
            t.expect(out.code == 1 && out.err.contains("another idempotencyKey"), "approved v1 is not approved v2: \(out.err)\(out.out)")
            RequestTargetSuite.write("v1", folder + "/PLAN.md")
            t.expectEqual(new(lampd, "newer", RequestTargetSuite.confirm(RequestTargetSuite.file(folder), prompt: "Approve it as it is now?")).code, 0)
            let late = new(lampd, "p3", ask)
            t.expect(late.code == 1 && late.err.contains("newer waits"), "a newer one of the same agent waits: \(late.err)\(late.out)")
            t.expectEqual(Q.row(lampd, "newer")?.state, .pending)
        },
    ]

    static let withdrawing: [TestCase] = [

        // theirs: server/src/services/issue-thread-interactions.test.ts › issueThreadInteractionService › withdraws an unlinked pending interaction with attribution and rejects repeats
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › allows the creator agent to withdraw and wakes a different assignee
        // theirs: server/src/__tests__/attention-close.test.ts › attention close, transfer and approval cancel (PAP-749 task 2b) › withdraws every interaction kind for a board user, never as consent, and logs both entries
        TestCase("unit :327, routes :1304, attention-close :170: every kind taken back by the agent that asked, with who and why, once; never as a yes") { t in
            guard let lampd = RealLampD(t) else { return }
            for (id, request) in [("q", Q.form), ("c", Q.confirm), ("b", Q.boxes), ("v", Q.verdicts), ("s", Q.tasks)] {
                t.expectEqual(Q.file(lampd, id, request).code, 0)
                if id == "v" { t.expectEqual(Q.respond(lampd, "v", #"{"verdicts":[{"id":"a","verdict":"approve"}]}"#).code, 0) }
                let out = lampd.run(["item", "withdraw", "--item", id, "--reason", "Not needed"], session: Q.agent)
                t.expectEqual(out.code, 0, out.err)
                let result = Q.result(lampd, id)
                t.expectEqual([Q.row(lampd, id)?.state.rawValue, result["outcome"] as? String, result["reason"] as? String, Q.row(lampd, id)?.resolvedBy], ["cancelled", "withdrawn", "Not needed", "agent:agent"])
                t.expectEqual(Q.state(lampd)[id]?.closed?.reason, .superseded)
                t.expect(lampd.run(["item", "withdraw", "--item", id], session: Q.agent).err.contains("already"), "\(id) twice")
                t.expect(Q.respond(lampd, id, #"{"decision":"accept"}"#).code == 1, "\(id) is not answered any more")
            }
            t.expectEqual((Q.result(lampd, "v")["items"] as? [Any])?.count, 1, "the verdicts given stay")
        },

        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › rejects withdrawal by an unrelated agent
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › allows the assignee agent to withdraw without waking itself
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › allows a board user to withdraw and wakes the assignee
        TestCase("routes :1334, :1324, :1217: another agent's is not its to take back; the one it was given to may; the person withdraws with a reason its agent reads") { t in
            guard let lampd = RealLampD(t) else { return }
            for id in ["a", "b", "c"] { t.expectEqual(Q.file(lampd, id, Q.confirm.replacingOccurrences(of: "changelog", with: id).replacingOccurrences(of: #"{"kind""#, with: #"{"parallel":true,"kind""#)).code, 0) }
            let out = lampd.run(["item", "withdraw", "--item", "a"], session: Q.other)
            t.expect(out.code == 1 && out.err.contains("another agent's"), out.err)
            t.expectEqual(Q.row(lampd, "a")?.state, .pending)
            try? RegistroStore(paths: Q.desk(lampd).paths).append([RegistroEvent(at: Date(), .given(item: "b", to: "shop/qa"))])
            for (role, code) in [("ceo", Int32(1)), ("qa", 0)] {
                let call = "LAMPBOARD_RUN_PROJECT=shop LAMPBOARD_RUN_ROLE=\(role) exec \(lampd.binary) item withdraw --item b"
                t.expectEqual(RealLampD.run("/bin/bash", ["-c", call], home: lampd.home).code, code, role)
            }
            t.expectEqual(lampd.run(["item", "skip", "--item", "c", "--reason", "Out of date", "--device", "iphone"]).code, 0)
            t.expect(Q.state(lampd)["c"].flatMap { AnswerCourier.message($0) }?.contains("Reason: Out of date") == true, "its agent")
        },

        // theirs: server/src/services/issue-thread-interactions.test.ts › issueThreadInteractionService › refuses withdrawal when the linked tool action is already executing
        // theirs: server/src/__tests__/attention-close.test.ts › attention close, transfer and approval cancel (PAP-749 task 2b) › lets a person withdraw a stale card on a closed task
        TestCase("unit :354: one whose effects are being done is not taken back; attention-close :272: the person's goes on a task that ended too") { t in
            guard let lampd = DecisionCircuitSuite.home(t) else { return }
            t.expectEqual(DecisionCircuitSuite.propose(lampd, "d", DecisionCircuitSuite.ask(DecisionCircuitSuite.say())).code, 0)
            DecisionCircuitSuite.sql(lampd, "UPDATE requests SET state = 'answered' WHERE item = 'd'")
            DecisionCircuitSuite.sql(lampd, "UPDATE decisions SET state = 'running', chosen = 'yes', decidedBy = 'iphone' WHERE item = 'd'")
            let out = lampd.run(["item", "withdraw", "--item", "d"], session: Q.agent)
            t.expect(out.code == 1 && out.err.contains("its effects are being done"), out.err)
            t.expect(Q.state(lampd)["d"]?.isOpen == true, "as it was")
            t.expectEqual(DecisionCircuitSuite.propose(lampd, "e", DecisionCircuitSuite.ask(DecisionCircuitSuite.say())).code, 0)
            t.expectEqual(lampd.run(["item", "withdraw", "--item", "e", "--reason", "Changed my mind"], session: Q.agent).code, 0)
            t.expectEqual([DecisionCircuitSuite.row(lampd, "e")?.state.rawValue, DecisionCircuitSuite.row(lampd, "e")?.reason], ["cancelled", "Changed my mind"])
            RequestTaskSuite.task(lampd, "t")
            t.expectEqual(RequestTaskSuite.ask(lampd, "c", Q.confirm, of: "t").code, 0)
            RequestTaskSuite.end(lampd, "t", .cancel)
            t.expectEqual(lampd.run(["item", "skip", "--item", "c", "--device", "iphone"]).code, 0)
            t.expectEqual(Q.row(lampd, "c")?.state, .cancelled)
        },
    ]

    static let stale: [TestCase] = [

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › rejects a source-run question when a newer human comment was not delivered
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › allows a source-run question when the newer human comment is explicitly delivered
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › does not apply the delivery guard to approval interactions
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › does not treat the board concierge reply as human direction
        TestCase("svc :572, :600, :642, :667: a question asked past a word it has not read is refused with the word, which is then read; a yes waits for nothing; an agent's word is none") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(new(lampd, "a", Q.question("q", "First?")).code, 0)
            lampd.run(["item", "say", "--item", "a", "--text", "Working on it", "--by", "qa"], session: Q.agent)
            t.expectEqual(new(lampd, "b", Q.question("q", "Second?", more: #","parallel":true"#)).code, 0, "an agent's own word")
            _ = say(lampd, "a", "Use the blue one, and stop asking")
            t.expectEqual(new(lampd, "yes", Q.confirm).code, 0, "a yes or a no is of another time")
            let out = new(lampd, "c", Q.question("q", "Which colour?", more: #","parallel":true"#))
            t.expect(out.code == 1 && out.err.contains("Use the blue one, and stop asking") && out.err.contains("«First?»"), out.err)
            t.expectNil(Q.state(lampd)["c"], "nothing is written")
            t.expectEqual(AnswerCourier.messages(Q.state(lampd), now: Date()).count, 0, "read: the courier does not carry it twice")
            t.expectEqual(new(lampd, "c", Q.question("q", "Which colour?", more: #","parallel":true"#)).code, 0, "the same command again is taken")
            t.expectEqual(Q.respond(lampd, "c", #"{"answers":[{"questionId":"q","optionIds":["a"]}]}"#).code, 0)
            let plain = lampd.run(["item", "new", "--project", "shop", "--kind", "question", "--title", "Again?", "--id", "d", "--session", Q.agent], session: Q.agent)
            t.expect(plain.code == 1 && plain.err.contains("Resolved questions and answers"), "an answer too, and a plain question: \(plain.err)")
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › keeps legacy source snapshots compatible when delivered comments are unknown
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › rejects an explicitly mismatched source-run issue or agent
        TestCase("svc :622, :687: a conversation that is not known, another one's, and the person at a terminal are let be") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(new(lampd, "a", Q.question("q", "First?")).code, 0)
            _ = say(lampd, "a", "Stop")
            t.expectEqual(new(lampd, "b", Q.question("q", "Theirs?"), session: Q.other).code, 0, "another conversation's")
            t.expectEqual(new(lampd, "c", Q.question("q", "Mine?"), session: nil).code, 0, "the person's hands")
            t.expectEqual(AnswerCourier.messages(Q.state(lampd), now: Date()).count, 1, "and nothing is taken for read")
            // A rule's word to it is no word of the person's.
            t.expectEqual(new(lampd, "d", Q.question("q", "Other?"), session: Q.other, more: []).code, 0)
            try? RegistroStore(paths: Q.desk(lampd).paths).append([RegistroEvent(at: Date(), .said(item: "d", message: ItemMessage(id: "r1", by: "rule", name: "lampd", text: "Expired", at: Date(), what: RequestDesk.outcomeWord), back: nil))])
            t.expectEqual(new(lampd, "e", Q.question("q", "Then?", more: #","parallel":true"#), session: Q.other).code, 0)
        },
    ]

    static let relayed: [TestCase] = [

        // theirs: server/src/__tests__/confirmation-comment-resolution.test.ts › persists acceptance, explicit selection and source-message audit (checkbox=%s)
        // theirs: server/src/__tests__/confirmation-comment-resolution.test.ts › records refusal and its reason on the card
        TestCase("resolution :136, :161: their words on the card, written by the agent that asked as a yes, a choice, or a no with its reason; with the word it was, in one write") { t in
            guard let lampd = RealLampD(t) else { return }
            for (id, request, words, response, state) in [("c", Q.confirm, "Yes, go on", #"{"decision":"accept"}"#, "accepted"), ("b", Q.boxes, "Yes the second one", #"{"decision":"accept","selectedOptionIds":["w2"]}"#, "accepted"),
                                                          ("n", Q.confirm.replacingOccurrences(of: "changelog", with: "page"), "No: two typos", #"{"decision":"reject","reason":"Two typos"}"#, "rejected")] {
                t.expectEqual(Q.file(lampd, id, request.replacingOccurrences(of: #"{"kind""#, with: #"{"parallel":true,"kind""#)).code, 0)
                let word = say(lampd, id, words)
                let out = from(lampd, id, word, response)
                t.expectEqual(out.code, 0, out.err)
                let result = Q.result(lampd, id)
                t.expectEqual([Q.row(lampd, id)?.state.rawValue, result["fromWord"] as? String, Q.row(lampd, id)?.resolvedBy], [state, word, "iphone"])
                t.expect(Q.state(lampd)[id]?.answer?.hasPrefix("In your words: «\(words)»") == true, Q.state(lampd)[id]?.answer ?? "")
                t.expect(from(lampd, id, word, response).out.contains("said already"), "\(id) again")
            }
            t.expectEqual(Q.result(lampd, "b")["selectedOptionIds"] as? [String], ["w2"])
            t.expectEqual(Q.result(lampd, "n")["reason"] as? String, "Two typos")
        },

        // theirs: server/src/__tests__/confirmation-comment-resolution.test.ts › rejects %s answer evidence without effects
        TestCase("resolution :182: a word that is not theirs, not on this card, before it, not the last, an answer, a picture, or none is no answer") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(Q.file(lampd, "c", Q.confirm).code, 0)
            t.expectEqual(Q.file(lampd, "other", Q.boxes).code, 0)
            let elsewhere = say(lampd, "other", "Yes")
            lampd.run(["item", "say", "--item", "c", "--text", "Yes, says the agent", "--by", "qa"], session: Q.agent)
            let agents = Q.state(lampd)["c"]?.thread.last?.message.id ?? ""
            let early = say(lampd, "c", "Yes")
            let last = say(lampd, "c", "Wait, not yet")
            for (word, sentence) in [(agents, "is not the person's"), (elsewhere, "no word"), ("m-nope", "no word"), (early, "they said something after")] {
                let out = from(lampd, "c", word, #"{"decision":"accept"}"#)
                t.expect(out.code == 1 && out.err.contains(sentence), "\(sentence): \(out.err)")
            }
            t.expectEqual(Q.row(lampd, "c")?.state, .pending)
            func message(_ what: String?, by: String = "you", device: String? = "iphone", text: String = "Yes", at: Date) -> ItemMessage { ItemMessage(id: "m", by: by, text: text, at: at, device: device, what: what) }
            func refused(_ m: ItemMessage, after asked: Date = Date(timeIntervalSince1970: 1_800_000_000)) -> String? {
                let item = RegistroItem(id: "q", kind: .question, title: "q", owner: ItemOwner(project: "shop"), account: "a", author: "x", source: ItemSource(text: "q", via: "lampd item"), createdAt: asked)
                let entry = RegistroState(events: [RegistroEvent(at: asked, .created(item)), RegistroEvent(at: m.at, .said(item: "q", message: m, back: nil))])["q"]!
                return RequestDesk.wordRefusal(m, entry)
            }
            let late = Date(timeIntervalSince1970: 1_800_000_100), soon = Date(timeIntervalSince1970: 1_799_999_000)
            t.expectNil(refused(message(nil, at: late)))
            for (m, why) in [(message("answer", at: late), "an answer"), (message("stale", at: late), "kept, not sent"), (message("files", at: late), "a picture"), (message("spoke", at: late), "a session's"), (message("takeback", at: late), "taken back"),
                             (message(nil, by: "rule", at: late), "a rule"), (message(nil, device: nil, at: late), "no device"), (message(nil, text: "  ", at: late), "nothing"), (message(nil, at: soon), "before it")] { t.expect(refused(m) != nil, why) }
            t.expectEqual(from(lampd, "c", last, #"{"decision":"reject","reason":"Not yet"}"#).code, 0)
        },

        // theirs: server/src/__tests__/confirmation-comment-resolution.test.ts › does not rewrite an opposite decision or a different checkbox selection
        // theirs: server/src/__tests__/confirmation-comment-resolution.test.ts › fences %s execution
        // theirs: server/src/__tests__/confirmation-comment-resolution.test.ts › preserves %s restrictions
        // theirs: server/src/__tests__/confirmation-comment-resolution.test.ts › does not borrow checkbox defaults, unknown choices, or insufficient selections
        TestCase("resolution :175, :206, :219, :296: not another agent's card, not another kind, not their defaults, not an unknown choice, not another answer after it; the person answers as ever") { t in
            guard let lampd = RealLampD(t) else { return }
            for (id, request) in [("c", Q.confirm), ("b", Q.boxes), ("q", Q.question("q", "Which?")), ("v", Q.verdicts)] { t.expectEqual(Q.file(lampd, id, request).code, 0) }
            let words = ["c", "b", "q", "v"].map { say(lampd, $0, "Yes") }
            func refused(_ out: RealLampD.Out, _ sentence: String) { t.expect(out.code == 1 && out.err.contains(sentence), "\(sentence): \(out.err)\(out.out)") }
            refused(from(lampd, "c", words[0], #"{"decision":"accept"}"#, session: Q.other), "another agent's")
            refused(from(lampd, "q", words[2], #"{"answers":[]}"#), "only a yes or a no")
            refused(from(lampd, "v", words[3], #"{"verdicts":[{"id":"a","verdict":"approve"}]}"#), "only a yes or a no")
            refused(from(lampd, "b", words[1], #"{"decision":"accept"}"#), "say which")
            refused(from(lampd, "b", words[1], #"{"decision":"accept","selectedOptionIds":["nope"]}"#), "Unknown checkbox")
            refused(from(lampd, "c", words[0], #"{"decision":"revise","reason":"x"}"#), "accept or reject")
            refused(lampd.run(["item", "respond", "--item", "c", "--response", #"{"decision":"accept"}"#], session: Q.agent), "is the person's")
            t.expectEqual(["c", "b", "q", "v"].map { Q.row(lampd, $0)?.state }, [.pending, .pending, .pending, .pending])
            t.expectEqual(from(lampd, "c", words[0], #"{"decision":"accept"}"#).code, 0)
            refused(from(lampd, "c", words[0], #"{"decision":"reject","reason":"x"}"#), "accepted already")
            t.expectEqual(from(lampd, "b", words[1], #"{"decision":"accept","selectedOptionIds":["w1"]}"#).code, 0)
            refused(from(lampd, "b", words[1], #"{"decision":"accept","selectedOptionIds":["w2"]}"#), "accepted already")
            t.expectEqual(Q.file(lampd, "d", Q.confirm.replacingOccurrences(of: "changelog", with: "page")).code, 0)
            let word = say(lampd, "d", "Yes")
            t.expectEqual(Q.respond(lampd, "d", #"{"decision":"reject","reason":"By hand"}"#).code, 0)
            refused(from(lampd, "d", word, #"{"decision":"accept"}"#), "rejected already")
        },

        // theirs: server/src/__tests__/confirmation-comment-resolution.test.ts › serializes simultaneous retries into one decision and one audit record
        // theirs: server/src/__tests__/confirmation-comment-resolution.test.ts › does not emit a %s resolution when the provenance audit rolls back
        // theirs: server/src/__tests__/confirmation-comment-resolution.test.ts › rejects an obsolete plan revision
        TestCase("resolution :166, :142, :309: many at once are one; a write that fails writes nothing of it; a thing that moved is not approved by a word said before") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(Q.file(lampd, "c", Q.confirm).code, 0)
            let word = say(lampd, "c", "Yes"), said = Q.Said()
            DispatchQueue.concurrentPerform(iterations: 6) { _ in said.add("\(from(lampd, "c", word, #"{"decision":"accept"}"#).code)") }
            t.expectEqual(said.all, Array(repeating: "0", count: 6))
            let answers = RegistroStore(paths: Q.desk(lampd).paths).load().events.filter { if case .answered = $0.change { return true }; return false }
            t.expectEqual(answers.count, 1)
            let folder = RequestTargetSuite.folder(lampd)
            RequestTargetSuite.write("v1", folder + "/PLAN.md")
            t.expectEqual(Q.file(lampd, "p", RequestTargetSuite.confirm(RequestTargetSuite.file(folder))).code, 0)
            let yes = say(lampd, "p", "Yes")
            RequestTargetSuite.write("v2", folder + "/PLAN.md")
            let out = from(lampd, "p", yes, #"{"decision":"accept"}"#)
            t.expect(out.code == 1 && out.err.contains("changed since it was asked"), out.err)
            t.expectEqual(Q.file(lampd, "w", Q.boxes).code, 0)
            let one = say(lampd, "w", "Yes")
            try? Q.store(lampd)?.write { tx in _ = try tx.query("CREATE TRIGGER broken BEFORE INSERT ON outbox BEGIN SELECT RAISE(ABORT, 'broken'); END") }
            t.expect(from(lampd, "w", one, #"{"decision":"accept","selectedOptionIds":["w1"]}"#).code != 0, "not written")
            t.expectEqual(Q.row(lampd, "w")?.state, .pending)
        },
    ]

    static let overtaken: [TestCase] = [

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › expires ask_user_questions when a creator opts into comment supersede
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › expires request_checkbox_confirmation interactions when a user comments after creation
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › expires request confirmations when a creator opts into comment supersede
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › preserves resolved request_item_verdicts items when a later user comment supersedes the pending remainder
        TestCase("svc :1731, :2737, :3345, :3003: the kinds that opted in are over with the person's word, which its agent gets; the verdicts given stay") { t in
            guard let lampd = RealLampD(t) else { return }
            for (id, request) in [("q", Q.question("q", "Which?")), ("c", Q.confirm), ("b", Q.boxes), ("v", Q.verdicts)] {
                t.expectEqual(Q.file(lampd, id, request.replacingOccurrences(of: #""payload":{"version":1"#, with: #""payload":{"version":1\#(opted)"#)).code, 0, id)
                if id == "v" { t.expectEqual(Q.respond(lampd, "v", #"{"verdicts":[{"id":"a","verdict":"approve"}]}"#).code, 0) }
                let word = say(lampd, id, "No, forget it: do X")
                let result = Q.result(lampd, id)
                t.expectEqual([Q.row(lampd, id)?.state.rawValue, result["outcome"] as? String, result["wordId"] as? String, Q.row(lampd, id)?.resolvedBy], ["expired", "superseded_by_comment", word, "iphone"], id)
                t.expectEqual(Q.state(lampd)[id]?.isOpen, false)
                t.expect(AnswerCourier.messages(Q.state(lampd), now: Date(), only: [id]).map { $0.word.message.text }.contains("No, forget it: do X"), "its agent gets the words")
                t.expect(Q.respond(lampd, id, #"{"decision":"accept"}"#).code == 1, "\(id) is not answered any more")
            }
            t.expectEqual((Q.result(lampd, "v")["items"] as? [Any])?.count, 1)
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › keeps ask_user_questions pending by default when the user sends a message
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › keeps checkbox confirmations pending by default after a user comment
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › keeps item verdict requests pending by default after a user comment
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › keeps request confirmations pending by default when the user sends a message
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › keeps legacy request confirmations pending when comment supersede was not stored
        // theirs: packages/shared/src/issue-thread-interactions.test.ts › issue thread interaction schemas › parses ask_user_questions supersede flags and expired results
        TestCase("svc :1788, :2780, :3066, :3393, :3429 and sh :278: by default, or when it says no, a word leaves it as it is; the flag is read and is true or false") { t in
            guard let lampd = RealLampD(t) else { return }
            for (id, request) in [("q", Q.question("q", "Which?")), ("c", Q.confirm), ("b", Q.boxes), ("v", Q.verdicts), ("n", Q.confirm.replacingOccurrences(of: #""version":1"#, with: #""version":1,"supersedeOnUserComment":false"#).replacingOccurrences(of: "changelog", with: "page").replacingOccurrences(of: #"{"kind""#, with: #"{"parallel":true,"kind""#))] {
                t.expectEqual(Q.file(lampd, id, request).code, 0, id)
                _ = say(lampd, id, "Looking")
                t.expectEqual(lampd.run(["round"]).code, 0)
                t.expectEqual(Q.row(lampd, id)?.state, .pending, id)
            }
            t.expect(Q.file(lampd, "x", Q.confirm.replacingOccurrences(of: #""version":1"#, with: #""version":1,"supersedeOnUserComment":"yes""#)).err.contains("is true or false"), "its value")
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › does not supersede ask_user_questions for agent, system, or older user comments
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › does not supersede request confirmations for agent, system, or older user comments
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › does not supersede request confirmations for run-originated comments even under user auth
        TestCase("svc :1829, :3613, :3666: an agent's word, a rule's, one said before, a session's, an answer, a picture overtake nothing") { t in
            guard let lampd = RealLampD(t) else { return }
            let text = Q.question("q", "Which?").replacingOccurrences(of: #""payload":{"version":1"#, with: #""payload":{"version":1\#(opted)"#)
            t.expectEqual(Q.file(lampd, "q", text).code, 0)
            lampd.run(["item", "say", "--item", "q", "--text", "Any news?", "--by", "qa"], session: Q.agent)
            lampd.run(["item", "say", "--item", "q", "--text", "Which, then?", "--back"], session: Q.agent)
            try? RegistroStore(paths: Q.desk(lampd).paths).append([
                RegistroEvent(at: Date(), .said(item: "q", message: ItemMessage(id: "r", by: "rule", text: "x", at: Date(), device: "iphone"), back: nil)),
                RegistroEvent(at: Date(), .said(item: "q", message: ItemMessage(id: "f", by: "you", text: "x", at: Date(), device: "iphone", what: "files"), back: nil)),
                RegistroEvent(at: Date(), .said(item: "q", message: ItemMessage(id: "o", by: "you", text: "x", at: Date(timeIntervalSinceNow: -9_000), device: "iphone"), back: nil)),
                RegistroEvent(at: Date(), .spoke(item: "q", device: "mac")), RegistroEvent(at: Date(), .freeMessage(session: Q.agent)),
            ])
            t.expectEqual(lampd.run(["round"]).code, 0)
            t.expectEqual(Q.row(lampd, "q")?.state, .pending)
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › keeps a malformed %s pending while saving a comment and superseding a valid sibling
        TestCase("svc :3547: one that cannot be read stays as it is, and the word and its valid sibling go on") { t in
            guard let lampd = RealLampD(t) else { return }
            let text = Q.confirm.replacingOccurrences(of: #""payload":{"version":1"#, with: #""payload":{"version":1\#(opted)"#).replacingOccurrences(of: #"{"kind""#, with: #"{"parallel":true,"kind""#)
            for id in ["bad", "good"] { t.expectEqual(Q.file(lampd, id, text.replacingOccurrences(of: "changelog", with: id)).code, 0) }
            try? Q.store(lampd)?.write { tx in _ = try tx.query(#"UPDATE requests SET payload = json_remove(payload, '$.payload.prompt') WHERE item = 'bad'"#) }
            for id in ["bad", "good"] { _ = say(lampd, id, "Forget it") }
            t.expectEqual([Q.row(lampd, "bad")?.state, Q.row(lampd, "good")?.state], [.pending, .expired])
            t.expect(Q.state(lampd)["bad"]?.thread.last?.message.text == "Forget it", "the word is kept")
        },
    ]
}
