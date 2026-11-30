import Foundation
import LampBoardCore
import TestKit

/// A case for each fault of verifier three's that lived in the pure parts (A-D01, D03, D05, D08,
/// A-W08, A-I11): named by its switch, so that the fault is red here.
enum SurvivorSuite {

    typealias D = DecisionSuite
    static let at = Date(timeIntervalSince1970: 1_800_000_000)
    static func entry(_ events: [RegistroEvent.Change]) -> RegistroState.Entry {
        let item = RegistroItem(id: "q", kind: .question, title: "Q", owner: ItemOwner(project: "shop", role: "ceo"), account: "a", author: "x", source: ItemSource(text: "q", via: "lampd item"), createdAt: at)
        return RegistroState(events: [RegistroEvent(at: at, .created(item))] + events.enumerated().map { RegistroEvent(at: at.addingTimeInterval(Double($0.offset + 1)), $0.element) })["q"]!
    }
    static func pr(_ metadata: String?, type: Engine.ProductType = .pullRequest, url: String? = "https://github.com/o/r/pull/7", external: String? = nil) -> Engine.Product {
        var row = Engine.Product(id: "p", item: "d", project: "shop", type: type, provider: "github", externalId: external, title: "PR", url: url, at: at)
        row.metadata = metadata.map(D.json)
        return row
    }

    static let suite = TestSuite("the faults that lived, in the pure parts", [

        TestCase("D01_body, D01_inid, D01_maxl, D01_noeff: a body to its bound, an input id to its bound, a length that is positive, and effects said") { t in
            let body = String(repeating: "x", count: 100_000)
            t.expect(D.read(D.options(D.empty, #","body":"\#(body)""#)).request != nil, "100000")
            D.refuses(t, D.options(D.empty, #","body":"\#(body)x""#), "body: is longer")
            t.expect(D.read(D.options(D.empty, #","inputs":[{"id":"\#(String(repeating: "i", count: 120))","label":"I"}]"#)).request != nil, "an id of 120")
            D.refuses(t, D.options(D.empty, #","inputs":[{"id":"\#(String(repeating: "i", count: 121))","label":"I"}]"#), "id: is longer")
            D.refuses(t, D.options(D.empty, #","inputs":[{"id":"n","label":"I","maxLength":0}]"#), "maxLength")
            t.expect(D.read(D.options(D.empty, #","inputs":[{"id":"n","label":"I","maxLength":1}]"#)).request != nil, "1")
            D.refuses(t, D.options(#"{"id":"yes","label":"Yes"}"#), "effects: is needed")
        },

        TestCase("D01_u16: what is written in an input is counted in UTF-16 units, as theirs counts it") { t in
            guard let request = D.read(D.options(D.empty, #","inputs":[{"id":"n","label":"I","maxLength":3}]"#)).request else { return t.fail("not read") }
            func takes(_ value: String) -> Bool {
                if case .taken = request.take(.object(["optionId": .string("no"), "inputs": .object(["n": .string(value)])]), by: "iphone", at: at) { return true }
                return false
            }
            t.expect(takes("abc"), "three")
            t.expect(!takes("\u{1F44D}\u{1F44D}"), "two thumbs up are four units")
        },

        TestCase("D03_given, D03_role, D03_work: what an item is at moves with whom it is given to, its role and its work") { t in
            let plain = ItemSnapshot(entry([]), work: nil).mark
            t.expect(ItemSnapshot(entry([.given(item: "q", to: "shop/qa")]), work: nil).mark != plain, "given")
            var other = entry([])
            other.item.owner.role = "qa"
            t.expect(ItemSnapshot(other, work: nil).mark != plain, "its role")
            var work = Engine.Work(item: "q", project: "shop", state: .todo, at: at)
            let before = ItemSnapshot(entry([]), work: work).mark
            work.version = 2
            t.expect(ItemSnapshot(entry([]), work: work).mark != before, "its work's version")
            work.state = .blocked
            t.expect(ItemSnapshot(entry([]), work: work).mark != before, "its work's state")
        },

        TestCase("D05_30, D05_7, D05_parent: a week by default, a month at most; the parent of what is made is an item it touches") { t in
            t.expectEqual([Decision.defaultLife, Decision.longestLife], [7 * 86_400, 30 * 86_400])
            let make = #"{"type":"create_task","item":"a","staleness":"lenient","draft":{"title":"T","role":"ceo","parent":"p"}}"#
            t.expectEqual(D.decision(D.effects(make))?.items, ["a", "p"])
        },

        TestCase("D08_accu: what was accepted unverified is over, as done is") { t in
            for status in ["done", "resolved", "verified", "recovered", "accepted_unverified"] { t.expect(ItemSnapshot(status: status, owner: "", mark: "").isOver, status) }
            t.expect(!ItemSnapshot(status: "todo", owner: "", mark: "").isOver, "todo")
        },

        TestCase("I11_dev: a word with no device is not the person's direction") { t in
            let theirs = ItemMessage(id: "m1", by: "you", text: "Yes", at: at.addingTimeInterval(5), device: "iphone")
            let none = ItemMessage(id: "m2", by: "you", text: "Yes", at: at.addingTimeInterval(5))
            t.expectEqual(RequestStanding.direction(entry([.said(item: "q", message: theirs, back: nil)]))?.id, "m1")
            t.expectNil(RequestStanding.direction(entry([.said(item: "q", message: none, back: nil)])))
        },

        TestCase("L_draft, L_ext, L_fnum, L_neg, L_num, L_type, L_uh: a pull request as its host says it, and a service that is not there") { t in
            t.expectEqual(LiveProduct.Details(gh: Data(#"{"state":"MERGED","isDraft":true}"#.utf8))?.state, "merged", "a merged draft is merged")
            t.expectEqual(LiveProduct.PullRequest.of(pr(nil, url: nil, external: "o/r#9"))?.number, 9, "by its external id")
            let kept = LiveProduct.refreshed(pr(#"{"number":7}"#)) { _ in .init(state: "open", additions: -1, deletions: 2) }
            if case .object(let f)? = kept.metadata { t.expectEqual([f["number"], f["additions"], f["deletions"]], [.number(7), nil, .number(2)]) } else { t.fail("no metadata") }
            let other = LiveProduct.refreshed(pr(#"{"repo":"o/r","number":3}"#)) { _ in .init(state: "open") }
            if case .object(let f)? = other.metadata { t.expectEqual(f["number"], .number(3), "the number it had stays") }
            t.expectNil(LiveProduct.PullRequest("https://github.com/o/r/pull/0"))
            t.expectNil(LiveProduct.PullRequest.of(pr(nil, type: .branch)))
            let gone = LiveProduct.reconciled(pr(nil, type: .previewUrl, url: "http://127.0.0.1:9/")) { _ in .some(nil) }
            t.expectEqual([gone.health, gone.state.rawValue], ["unhealthy", "closed"])
        },
    ])
}
