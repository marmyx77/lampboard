import Foundation
import LampBoardCore
import TestKit

/// A choice with effects, as it is written and chosen (A-D01, A-D02). Cases of Paperclip's
/// `packages/shared/src/decision.test.ts` and of `decisions-service.test.ts`.
enum DecisionSuite {

    static func json(_ text: String) -> Engine.JSON { (try? JSONDecoder().decode(Engine.JSON.self, from: Data(text.utf8))) ?? .null }
    static func request(_ payload: String) -> String { #"{"kind":"decision","payload":{"version":1,"title":"Choose",\#(payload)}}"# }
    static func options(_ list: String, _ more: String = "") -> String { request(#""options":[\#(list)]\#(more)"#) }
    static func effects(_ list: String, style: String = "default") -> String { options(#"{"id":"yes","label":"Yes","style":"\#(style)","effects":[\#(list)]}"#) }
    static func read(_ text: String) -> (request: ItemRequest?, problems: [RequestProblem]) { ItemRequest.read(json(text)) }
    static func decision(_ text: String) -> Decision? { if case .decision(let d)? = read(text).request?.payload { return d }; return nil }
    static func refuses(_ t: Assertions, _ text: String, _ sentence: String) {
        let got = read(text)
        t.expect(got.request == nil && got.problems.contains { $0.description.contains(sentence) }, "«\(sentence)» not in \(got.problems)")
    }
    static let empty = #"{"id":"no","label":"No","effects":[]}"#

    static let suite = TestSuite("Decisions with effects", [

        // theirs: packages/shared/src/decision.test.ts › decision validators › accepts all six effect variants
        TestCase("decision :13: the six effects are read, each with what it needs") { t in
            let six = [#"{"type":"say_on_item","item":"a","staleness":"lenient","text":"Approved with {{input.note}}"}"#,
                       #"{"type":"create_task","item":"a","staleness":"strict","draft":{"title":"Follow up","role":"qa","parent":"a","waitsFor":["b"]}}"#,
                       #"{"type":"set_status","item":"a","staleness":"strict","status":"done","comment":"Decision approved"}"#,
                       #"{"type":"give","item":"a","staleness":"lenient","role":"qa"}"#,
                       #"{"type":"stop_tree","item":"a","staleness":"strict","reason":"No longer needed"}"#,
                       #"{"type":"unblock","item":"a","staleness":"strict","removes":["b"]}"#]
            let read = decision(effects(six.joined(separator: ","), style: "destructive"))
            // Theirs are six; ours has a seventh, the archive proposal's own (D420), read in TidySuite.
            t.expectEqual(read?.effects.map(\.kind), DecisionEffect.Kind.allCases.filter { $0 != .archive })
            let draft = read?.effects[1].draft
            t.expectEqual([draft?.title, draft?.role, draft?.parent, draft?.waitsFor.joined()], ["Follow up", "qa", "a", "b"])
            t.expectEqual(read?.effects[2].status, .done)
            t.expectEqual(read?.items, ["a", "b"])
            t.expectEqual(read?.effects.map(\.words).first, "Says on a: Approved with {{input.note}}")
        },

        // theirs: packages/shared/src/decision.test.ts › decision validators › rejects malformed and unknown effects
        TestCase("decision :59: a malformed effect, and one that is none, are refused, each with what it lacks") { t in
            for (effect, sentence) in [(#"{"type":"say_on_item","item":"a","staleness":"strict"}"#, "text: is needed"), (#"{"type":"delete_project","item":"a","staleness":"strict"}"#, "type: is one of"),
                                       (#"{"type":"give","item":"a","staleness":"strict"}"#, "role: is needed"), (#"{"type":"say_on_item","staleness":"strict","text":"x"}"#, "item: is needed"),
                                       (#"{"type":"say_on_item","item":"a","text":"x"}"#, "staleness: is one of"), (#"{"type":"create_task","item":"a","staleness":"strict"}"#, "draft: is needed"),
                                       (#"{"type":"create_task","item":"a","staleness":"strict","draft":{"title":"x"}}"#, "role: is needed"), (#"{"type":"set_status","item":"a","staleness":"strict","status":"fine"}"#, "status: is one of"),
                                       (#"{"type":"unblock","item":"a","staleness":"strict"}"#, "removes: is needed"), (#"{"type":"unblock","item":"a","staleness":"strict","removes":[]}"#, "needs at least 1"),
                                       (#"{"type":"say_on_item","item":"a","staleness":"strict","text":"x","shell":"rm"}"#, "shell: is not a field here")] { refuses(t, effects(effect), sentence) }
        },

        // theirs: packages/shared/src/decision.test.ts › decision validators › forces cancel-tree effects to be strict and destructive
        TestCase("decision :77: a tree is stopped only as it was shown, by an option that says it destroys") { t in
            func stop(_ staleness: String) -> String { #"{"type":"stop_tree","item":"a","staleness":"\#(staleness)","reason":"No longer needed"}"# }
            refuses(t, effects(stop("lenient"), style: "destructive"), "is strict")
            refuses(t, effects(stop("strict")), "must use destructive style")
            t.expectEqual(decision(effects(stop("strict"), style: "destructive"))?.options.first?.style, .destructive)
        },

        // theirs: packages/shared/src/decision.test.ts › decision validators › enforces option, input, and effect limits
        TestCase("decision :109: eight options, four inputs, ten effects, and not one more") { t in
            func many(_ n: Int, _ one: (Int) -> String) -> String { (0..<n).map(one).joined(separator: ",") }
            func opts(_ n: Int) -> String { options(many(n) { #"{"id":"o\#($0)","label":"O","effects":[]}"# }) }
            t.expectEqual(decision(opts(8))?.options.count, 8)
            refuses(t, opts(9), "takes at most 8")
            refuses(t, options(""), "needs at least 1")
            func inputs(_ n: Int) -> String { options(empty, #","inputs":[\#(many(n) { #"{"id":"i\#($0)","label":"I"}"# })]"#) }
            t.expectEqual(decision(inputs(4))?.inputs.count, 4)
            refuses(t, inputs(5), "takes at most 4")
            func says(_ n: Int) -> String { effects(many(n) { _ in #"{"type":"say_on_item","item":"a","staleness":"strict","text":"C"}"# }) }
            t.expectEqual(decision(says(10))?.effects.count, 10)
            refuses(t, says(11), "takes at most 10")
            refuses(t, options(#"{"id":"a","label":"\#(String(repeating: "l", count: 241))","effects":[]}"#), "label: is longer than 240")
            refuses(t, options(#"{"id":"a","label":"A","description":"\#(String(repeating: "l", count: 2001))","effects":[]}"#), "longer than 2000")
            refuses(t, options(#"{"id":"a","label":"A"}"#), "effects: is needed")
            refuses(t, options(empty, #","inputs":[{"id":"i","label":"I","maxLength":20001}]"#), "maxLength")
            t.expect(read(options(empty, #","inputs":[{"id":"a b","label":"I"}]"#)).request != nil, "an id is theirs: trimmed, 1 to 120")
            refuses(t, options(#"{"id":"no","label":"No","style":null,"effects":[]}"#), "style: is left out")
            refuses(t, options(#"{"id":"dismissed","label":"D","effects":[]}"#), "what setting it aside is called")
            refuses(t, options(empty, #","expiresAt":"tomorrow""#), "expiresAt: is a moment")
        },

        // theirs: packages/shared/src/decision.test.ts › decision validators › rejects duplicate option and input ids
        TestCase("decision :147: an option twice, an input twice") { t in
            refuses(t, options(empty + "," + empty), "Decision option ids must be unique")
            refuses(t, options(empty, #","inputs":[{"id":"i","label":"One"},{"id":"i","label":"Two"}]"#), "Decision input ids must be unique")
        },

        TestCase("chosen: an option of its own, what it needs written, nothing else; what was written goes where it is named") { t in
            let text = options(empty + #",{"id":"yes","label":"Yes","effects":[]}"#, #","inputs":[{"id":"note","label":"Note","required":true,"maxLength":5},{"id":"more","label":"More"}]"#)
            guard let request = read(text).request else { return t.fail("not read") }
            func take(_ response: String) -> ItemRequest.Answered { request.take(json(response), by: "iphone", at: Date()) }
            func why(_ response: String) -> String { if case .refused(let p) = take(response) { return p.map(\.description).joined(separator: "; ") }; return "taken" }
            for (response, sentence) in [(#"{"optionId":"maybe","inputs":{"note":"x"}}"#, "Unknown optionId: maybe"), (#"{"optionId":"yes"}"#, "Input note is required"), (#"{"optionId":"yes","inputs":{"note":"  "}}"#, "is required"),
                                         (#"{"optionId":"yes","inputs":{"note":"123456"}}"#, "is too long"), (#"{"optionId":"yes","inputs":{"note":"x","other":"y"}}"#, "Unknown input: other"),
                                         (#"{"optionId":"yes","inputs":{"note":1}}"#, "is not text"), (#"{"inputs":{"note":"x"}}"#, "optionId: is needed"), (#"{"optionId":"yes","inputs":[]}"#, "is an object")] {
                t.expect(why(response).contains(sentence), "\(sentence): \(why(response))")
            }
            guard case .taken(let outcome, _) = take(#"{"optionId":"yes","inputs":{"note":"12345"}}"#) else { return t.fail("refused") }
            t.expectEqual(outcome.result, json(#"{"version":1,"outcome":"decided","optionId":"yes","inputs":{"note":"12345"}}"#))
            t.expectEqual(Decision.interpolate("A {{input.note}} b {{input.none}}{{input.note}} {{ input.note }} {{input.a b}}", ["note": "$0 x"]), "A $0 x b $0 x {{ input.note }} {{input.a b}}")
        },

        TestCase("on a plain page: what each option does is said; one that destroys, or wants words, is chosen only in its form") { t in
            let say = #"{"type":"say_on_item","item":"a","staleness":"strict","text":"Go\non"}"#
            guard let request = read(options(#"{"id":"yes","label":"Yes","description":"At once","effects":[\#(say)]},"# + empty, #","body":"Why""#)).request else { return t.fail("not read") }
            t.expectEqual(RequestWords.plain(request), "· Yes — At once\n    Says on a: Go on\n· No\n    does nothing\n\nIn its author's words:\nWhy")
            t.expectEqual(request.plainOptions.map(\.id), ["yes", "no"])
            t.expectEqual(request.plainAnswer(option: "yes", text: "yes", by: "mac", at: Date(), earlier: nil)?.1, json(#"{"version":1,"outcome":"decided","optionId":"yes","inputs":{}}"#))
            t.expect(request.plainAnswer(option: nil, text: "yes", by: "mac", at: Date(), earlier: nil) == nil, "a word is no choice")
            for other in [effects(#"{"type":"say_on_item","item":"a","staleness":"strict","text":"x"}"#, style: "destructive"), options(empty, #","inputs":[{"id":"i","label":"I","required":true}]"#)] {
                guard let request = read(other).request else { return t.fail("not read") }
                t.expectEqual(request.plainOptions, [])
                t.expect(request.plainAnswer(option: "yes", text: "yes", by: "mac", at: Date(), earlier: nil) == nil, "and a press that is none is no choice")
            }
        },

        TestCase("a decision's states: chosen once, ended once, and nothing after its end") { t in
            t.expectEqual(DecisionState.open.after(.decide), .to(.running))
            for (event, end) in [(DecisionState.Event.succeed, DecisionState.succeeded), (.part, .partial), (.fail, .failed)] { t.expectEqual(DecisionState.running.after(event), .to(end)) }
            for end in [DecisionState.succeeded, .partial, .failed, .dismissed, .cancelled, .expired] {
                for event in DecisionState.Event.allCases { if case .to = end.after(event) { t.fail("\(end) takes \(event)") } }
            }
        },
    ])
}
