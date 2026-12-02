import Foundation
@testable import LampBoardCore
import TestKit

/// What a product's card asks its machine for, and how it takes the bytes (A-W13); what «Made»
/// stars and whose products it says (A-W11). Cases of Paperclip's `artifact-card-data` and
/// `company-artifacts-service`, as the Mac's link carries them.
enum ProductPreviewSuite {

    typealias M = MadePageSuite
    typealias C = ReviewCardSuite
    typealias R = RegistroSuite

    static func piece(_ data: Data, at offset: Int, last: Bool) -> ItemPiece {
        ItemPiece(item: "w", offset: offset, data: data.base64EncodedString(), last: last, product: "p-1")
    }

    static let suite = TestSuite("A product's preview, through its machine", [

        // theirs: ui/src/lib/artifact-card-data.test.ts › artifact metadata › loads optional thumbnails only through local authenticated attachment routes
        TestCase("card :19: a thumbnail is asked by the product's id on the item's own link, and nothing that is an address or a path is one") { t in
            for value in ["https://example.com/tracker.png", "http://127.0.0.1/private", "//evil.test/track", "/api/companies", "p-1?redirect=1", "../p-1", "-p", "", String(repeating: "p", count: 129)] {
                t.expect(!ProductPreview.isId(value), value)
                t.expect(ItemFetch.product(value, item: "w").problem != nil, value)
            }
            t.expect(ProductPreview.isId("p-0b6a0b3e-2f1d-4c47-9d4f-6c0e9bb2e2a1"))
            t.expectNil(ItemFetch.product("p-1", item: "w").problem)
            t.expect(ItemFetch.product("p-1", item: "w", offset: -1).problem != nil, "an offset")
            t.expect(ItemFetch(item: "w", file: "").problem != nil, "a picture of a conversation still has its id")
        },
        // theirs: ui/src/lib/artifact-card-data.test.ts › CSV artifact preview › never fetches remote or arbitrary local URLs
        TestCase("card :89: what a card asks: a delivered table or picture; a link, a draft, a text and what was put away ask nothing") { t in
            var table = M.made("t", minutes: 0, file: "data.csv")
            t.expectEqual(ProductPreview.want(table), .table)
            table.url = "https://example.com/data.csv"
            t.expectEqual(ProductPreview.want(table), .table, "asked of its machine by id: the address is never read")
            var picture = M.made("i", minutes: 0, file: "chart.png")
            picture.kind = ProductArt.Kind.image.rawValue
            t.expectEqual(ProductPreview.want(picture), .picture)
            // «Made» draws a picture's thumbnail as the item's card does (m3), and no table's rows.
            t.expectEqual(ProductPreview.thumbnail(picture), .picture)
            t.expectNil(ProductPreview.thumbnail(table))
            var link = C.product("l", .active, url: "https://example.com/data.csv", kind: "sheet")
            link.file = nil
            t.expectNil(ProductPreview.want(link), "a link")
            t.expectNil(ProductPreview.want(M.made("m", minutes: 0, file: "notes.md")), "a text")
            for status in [ProductState.draft, .archived] {
                var hidden = table
                hidden.status = status.rawValue
                t.expectNil(ProductPreview.want(hidden), status.rawValue)
            }
        },
        // theirs: ui/src/lib/artifact-card-data.test.ts › CSV artifact preview › stops oversized streamed files even when the server sends no content length
        // theirs: ui/src/lib/artifact-card-data.test.ts › CSV artifact preview › uses authenticated attachment content with no redirects
        TestCase("card :100, :113: pieces in order make the whole; past the bound it stops, however little was said; a piece out of place or refused ends it") { t in
            var bytes = ProductPreview.Bytes(.table)
            t.expectEqual(bytes.take(piece(Data("A,B\n".utf8), at: 0, last: false)), .more(4))
            t.expectEqual(bytes.take(piece(Data("1,2".utf8), at: 4, last: true)), .whole(Data("A,B\n1,2".utf8)))
            t.expectEqual(try? ProductPreview.table(Data("A,B\n1,2".utf8)).get().rows, [["1", "2"]])
            var big = ProductPreview.Bytes(.table)
            let half = Data(count: CsvPreview.maxBytes / 2 + 1)
            t.expectEqual(big.take(piece(half, at: 0, last: false)), .more(half.count))
            t.expectEqual(big.take(piece(half, at: half.count, last: false)), .refused(ProductPreview.Bytes.tooLarge))
            var lost = ProductPreview.Bytes(.picture)
            t.expectEqual(lost.take(piece(Data("x".utf8), at: 3, last: true)), .refused(ProductPreview.Bytes.unavailable))
            t.expectEqual(lost.take(ItemPiece(item: "w", why: "its bytes are not kept here", product: "p-1")), .refused("its bytes are not kept here"))
        },
        // theirs: server/src/__tests__/company-artifacts-service.test.ts › companyArtifactsService › returns only the caller's starred documents, including plan and human-authored documents, with cursor order
        TestCase("company :352: what the person starred comes from its machine (`facts.review.starredAt`), and the starred view is ordered by it") { t in
            func row(_ id: String, minutes: Double, starred: Double?) -> RegistroInboxJSON.RowPayload? {
                C.row(ItemReview(products: [M.made("p" + id, minutes: minutes, by: "qa")], starredAt: starred.map(R.at)), id: id, project: "shop")
            }
            let rows = [row("a", minutes: 1, starred: 40), row("b", minutes: 2, starred: nil), row("c", minutes: 3, starred: 50)].compactMap { $0 }
            let stars = ProductGallery.stars(rows)
            t.expectEqual(stars, ["a": R.at(40), "c": R.at(50)])
            let page = ProductGallery.page(rows, M.query { $0.starred = true }, starred: stars)
            t.expectEqual(page.groups.map(\.id), ["c", "a"])
            t.expectEqual(page.groups.first?.products.first.map(InboxItem.line)?.by, "qa", "whose run made it, on its card")
            let json = try? JSONEncoder().encode(ItemReview(starredAt: R.at(40)))
            t.expect(json.map { String(decoding: $0, as: UTF8.self).contains("starredAt") } == true, "the field on the wire")
        },
        // theirs: server/src/__tests__/company-artifacts-service.test.ts › companyArtifactsService › returns an empty starred view for agent callers
        TestCase("company :444: the star is the person's verb: a value of its own, which writes nothing in the Registro, and the phone's words name it") { t in
            let on = RegistroAction(item: "w", verb: .star), off = RegistroAction(item: "w", verb: .star, on: false)
            t.expectNil(on.problem)
            t.expectNil(on.event(at: R.at(0), device: "mac"), "a row of the store, not an event")
            t.expectEqual(NodeAction.itemArguments(on), "product star --item 'w'")
            t.expectEqual(NodeAction.itemArguments(off), "product star --item 'w' --off")
        },
    ])
}
