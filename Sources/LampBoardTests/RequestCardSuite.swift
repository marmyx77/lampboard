import Foundation
import LampBoardCore
import TestKit

/// The card of a request as its page draws it (approved mock 1 and 3): what it says, what a
/// press comes to, and that what leaves is what the engine takes.
enum RequestCardSuite {

    typealias R = RegistroSuite
    typealias Q = RequestSuite

    static let can = Set(RegistroInboxJSON.can)

    static func facts(_ text: String, state: String = "pending", result: String? = nil, bound: String? = nil, preparing: Bool? = nil, changed: [String]? = nil,
                      cut: Bool? = nil) -> RequestFacts {
        let fields = Q.fields(Q.json(text))
        func word(_ name: String) -> String? { if case .string(let s)? = fields[name] { return s }; return nil }
        return RequestFacts(kind: word("kind") ?? "", state: state, title: word("title"), summary: word("summary"), payload: fields["payload"],
                            result: result.map(Q.json), cut: cut, bound: bound.map(Q.json), preparing: preparing, changed: changed)
    }

    static func row(_ facts: RequestFacts, events: [RegistroEvent.Change] = []) -> RegistroInboxJSON.RowPayload? {
        let item = R.item("q", .question, role: "coder")
        let all = [RegistroEvent(at: R.at(0), .created(item))] + events.enumerated().map { RegistroEvent(at: R.at(Double($0 + 1)), $1) }
        let inbox = RegistroInbox(state: RegistroState(events: all), context: .init(now: R.at(30), heartbeat: R.at(30), route: { _ in InboxModelSuite.live }, request: { _ in facts }))
        return InboxList.rows(RegistroInboxJSON.payload(inbox)).first { $0.id == "q" }
    }

    static func card(_ facts: RequestFacts, _ draft: CardDraft = CardDraft(), can: Set<String> = can, titles: [String: String] = [:], whole: RequestFacts? = nil) -> RequestCard? {
        row(facts).flatMap { RequestCard($0, whole: whole, draft: draft, here: .init(can: can, name: "coder", titles: titles, now: R.at(30), calendar: ItemPageSuite.utc)) }
    }

    /// The card after these presses; what the last came to when it was no draft.
    static func after(_ facts: RequestFacts, _ acts: [CardAct], _ draft: CardDraft = CardDraft()) -> (card: RequestCard?, last: CardResult?) {
        var draft = draft, last: CardResult?
        for act in acts {
            last = card(facts, draft)?.press(act)
            if case .draft(let next, _)? = last { draft = next }
        }
        return (card(facts, draft), last)
    }

    /// What leaves is taken by the engine as it stands.
    static func taken(_ t: Assertions, _ text: String, _ result: CardResult?, earlier: Engine.JSON? = nil, _ line: UInt = #line) -> RequestOutcome? {
        let response: Engine.JSON
        switch result {
        case .say(.respond, _, let json?)?: response = json
        case .now(let json, _)?: response = json
        default: t.fail("nothing leaves, line \(line): \(String(describing: result))"); return nil
        }
        guard let request = Q.read(text).request else { t.fail("\(Q.read(text).problems)"); return nil }
        let answered = request.take(response, by: "mac", at: Q.t0, earlier: earlier)
        if Q.outcome(answered) == nil { t.fail("the engine refuses it, line \(line): \(Q.why(answered))") }
        return Q.outcome(answered)
    }

    static func words(_ result: CardResult?) -> String? {
        switch result {
        case .say(_, let text, _)?: return text
        case .now(_, let text)?, .words(let text)?: return text
        default: return nil
        }
    }

    static let suite = TestSuite("A request's card", questions + choices + decisions + standing)

    // MARK: questions

    static let four = Q.form("""
    {"id":"a","prompt":"What happens after a failed card payment?","required":true,"answerMode":"single_select","options":[{"id":"r","label":"Retry once, then ask the buyer","description":"About 4 in 10 recover on the second try","recommended":true},{"id":"s","label":"Ask the buyer at once"}],"customAnswer":{"enabled":true}},
    {"id":"b","prompt":"Who gets the failure notice?","required":true,"answerMode":"multi_select","options":[{"id":"buyer","label":"The buyer, by email","recommended":true},{"id":"desk","label":"support@example.com","recommended":true},{"id":"me","label":"Me, on the phone"}]},
    {"id":"c","prompt":"How many seconds before the retry?","required":true,"answerMode":"text","textValidation":{"inputType":"integer","minimum":5,"maximum":120}},
    {"id":"d","prompt":"Text of the email","required":false,"answerMode":"text","initialText":"Your payment did not go through.","textValidation":{"maxLength":200}}
    """)

    static let questions: [TestCase] = [
        TestCase("a form of four: what each is, the agent's proposals said, nothing marked for the person, its own text in its field") { t in
            guard let card = card(facts(four)) else { return t.fail("no card") }
            t.expectEqual(card.asks.map(\.id), ["a", "b", "c", "d"])
            t.expectEqual(card.asks.map(\.kind), [.one, .many, .number("5 to 120"), .text(max: 200)])
            t.expectEqual(card.asks.map(\.required), [true, true, true, false])
            t.expectEqual(card.asks[0].choices.map(\.label), ["Retry once, then ask the buyer", "Ask the buyer at once", "Something else"])
            t.expectEqual(card.asks[0].choices.map(\.proposed), [true, false, false])
            t.expect(card.asks.flatMap(\.choices).allSatisfy { !$0.on }, "nothing is marked")
            t.expectEqual(card.asks[1].help, "Choose one or more.")
            t.expectEqual(card.asks[3].help, "At most 200 characters.")
            t.expectEqual(card.asks[3].text, "Your payment did not go through.")
            t.expectEqual(card.summary, "1 of 4 answered")
            t.expectNil(card.audience, "the machine said nothing of who may answer: nothing is guessed")
        },
        // theirs: ui/src/lib/interaction-audience.test.ts › describeAttentionResolverAudience › stays silent rather than guessing a policy client-side
        TestCase("A-U05 the card says who may answer as the machine said it, for each kind: only you, anyone, anyone but who asked, a role; never a default of its own") { t in
            func said(_ policy: ResolverPolicy, creator: String? = nil, addressee: String? = nil) -> String? {
                var asked = facts(four)
                asked.mayAnswer = AudienceWords.said(.init(requested: policy, effective: policy), creator: creator, addressee: addressee)
                return card(asked)?.audience
            }
            t.expectEqual(said(.humanOnly), "Only you can answer")
            t.expectEqual(said(.anyone), "Anyone can answer")
            t.expectEqual(said(.notCreator, creator: "ada"), "Anyone but ada can answer")
            t.expectEqual(said(.anyone, addressee: "shop/release"), "Only shop/release or you can answer")
            t.expectEqual(said(.humanOnly, addressee: "shop/release"), "Addressed to shop/release · only you")
            // The row and the page say the same.
            var asked = facts(four)
            asked.mayAnswer = AudienceWords.said(.init(requested: .notCreator, effective: .notCreator), creator: "ada")
            guard let one = card(asked) else { return t.fail("no card") }
            t.expect(one.row.facts?.request?.mayAnswer?.short == one.audience, "\(one.audience ?? "-")")
        },
        TestCase("sent with some missing: each says what it lacks, nothing leaves; filled, it leaves in the engine's shape") { t in
            let tried = after(facts(four), [.send])
            t.expect(tried.card?.draft.tried == true, "tried is kept")
            t.expectEqual(tried.card?.asks.map(\.problem), ["Choose one.", "Choose one.", "Write a number.", nil])
            t.expectEqual(tried.card?.missing.map(\.id), ["a", "b", "c"])
            t.expectEqual(card(facts(four))?.missing.count, 0, "not before they tried")
            let done = after(facts(four), [.propose, .send], CardDraft().writing("20", in: .word("c")))
            t.expectEqual(words(done.last), "Retry once, then ask the buyer · The buyer, by email, support@example.com · 20 · Your payment did not go through.")
            let outcome = taken(t, four, done.last)
            t.expectEqual(outcome?.words, card(facts(four), done.card?.draft ?? CardDraft())?.reads, "what it says its agent reads is what its agent reads")
            t.expect(outcome?.words.contains("- How many seconds before the retry?: 20") == true, outcome?.words ?? "")
        },
        TestCase("one of them: a second mark takes the first's place, and «Something else» needs its words") { t in
            let two = after(facts(four), [.pick("a", "r"), .pick("a", "s")])
            t.expectEqual(two.card?.asks[0].choices.map(\.on), [false, true, false])
            let else_ = after(facts(four), [.pick("a", "r"), .pick("a", "custom"), .send])
            t.expectEqual(else_.card?.asks[0].choices.map(\.on), [false, false, true])
            t.expectEqual(else_.card?.asks[0].problem, "Say what else.")
            let written = after(facts(four), [.pick("a", "custom"), .pick("b", "me"), .send], CardDraft().writing("Hold it", in: .word("a")).writing("7", in: .word("c")))
            t.expect(taken(t, four, written.last)?.words.contains("failed card payment?: Hold it") == true, "the words are the answer")
            let back = after(facts(four), [.pick("a", "custom"), .pick("a", "r")], CardDraft().writing("Hold it", in: .word("a")))
            t.expectEqual(back.card.map { $0.asks[0].choices.map(\.on) }, [true, false, false])
            t.expect(back.card?.reads?.contains("Hold it") == false, "a mark put back leaves its words behind")
        },
        TestCase("some of them: each mark is put and taken off, and the order is the question's") { t in
            let marks = after(facts(four), [.pick("b", "me"), .pick("b", "buyer"), .pick("b", "desk"), .pick("b", "desk")])
            t.expectEqual(marks.card?.asks[1].choices.filter(\.on).map(\.id), ["buyer", "me"])
        },
        TestCase("a number: a word, a fraction, one too low and one too high are said; within its limits it is taken") { t in
            for (text, why) in [("ten", "A whole number, like 20."), ("7.5", "A whole number, like 20."), ("4", "Between 5 and 120."), ("121", "Between 5 and 120."), ("5", nil), ("120", nil)] {
                let got = after(facts(four), [.propose, .send], CardDraft().writing(text, in: .word("c")))
                t.expectEqual(got.card?.asks[2].problem, why, text)
                if why == nil { _ = taken(t, four, got.last) }
            }
        },
        TestCase("a text past its length says by how many; emptied by hand it is no answer and the agent's own text does not come back") { t in
            let long = CardDraft().writing(String(repeating: "x", count: 203), in: .word("d"))
            t.expectEqual(after(facts(four), [.send], long).card?.asks[3].problem, "3 characters too many.")
            let empty = after(facts(four), [.propose, .send], CardDraft().writing("", in: .word("d")).writing("20", in: .word("c")))
            t.expect(taken(t, four, empty.last)?.words.hasSuffix("Text of the email: No answer") == true, "not answered")
        },
        TestCase("a pattern that cannot be checked here is not a reason to hold an answer back: its machine judges it") { t in
            let text = Q.form(#"{"id":"k","prompt":"Key?","required":true,"answerMode":"text","textValidation":{"pattern":"^(?<y>[a-z]+)\\k<y>$"}},{"id":"z","prompt":"Z?","required":true,"answerMode":"text","textValidation":{"pattern":"^[a-z]$"}}"#)
            let got = after(facts(text), [.send], CardDraft().writing("ab", in: .word("k")).writing("9", in: .word("z")))
            t.expectEqual(got.card?.asks.map(\.problem), [nil, "Not written the way it asks."])
        },
        TestCase("one question with a short list is one press, as a plain page has it: its keys, its proposal, the engine's shape; with a written alternative it is a form") { t in
            let one = Q.form(#"{"id":"x","prompt":"Round or square?","required":true,"answerMode":"single_select","options":[{"id":"r","label":"Round","recommended":true},{"id":"s","label":"Square"}]}"#)
            let got = card(facts(one))
            t.expectEqual(got?.quick.map { [$0.key ?? "", $0.button.title] }, [["1", "Round"], ["2", "Square"]])
            t.expectEqual(got?.quick.map(\.proposed), [true, false])
            t.expectEqual(got?.act(key: "2"), .pick("x", "s"))
            t.expectNil(got?.act(key: "\r"), "nothing to send")
            t.expectEqual(words(got?.press(.pick("x", "s"))), "Square")
            t.expectEqual(taken(t, one, got?.press(.pick("x", "s")))?.event, .answer)
            t.expectEqual(card(facts(four))?.quick.count, 0)
            let custom = one.replacingOccurrences(of: #""answerMode""#, with: #""customAnswer":{"enabled":true},"answerMode""#)
            t.expectEqual(card(facts(custom))?.quick.count, 0, "it needs its field")
        },
        TestCase("keys: Return sends a form, a number marks nothing there") { t in
            t.expectEqual(card(facts(four))?.act(key: "\r"), .send)
            t.expectNil(card(facts(four))?.act(key: "1"))
        },
    ]

    // MARK: choices

    static let rename = Q.confirm(#","prompt":"Rename a field of the public API?","acceptLabel":"Rename it","rejectLabel":"Keep the old name","rejectRequiresReason":true"#)
    static let plan = Q.confirm(#","prompt":"Approve the plan for split payments?","acceptLabel":"Approve the plan","target":{"type":"file","folder":"/work/shop","path":"docs/split-payments.md","revisionNumber":2}"#)
    static let pages = Q.boxes(#","acceptLabel":"Redirect them","rejectLabel":"None of them","options":[{"id":"inst","label":"Install on Windows","description":"1,240 visits a month"},{"id":"api","label":"API v1 reference"},{"id":"faq","label":"Old FAQ"},{"id":"team","label":"Team page"}],"defaultSelectedOptionIds":["inst","api"],"minSelected":1,"maxSelected":3"#)
    static let photos = Q.verdicts(#","items":[{"id":"mug","label":"Mug, front","description":"Bright"},{"id":"bag","label":"Canvas bag"},{"id":"tee","label":"T-shirt"}],"verdicts":["approve","reject","defer"]"#)
    static let sale = #"{"kind":"suggest_tasks","title":"Tasks for the sale","payload":{"version":1,"tasks":[{"clientKey":"land","title":"Landing page","role":"design"},{"clientKey":"copy","parentClientKey":"land","title":"Texts","role":"writer"},{"clientKey":"ab","parentClientKey":"copy","title":"Two headlines","role":"writer"},{"clientKey":"price","title":"Price rules","role":"coder"}]}}"#

    static let choices: [TestCase] = [
        TestCase("a yes or no: its own labels; the no asks its reason where it is needed, and goes with it") { t in
            let card = card(facts(rename))
            t.expectEqual([card?.yesLabel, card?.noLabel, card?.changesLabel], ["Rename it", "Keep the old name", nil])
            t.expectEqual(card?.summary, "yes or no")
            let yes = after(facts(rename), [.yes])
            t.expectEqual(words(yes.last), "Rename it")
            t.expectEqual(taken(t, rename, yes.last)?.event, .accept)
            let open = after(facts(rename), [.refuse(.no)])
            t.expectEqual(open.card?.refusal?.hint, "needed, coder reads it")
            let bare = after(facts(rename), [.refuse(.no), .sendNo])
            t.expectEqual(bare.card?.refusal?.problem, "Write why. coder needs it to choose another way.")
            let no = after(facts(rename), [.refuse(.no), .sendNo], CardDraft().writing(" Too late ", in: .why))
            t.expectEqual(words(no.last), "Keep the old name: Too late")
            t.expect(taken(t, rename, no.last)?.words.contains("Reason: Too late") == true, "with its reason")
            t.expectNil(after(facts(rename), [.refuse(.no), .keep]).card?.refusal, "put away")
        },
        TestCase("a no that takes no reason goes at once; an optional one goes empty; the keys 1 and 2 are the two buttons") { t in
            let plain = Q.confirm(#","prompt":"Go?","allowDeclineReason":false"#)
            t.expectEqual(taken(t, plain, after(facts(plain), [.refuse(.no)]).last)?.event, .reject)
            let optional = Q.confirm(#","prompt":"Go?""#)
            t.expectEqual(after(facts(optional), [.refuse(.no)]).card?.refusal?.hint, "optional")
            t.expectEqual(taken(t, optional, after(facts(optional), [.refuse(.no), .sendNo]).last)?.event, .reject)
            t.expectEqual(card(facts(optional))?.act(key: "1"), .yes)
            t.expectEqual(card(facts(optional))?.act(key: "2"), .refuse(.no))
            t.expectNil(card(facts(optional))?.act(key: "3"))
        },
        TestCase("while its run works: yes is off and says why, no works") { t in
            let got = card(facts(rename, preparing: true))
            t.expect(got?.yesOff == true && got?.press(.yes) == nil, "no yes")
            t.expectEqual(got?.notes.map(\.title), ["Preparing…"])
            t.expectEqual(got?.summary, "preparing")
            t.expect(got?.press(.refuse(.no)) != nil, "a no is taken")
        },
        TestCase("a plan at its version: what it is about and when, sent back with words, moved under it nothing is approved") { t in
            let bound = #"[{"place":"target","target":{"type":"file","folder":"/work/shop","path":"docs/split-payments.md","sha256":"\#(String(repeating: "a", count: 64))"},"stamp":"120 \#(R.at(5).timeIntervalSince1970)"}]"#
            let got = card(facts(plan, bound: bound))
            t.expectEqual(got?.about?.name, "docs/split-payments.md")
            t.expectEqual(got?.about?.at?.hasPrefix("as of "), true)
            // Item 61: a file the card is about opens where it is.
            t.expectEqual(got?.about?.opens, InboxItem.Opens(folder: "/work/shop", path: "docs/split-payments.md"))
            t.expectNil(card(facts(Q.confirm(#","prompt":"Go?","target":{"type":"commit","folder":"/work/shop","ref":"main"}"#)))?.about?.opens, "a commit is no file")
            t.expectEqual([got?.yesLabel, got?.changesLabel, got?.noLabel], ["Approve the plan", "Ask for changes", nil])
            t.expectEqual(got?.summary, "docs/split-payments.md, version 2")
            let bare = after(facts(plan), [.refuse(.changes), .sendNo])
            t.expectEqual(bare.card?.refusal?.problem, "Write what to change.")
            let back = after(facts(plan), [.refuse(.changes), .sendNo], CardDraft().writing("Shorter", in: .why))
            t.expectEqual(taken(t, plan, back.last)?.result, Q.json(#"{"version":1,"outcome":"revision_requested","reason":"Shorter"}"#))
            let moved = card(facts(plan, bound: bound.replacingOccurrences(of: "\"stamp\"", with: "\"changed\":true,\"stamp\"")))
            t.expectNil(moved?.press(.yes), "a yes of what moved")
            t.expectEqual(moved?.about?.at?.hasPrefix("was "), true)
            let stamp = "120 \(R.at(5).timeIntervalSince1970)", nowStamp = "130 \(R.at(25).timeIntervalSince1970)"
            let now = card(facts(plan, bound: #"[{"place":"target","target":{"type":"file","folder":"/work/shop","path":"docs/split-payments.md","sha256":"\#(String(repeating: "a", count: 64))"},"stamp":"\#(stamp)","changed":true,"now":"\#(String(repeating: "b", count: 64))","nowStamp":"\#(nowStamp)"}]"#))
            t.expect(now?.about?.at?.contains(", now ") == true && now?.about?.at?.hasPrefix("was ") == true, now?.about?.at ?? "")
            let gone = card(facts(plan, bound: #"[{"place":"target","target":{"type":"file","folder":"/work/shop","path":"docs/split-payments.md","sha256":"\#(String(repeating: "a", count: 64))"},"stamp":"\#(stamp)","changed":true,"nowStamp":"x"}]"#))
            t.expect(gone?.about?.at?.hasSuffix(", gone") == true, gone?.about?.at ?? "")
            t.expectEqual(moved?.notes.first?.button?.act, .askAgain)
            t.expectEqual(words(moved?.press(.askAgain)), "What this is about changed after you asked. Ask me again on what is there now.")
            let sent = card(facts(plan, result: #"{"version":1,"outcome":"revision_requested","reason":"Shorter"}"#))
            t.expectEqual(sent?.notes.first?.title, "You asked for changes")
            t.expectEqual(sent?.summary, "changes asked")
        },
        TestCase("a list: the agent's choice ticked, a count, its limits, none of them") { t in
            let got = card(facts(pages))
            t.expectEqual(got?.list?.lines.map(\.on), [true, true, false, false])
            t.expectEqual([got?.list?.head, got?.list?.bounds, got?.list?.foot], ["2 of 4 chosen", "1 to 3", "The rest stay as they are"])
            t.expectEqual(got?.yesLabel, "Redirect them (2)")
            t.expectEqual(got?.summary, "2 selected")
            let many = after(facts(pages), [.mark("faq"), .mark("team")])
            t.expectEqual(many.card?.list?.foot, "1 too many")
            t.expectNil(many.card?.press(.yes), "past its limit")
            let none = after(facts(pages), [.markNone])
            t.expectEqual(none.card?.list?.foot, "choose at least 1")
            t.expectEqual(after(facts(pages), [.markNone, .markProposed]).card?.list?.head, "2 of 4 chosen")
            let sent = after(facts(pages), [.mark("inst"), .mark("team"), .yes])
            t.expectEqual(words(sent.last), "Redirect them: API v1 reference, Team page")
            t.expectEqual(Q.fields(taken(t, pages, sent.last)?.result)["selectedOptionIds"], Q.json(#"["api","team"]"#))
        },
        TestCase("verdicts: some now and the rest later, a drop needs its reason, what was given is not asked again") { t in
            let bare = after(facts(photos), [.verdict("mug", .approve), .verdict("tee", .reject), .sendVerdicts])
            t.expectEqual(bare.card?.things?.problem, "1 without a reason.")
            t.expectEqual(bare.card?.things?.shown.map(\.reasonMissing), [false, false, true])
            t.expectEqual(bare.card?.things?.shown[2].reasonHint, "Why drop it? coder reads this")
            let some = after(facts(photos), [.verdict("mug", .approve), .verdict("tee", .reject), .sendVerdicts], CardDraft().writing("Creased", in: .reason("tee")))
            guard case .now? = some.last else { return t.fail("part of it goes now: \(String(describing: some.last))") }
            t.expectEqual(words(some.last), "2 sent to coder. 1 still here.")
            let outcome = taken(t, photos, some.last)
            t.expectNil(outcome?.event, "still to be answered")
            let result = #"{"version":1,"outcome":"resolved","complete":false,"items":[{"id":"mug","verdict":"approve"},{"id":"tee","verdict":"reject","reason":"Creased"}]}"#
            let rest = card(facts(photos, result: result))
            t.expectEqual(rest?.things?.shown.map { $0.sent?.words }, ["Kept, sent", nil, "Dropped, sent"])
            t.expectEqual(rest?.things?.head, "2 of 3 decided")
            t.expectNil(rest?.press(.verdict("mug", .reject)), "given is given")
            let last = after(facts(photos, result: result), [.verdictRest, .sendVerdicts])
            t.expectEqual(words(last.last), "All 3 decided")
            t.expectEqual(taken(t, photos, last.last, earlier: Q.json(result))?.event, .answer)
        },
        TestCase("verdicts: a mark pressed again is taken off; a long list shows twelve and the rest when asked; no rest at once where it may not be") { t in
            t.expectEqual(after(facts(photos), [.verdict("mug", .approve), .verdict("mug", .approve)]).card?.things?.head, "0 of 3 decided")
            let many = Q.verdicts(#","allowBulkApprove":false,"items":["# + (0..<48).map { #"{"id":"p\#($0)","label":"Photo \#($0)"}"# }.joined(separator: ",") + "]")
            t.expectEqual(card(facts(many))?.things?.shown.count, 12)
            t.expectEqual(card(facts(many))?.things?.hidden, 36)
            t.expectEqual(after(facts(many), [.showAll]).card?.things?.shown.count, 48)
            t.expectNil(card(facts(many))?.press(.verdictRest))
        },
        TestCase("work proposed: a child brings its parents, a parent takes its children, and it says what its machine does of it") { t in
            let got = card(facts(sale))
            t.expectEqual(got?.tree?.lines.map(\.depth), [0, 1, 2, 0])
            t.expectEqual(got?.summary, "4 tasks, 2 with sub-tasks")
            let child = after(facts(sale), [.markNone, .mark("ab")])
            t.expectEqual(child.card?.tree?.lines.filter(\.on).map(\.id), ["land", "copy", "ab"])
            let parent = after(facts(sale), [.mark("land")])
            t.expectEqual(parent.card?.tree?.lines.filter(\.on).map(\.id), ["price"])
            t.expectEqual(got?.yesLabel, "Say yes to 4 tasks")
            t.expectEqual(got?.tree?.foot, "coder is told which ones.")
            t.expectEqual(card(facts(sale), can: can.union(["tasks"]))?.yesLabel, "Create 4 tasks", "where its machine makes them")
            t.expectNil(after(facts(sale), [.markNone, .yes]).last.flatMap { words($0) }, "none of them is a no")
            t.expectEqual(Q.fields(taken(t, sale, after(facts(sale), [.mark("land"), .yes]).last)?.result)["skippedClientKeys"], Q.json(#"["land","copy","ab"]"#))
            let no = after(facts(sale), [.refuse(.no), .sendNo], CardDraft().writing("Not this year", in: .why))
            t.expectEqual(words(no.last), "None of them: Not this year")
            t.expectEqual(taken(t, sale, no.last)?.event, .reject)
        },
    ]

    // MARK: decisions

    static let importer = #"{"kind":"decision","payload":{"version":1,"title":"The old importer?","options":[{"id":"keep","label":"Keep it until March","style":"primary","effects":[{"type":"set_status","item":"imp","status":"blocked","staleness":"lenient"}]},{"id":"give","label":"Give it to coder","effects":[{"type":"give","item":"imp","role":"coder","staleness":"strict"},{"type":"create_task","item":"imp","staleness":"lenient","draft":{"title":"Test it","role":"qa"}},{"type":"say_on_item","item":"imp","text":"{{input.note}}","staleness":"lenient"}]},{"id":"drop","label":"Stop it and drop it","style":"destructive","effects":[{"type":"stop_tree","item":"imp","reason":"{{input.note}}","staleness":"strict"}]}],"inputs":[{"id":"note","label":"Note for Old importer","required":true}]}}"#

    static let decisions: [TestCase] = [
        TestCase("a decision: each choice says what it does, by the items' names, the proposal first seen, the destructive one apart") { t in
            let got = card(facts(importer), titles: ["imp": "Old importer"])
            t.expectEqual(got?.options.map(\.key), ["1", "2", "3"])
            t.expectEqual(got?.options.map(\.proposed), [true, false, false])
            t.expectEqual(got?.options.map(\.destructive), [false, false, true])
            t.expectEqual(got?.options[1].effects.map(\.text), ["Old importer goes to coder", "New task for qa: Test it", "Writes on Old importer"])
            t.expectEqual(got?.options[1].effects.map(\.small), [nil, nil, "uses your words below"])
            t.expectEqual(got?.options[2].effects.map(\.icon), [.stop])
            t.expectEqual(got?.options[2].effects.map(\.small), [nil], "a stop's words are its reason, asked where it opens")
            t.expectEqual(got?.summary, "3 choices")
        },
        TestCase("a choice with a required input, and one that stops work: opened, its words needed, the word typed, then it goes once in the engine's shape") { t in
            let open = after(facts(importer), [.option("drop")])
            t.expectEqual(open.card?.options.map(\.open), [false, false, true])
            t.expectEqual(open.card?.options[2].fields.map(\.label), ["Note for Old importer (needed)"])
            t.expectEqual(open.card?.options[2].goes, false)
            let typed = after(facts(importer), [.option("drop")]).card?.draft.writing("stop", in: .typed) ?? CardDraft()
            t.expectEqual(after(facts(importer), [.go("drop")], typed).card?.options[2].fields.first?.missing, true, "no words, nothing goes")
            let unstopped = after(facts(importer), [.option("drop")]).card?.draft.writing("Nobody uses it", in: .word("note")) ?? CardDraft()
            t.expectNil(after(facts(importer), [.go("drop")], unstopped).last, "not typed, nothing goes")
            let go = after(facts(importer), [.go("drop")], typed.writing("Nobody uses it", in: .word("note")))
            t.expectEqual(words(go.last), "Stop it and drop it: Nobody uses it")
            t.expectEqual(taken(t, importer, go.last)?.event, .answer)
            t.expectNil(card(facts(importer))?.press(.go("keep")), "not opened, nothing goes")
        },
        TestCase("a choice with nothing to write goes by its one press; none of these is a no; the keys are its choices") { t in
            let plain = #"{"kind":"decision","payload":{"version":1,"title":"Which?","options":[{"id":"a","label":"One","effects":[]},{"id":"b","label":"Two","effects":[]}]}}"#
            t.expectEqual(taken(t, plain, card(facts(plain))?.press(.option("b")))?.event, .answer)
            t.expectEqual(card(facts(plain))?.press(.none), .say(.skip, "None of these", nil))
            t.expectEqual(card(facts(plain))?.act(key: "2"), .option("b"))
            t.expectNil(card(facts(plain))?.act(key: "3"))
        },
        TestCase("what it is about moved: the choices that were strict about it are off, with why, and its agent is asked again") { t in
            let got = card(facts(importer, changed: ["imp"]), titles: ["imp": "Old importer"])
            t.expectEqual(got?.options.map(\.off), [nil, "Off: Old importer is not as it was.", "Off: Old importer is not as it was."])
            t.expectEqual(got?.notes.map(\.title), ["Old importer changed after this was proposed"])
            t.expectNil(got?.press(.option("drop")))
            t.expect(got?.press(.option("keep")) != nil, "the lenient one stays")
            t.expectEqual(words(got?.press(.askAgain)), "Old importer changed since you proposed this. Propose it again on what is there now.")
        },
        TestCase("choices that come together: marked one by one, sent only when all are; with words to write they are apart") { t in
            func one(_ id: String, _ draft: CardDraft = CardDraft(), _ text: String? = nil) -> RequestCard? {
                let plain = #"{"kind":"decision","payload":{"version":1,"title":"\#(id)?","options":[{"id":"a","label":"One","style":"primary","effects":[]},{"id":"b","label":"Two","effects":[]}]}}"#
                var facts = Self.facts(text ?? plain)
                facts.bundle = Q.json(#"{"id":"v","title":"Three choices"}"#)
                guard var row = Self.row(facts) else { return nil }
                row.id = id
                return RequestCard(row, draft: draft, here: .init(can: can, name: "docs", now: R.at(30), calendar: ItemPageSuite.utc))
            }
            let open = [one("x"), one("y")].compactMap { $0 }
            guard open.count == 2, let none = CardBundle(of: open[0], among: open) else { return t.fail("no bundle") }
            t.expectEqual([none.line, none.members[0].detail], ["0 of 2", "Not chosen"])
            t.expect(!none.isReady && none.answers(open).isEmpty, "nothing goes by halves")
            let half = [one("x", CardDraft().with { $0.option = "b" }), one("y")].compactMap { $0 }
            t.expectEqual(CardBundle(of: half[0], among: half)?.isReady, false)
            let all = [one("x", CardDraft().with { $0.option = "b" }), one("y", CardDraft().with { $0.option = "a" })].compactMap { $0 }
            t.expectEqual(CardBundle(of: all[0], among: all)?.answers(all).map(\.text), ["Two", "One"])
            t.expectEqual(none.proposals.map(\.option), ["a", "a"])
            let apart = [one("x"), one("y", CardDraft(), importer)].compactMap { $0 }
            t.expectEqual(CardBundle(of: apart[0], among: apart)?.isTogether, false)
            t.expectNil(CardBundle(of: open[0], among: [open[0]]), "alone")
        },
        TestCase("what came of it: doing, all done, done in part with why, and what was left alone") { t in
            func outcomes(_ result: String) -> RequestCard.Outcomes? { card(facts(importer, state: "answered", result: result), titles: ["imp": "Old importer"])?.outcomes }
            let doing = outcomes(#"{"optionId":"give","inputs":{"note":"x"}}"#)
            t.expectEqual([doing?.head, doing?.foot], ["Doing it", nil])
            t.expectEqual(doing?.effects.map(\.stage), [.running, .waiting, .waiting])
            let part = outcomes(#"{"optionId":"give","execution":"partial","effects":[{"type":"give","item":"imp","status":"skipped","error":"target_changed","result":{}},{"type":"create_task","item":"imp","status":"failed","error":"effect_execution_failed","result":{"message":"qa is not in the team any more"}},{"type":"say_on_item","item":"imp","status":"executed","error":null,"result":{}}]}"#)
            t.expectEqual(part?.head, "1 done, 1 failed, 1 skipped")
            t.expectEqual(part?.effects.map(\.small), ["Changed since it was proposed: left alone.", "qa is not in the team any more", nil])
            t.expectEqual(part?.foot, "The others were not held back. coder is told what came of each.")
            let done = outcomes(#"{"optionId":"keep","execution":"succeeded","effects":[{"type":"set_status","item":"imp","status":"executed","error":null,"result":{}}]}"#)
            t.expectEqual([done?.head, done?.option], ["All done", "Keep it until March"])
            t.expectNil(outcomes(#"{"outcome":"dismissed","optionId":"keep","dismissed":true}"#), "set aside did nothing")
        },
    ]

    // MARK: how it stands

    static let standing: [TestCase] = [
        TestCase("a pending request is not withdrawn from the list's menu: Skip takes it back, and the menu says so as lampd does") { t in
            let pending = row(facts(rename)), answered = row(facts(rename, state: "accepted"))
            t.expect(pending?.facts?.verbs.contains("withdraw") == false, "\(pending?.facts?.verbs ?? [])")
            t.expectEqual(pending?.facts?.noWithdraw, ItemFacts.requestWithdraw)
            guard let pending else { return t.fail("no row") }
            let menu = InboxClose(InboxDeskSuite.item(pending, can: Set(RegistroInboxJSON.can))).entries
            t.expect(!menu.contains(.withdraw), "\(menu)")
            t.expectEqual(menu.last, .noWithdraw(ItemFacts.requestWithdraw))
            t.expect(answered?.facts?.noWithdraw != ItemFacts.requestWithdraw, "one that is not pending is not a request's to take back")
        },
        TestCase("no card: no form, a version or a kind this reader does not know; and where its machine takes no answer nothing is pressed") { t in
            var newer = facts(rename)
            newer.v = 2
            t.expectNil(card(newer))
            var other = facts(rename)
            other.kind = "a_kind_of_tomorrow"
            t.expectNil(card(other))
            t.expectNil(card(facts(rename), can: ["say"])?.press(.yes), "an older machine")
            t.expectNil(card(facts(rename, state: "accepted"))?.press(.yes), "answered already")
        },
        TestCase("one that cannot be read is alone: it says so, offers to ask again, and answers nothing") { t in
            let bad = RequestFacts(kind: "request_confirmation", state: "pending", payload: Q.json(#"{"version":1}"#))
            let got = card(bad)
            t.expectEqual(got?.body, .unreadable)
            t.expectEqual(words(got?.press(.askAgain)), "Your question cannot be read here. Ask me again.")
            t.expectEqual(got?.press(.written), .details)
            t.expectNil(got?.press(.yes))
            t.expectEqual(got?.summary, "cannot be read")
        },
        TestCase("a form too long for its row is asked for whole, and drawn when it has come") { t in
            let bare = RequestFacts(kind: "ask_user_questions", state: "pending", cut: true)
            t.expectEqual(card(bare)?.body, .coming)
            t.expect(card(bare)?.wantsWhole == true && card(bare)?.press(.send) == nil, "nothing to send yet")
            let whole = card(bare, whole: facts(four))
            t.expectEqual(whole?.asks.count, 4)
            t.expect(whole?.wantsWhole == false, "whole")
        },
        TestCase("set aside: it can still be answered, and says so; skipped and set aside leave as the engine's own verbs") { t in
            let aside = facts(rename, result: #"{"version":1,"outcome":"dismissed"}"#)
            t.expectEqual(card(aside)?.notes.map(\.title), ["You can still answer"])
            t.expectNil(card(aside)?.act(key: "1"), "not until it is taken up")
            let up = after(aside, [.answerIt])
            t.expectEqual(up.card?.notes.count, 0)
            t.expectEqual(up.card?.act(key: "1"), .yes)
            t.expectNil(card(aside)?.press(.setAside), "already")
            t.expectEqual(card(facts(rename))?.press(.skip), .say(.skip, "Skip it", nil))
            t.expectEqual(card(facts(rename))?.press(.setAside), .say(.dismiss, "Set it aside", nil))
        },
        TestCase("how it ended without its answer: each with its own word, never done") { t in
            func ending(_ result: String, kind: String = rename, state: String = "cancelled") -> RequestEnding? { RequestEnding(facts(kind, state: state, result: result), name: "coder") }
            t.expectEqual(ending(#"{"outcome":"skipped","reason":"late"}"#)?.text, "Skipped by you. \"late\" coder decides, or drops it.")
            t.expectEqual(["cancelled", "withdrawn", "superseded_by_newer_request", "superseded_by_comment", "task_closed", "stale_target", "answered_in_words", "expired"].map { ending(#"{"outcome":"\#($0)"}"#)?.word },
                          ["Cancelled", "Withdrawn", "Replaced", "You spoke after it", "Closed with its task", "Changed under it", "Answered in words", "Expired"])
            t.expectEqual(ending(#"{"outcome":"superseded_by_newer_request","supersededBy":"q2"}"#)?.shows, "q2")
            t.expectEqual(ending(#"{"outcome":"dismissed","dismissed":true}"#, kind: importer)?.word, "None of these")
            t.expectEqual(ending(#"{"outcome":"expired","reason":"target_completed"}"#, kind: importer, state: "expired")?.text, "What it was about was already done, so it closed by itself. Nothing happened.")
            t.expectEqual(ending(#"{"optionId":"keep","execution":"partial","effects":[{"status":"executed"},{"status":"failed"}]}"#, kind: importer, state: "answered"),
                          RequestEnding("Partly done", "1 of 2 done. coder is told.", reopens: false))
            t.expectNil(ending(#"{"optionId":"keep","execution":"succeeded","effects":[]}"#, kind: importer, state: "answered"), "done is done")
            t.expectNil(ending(#"{"outcome":"accepted"}"#, state: "accepted"), "answered")
            t.expectNil(RequestEnding(facts(rename), name: "coder"), "pending")
        },
        TestCase("a refusal says what stands, and what to do with what was marked") { t in
            let got = card(facts(rename))
            let already = got?.note(ItemRefusal(item: "q", why: "answered already", code: .alreadyAnswered, by: "iPhone", at: R.at(20), answer: "Rename it"))
            t.expectEqual(already?.title.hasPrefix("Already answered from your iPhone at "), true, already?.title ?? "")
            t.expectEqual(already?.text, "The iPhone said \"Rename it\". That one counts. What you marked is kept here, not sent.")
            let other = got?.note(ItemRefusal(item: "q", why: "a reason is needed\nto say no", code: .invalid))
            t.expectEqual([other?.title, other?.text], ["Not recorded", "A reason is needed to say no."])
            t.expectEqual(other?.tone, .bad)
        },
        TestCase("what is pressed on a card leaves by the verb its row takes, and is held, kept and given back as the rest; an older machine sends nothing") { t in
            guard let row = row(facts(rename)) else { return t.fail("no row") }
            let say = InboxSay(.respond, text: "Rename it", pressed: R.at(30), to: "coder", response: Q.json(#"{"decision":"accept"}"#))
            let action = say.action(item: "q", on: row, can: can, files: [])
            t.expectEqual(action?.verb, .respond)
            t.expectEqual(action?.response, Q.json(#"{"decision":"accept"}"#))
            t.expectNil(action?.problem)
            t.expectNil(say.action(item: "q", on: row, can: ["say"], files: []), "an older machine")
            t.expectEqual(InboxSay(.skip, text: "Skip it", pressed: R.at(30), to: "coder").action(item: "q", on: row, can: can, files: [])?.verb, .skip)
            let data = (try? JSONEncoder().encode(InboxLocal(say, .held))) ?? Data()
            t.expectEqual((try? JSONDecoder().decode(InboxLocal.self, from: data))?.say.response, say.response, "kept across a quit")
            t.expect(InboxDrafts().with { $0.local["q"] = InboxLocal(say, .held) }.recovered().local["q"]?.stage == .kept, "after a crash one press sends it")
            t.expect(InboxLocal(say, .sent, at: R.at(30), known: []).heard(in: row) == false, "not heard yet")
            let answered = Self.row(facts(rename, state: "accepted"))
            t.expect(answered.map { InboxLocal(say, .sent, at: R.at(30), known: []).heard(in: $0) } == true, "its machine says it")
        },
        TestCase("A-I01: a form's row says what there is to do on it, in the minutes' place; a row with no form is as ever") { t in
            guard let row = row(facts(four)) else { return t.fail("no row") }
            var list = InboxList(rows: [row], looking: .init(), now: R.at(30), calendar: ItemPageSuite.utc)
            let plain = list.line(row).under
            list.summary = { $0.id == "q" ? card(facts(four))?.summary : nil }
            t.expect(list.line(row).under.hasSuffix(" · 1 of 4 answered"), list.line(row).under)
            t.expect(!list.line(row).under.contains(" min"), "no minutes beside it")
            list.summary = { _ in nil }
            t.expectEqual(list.line(row).under, plain)
        },
        TestCase("the drafts of an app that predates the cards are read") { t in
            let old = #"{"text":{"q":"hello"},"files":{},"slots":{},"local":{},"seen":{}}"#
            let drafts = try? JSONDecoder().decode(InboxDrafts.self, from: Data(old.utf8))
            t.expectEqual(drafts?.text["q"], "hello")
            t.expect(drafts != nil && drafts?.cards == nil, "read, with no cards")
        },
        TestCase("the page of one that ended: its word where the kind was, a box that is not green, and the newer one to open") { t in
            guard let row = row(facts(rename, state: "expired", result: #"{"outcome":"superseded_by_newer_request","supersededBy":"q2"}"#), events: [.withdrawn(item: "q", by: "agent")]) else { return t.fail("no row") }
            let item = InboxItem(row, here: .init(now: R.at(30), calendar: ItemPageSuite.utc, can: can))
            t.expectEqual(item.kind.text, "Replaced")
            t.expectEqual(item.kind.tone, "closed")
            t.expectEqual(item.boxes.map(\.title), ["Replaced"])
            t.expectEqual(item.boxes.map(\.tone), [.plain])
            t.expect(item.boxes.first?.buttons.contains { $0.act == .show("q2") } == true, "\(item.boxes)")
        },
    ]
}

private extension InboxDrafts {
    func with(_ change: (inout InboxDrafts) -> Void) -> InboxDrafts {
        var out = self
        change(&out)
        return out
    }
}
