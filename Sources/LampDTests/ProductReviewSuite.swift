import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The review of a delivered text (A-W10). Cases of Paperclip's `markdown-work-products.test.ts`
/// (markdown), `artifact-review-documents-service.test.ts` (review) and its routes.
enum ProductReviewSuite {

    typealias Q = RequestCircuitSuite
    typealias P = ProductCircuitSuite
    typealias M = MarkdownProduct

    struct Text {
        let lampd: RealLampD, folder: String, product: String
        init?(_ t: Assertions, _ text: String = "# Report\n\nHello **markdown**.\n") {
            guard let (lampd, folder) = ProductDeliverSuite.setUp(t) else { return nil }
            RequestTargetSuite.write(text, folder + "/report.md")
            let out = ProductDeliverSuite.deliver(lampd, ["--file", "report.md", "--title", "Verification report"], cwd: folder)
            guard out.code == 0, let id = out.out.split(separator: " ").first else { t.fail(out.err); return nil }
            (self.lampd, self.folder, product) = (lampd, folder, String(id))
        }
        var review: ProductReview { ProductReview(paths: Q.desk(lampd).paths) }
        func ensure() -> ProductReview.Document? { try? review.ensure(product, now: Date()) }
        func code(_ product: String? = nil, item: String? = nil) -> Int? {
            do { _ = try review.ensure(product ?? self.product, item: item, now: Date()); return nil } catch let refusal as ProductReview.Refusal { return refusal.code } catch { return -1 }
        }
        func write(_ text: String) { RequestTargetSuite.write(text, folder + "/report.md") }
        func sql(_ text: String) { DecisionCircuitSuite.sql(lampd, text) }
        func shown(_ more: [String] = []) -> [String: Any] {
            (try? JSONSerialization.jsonObject(with: Data(lampd.run(["item", "review", "--product", product] + more).out.utf8))) as? [String: Any] ?? [:]
        }
    }

    static func row(type: Engine.ProductType = .artifact, provider: String = "agent", metadata: String? = #"{"resourceRef":{"folder":"/w","relativePath":"a.md"}}"#) -> Engine.Product {
        var row = Engine.Product(id: "p", item: "d", project: "shop", type: type, provider: provider, title: "T", at: Date())
        row.metadata = metadata.map(Q.json)
        return row
    }

    static let suite = TestSuite("lampd: a delivered text reviewed", [

        // theirs: packages/shared/src/markdown-work-products.test.ts › isMarkdownAttachmentContent › accepts %s regardless of filename
        // theirs: packages/shared/src/markdown-work-products.test.ts › isMarkdownAttachmentContent › ignores MIME parameters and case
        // theirs: packages/shared/src/markdown-work-products.test.ts › isMarkdownAttachmentContent › accepts a .md filename when the content type is %s
        // theirs: packages/shared/src/markdown-work-products.test.ts › isMarkdownAttachmentContent › accepts a .markdown filename with a generic content type
        // theirs: packages/shared/src/markdown-work-products.test.ts › isMarkdownAttachmentContent › rejects .mdx files
        // theirs: packages/shared/src/markdown-work-products.test.ts › isMarkdownAttachmentContent › rejects markdown filenames with non-generic content types
        // theirs: packages/shared/src/markdown-work-products.test.ts › isMarkdownAttachmentContent › rejects non-markdown filenames with generic content types
        // theirs: packages/shared/src/markdown-work-products.test.ts › isMarkdownAttachmentContent › rejects a missing content type
        TestCase("markdown :40, :49, :58, :67, :76, :88, :94, :100: by its type, its name where the type says nothing, and nothing else") { t in
            for type in ["text/markdown", "text/x-markdown", "application/markdown", "application/x-markdown", "Text/Markdown; charset=utf-8"] { t.expect(M.isMarkdown(type: type, name: nil), type) }
            for type in ["text/plain", "application/octet-stream", "binary/octet-stream", "application/x-binary"] { t.expect(M.isMarkdown(type: type, name: "README.md"), type) }
            t.expect(M.isMarkdown(type: "application/octet-stream", name: "guide.markdown"), "its other name")
            for (type, name) in [("application/octet-stream", "page.mdx"), ("text/plain", "page.mdx"), ("text/html", "notes.md"), ("text/plain", "notes.txt")] { t.expect(!M.isMarkdown(type: type, name: name), "\(type) \(name)") }
            t.expect(!M.isMarkdown(type: nil, name: "notes.md"), "no type said")
        },

        // theirs: packages/shared/src/markdown-work-products.test.ts › getAttachmentArtifactWorkProductMetadata › returns null for non-artifact work products
        // theirs: packages/shared/src/markdown-work-products.test.ts › getAttachmentArtifactWorkProductMetadata › returns null when metadata is missing or non-canonical
        // theirs: packages/shared/src/markdown-work-products.test.ts › getMarkdownWorkProductAttachmentMetadata › returns metadata only when the attachment is markdown-eligible
        // theirs: packages/shared/src/markdown-work-products.test.ts › getMarkdownWorkProductAttachmentMetadata › backs the boolean eligibility helper
        TestCase("markdown :113, :121, :134, :145: a file an agent delivered and no other; a path out of its folder, an address, another provider are none") { t in
            t.expectEqual(M.file(row()), M.File(folder: "/w", path: "a.md", type: nil))
            t.expect(M.isReviewable(row()) && M.isReviewable(row(type: .document)), "its name says")
            for none in [row(type: .branch), row(provider: "github"), row(metadata: nil), row(metadata: #"{"resourceRef":{"folder":"w","relativePath":"a.md"}}"#), row(metadata: #"{"resourceRef":{"folder":"/w","relativePath":"../a.md"}}"#),
                         row(metadata: #"{"openPath":"https://example.com/a.md"}"#)] { t.expect(M.file(none) == nil && !M.isReviewable(none), "\(none)") }
            for other in [#"{"resourceRef":{"folder":"/w","relativePath":"a.pdf"}}"#, #"{"contentType":"image/png","resourceRef":{"folder":"/w","relativePath":"a.md"}}"#] { t.expect(!M.isReviewable(row(metadata: other)), other) }
            t.expect(M.isReviewable(row(metadata: #"{"contentType":"text/markdown","resourceRef":{"folder":"/w","relativePath":"a"}}"#)), "its type says")
        },

        // theirs: packages/shared/src/markdown-work-products.test.ts › artifact review document keys › builds a deterministic key that fits the 64-character document key limit
        // theirs: packages/shared/src/markdown-work-products.test.ts › artifact review document keys › identifies proxy review-document keys
        // theirs: packages/shared/src/markdown-work-products.test.ts › artifact review document keys › round-trips the work product id
        TestCase("markdown :158, :165, :172: its key is the product's, fits, and is read back") { t in
            guard let p = Text(t), let document = p.ensure() else { return t.fail("none") }
            t.expectEqual(document.key, "artifact-review-" + p.product)
            t.expect(document.key.count <= 64 && document.key.range(of: "^[a-z0-9][a-z0-9_-]*$", options: .regularExpression) != nil, document.key)
            t.expectEqual([M.product(document.key), M.product("plan"), M.product("artifact-review-")], [p.product, nil, nil])
            t.expect(M.isKey(document.key) && !M.isKey("notes") && !M.isKey("artifact-review-"), "a key")
        },

        // theirs: server/src/__tests__/artifact-review-documents-service.test.ts › artifactReviewDocumentService › materializes a review document with promoted attribution
        // theirs: server/src/__tests__/artifact-review-documents-service.test.ts › artifactReviewDocumentService › is idempotent for unchanged content
        // theirs: server/src/__tests__/artifact-review-documents-service.test.ts › artifactReviewDocumentService › converges concurrent ensures onto one document
        // theirs: server/src/__tests__/artifact-review-document-routes.test.ts › work product review-document route › materializes the review document and logs document creation
        // theirs: server/src/__tests__/artifact-review-document-routes.test.ts › work product review-document route › returns 200 without side effects when the document is already current
        TestCase("review :167, :191, :211 and routes :248, :280: made once, by many at once too; the same again writes nothing") { t in
            guard let p = Text(t) else { return }
            let said = Q.Said()
            DispatchQueue.concurrentPerform(iterations: 6) { _ in said.add(p.ensure().map { "\($0.revision) \($0.isNew)" } ?? "threw") }
            t.expectEqual(said.all.sorted(), Array(repeating: "1 false", count: 5) + ["1 true"])
            t.expectEqual(p.ensure().map { [$0.title, $0.text, "\($0.revision)"] }, ["Verification report", "# Report\n\nHello **markdown**.\n", "1"])
            t.expectEqual(p.shown()["new"] as? Bool, false)
            t.expectEqual(p.shown()["sha256"] as? String, RequestTargetSuite.sha("# Report\n\nHello **markdown**.\n"))
        },

        // theirs: server/src/__tests__/artifact-review-documents-service.test.ts › artifactReviewDocumentService › writes a new revision when the attachment content changes
        // theirs: server/src/__tests__/artifact-review-documents-service.test.ts › artifactReviewDocumentService › synchronizes title and run provenance when the attachment body is unchanged
        // theirs: server/src/__tests__/artifact-review-document-routes.test.ts › work product review-document route › resynchronizes an eligible review document after a title-only work product update
        TestCase("review :229, :250 and routes :314: other bytes, another title, another run are a revision each, the older ones kept as they were") { t in
            guard let p = Text(t) else { return }
            _ = p.ensure()
            p.write("# Report v2\n")
            t.expectEqual(p.ensure().map { [$0.revision, $0.isNew ? 1 : 0] }, [2, 1])
            p.sql("UPDATE products SET title = 'Renamed' WHERE id = '\(p.product)'")
            t.expectEqual(p.ensure().map { "\($0.revision) \($0.title)" }, "3 Renamed")
            RequestTargetSuite.run(p.lampd, "r", .succeeded, folder: p.folder)
            p.sql("UPDATE products SET run = 'r#1' WHERE id = '\(p.product)'")
            t.expectEqual(p.ensure()?.revision, 4)
            t.expectEqual(p.ensure().map { [$0.revision, $0.isNew ? 1 : 0] }, [4, 0])
            t.expectEqual([try? p.review.text(p.product, revision: 1), try? p.review.text(p.product, revision: 2)], ["# Report\n\nHello **markdown**.\n", "# Report v2\n"])
            t.expectEqual(p.lampd.run(["item", "review", "--product", p.product, "--revision", "1"]).out, "# Report\n\nHello **markdown**.\n")
            t.expect(p.lampd.run(["item", "review", "--product", p.product, "--revision", "9"]).code == 1, "none such")
        },

        // theirs: server/src/__tests__/artifact-review-documents-service.test.ts › artifactReviewDocumentService › rejects work products that are not attachment-backed Paperclip artifacts
        // theirs: server/src/__tests__/artifact-review-documents-service.test.ts › artifactReviewDocumentService › rejects non-Markdown attachments with 415
        // theirs: server/src/__tests__/artifact-review-documents-service.test.ts › artifactReviewDocumentService › rejects mismatched issues and cross-issue attachments
        // theirs: server/src/__tests__/artifact-review-documents-service.test.ts › artifactReviewDocumentService › rejects oversized attachments with 413
        // theirs: server/src/__tests__/artifact-review-documents-service.test.ts › artifactReviewDocumentService › rejects invalid UTF-8 content with 422
        // theirs: server/src/__tests__/artifact-review-document-routes.test.ts › work product review-document route › returns 404 when the work product belongs to another issue
        // theirs: server/src/__tests__/artifact-review-document-routes.test.ts › work product review-document route › returns 404 when the work product does not exist
        // theirs: server/src/__tests__/artifact-review-document-routes.test.ts › work product review-document route › passes typed materialization errors through to the response
        TestCase("review :303, :319, :329, :356, :366 and routes :222, :236, :299: each refusal with its own code and words") { t in
            guard let p = Text(t) else { return }
            t.expectEqual([p.code("nope"), p.code(item: "another")], [404, 404])
            p.sql("UPDATE products SET provider = 'github' WHERE id = '\(p.product)'")
            t.expectEqual(p.code(), 422)
            p.sql("UPDATE products SET provider = 'agent', metadata = json_set(metadata, '$.contentType', 'application/pdf') WHERE id = '\(p.product)'")
            t.expectEqual(p.code(), 415)
            p.sql("UPDATE products SET metadata = json_remove(metadata, '$.contentType') WHERE id = '\(p.product)'")
            p.write(String(repeating: "x", count: M.maxBytes))
            t.expectEqual(p.code(), nil, "up to the limit")
            p.write(String(repeating: "x", count: M.maxBytes + 1))
            t.expectEqual(p.code(), 413)
            try? Data([0x23, 0x20, 0xff, 0xfe, 0x00]).write(to: URL(fileURLWithPath: p.folder + "/report.md"))
            t.expectEqual(p.code(), 422)
            try? FileManager.default.removeItem(atPath: p.folder + "/report.md")
            t.expectEqual(p.code(), 422)
            let out = p.lampd.run(["item", "review", "--product", "nope"])
            t.expect(out.code == 1 && out.err.contains("no such product"), out.err)
        },

        // theirs: server/src/__tests__/artifact-review-documents-service.test.ts › artifactReviewDocumentService › surfaces a conflict when the review document is locked and content changed
        TestCase("review :376: locked, the same bytes are read and other bytes are a conflict") { t in
            guard let p = Text(t) else { return }
            _ = p.ensure()
            try? p.review.lock(p.product, by: "iphone", now: Date())
            t.expectEqual(p.ensure()?.isNew, false)
            p.write("# Locked update\n")
            t.expectEqual(p.code(), 409)
            t.expectEqual(p.shown()["revision"] as? Int, nil)
            try? p.review.lock(p.product, by: nil, now: Date())
            t.expectEqual(p.ensure()?.revision, 2)
        },

        TestCase("a passage commented: a word of the person's its agent reads, quoted; the agent fixes it, and the comment sits on the new revision while its passage is there") { t in
            guard let p = Text(t, "# Report\n\nOne thing.\nAnother thing.\n\nEnd.\n") else { return }
            func comment(_ quote: String, _ text: String, session: String? = nil) -> RealLampD.Out {
                p.lampd.run(["item", "review", "--product", p.product, "--quote", quote, "--text", text, "--device", "iphone"], session: session)
            }
            let first = comment("One thing.\nAnother thing.", "Say which"), second = comment("End.", "More here")
            t.expectEqual([first.code, second.code], [0, 0], first.err)
            let message = AnswerCourier.messages(Q.state(p.lampd), now: Date(), only: ["d1"]).first?.word.message
            t.expectEqual([message?.text, message?.by, message?.device], ["On «Verification report», revision 1:\n> One thing.\n> Another thing.\nSay which", "you", "iphone"])
            for (out, sentence) in [(comment("Not there", "x"), "not in revision 1"), (comment("End.", "  "), "say something"), (comment("End.", "x", session: Q.agent), "is the person's")] { t.expect(out.code == 1 && out.err.contains(sentence), "\(sentence): \(out.err)") }
            p.write("# Report\n\nThe blue thing and the red one.\n\nEnd. And more.\n")
            t.expectEqual(p.ensure()?.revision, 2)
            t.expectEqual((try? p.review.notes(p.product))?.map { "\($0.quote.prefix(4)) \($0.revision)" }, ["One  1", "End. 2"], "one stays where it was made, one sits on the new")
            t.expectEqual((p.shown()["notes"] as? [[String: Any]])?.count, 2)
        },
    ])
}
