import Foundation
import LampBoardCore
import TestKit

/// Work in review on an item's page (A-A18, A-W02, A-W13, A-W11): what `facts.review` makes of the
/// row, the three verbs and the box that offers them, the products' cards, and «Made».
enum ReviewCardSuite {

    typealias R = RegistroSuite

    static func product(_ id: String, _ status: ProductState, title: String = "Release notes", url: String? = "https://example.com/notes",
                        kind: String = "document", minutes: Double = 0) -> ItemReview.Product {
        ItemReview.Product(id: id, title: title, type: "document", status: status.rawValue, reviewState: status.review, url: url, kind: kind,
                           label: "MD", updatedAt: R.at(minutes))
    }

    /// The row of an item `q` (or `id`) whose machine says this of its work and products.
    static func row(_ review: ItemReview?, id: String = "q", kind: ItemKind = .decided, project: String = "exit", snoozed: Bool = false,
                    title: String? = nil) -> RegistroInboxJSON.RowPayload? {
        var item = R.item(id, kind, project: project, role: "engineer")
        if let title { item.title = title }
        var events = [RegistroEvent(at: R.at(0), .created(item))]
        if snoozed { events.append(RegistroEvent(at: R.at(1), .snoozed(item: id, until: R.at(600)))) }
        let inbox = RegistroInbox(state: RegistroState(events: events),
                                  context: { var c = RegistroInbox.Context(now: R.at(30), heartbeat: R.at(30), route: { _ in InboxModelSuite.live }); c.review = { _ in review }; return c }())
        return InboxList.rows(RegistroInboxJSON.payload(inbox)).first { $0.id == id }
    }

    static func item(_ row: RegistroInboxJSON.RowPayload?) -> InboxItem? {
        row.map { InboxItem($0, here: .init(now: R.at(30), calendar: ItemPageSuite.utc, can: Set(RegistroInboxJSON.can))) }
    }

    static let inReview = ItemReview(work: "in_review", role: "engineer", products: [product("p1", .readyForReview)])
    static let verdicts = ["approve", "request_changes", "send_back"]

    static let suite = TestSuite("Work in review on its page", [
        // theirs: server/src/services/attention.ts#attentionService at dadbc495 (review rows: a piece of work in_review is the person's to look at)
        TestCase("work in review: the row carries it, takes the three verdicts, and is in To do to decide, whatever its kind") { t in
            let row = row(inReview)
            t.expectEqual(row?.facts?.review, inReview)
            for verb in verdicts { t.expect(row?.facts?.verbs.contains(verb) == true, "\(verb): \(row?.facts?.verbs ?? [])") }
            t.expectEqual(row?.place?.view, "todo")
            t.expectEqual(row?.place?.group, "decide")
        },
        TestCase("work not in review, or nothing said: no verdict; with nothing said, a decided item is told as before") { t in
            for review in [ItemReview(work: "todo", role: "engineer", products: [product("p1", .readyForReview)]), ItemReview(work: "done"), nil] {
                t.expect(row(review)?.facts?.verbs.contains("approve") == false, "\(String(describing: review))")
            }
            t.expectEqual(row(nil)?.place?.view, "done", "a decided item is told, as before")
            t.expectNil(row(nil)?.facts?.review, "absent: the machine did not say")
        },
        // The journey's first task (J4): the team's result was filed in Done, «Decided for you», and found only by searching there.
        TestCase("J4: a decision of the agents' that is work given to a role is no news: while a role has it, it is with its agent; done, or what it made there to look at, it is the person's to do") { t in
            for (review, view, group) in [(ItemReview(work: "in_progress", role: "barista"), "waiting", "agent"),
                                          (ItemReview(work: "todo", role: "barista", products: [product("p1", .active)]), "waiting", "agent"),
                                          (ItemReview(work: "blocked", role: "barista"), "waiting", "agent"),
                                          (ItemReview(work: "done", role: "barista", products: [product("p1", .active)]), "todo", "know"),
                                          (ItemReview(products: [product("p1", .active)]), "todo", "know"),
                                          (ItemReview(work: "in_review", role: "barista", products: [product("p1", .active)]), "todo", "decide")] {
                let row = row(review)
                t.expectEqual([row?.place?.view, row?.place?.group], [view, group], "\(review)")
                if view == "todo" { t.expectEqual(row?.section, "needsYou", "the text Inbox and the Mac read it as the person's too") }
            }
            for review in [ItemReview(work: "cancelled", role: "barista"), ItemReview(products: [product("p1", .approved)])] {
                t.expectEqual(row(review)?.place?.view, "done", "ended, or already looked at: told \(review)")
            }
            guard let page = item(row(ItemReview(work: "done", role: "barista", products: [product("p1", .active)]))) else { return t.fail("no page") }
            t.expect(!page.boxes.contains { $0.title.hasPrefix("Decided for you") }, "\(page.boxes.map(\.title))")
        },
        TestCase("no work, something ready for a look: a verdict; only approved or changes asked: none") { t in
            t.expect(row(ItemReview(products: [product("p1", .readyForReview)]))?.facts?.verbs.contains("approve") == true, "ready")
            t.expect(row(ItemReview(products: [product("p1", .approved), product("p2", .changesRequested)]))?.facts?.verbs.contains("approve") == false, "given")
        },
        TestCase("put off, it stays put off: the review does not take it out of Later") { t in
            t.expectEqual(row(inReview, kind: .question, snoozed: true)?.place?.group, "later")
        },
        // theirs: server/src/services/stalled-review-decisions.ts#stalledReviewDecisionService at dadbc495
        TestCase("the box offers Approve, Request changes…, Send back, says who handed it over, and nothing without the verbs") { t in
            guard let page = item(row(inReview)) else { return t.fail("no item") }
            let box = page.boxes.first
            t.expectEqual(box?.title, "engineer handed this over for your review")
            t.expectEqual(box?.buttons.map(\.id), ["approve", "requestChanges", "sendBack"])
            t.expectEqual(box?.buttons.map(\.title), ["Approve", "Request changes…", "Send back"])
            t.expect(box?.text?.contains("write them in the field below first") == true, box?.text ?? "")
            var bare = row(inReview)
            bare?.facts?.verbs.removeAll { verdicts.contains($0) }
            t.expect(item(bare)?.boxes.contains { $0.buttons.contains { $0.id == "approve" } } == false, "a button whose verb the machine does not take is not drawn")
            let ready = item(row(ItemReview(role: "engineer", products: [product("p1", .readyForReview), product("p2", .readyForReview)])))
            t.expectEqual(ready?.boxes.first?.title, "2 things engineer made wait for your review")
        },
        TestCase("a request for changes carries its note: none, or blank, is refused before it leaves") { t in
            t.expectNotNil(RegistroAction(item: "q", verb: .requestChanges).problem)
            t.expectNotNil(RegistroAction(item: "q", verb: .requestChanges, text: "   ").problem)
            t.expectNil(RegistroAction(item: "q", verb: .requestChanges, text: "Shorter").problem)
            t.expectNil(RegistroAction(item: "q", verb: .approve).problem)
            t.expectNil(RegistroAction(item: "q", verb: .approve).event(at: R.at(0), device: "mac"), "the store writes it, with its work")
        },
        // theirs: ui/src/components/task-chat/RichWorkProductCard.tsx#stateChipFor at dadbc495
        TestCase("each product a card: its kind's label, its title, its state in words, and a link only to a web address") { t in
            let review = ItemReview(work: "in_review", role: "engineer", products: [
                product("p1", .readyForReview), product("p2", .changesRequested, title: "Logo", url: "file:///etc/passwd", kind: "image"),
                product("p3", .merged, title: "PR 12", url: nil, kind: "link"),
            ])
            guard let lines = item(row(review))?.products else { return t.fail("no item") }
            t.expectEqual(lines.map(\.title), ["Release notes", "Logo", "PR 12"])
            t.expectEqual(lines.map(\.status), ["Waiting for your review", "Changes requested", "Merged"])
            t.expectEqual(lines.map(\.tone), [.asks, .bad, .good])
            t.expectEqual(lines.map { $0.link?.absoluteString }, ["https://example.com/notes", nil, nil])
            t.expectEqual(lines.first?.label, "MD")
        },
        TestCase("Item 60: one file made again by later runs is one line on its card, its latest; two files are two") { t in
            func file(_ id: String, _ status: ProductState, _ path: String, minutes: Double) -> ItemReview.Product {
                var p = product(id, status, title: (path as NSString).lastPathComponent, url: nil, minutes: minutes)
                p.folder = "/srv/prova"
                p.path = path
                return p
            }
            let review = ItemReview(work: "done", role: "engineer", products: [
                file("p1", .active, "/srv/prova/SALUTO.md", minutes: 1), file("p2", .draft, "/srv/prova/docs/proposta.md", minutes: 2),
                file("p3", .draft, "/srv/prova/SALUTO.md", minutes: 3), file("p4", .active, "/srv/prova/docs/proposta.md", minutes: 4),
                file("p5", .active, "/srv/prova/SALUTO.md", minutes: 5),
            ])
            guard let lines = item(row(review))?.products else { return t.fail("no item") }
            t.expectEqual(lines.map(\.title), ["proposta.md", "SALUTO.md"], "each file once, where its latest stands")
            t.expectEqual(lines.map(\.id), ["p4", "p5"])
            t.expectEqual(lines.map(\.status), ["Active", "Active"])
            t.expectEqual(ItemReview.shown([product("a", .active, minutes: 2), product("b", .draft, url: "https://example.com/other", minutes: 1)]).map(\.id), ["a", "b"],
                          "two pages are two")
        },
        // Real use, 5 December 2026 (3.0.97), item 86: the rows lampd kept for SALUTO.md and README.md, as its database has them.
        TestCase("Item 86: a file the agent delivered and git or the folder also saw is one line, its newest state, still opened") { t in
            func file(_ id: String, _ type: Engine.ProductType, _ provider: String, _ state: ProductState, _ name: String, _ folder: String,
                      _ workspace: FileRef.Workspace, sha: Bool, seconds: Double) -> Engine.Product {
                var row = Engine.Product(id: id, item: "q", project: "exit", type: type, provider: provider,
                                         externalId: sha ? "sha256:" + String(repeating: "a", count: 64) : (provider == "git" ? "file:" + name : name),
                                         title: name, state: state, at: R.at(seconds / 60))
                var fields: [String: Engine.JSON] = ["resourceRef": FileRef(workspace: workspace, folder: folder, path: name).json]
                if sha { fields["sha256"] = .string(String(repeating: "a", count: 64)); fields["kept"] = .bool(true) }
                row.metadata = .object(fields)
                return row
            }
            let saluto = ItemReview.shown(ItemReview.of(work: nil, products: [
                file("p1", .document, "agent", .active, "SALUTO.md", "/srv/prova-revisione", .project, sha: true, seconds: 0),
                file("p2", .artifact, "git", .draft, "SALUTO.md", "/srv/prova-revisione", .execution, sha: false, seconds: 55),
                file("p3", .artifact, "workspace", .active, "SALUTO.md", "/srv/prova-revisione", .execution, sha: false, seconds: 56),
            ])?.products ?? [])
            t.expectEqual(saluto.map(\.id), ["p3"], "SALUTO.md once, as it stands last")
            t.expectEqual(saluto.first?.path, "SALUTO.md", "and the person can still open it")
            t.expectEqual(saluto.first?.folder, "/srv/prova-revisione")
            let readme = ItemReview.shown(ItemReview.of(work: nil, products: [
                file("r1", .document, "agent", .active, "README.md", "/srv/prova-squadra", .project, sha: true, seconds: 0),
                file("r2", .artifact, "git", .draft, "README.md", "/srv/prova-squadra", .execution, sha: false, seconds: 12),
            ])?.products ?? [])
            t.expectEqual(readme.map(\.id), ["r2"], "README.md once, its newest state")
            t.expectEqual(readme.first?.path, "README.md")
            let two = ItemReview.shown(ItemReview.of(work: nil, products: [
                file("a", .document, "agent", .active, "README.md", "/srv/prova-squadra", .project, sha: true, seconds: 0),
                file("b", .artifact, "git", .draft, "docs/README.md", "/srv/prova-squadra", .execution, sha: false, seconds: 12),
            ])?.products ?? [])
            t.expectEqual(two.map(\.id), ["a", "b"], "two files of one name in two folders are two")
        },

        TestCase("a document's title is no file name: «Release notes 2.4» is drawn MD, not «4»") { t in
            var row = Engine.Product(id: "p1", item: "q", project: "exit", type: .document, provider: "agent", title: "Release notes 2.4", at: R.at(0))
            t.expectEqual(ItemReview.Product(row).label, "MD")
            row.type = .artifact
            row.title = "launch-cut.mp4"
            t.expectEqual(ItemReview.Product(row).label, "MP4")
            t.expectEqual(ItemReview.Product(row).kind, "video")
        },
        TestCase("what a row carries of its review survives the link as the apps decode it") { t in
            guard let row = row(inReview) else { return t.fail("no row") }
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let back = (try? encoder.encode(row)).flatMap { try? decoder.decode(RegistroInboxJSON.RowPayload.self, from: $0) }
            t.expectEqual(back?.facts?.review, inReview)
            // An app of before reads the row without it.
            let old = (try? encoder.encode(row)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            t.expect((old?["facts"] as? [String: Any])?["review"] != nil, "it travels under facts")
        },
        // theirs: server/src/__tests__/company-artifacts-service.test.ts › companyArtifactsService › groups artifacts by task after applying media, project, and search filters
        TestCase("Made: grouped by item, newest first, drafts and archived left out, by project, kind and words") { t in
            let a = row(ItemReview(products: [product("a1", .approved, title: "Notes", minutes: 5), product("a2", .draft, title: "Sketch", minutes: 9)]), id: "a", project: "shop", title: "Write notes")
            let b = row(ItemReview(products: [product("b1", .merged, title: "Cut", kind: "video", minutes: 20), product("b2", .archived, minutes: 25),
                                              product("b3", .active, title: "Teaser", kind: "video", minutes: 12)]), id: "b", project: "blog", title: "Edit the cut")
            let c = row(ItemReview(work: "todo"), id: "c", project: "mail")
            let rows = [a, b, c].compactMap { $0 }
            let all = ProductGallery(rows)
            t.expectEqual(all.groups.map(\.id), ["b", "a"])
            t.expectEqual(all.groups.first?.products.map(\.id), ["b1", "b3"])
            t.expectEqual(all.groups.last?.products.map(\.id), ["a1"])
            t.expectEqual(all.projects, ["blog", "shop"])
            t.expectEqual(all.count, 3)
            t.expectEqual(ProductGallery(rows, project: "shop").groups.map(\.id), ["a"])
            t.expectEqual(ProductGallery(rows, kind: "video").count, 2)
            t.expectEqual(ProductGallery(rows, search: "TEASER").groups.first?.products.map(\.id), ["b3"])
            t.expectEqual(ProductGallery(rows, search: "write").groups.map(\.id), ["a"], "its item's title finds it too")
            t.expect(ProductGallery([c].compactMap { $0 }).groups.isEmpty, "nothing made: nothing shown")
        },
    ])
}
