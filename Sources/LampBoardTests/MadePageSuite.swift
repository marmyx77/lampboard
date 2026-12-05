import Foundation
@testable import LampBoardCore
import TestKit

/// «Made» a page at a time, by agent, starred, a file once (A-W11), and the card that opens when
/// something new is made on the item looked at (A-W13). Cases of Paperclip's
/// `company-artifacts-service`, `validators/artifact` and `useTaskArtifactArrival`.
enum MadePageSuite {

    typealias C = ReviewCardSuite
    typealias R = RegistroSuite

    static func made(_ id: String, minutes: Double, by: String? = nil, file: String? = nil) -> ItemReview.Product {
        var out = C.product(id, .active, title: "Thing \(id)", minutes: minutes)
        out.by = by
        out.file = file
        return out
    }

    static func rows(_ count: Int) -> [RegistroInboxJSON.RowPayload] {
        (0..<count).compactMap { n in C.row(ItemReview(products: [made("p\(n)", minutes: Double(n), by: n % 2 == 0 ? "qa" : "engineer")]), id: "i\(n)", project: "shop") }
    }

    static func query(_ change: (inout GalleryQuery) -> Void = { _ in }) -> GalleryQuery {
        var out = (try? GalleryQuery.read().get()) ?? GalleryQuery(project: nil, kind: nil, agent: nil, search: "", starred: false, limit: 30, cursor: nil)
        change(&out)
        return out
    }

    static let suite = TestSuite("Made, a page at a time", [

        // theirs: packages/shared/src/validators/artifact.test.ts › companyArtifactsQuerySchema › defaults to the existing flat artifact query
        // theirs: packages/shared/src/validators/artifact.test.ts › companyArtifactsQuerySchema › rejects invalid grouped artifact query parameters
        TestCase("artifact :28, :52: thirty a page by default, one to a hundred, words to 160, a cursor only of this list") { t in
            let plain = try? GalleryQuery.read().get()
            t.expectEqual(plain?.limit, 30)
            t.expectEqual(plain?.starred, false)
            t.expectNil(plain?.kind)
            t.expectNil(try? GalleryQuery.read(limit: 0).get())
            t.expectNil(try? GalleryQuery.read(limit: 101).get())
            t.expectEqual((try? GalleryQuery.read(limit: 100).get())?.limit, 100)
            t.expectNil(try? GalleryQuery.read(search: String(repeating: "w", count: 161)).get())
            t.expectNil(try? GalleryQuery.read(cursor: "not-a-cursor").get())
            let cursor = GalleryCursor(id: "i3", at: R.at(3))
            t.expectEqual(GalleryCursor(cursor.text), cursor, "read back as written")
            t.expect(!cursor.text.contains("=") && !cursor.text.contains("+") && !cursor.text.contains("/"), "base64url")
        },
        // theirs: server/src/__tests__/company-artifacts-service.test.ts › companyArtifactsService › supports project, kind, search, and cursor filters
        // theirs: server/src/__tests__/company-artifacts-service.test.ts › companyArtifactsService › paginates grouped task lists with the active group cursor
        TestCase("company :498, :812: a page, then the next from its cursor, newest first, none twice, and no cursor after the last") { t in
            let all = rows(5)
            let first = ProductGallery.page(all, query { $0.limit = 2 })
            t.expectEqual(first.groups.map(\.id), ["i4", "i3"])
            let second = ProductGallery.page(all, query { $0.limit = 2; $0.cursor = first.next.flatMap(GalleryCursor.init) })
            t.expectEqual(second.groups.map(\.id), ["i2", "i1"])
            let last = ProductGallery.page(all, query { $0.limit = 2; $0.cursor = second.next.flatMap(GalleryCursor.init) })
            t.expectEqual(last.groups.map(\.id), ["i0"])
            t.expectNil(last.next)
        },
        // theirs: server/src/__tests__/company-artifacts-service.test.ts › companyArtifactsService › supports project, kind, search, and cursor filters
        TestCase("A-W11 company :498 by kind and by words: its title, its file's name or its item's, whatever their case; the kinds there are, each named; paged the same way") { t in
            func one(_ id: String, kind: String, title: String, file: String?, minutes: Double) -> ItemReview.Product {
                var out = C.product(id, .active, title: title, kind: kind, minutes: minutes)
                out.file = file
                return out
            }
            let rows = [
                C.row(ItemReview(products: [one("n", kind: "document", title: "Basket notes", file: "basket-notes.md", minutes: 1),
                                            one("s", kind: "image", title: "Small screen", file: "basket-small-screen.png", minutes: 2)]), id: "b", project: "shop", title: "New basket page"),
                C.row(ItemReview(products: [one("l", kind: "sheet", title: "Links", file: "links.csv", minutes: 3),
                                            one("c", kind: "code", title: "Checker", file: "check.swift", minutes: 4)]), id: "k", project: "docs", title: "Links check"),
            ].compactMap { $0 }
            func ids(_ kind: String? = nil, _ search: String? = nil, limit: Int? = nil) -> [String] {
                guard let query = try? GalleryQuery.read(kind: kind, search: search, limit: limit).get() else { return ["refused"] }
                return ProductGallery.page(rows, query).groups.flatMap { $0.products.map(\.id) }
            }
            t.expectEqual(ids("image"), ["s"])
            t.expectEqual(ids("sheet"), ["l"])
            t.expectEqual(ids("all"), ["c", "l", "s", "n"])
            t.expectEqual(ids(nil, "LINKS.CSV"), ["l"], "a file's name")
            t.expectEqual(ids(nil, "small"), ["s"], "a title")
            t.expectEqual(ids(nil, "basket"), ["s", "n"], "its item's title")
            t.expectEqual(ids("document", "basket"), ["n"], "both")
            t.expectEqual(ids("video"), [])
            t.expectEqual(ids("document", limit: 1), ["n"])
            let all = ProductGallery(rows)
            t.expectEqual(all.kinds, ["document", "sheet", "code", "image"], "in the order of the kinds, only those there")
            t.expectEqual(all.kinds.map(ProductGallery.kindTitle), ["Document", "Table", "Code", "Picture"])
            t.expectEqual(ProductGallery.kindTitle("pdf"), "PDF")
            t.expectEqual(ProductGallery.kindTitle("whatever"), "Whatever")
        },
        // theirs: server/src/__tests__/company-artifacts-service.test.ts › companyArtifactsService › filters every artifact source by the agent it is attributed to
        TestCase("company :539: by the agent whose run made it; what no run made is nobody's; the agents to choose from") { t in
            let all = rows(4) + [C.row(ItemReview(products: [made("mine", minutes: 9)]), id: "m", project: "shop")].compactMap { $0 }
            t.expectEqual(ProductGallery(all, agent: "qa").groups.map(\.id), ["i2", "i0"])
            t.expectEqual(ProductGallery(all, agent: "engineer").groups.map(\.id), ["i3", "i1"])
            t.expectEqual(ProductGallery(all).agents, ["engineer", "qa"])
        },
        // theirs: server/src/__tests__/company-artifacts-service.test.ts › companyArtifactsService › returns only the caller's starred documents, including plan and human-authored documents, with cursor order
        TestCase("company :352: starred, only what the viewer starred, by when they starred it, paged the same way") { t in
            let all = rows(4)
            let starred = ["i0": R.at(50), "i3": R.at(40), "i1": R.at(60)]
            let first = ProductGallery.page(all, query { $0.starred = true; $0.limit = 2 }, starred: starred)
            t.expectEqual(first.groups.map(\.id), ["i1", "i0"])
            let next = ProductGallery.page(all, query { $0.starred = true; $0.limit = 2; $0.cursor = first.next.flatMap(GalleryCursor.init) }, starred: starred)
            t.expectEqual(next.groups.map(\.id), ["i3"])
            t.expect(ProductGallery.page(all, query { $0.starred = true }).groups.isEmpty, "nothing starred: nothing")
        },
        TestCase("m3: a card is starred alone; the starred view shows it and not its item's other cards, by when; the item's own star keeps them all") { t in
            var one = made("notes", minutes: 1), other = made("preview", minutes: 2)
            one.starredAt = R.at(70)
            let a = C.row(ItemReview(products: [one, other]), id: "a", project: "shop")
            let b = C.row(ItemReview(products: [made("pr", minutes: 3), made("csv", minutes: 4)], starredAt: R.at(60)), id: "b", project: "shop")
            let plain = C.row(ItemReview(products: [made("x", minutes: 5)]), id: "c", project: "shop")
            let rows = [a, b, plain].compactMap { $0 }
            let stars = ProductGallery.stars(rows)
            t.expectEqual(stars, ["a": R.at(70), "b": R.at(60)])
            let page = ProductGallery.page(rows, query { $0.starred = true }, starred: stars)
            t.expectEqual(page.groups.map(\.id), ["a", "b"])
            t.expectEqual(page.groups.first?.products.map(\.id), ["notes"], "only the starred card of a")
            t.expectEqual(page.groups.last?.products.map(\.id), ["csv", "pr"], "b starred whole")
            t.expectEqual(ProductGallery.page(rows, query()).groups.first { $0.id == "a" }?.products.map(\.id), ["preview", "notes"], "unfiltered: every card")
            t.expectEqual(ProductGallery(rows).groups.first { $0.id == "a" }?.products.first { $0.id == "notes" }?.starredAt, R.at(70), "the card knows its star")
        },
        TestCase("m3: a card says what it is: a preview, a pull request by their type; a file by its kind") { t in
            func card(_ type: String, _ kind: String) -> String {
                var p = made("p", minutes: 0)
                p.type = type
                p.kind = kind
                return ProductGallery.cardKind(p)
            }
            t.expectEqual(card("preview_url", "link"), "Preview")
            t.expectEqual(card("pull_request", "link"), "Pull request")
            t.expectEqual(card("runtime_service", "link"), "Service")
            t.expectEqual(card("branch", "link"), "Branch")
            t.expectEqual(card("commit", "link"), "Commit")
            t.expectEqual(card("artifact", "image"), "Picture")
            t.expectEqual(card("document", "document"), "Document")
            t.expectEqual(card("artifact", "sheet"), "Table")
            t.expectEqual(card("artifact", "archive"), "Package")
        },
        TestCase("m3: cards three a row at the page's width, one when narrow, never none") { t in
            t.expectEqual(MadeGrid.columns(width: 690), 3)
            t.expectEqual(MadeGrid.columns(width: 900), 4)
            t.expectEqual(MadeGrid.columns(width: 420), 2)
            t.expectEqual(MadeGrid.columns(width: 150), 1)
            t.expectEqual(MadeGrid.columns(width: 0), 1)
            t.expectEqual(MadeGrid.rows(7, columns: 3), [[0, 1, 2], [3, 4, 5], [6]])
            t.expectEqual(MadeGrid.rows(0, columns: 3), [])
        },
        // theirs: server/src/__tests__/company-artifacts-service.test.ts › companyArtifactsService › deduplicates work product attachments beyond the work product fetch window
        TestCase("company :565: a file that is also a product is one thing made, the newest") { t in
            let both = C.row(ItemReview(products: [made("file", minutes: 1, file: "report.md"), made("product", minutes: 2, file: "report.md"), made("pr", minutes: 3)]), id: "d", project: "shop")
            t.expectEqual(ProductGallery([both].compactMap { $0 }).groups.first?.products.map(\.id), ["pr", "product"])
        },

        // theirs: ui/src/hooks/useTaskArtifactArrival.test.tsx › new task artifacts › registers existing artifacts as their queries load
        // theirs: ui/src/hooks/useTaskArtifactArrival.test.tsx › new task artifacts › does not reopen for upload promotion, revisions, removals, or retry snapshots
        TestCase("arrival :51, :65: what is there as it loads opens it once; a revision, a removal, the same list again do not") { t in
            var arrival = ProductArrival()
            t.expect(!arrival.look(item: "w", products: nil), "not loaded yet")
            t.expect(arrival.look(item: "w", products: [made("a", minutes: 0)]))
            t.expect(!arrival.look(item: "w", products: [made("a", minutes: 0)]), "the same again")
            var revised = made("a", minutes: 5)
            revised.title = "Updated title"
            t.expect(!arrival.look(item: "w", products: [revised]), "a revision")
            t.expect(!arrival.look(item: "w", products: []), "a removal")
            t.expect(!arrival.look(item: "w", products: [made("a", minutes: 0)]), "back again")
        },
        // theirs: ui/src/hooks/useTaskArtifactArrival.test.tsx › new task artifacts › deduplicates a file when its work product arrives before its attachment
        // theirs: ui/src/hooks/useTaskArtifactArrival.test.tsx › new task artifacts › opens again for a later, different artifact
        TestCase("arrival :76, :83: a file and its product are one arrival; a later, different one opens it again") { t in
            var arrival = ProductArrival()
            t.expect(arrival.look(item: "w", products: [made("product", minutes: 0, file: "report.md")]))
            t.expect(!arrival.look(item: "w", products: [made("file", minutes: 0, file: "report.md")]), "the same file")
            t.expect(arrival.look(item: "w", products: [made("file", minutes: 0, file: "report.md"), made("second", minutes: 1)]))
        },
        // theirs: ui/src/hooks/useTaskArtifactArrival.test.tsx › new task artifacts › registers a newly navigated task and detects its subsequent additions
        // theirs: ui/src/hooks/useTaskArtifactArrival.test.tsx › new task artifacts › leaves Plan handling and user input uploads alone, but reveals a published user file
        TestCase("arrival :90, :99: another item starts afresh; a draft is not made yet, and opens it when it is") { t in
            var arrival = ProductArrival()
            t.expect(arrival.look(item: "w", products: [made("a", minutes: 0)]))
            t.expect(arrival.look(item: "v", products: [made("a", minutes: 0)]), "another item, seen afresh")
            var draft = made("d", minutes: 2)
            draft.status = ProductState.draft.rawValue
            t.expect(!arrival.look(item: "v", products: [made("a", minutes: 0), draft]), "a draft")
            draft.status = ProductState.active.rawValue
            t.expect(arrival.look(item: "v", products: [made("a", minutes: 0), draft]), "made")
        },

        TestCase("Everything made after Remove: what a project taken away made is no longer shown; a machine not heard from keeps all") { t in
            func row(_ host: String, _ id: String, _ project: String) -> RegistroInboxJSON.RowPayload? {
                var out = C.row(ItemReview(products: [made(id, minutes: 1)]), id: id, project: project)
                out?.id = host + "/" + id
                return out
            }
            let rows = [row("box", "a", "shop"), row("box", "b", "prova101b"), row("box", "c", "notes"), row("far", "d", "gone")].compactMap { $0 }
            let team = TeamLive(project: "shop", folder: "/work/shop", name: "Shop", mode: .org, account: "a", roles: [], at: Date())
            let projects = ProductGallery.projects(teams: ["box": TeamsWire([team])],
                                                   kept: [AttachedProject(path: "/work/notes", host: "box", addedAt: Date()),
                                                          AttachedProject(path: "/work/gone", host: "far", addedAt: Date())])
            t.expectEqual(projects, ["box": ["shop", "notes"]], "a machine not heard from has no list")
            t.expectEqual(ProductGallery.kept(rows, projects: projects).map(\.id), ["box/a", "box/c", "far/d"],
                          "prova101b, taken away from box, made nothing «Made» shows")
            t.expectEqual(ProductGallery.page(ProductGallery.kept(rows, projects: projects), query()).groups.count, 3)
        },
    ])
}
