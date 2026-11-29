import Foundation
import LampBoardCore
import TestKit

/// What the work made, as it is written (A-W01, A-W02, A-W06). Cases of Paperclip's
/// `packages/shared/src/work-product.test.ts`, by line.
enum ProductSuite {

    static func read(_ text: String) -> (draft: ProductDraft?, problems: [RequestProblem]) { ProductDraft.read(RequestSuite.json(text)) }

    static func ref(_ fields: String) -> String {
        #"{"type":"artifact","provider":"workspace","title":"Build output","metadata":{"resourceRef":{\#(fields)}}}"#
    }
    static let app = #""kind":"workspace_file","workspaceKind":"execution_workspace","folder":"/w/shop","relativePath":"src/App.swift""#

    static func refuses(_ t: Assertions, _ text: String, _ sentence: String) {
        let got = read(text)
        t.expect(got.draft == nil && got.problems.contains { $0.description.contains(sentence) }, "«\(sentence)» not in \(got.problems)")
    }

    static let suite = TestSuite("What the work made", [

        TestCase("the seven types and no other, each with the fields it needs") { t in
            t.expectEqual(Engine.ProductType.allCases.map(\.rawValue), ["preview_url", "runtime_service", "pull_request", "branch", "commit", "artifact", "document"])
            for type in Engine.ProductType.allCases {
                let draft = read(#"{"type":"\#(type.rawValue)","provider":"github","externalId":"7","title":"T","url":"https://example.com/7","summary":"S"}"#).draft
                t.expectEqual(draft?.type, type)
                t.expectEqual(draft?.state, .active, "active unless it says")
                t.expectEqual(draft?.health, "unknown")
                t.expectEqual(draft?.isPrimary, false)
            }
            refuses(t, #"{"type":"video","provider":"p","title":"T"}"#, "type: is one of preview_url")
            refuses(t, #"{"type":"branch","title":"T"}"#, "provider: is needed")
            refuses(t, #"{"type":"branch","provider":"p","title":" "}"#, "title: is empty")
            refuses(t, #"{"type":"branch","provider":"p","title":"T","url":"file:///x"}"#, "url: is an http(s) address")
            refuses(t, #"{"type":"branch","provider":"p","title":"T","healthStatus":"fine"}"#, "healthStatus: is one of unknown, healthy, unhealthy")
            refuses(t, #"{"type":"branch","provider":"p","title":"T","status":"approved"}"#, "born draft, active or ready_for_review")
            refuses(t, #"{"type":"branch","provider":"p","title":"T","reviewState":"approved"}"#, "reviewState: is not a field here")
        },

        // theirs: packages/shared/src/work-product.test.ts › work product metadata with resource ref › accepts valid workspace file ref in metadata
        // theirs: packages/shared/src/work-product.test.ts › create issue work product with resource ref › accepts work product with resourceRef in metadata
        TestCase("work-product :8, :103: a file in a folder of work, with its line and column") { t in
            let draft = read(ref(app + #","line":42,"column":10"#)).draft
            t.expectEqual(draft?.file, FileRef(workspace: .execution, folder: "/w/shop", path: "src/App.swift", line: 42, column: 10))
            t.expectEqual(draft?.file?.display, "src/App.swift:42:10")
            t.expectEqual(draft?.metadata, RequestSuite.json("{\"resourceRef\":{\(app),\"line\":42,\"column\":10,\"displayPath\":\"src/App.swift:42:10\"}}"))
        },

        // theirs: packages/shared/src/work-product.test.ts › work product metadata with resource ref › accepts workspace file ref without line/column
        TestCase("work-product :27: a line and a column are optional, and a column alone is not shown") { t in
            t.expectEqual(read(ref(app)).draft?.file?.display, "src/App.swift")
            t.expectEqual(read(ref(app + #","column":3"#)).draft?.file?.display, "src/App.swift")
        },

        // theirs: packages/shared/src/work-product.test.ts › work product metadata with resource ref › accepts null resourceRef
        // theirs: packages/shared/src/work-product.test.ts › work product metadata with resource ref › accepts undefined resourceRef
        // theirs: packages/shared/src/work-product.test.ts › create issue work product with resource ref › accepts work product without resourceRef in metadata
        TestCase("work-product :43, :51, :124: no reference, or none said: the metadata is the writer's own") { t in
            for metadata in [#"{"resourceRef":null}"#, "{}", #"{"prNumber":123}"#] {
                let draft = read(#"{"type":"pull_request","provider":"github","title":"Feature PR","metadata":\#(metadata)}"#).draft
                t.expect(draft != nil && draft?.file == nil, metadata)
            }
        },

        // theirs: packages/shared/src/work-product.test.ts › work product metadata with resource ref › rejects invalid resourceRef missing kind
        // theirs: packages/shared/src/work-product.test.ts › work product metadata with resource ref › rejects invalid workspaceKind
        // theirs: packages/shared/src/work-product.test.ts › work product metadata with resource ref › rejects invalid issueId (not UUID)
        TestCase("work-product :57, :71, :86: no kind, another workspace, a folder that is not one") { t in
            refuses(t, ref(#""workspaceKind":"execution_workspace","folder":"/w","relativePath":"a""#), "metadata.resourceRef.kind: is needed")
            refuses(t, ref(app.replacingOccurrences(of: "execution_workspace", with: "invalid_kind")), "workspaceKind: is one of execution_workspace, project_workspace")
            // Theirs is an id of a task: here a folder names the place.
            refuses(t, ref(app.replacingOccurrences(of: "/w/shop", with: "shop")), "folder: is absolute on its machine")
        },

        TestCase("a path stays in its folder: absolute, home, up, and what no path holds are refused") { t in
            for (path, sentence) in [("/etc/passwd", "is relative"), ("~/x", "is relative"), ("../x", "goes out"), ("a/../../x", "goes out"), ("a\\u0000b", "no path has"), ("", "is empty")] {
                refuses(t, ref(app.replacingOccurrences(of: "src/App.swift", with: path)), sentence)
            }
            t.expect(read(ref(app.replacingOccurrences(of: "src/App.swift", with: "a..b/c.md"))).draft != nil, "two dots in a name are a name")
        },

        TestCase("W04: a patch names what it changes: a field left out is kept, one said null is emptied") { t in
            func patch(_ text: String) -> ProductPatch? { ProductPatch.read(RequestSuite.json(text)).patch }
            t.expectEqual(patch(#"{"title":"New"}"#), ProductPatch(title: "New"))
            t.expectEqual(patch(#"{"url":null}"#)?.url, .clear)
            t.expectEqual(patch(#"{"url":"https://example.com"}"#)?.url.over("old"), "https://example.com")
            t.expectEqual(patch(#"{"title":"x"}"#)?.url.over("old"), "old")
            t.expectEqual(patch(#"{"url":null}"#)?.url.over("old"), nil)
            t.expectNil(patch(#"{"status":"approved"}"#), "a state is moved, not patched")
            t.expectNil(patch(#"{"healthStatus":"fine"}"#))
            t.expectNil(patch(#"{"url":"javascript:x"}"#))
        },

        TestCase("W02: the review is read from the state, and only the table moves it") { t in
            t.expectEqual(ProductState.readyForReview.review, "needs_review")
            t.expectEqual([ProductState.approved.review, ProductState.changesRequested.review, ProductState.active.review], ["approved", "changes_requested", "none"])
            t.expectEqual(ProductState.readyForReview.after(.approve), .to(.approved))
            t.expectEqual(ProductState.active.after(.approve).state, nil, "nothing asked for a review")
            t.expectEqual(ProductState.merged.after(.askChanges).state, nil)
        },

        TestCase("what a run left: its files in its folder, the pull requests it names, each once; nothing out of its folder") { t in
            let drafts = RunProducts.drafts(files: ["/w/shop/a.md", "/w/shop/src/b.swift", "/etc/passwd", "/w/shop/a.md", "notes.md"], folder: "/w/shop",
                                            text: "Opened https://github.com/o/r/pull/12 and again https://github.com/o/r/pull/12.")
            t.expectEqual(drafts.map { "\($0.type.rawValue) \($0.externalId ?? "")" }, ["artifact a.md", "artifact src/b.swift", "artifact notes.md", "pull_request o/r#12"])
            t.expectEqual(drafts.first?.file?.folder, "/w/shop")
            t.expectEqual(drafts.last?.url, "https://github.com/o/r/pull/12")
            t.expectEqual(RunProducts.drafts(files: [], folder: "/w", text: "https://example.com/o/r/pull/1").count, 0)
        },
    ])
}
