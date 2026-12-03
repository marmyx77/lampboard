import Foundation
import LampBoardCore
import TestKit

/// The review a task needs (A-I41), its rule alone. Cases of Paperclip's `required-quality-review`
/// (review), by line; the rest of them are in `RequiredReviewCircuitSuite`, on the real `lampd`.
enum RequiredReviewSuite {

    typealias R = RequiredReview
    static func json(_ text: String) -> Engine.JSON { (try? JSONDecoder().decode(Engine.JSON.self, from: Data(text.utf8))) ?? .null }
    static let two = R(slots: [.init(key: "copy", label: "Blog copy"), .init(key: "visual", label: "Supporting visual")])
    static func read(_ deliverables: String, version: String = "1", more: String = "") -> R? { R.read(json(#"{"version":\#(version),"deliverables":\#(deliverables)\#(more)}"#)).review }
    static func card(_ item: String, _ slot: String, _ verdict: ItemVerdicts.Verdict? = .approve, state: RequestState = .accepted, hash: String = two.hash, persons: Bool = true) -> R.Card {
        R.Card(item: item, slot: slot, hash: hash, state: state, verdict: verdict, isPersons: persons)
    }
    static func missing(_ cards: [R.Card], current: @escaping (R.Card) -> Bool = { _ in true }) -> [String] { two.missing(cards, isCurrent: current).map { "\($0.slot.key) \($0.reason.rawValue)" } }

    static let suite = TestSuite("the review a task needs", [

        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › retains the optional policy and validates unique required output keys
        TestCase("review :52: one to ten deliverables, each with its own key and a label; what is read is written the same") { t in
            t.expectEqual(R.read(two.json).review, two)
            t.expectEqual(read(#"[{"key":"copy","label":"  Blog copy "}]"#), R(slots: [.init(key: "copy", label: "Blog copy")]))
            for bad in [#"[{"key":"copy","label":"a"},{"key":"copy","label":"b"}]"#, "[]", #"[{"key":"Copy","label":"a"}]"#, #"[{"key":"1a","label":"a"}]"#, #"[{"key":"a b","label":"a"}]"#, #"[{"key":"a","label":" "}]"#,
                        #"[{"key":"a","label":"\#(String(repeating: "x", count: 121))"}]"#, #"[{"key":"\#(String(repeating: "a", count: 81))","label":"a"}]"#, #"[{"key":"a","label":"a","more":1}]"#, "null",
                        "[" + (0..<11).map { #"{"key":"k\#($0)","label":"a"}"# }.joined(separator: ",") + "]"] {
                t.expectNil(read(bad), bad)
            }
            t.expectNil(read(#"[{"key":"a","label":"a"}]"#, version: "2"))
            t.expectNil(read(#"[{"key":"a","label":"a"}]"#, more: #","publish":true"#))
            t.expect(read("[" + (0..<10).map { #"{"key":"k-_\#($0)","label":"a"}"# }.joined(separator: ",") + "]") != nil, "ten")
        },

        TestCase("another label, another key, one less is another requirement; another order is the same; nothing runs together") { t in
            t.expectEqual(R(slots: two.slots.reversed()).hash, two.hash)
            let others = [R(slots: [two.slots[0]]), R(slots: [.init(key: "copy", label: "Revised scope"), two.slots[1]]), R(slots: [.init(key: "copy2", label: "Blog copy"), two.slots[1]]),
                          R(slots: [.init(key: "copy", label: "Blog copy\u{1}visual\u{0}Supporting visual")])]
            t.expectEqual(Set((others + [two]).map(\.hash)).count, 5)
            t.expectEqual(two.hash.count, 64)
        },

        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › protects accepted requirements from agent removal or weakening and permits audited human edits
        TestCase("review :77: an agent may ask for a review and say it again; only the person changes one or takes it away") { t in
            let less = R(slots: [two.slots[0]])
            t.expectNil(R.changeRefusal(from: nil, to: two, isPerson: false))
            t.expectNil(R.changeRefusal(from: two, to: R(slots: two.slots.reversed()), isPerson: false))
            for next in [nil, less] as [R?] {
                t.expect(R.changeRefusal(from: two, to: next, isPerson: false)?.contains("only the person") == true, "\(String(describing: next))")
                t.expectNil(R.changeRefusal(from: two, to: next, isPerson: true))
            }
        },

        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › rejects completion from file presence and unrelated accepted plan/confirmation
        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › accepts exact canonical human quality approvals without publishing or completing automatically
        TestCase("review :62, :71: each thing wants its own yes of the person's, and the newest card alone speaks") { t in
            t.expectEqual(missing([]), ["copy missing", "visual missing"])
            t.expectEqual(missing([card("a", "copy"), card("b", "visual")]), [])
            t.expectEqual(missing([card("a", "copy"), card("z", "other")]), ["visual missing"])
            t.expectEqual(missing([card("a", "copy"), card("b", "copy", .reject, state: .rejected), card("c", "visual")]), ["copy not_approved"], "a later no")
            t.expectEqual(missing([card("a", "copy", .reject, state: .rejected), card("b", "copy"), card("c", "visual")]), [], "a later yes")
            t.expectEqual(missing([card("a", "copy"), card("b", "copy", nil, state: .pending), card("c", "visual")]), ["copy pending"], "asked again")
            t.expectEqual(missing([card("a", "copy", persons: false), card("c", "visual")]), ["copy not_approved"], "an agent's")
            for state in [RequestState.expired, .cancelled, .failed] { t.expectEqual(missing([card("a", "copy", nil, state: state), card("c", "visual")]), ["copy not_approved"], state.rawValue) }
        },

        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › rejects stale revisions, removed attachments and changed requirement identities
        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › evaluates each item verdict: copy rejection cannot be masked by visual approval or answered status
        TestCase("review :98, :107: a thing that changed and a requirement that changed are stale; one no is not hidden by another's yes") { t in
            t.expectEqual(missing([card("a", "copy"), card("b", "visual")], current: { $0.slot != "copy" }), ["copy stale"])
            t.expectEqual(missing([card("a", "copy", hash: "f"), card("b", "visual", hash: "f")]), ["copy stale", "visual stale"])
            t.expectEqual(missing([card("a", "copy", .reject, state: .answered), card("a", "visual", state: .answered)]), ["copy not_approved"])
            t.expectEqual(missing([card("a", "copy", .approve, state: .pending), card("a", "visual", nil, state: .pending)]), ["visual pending"], "judged one by one")
            t.expectEqual(missing([card("a", "copy", .defer, state: .pending), card("b", "visual")]), ["copy not_approved"])
            t.expectEqual(missing([card("a", "copy"), card("a", "copy"), card("b", "visual")]), ["copy not_approved"], "two of one key in one card decide nothing")
            t.expectEqual(R.words(two.missing([card("a", "copy", nil, state: .pending)], isCurrent: { _ in true })), "the person's review is wanting: Blog copy (copy): pending, a; Supporting visual (visual): missing")
        },

        TestCase("a card of a review: what is required is written in it by lampd, it waits beside its sisters, no word overtakes it; on another kind it is refused") { t in
            let text = #"{"kind":"request_confirmation","title":"T","continuationPolicy":"none","idempotencyKey":"k","sourceRun":"t#1","payload":{"version":1,"prompt":"Copy?","supersedeOnUserComment":true,"qualityReview":{"key":"copy","task":"w","requirementHash":"ffff"},"target":{"type":"file","folder":"/w/shop","path":"copy.md"}}}"#
            guard let asked = ItemRequest.read(json(text)).request else { return t.fail("\(ItemRequest.read(json(text)).problems)") }
            t.expectEqual(asked.reviews.map(\.binding), [ReviewBinding(key: "copy", task: "w", hash: "ffff")])
            let made = asked.stamped(two.hash)
            t.expectEqual(made.reviews.map(\.binding), [ReviewBinding(key: "copy", task: "w", hash: two.hash)])
            t.expectEqual([made.parallel, made.supersedeOnWord, asked.supersedeOnWord], [true, false, true])
            t.expectEqual([made.continuation.rawValue, made.title, made.idempotencyKey, made.sourceRun], ["wake_assignee", "T", "k", "t#1"])
            t.expectEqual(made.targets, asked.targets)
            let list = #"{"kind":"request_item_verdicts","payload":{"version":1,"prompt":"P","items":[{"id":"a","label":"A","qualityReview":{"key":"copy","task":"w"},"target":{"type":"file","folder":"/w","path":"a"}},{"id":"b","label":"B"}]}}"#
            t.expectEqual(ItemRequest.read(json(list)).request?.stamped("h").reviews.map { "\($0.thing ?? "-") \($0.binding.key) \($0.binding.hash ?? "-")" }, ["a copy h"])
            let plain = ItemRequest.read(json(#"{"kind":"request_confirmation","payload":{"version":1,"prompt":"P"}}"#)).request
            t.expectEqual(plain?.stamped("h"), plain, "one that reviews nothing is as it was")
            for bad in [#"{"kind":"request_checkbox_confirmation","payload":{"version":1,"prompt":"P","qualityReview":{"key":"copy","task":"w"},"options":[{"id":"a","label":"A"}]}}"#,
                        #"{"kind":"request_confirmation","payload":{"version":1,"prompt":"P","qualityReview":{"key":"Copy","task":"w"}}}"#,
                        #"{"kind":"request_confirmation","payload":{"version":1,"prompt":"P","qualityReview":{"key":"copy"}}}"#,
                        #"{"kind":"request_confirmation","payload":{"version":1,"prompt":"P","qualityReview":{"key":"copy","task":"w","by":"me"}}}"#] {
                t.expectNil(ItemRequest.read(json(bad)).request, bad)
            }
        },

        // The journey's first task (J4): «Not done: kq-price is not done: the person's review is wanting: The price list (prices): missing. Nothing was done..».
        TestCase("J4: what is wanting, said to the person: each thing by its name, no keys, what they can do, and one full stop under the app's lead") { t in
            let some = two.missing([card("a", "copy", nil, state: .pending)], isCurrent: { _ in true })
            let said = R.personWords(some)
            t.expectEqual(said, "It needs your review first: Blog copy waits for your verdict on its own card; Supporting visual has not been put to you for review yet. Send it back, and its agent puts it to you. Nothing was changed.")
            t.expectEqual(R.personWords(Array(some.prefix(1))), "It needs your review first: Blog copy waits for your verdict on its own card. Give your verdict there first. Nothing was changed.")
            t.expectEqual(ItemRefusal(item: "kq-price", why: said).said("Not done"), "Not done: " + said)
            t.expectEqual(ItemRefusal(item: "x", why: "no such item: x").said("Not sent"), "Not sent: no such item: x.")
            t.expectEqual(ItemRefusal(item: "x", why: "Is it gone? ").said("Not done"), "Not done: Is it gone?")
        },
    ])
}
