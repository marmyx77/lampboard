import Foundation
import LampBoardCore
import TestKit

/// What a product looks like on its card (A-W13). Cases of Paperclip's artifact cards, by line:
/// `kinds`, `when`, `ArtifactPrint` (print), `artifact-card-data` (card), `csv-preview` (csv),
/// `issue-artifacts` (files), `useTaskArtifactArrival` (arrival).
enum ProductArtSuite {

    typealias Art = ProductArt
    static func json(_ text: String) -> Engine.JSON { (try? JSONDecoder().decode(Engine.JSON.self, from: Data(text.utf8))) ?? .null }
    static let sum = String(repeating: "a", count: 64), other = String(repeating: "b", count: 64)

    static func row(_ type: Engine.ProductType = .artifact, title: String = "T", path: String? = "out/report.pdf", sha: String? = sum, kept: Bool = true, provider: String = "agent",
                    url: String? = nil, more: [String: Engine.JSON] = [:]) -> Engine.Product {
        var row = Engine.Product(id: "p-" + (sha ?? "x").prefix(4), item: "d", project: "shop", type: type, provider: provider, title: title, url: url, at: Date(timeIntervalSince1970: 0))
        var fields = more
        if let path { fields["resourceRef"] = FileRef(workspace: .project, folder: "/w/shop", path: path).json }
        if let sha { fields["sha256"] = .string(sha) }
        if kept { fields["kept"] = .bool(true) }
        row.metadata = fields.isEmpty ? nil : .object(fields)
        return row
    }
    static func at(_ text: String) -> Date { ISO8601DateFormatter().date(from: text + "Z") ?? Date(timeIntervalSince1970: 0) }
    static var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        return calendar
    }
    static func csv(_ text: String) -> CsvPreview? { try? CsvPreview(Data(text.utf8)) }
    static func refused(_ text: String) -> CsvPreview.Refusal? {
        do { _ = try CsvPreview(Data(text.utf8)); return nil } catch { return error as? CsvPreview.Refusal }
    }
    /// A watcher of one item's files.
    struct Watch {
        var arrivals = ProductArrivals()
        var item: String? = "task-1"
        var files: [ProductFiles.Attached]? = []
        var products: [Engine.Product]? = []
        var documents: [(id: String, key: String)]? = []
        var said = 0
        mutating func look(_ change: (inout Watch) -> Void = { _ in }) {
            change(&self)
            if arrivals.see(item, files: files, products: products, documents: documents) { said += 1 }
        }
    }
    static func file(_ id: String = sum, _ author: ProductFiles.Attached.Author? = .agent, words: Bool = false) -> ProductFiles.Attached { .init(id: id, author: author, isInWords: words) }

    static let suite = TestSuite("what a product looks like", [
        TestCase("a file an agent delivered opens from its card: where it is on its machine travels with it, never only its name") { t in
            // Real use, 4 December 2026: proposta.md on a linked machine could not be opened from the Mac, a click only selected its name.
            let made = ItemReview.Product(row(.document, title: "proposta.md", path: "docs/proposta.md"))
            let line = InboxItem.line(made)
            t.expectNil(line.link, "no address of the web")
            t.expectEqual(line.opens.map { "\($0.folder) \($0.path)" }, "/w/shop docs/proposta.md")
            let data = try? JSONEncoder().encode(made)
            t.expectEqual(data.flatMap { try? JSONDecoder().decode(ItemReview.Product.self, from: $0) }?.path, "docs/proposta.md", "it travels")
            t.expectNil(InboxItem.line(ItemReview.Product(row(.previewUrl, title: "site", path: nil, url: "https://example.com"))).opens, "a link has no file")
        },

        // theirs: ui/src/components/artifacts/v1/kinds.test.ts › treatmentOf › prints media that has a preview and falls back when it has none
        // theirs: ui/src/components/artifacts/v1/kinds.test.ts › treatmentOf › previews a document whose text is known and shows the sheet otherwise
        TestCase("kinds :8, :15: a picture that can be shown is, one that cannot falls back; a text whose words are known is set on its sheet") { t in
            t.expectEqual(Art(kind: .image, picture: sum).treatment, .media)
            t.expectEqual(Art(kind: .video, video: sum).treatment, .media)
            t.expectEqual(Art(kind: .image).treatment, .mediaFallback)
            t.expectEqual(Art(kind: .video).treatment, .mediaFallback)
            t.expectEqual(Art(kind: .file, ext: "mp3").treatment, .mediaFallback)
            t.expectEqual(Art(kind: .image, video: sum).treatment, .mediaFallback, "a film is no picture's")
            t.expectEqual(Art(kind: .document, hasText: true).treatment, .preview)
            t.expectEqual(Art(kind: .document).treatment, .icon)
            t.expectEqual(Art(kind: .pdf, hasText: true).treatment, .icon)
            t.expectEqual([Art(kind: .image), Art(kind: .video), Art(kind: .file, ext: "WAV"), Art(kind: .pdf)].map(\.isMedia), [true, true, true, false])
        },

        // theirs: ui/src/components/artifacts/v1/kinds.test.ts › labelOf and glyphOf › takes the type from the extension, keeps links as URL, draws PDF as bars and audio with the music glyph
        TestCase("kinds :23: the type in capitals is the name's own, a link is URL, a PDF is drawn as bars, sound has its note") { t in
            t.expectEqual(Art(kind: .slides, filename: "deck.pptx").label, "PPTX")
            t.expectEqual(Art(kind: .link, ext: "html").label, "URL")
            t.expectEqual(Art(kind: .document).label, "MD")
            t.expectEqual(Art(kind: .file, filename: "no-ending").label, "FILE")
            t.expectEqual(Art(kind: .file, filename: "a.tar.GZ").label, "GZ")
            t.expectEqual(Art(kind: .file, filename: "a.").label, "FILE")
            t.expectEqual(Art(kind: .code, ext: "mp3").symbol, Art(kind: .code).symbol, "a code file is no sound")
            t.expectNil(Art(row(.pullRequest, title: "fix a.md", path: nil, sha: nil, kept: false)).filename)
            t.expectEqual(Art(kind: .file, filename: "a.b c").label, "FILE", "an ending is letters and digits")
            t.expectNil(Art(kind: .pdf).symbol)
            t.expectEqual(Art(kind: .file, ext: "wav").symbol, "music.note")
            t.expectEqual(Set(Art.Kind.allCases.filter { $0 != .pdf }.compactMap { Art(kind: $0).symbol }).count, 9, "each its own")
            t.expectEqual(Set(Art.Kind.allCases.map { Art(kind: $0).label }).count, 10)
        },

        // theirs: ui/src/components/artifacts/v1/kinds.test.ts › isPortrait › stands only prints that are taller than wide; a square lies
        TestCase("kinds :33: only what is taller than wide stands; a square lies, and so does what is not known") { t in
            t.expect(Art.isPortrait(4.0 / 5), "4:5")
            t.expect(!Art.isPortrait(1), "a square")
            t.expect(!Art.isPortrait(nil), "not known")
        },

        // theirs: ui/src/components/artifacts/v1/kinds.test.ts › mediaKindOf › follows the server's rule: task documents are Documents, files go by content type
        TestCase("kinds :41: a task's own document is one; every file goes by its type") { t in
            t.expectEqual(Art(kind: .document, contentType: "text/markdown", isDocument: true).media, .document)
            t.expectEqual(Art(kind: .document, filename: "deck-guide.md", contentType: "text/markdown").media, .text)
            t.expectEqual(Art(kind: .sheet, contentType: "text/csv").media, .text)
            t.expectEqual(Art(kind: .sheet, contentType: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet").media, .file)
            t.expectEqual(Art(kind: .image, contentType: "image/png").media, .image)
            t.expectEqual(Art(kind: .image).media, .image)
            t.expectEqual(Art(kind: .video).media, .video)
            t.expectEqual(Art(kind: .video, contentType: "application/octet-stream").media, .file, "a type that is said is believed")
            for type in ["application/json", "application/ld+json", "image-free/x+xml"] { t.expectEqual(Art(kind: .code, contentType: type).media, .text, type) }
        },

        // theirs: ui/src/components/artifacts/v1/kinds.test.ts › kindFor › names the artwork kind from the extension first and the content type second
        TestCase("kinds :52: the kind by its ending first and its type second") { t in
            let rows: [(String?, String?, Art.Media?, Art.Kind)] = [
                ("pdf", "application/pdf", nil, .pdf), ("pptx", nil, nil, .slides), ("xlsx", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet", nil, .sheet),
                ("md", "text/markdown", nil, .document), (nil, "text/html", nil, .code), ("png", "image/png", nil, .image), (nil, nil, .video, .video), ("otf", "font/otf", nil, .file),
                ("md", "text/html", nil, .document), (nil, "application/pdf", nil, .pdf), ("csv", "IMAGE/PNG", nil, .image), (nil, "video/webm", nil, .video), (nil, nil, .image, .image), ("bin", nil, nil, .file),
            ]
            for (ext, type, media, kind) in rows { t.expectEqual(Art.kind(ext, type, media: media), kind, "\(ext ?? "-") \(type ?? "-")") }
        },

        // theirs: ui/src/components/artifacts/v1/kinds.test.ts › subjectFromCompanyArtifact › reads the file name and kind from the content path and type
        // theirs: ui/src/components/artifacts/v1/kinds.test.ts › subjectFromCompanyArtifact › treats a task document as a document with known text when it has a preview
        // theirs: ui/src/components/artifacts/v1/kinds.test.ts › subjectFromCompanyArtifact › gives pictures and video their content path as the picture
        TestCase("kinds :72, :77, :82: a product as its card sees it: a file by its path, a document by its words, a picture only of bytes that are kept") { t in
            let pdf = Art(row(title: "Interface deck"))
            t.expectEqual([pdf.kind.rawValue, pdf.filename, pdf.ext, pdf.title], ["pdf", "report.pdf", "pdf", "Interface deck"])
            t.expect(!pdf.isDocument && pdf.picture == nil, "a file")
            let document = Art(row(.document, path: nil, sha: nil, kept: false), hasText: true)
            t.expectEqual([document.kind, document.isDocument ? .document : .file], [.document, .document])
            t.expect(document.hasText && document.filename == nil && document.treatment == .preview, "its words are known")
            t.expect(!Art(row(.document, path: "a.md")).isDocument, "a delivered text is a file")
            let picture = Art(row(path: "shots/contact-sheet.png"))
            t.expectEqual([picture.kind.rawValue, picture.picture, picture.filename, picture.video], ["image", sum, "contact-sheet.png", nil])
            let video = Art(row(path: "reel.webm"))
            t.expectEqual([video.kind.rawValue, video.video, video.picture], ["video", sum, nil])
            t.expectEqual(Art(row(path: "a.png", kept: false)).treatment, .mediaFallback, "nothing is kept to draw")
            t.expectEqual(Art(row(path: "a.png", sha: "https://example.com/x.png")).picture, nil, "an address is no sum")
            t.expectEqual(Art(row(.pullRequest, title: "fix a.md", path: nil, sha: nil, kept: false)).label, "URL")
            t.expectEqual(Art(row(path: nil, sha: nil, kept: false)).kind, .file)
            t.expectEqual(Art(row(title: "data.csv", path: nil, sha: nil, kept: false)).kind, .sheet, "by its title where that is a name")
        },

        // theirs: ui/src/components/artifacts/v1/ArtifactPrint.test.ts › fitPrint › fits a landscape print to the stack box by width and a portrait one by height
        // theirs: ui/src/components/artifacts/v1/ArtifactPrint.test.ts › fitPrint › never lets a print grow past the box
        // theirs: ui/src/components/artifacts/v1/ArtifactPrint.test.ts › fitPrint › assumes 4:3 until the picture's ratio is known
        TestCase("print :6, :11, :20: a print fits its box with its picture's ratio, and is 4:3 until that is known") { t in
            t.expectEqual(PrintSize(4.0 / 3, in: .stack), PrintSize(width: 245, height: 183.75, border: 3.3))
            t.expectEqual(PrintSize(3.0 / 4, in: .stack), PrintSize(width: 165, height: 220, border: 3.3))
            for aspect in [0.5, 1, 2, 16.0 / 9] {
                let print = PrintSize(aspect, in: .stack)
                t.expect(print.width <= 245 && print.height <= 220 && abs(print.width / print.height - aspect) < 0.005, "\(aspect)")
            }
            t.expectEqual(PrintSize(nil, in: .single), PrintSize(width: 240, height: 180, border: 4))
            for none in [0, -1, Double.nan, .infinity] { t.expectEqual(PrintSize(none, in: .single), PrintSize(nil, in: .single), "\(none)") }
        },

        // theirs: ui/src/components/artifacts/v1/when.test.ts › updatedLabel › gives the time today, Yesterday, the weekday within a week, then the date
        // theirs: ui/src/components/artifacts/v1/when.test.ts › panelDateLabel › gives Today, Yesterday, a day count within a week, then the long date
        // theirs: ui/src/components/artifacts/v1/when.test.ts › countLabel and sizeLabel › pluralise and format
        TestCase("when :8, :17, :26: when, how many and how much") { t in
            let now = at("2026-09-28T18:00:00")
            for (then, said, day) in [("2026-09-28T16:05:00", "4:05 PM", "Today"), ("2026-09-27T23:30:00", "Yesterday", "Yesterday"), ("2026-09-25T08:00:00", "Friday", "3D ago"),
                                      ("2026-09-23T09:00:00", "Wednesday", "5D ago"), ("2026-09-22T00:00:00", "Tuesday", "6D ago"), ("2026-09-21T23:00:00", "Sep 21", "September 21"),
                                      ("2026-09-12T09:00:00", "Sep 12", "September 12"), ("2026-07-23T08:00:00", "Jul 23", "July 23"), ("2026-09-29T00:10:00", "12:10 AM", "Today")] {
                t.expectEqual([ProductWords.updated(at(then), now: now, calendar: utc), ProductWords.day(at(then), now: now, calendar: utc)], [said, day], then)
            }
            t.expectEqual([ProductWords.count(1), ProductWords.count(21), ProductWords.count(0)], ["1 Product", "21 Products", "0 Products"])
            t.expectEqual([512, 1023, 1024, 59_085, 1_048_576, 1_289_748].map { ProductWords.size($0) }, ["512 B", "1023 B", "1.0 KB", "57.7 KB", "1.0 MB", "1.2 MB"])
            t.expectNil(ProductWords.size(nil))
        },

        // theirs: ui/src/lib/artifact-card-data.test.ts › artifact metadata › does not turn absent or invalid counts into zero
        TestCase("card :14: what is not said, or is no count, is not zero") { t in
            for value in [#"null"#, #""12""#, "-1", "true", "[]"] { t.expectNil(ProductWords.number(json(#"{"additions":\#(value)}"#), "additions"), value) }
            for value in [Double.infinity, .nan] { t.expectNil(ProductWords.number(.object(["additions": .number(value)]), "additions"), "\(value)") }
            t.expectNil(ProductWords.number(nil, "additions"))
            t.expectEqual(ProductWords.number(json(#"{"additions":0}"#), "additions"), 0)
            t.expectEqual(ProductWords.number(json(#"{"a":-1,"b":4}"#), "a", "b"), 4)
            t.expectEqual(ProductWords.text(json(#"{"a":"  ","b":" x "}"#), "a", "b"), "x")
        },

        // theirs: ui/src/lib/artifact-card-data.test.ts › artifact metadata › loads optional thumbnails only through local authenticated attachment routes
        // theirs: ui/src/lib/artifact-card-data.test.ts › artifact metadata › permits web and root-relative URLs only
        TestCase("card :19, :32: a picture is bytes kept here, and an address is the web's alone") { t in
            for value in ["https://example.com/tracker.png", "http://127.0.0.1/private", "//evil.test/track", "/api/companies", "../" + sum, String(sum.dropLast()), sum + "?redirect=1", ""] { t.expect(!ProductWords.isKept(value), value) }
            t.expect(ProductWords.isKept(sum), "a sum")
            for value in ["javascript:alert(1)", "//evil.test", "/\\evil.test", "data:text/html,hello", "https:\n//evil.test", "https://a b", "https://", "file:///etc/passwd", "https://you@example.com/", "https://you:secret@example.com/", "/api/attachments/a/content", "https://evil\\.test", ""] {
                t.expectNil(ProductWords.address(value), value)
            }
            t.expectEqual(ProductWords.address("https://example.com/path?q=1"), "https://example.com/path?q=1")
            t.expectNil(ProductWords.address(nil))
        },

        // theirs: ui/src/lib/artifact-card-data.test.ts › CSV artifact preview › reads quoted commas, escaped quotes, embedded newlines, CRLF, BOM and empty cells
        // theirs: ui/src/lib/csv-preview.test.ts › CSV preview parsing › handles BOM, CRLF, quoted commas, escaped quotes and multiline cells
        // theirs: ui/src/lib/csv-preview.test.ts › CSV preview parsing › preserves trailing empty fields, blank records and uneven rows
        // theirs: ui/src/lib/csv-preview.test.ts › CSV preview parsing › recognizes CSV filenames and media types
        TestCase("card :51 and csv :5, :10, :21: quotes, commas and lines within a cell, CRLF, a byte order mark, empty cells and uneven rows") { t in
            t.expectEqual(csv("\u{FEFF}Name,Notes,Count\r\n\"Smith, Jo\",\"a \"\"quote\"\"\nand line\",0\r\nOther,,2\r\n"),
                          CsvPreview(columns: ["Name", "Notes", "Count"], rows: [["Smith, Jo", "a \"quote\"\nand line", "0"], ["Other", "", "2"]], isTruncated: false))
            t.expectEqual(csv("a,b\n1,\n\n2,3,4")?.rows, [["1", ""], [""], ["2", "3", "4"]])
            t.expectEqual(csv("a,b"), CsvPreview(columns: ["a", "b"], rows: [], isTruncated: false))
            t.expectEqual(csv("a\rb\r\nc")?.rows, [["b"], ["c"]])
            t.expectEqual(csv("a\n\"\"")?.rows, [[""]], "a cell that is empty and quoted")
            t.expectEqual(csv("e\u{301},\u{FEFF}x")?.columns, ["e\u{301}", "\u{FEFF}x"], "the mark only at the start")
            t.expectEqual([CsvPreview.isCsv(name: "EXPORT.CSV", type: "application/octet-stream"), CsvPreview.isCsv(name: "download", type: "text/csv; charset=utf-8"), CsvPreview.isCsv(name: "notes.txt", type: "text/plain"), CsvPreview.isCsv(name: nil)], [true, true, false, false])
        },

        // theirs: ui/src/lib/artifact-card-data.test.ts › CSV artifact preview › bounds rows, columns and bytes and rejects malformed quoting
        // theirs: ui/src/lib/csv-preview.test.ts › CSV preview parsing › reports incomplete quoted fields
        TestCase("card :65 and csv :16: bounded in rows, columns and bytes; a quote that is not closed is refused") { t in
            let many = csv("Name\n" + (0..<202).map(String.init).joined(separator: "\n"))
            t.expectEqual(many?.rows.count, 200)
            t.expectEqual([many?.isTruncated, csv("Name\n" + (0..<200).map(String.init).joined(separator: "\n"))?.isTruncated], [true, false])
            t.expectEqual(csv("Name\n" + (0..<201).map(String.init).joined(separator: "\n"))?.isTruncated, true)
            t.expectEqual(refused(Array(repeating: "x", count: 51).joined(separator: ",")), .tooManyColumns)
            t.expectNil(refused(Array(repeating: "x", count: 50).joined(separator: ",")))
            t.expectEqual(refused(String(repeating: "x", count: CsvPreview.maxBytes + 1)), .tooLarge)
            t.expectNil(refused(String(repeating: "x", count: CsvPreview.maxBytes)))
            for bad in ["Name\n\"unfinished", "Name\n\"closed\"extra", "a\"b", "\"a\"\"b"] { t.expectEqual(refused(bad), .malformed, bad) }
            t.expectEqual(csv(""), CsvPreview(columns: [], rows: [], isTruncated: false))
            t.expect((try? CsvPreview(Data([0xFF, 0xFE, 0x41]))) == nil, "not text")
            t.expect([CsvPreview.Refusal.tooLarge, .tooManyColumns, .malformed].allSatisfy { $0.description.contains("Open the file") }, "what to do is said")
        },

        // theirs: ui/src/lib/issue-artifacts.test.ts › keeps %s out of general document authoring
        // theirs: ui/src/lib/issue-artifacts.test.ts › allows ordinary general document keys
        // theirs: ui/src/lib/issue-artifacts.test.ts › treats a missing document key (%s) as not general
        TestCase("files :13, :16, :19: the plan, a file's review and the machine's own are no document of the person's") { t in
            for key in ["plan", " Plan ", "artifact-review-output", "pipeline-case-body", "continuation-summary"] { t.expect(!ProductFiles.isGeneral(key), key) }
            t.expect(ProductFiles.isGeneral("notes"), "an ordinary one")
            t.expect(!ProductFiles.isGeneral(nil), "with no name")
        },

        // theirs: ui/src/lib/issue-artifacts.test.ts › isAgentAttachment › accepts agent-authored rows regardless of comment binding
        // theirs: ui/src/lib/issue-artifacts.test.ts › isAgentAttachment › rejects user uploads
        // theirs: ui/src/lib/issue-artifacts.test.ts › isAgentAttachment › treats authorless rows as agent output only when not comment-bound
        TestCase("files :78, :87, :96: an agent's file wherever it came, never a person's; with no author, only when it came with no words") { t in
            t.expect(ProductFiles.isAgents(file("a")) && ProductFiles.isAgents(file("b", .agent, words: true)), "an agent's")
            t.expect(!ProductFiles.isAgents(file("c", .person)) && !ProductFiles.isAgents(file("d", .person, words: true)), "a person's")
            t.expect(ProductFiles.isAgents(file("e", nil)) && !ProductFiles.isAgents(file("f", nil, words: true)), "nobody's")
        },

        // theirs: ui/src/lib/issue-artifacts.test.ts › selectAgentArtifactAttachments › keeps agent attachments and drops user uploads
        // theirs: ui/src/lib/issue-artifacts.test.ts › selectAgentArtifactAttachments › dedupes attachments already promoted to work products
        // theirs: ui/src/lib/issue-artifacts.test.ts › selectAgentArtifactAttachments › tolerates missing inputs
        // theirs: ui/src/lib/issue-artifacts.test.ts › selectAgentArtifactAttachments › dedupes markdown attachments promoted to work products
        // theirs: ui/src/lib/issue-artifacts.test.ts › selectArtifactAttachments › includes files from people while deduping promoted files
        TestCase("files :103, :113, :125, :129, :150: each file once, whether it is attached or delivered; a person's only in the whole list") { t in
            let agent = file("agent-file"), user = file("user-file", .person, words: true)
            t.expectEqual(ProductFiles.agents([agent, user], []), [agent])
            t.expectEqual(ProductFiles.agents([file(), file("loose")], [row()]).map(\.id), ["loose"])
            t.expectEqual(ProductFiles.agents([], []), [])
            t.expectEqual(ProductFiles.agents([file(other)], [row(.document, path: "report.md", sha: other)]), [], "a text too")
            t.expectEqual(ProductFiles.all([user, agent, file(sum, .person)], [row()]), [user, agent])
        },

        // theirs: ui/src/lib/issue-artifacts.test.ts › getAttachmentBackedWorkProductAttachmentIds › collects attachment ids across content types
        // theirs: ui/src/lib/issue-artifacts.test.ts › getAttachmentBackedWorkProductAttachmentIds › ignores non-canonical or non-paperclip work products
        TestCase("files :160, :176: the sums of the products that are files of ours, of any type; another provider's and one badly written are none") { t in
            t.expectEqual(ProductFiles.sums([row(path: "a.png"), row(.document, path: "b.md", sha: other)]), [sum, other])
            t.expectEqual(ProductFiles.sums([row(provider: "github"), row(path: nil), row(sha: "https://evil.example/content"), row(sha: nil), row(path: "../x"), row(.pullRequest)]), [])
            t.expectEqual(ProductFiles.sums([]), [])
        },

        // theirs: ui/src/lib/issue-artifacts.test.ts › workProductHref › prefers the top-level url
        // theirs: ui/src/lib/issue-artifacts.test.ts › workProductHref › falls back to metadata.openPath, then metadata.url
        // theirs: ui/src/lib/issue-artifacts.test.ts › workProductHref › ignores non-string and blank metadata values
        // theirs: ui/src/lib/issue-artifacts.test.ts › workProductHref › returns null without url or metadata links
        TestCase("files :189, :195, :210, :214: where a row leads: its address, else one written beside it, else nowhere") { t in
            func link(_ url: String?, _ metadata: String) -> String? {
                var out = row(url: url)
                out.metadata = metadata.isEmpty ? nil : json(metadata)
                return ProductWords.link(out)
            }
            t.expectEqual(link("https://example.com/pr/1", #"{"openPath":"https://example.com/x"}"#), "https://example.com/pr/1")
            t.expectEqual(link(nil, #"{"openPath":"https://example.com/x"}"#), "https://example.com/x")
            t.expectEqual(link(nil, #"{"url":"https://tunnel.example/x"}"#), "https://tunnel.example/x")
            t.expectEqual(link(nil, #"{"openPath":"https://example.com/x","url":"https://tunnel.example/x"}"#), "https://example.com/x")
            t.expectEqual(link(nil, #"{"openPath":"/api/x","url":"https://tunnel.example/x"}"#), "https://tunnel.example/x", "a path has no address here")
            for none in [#"{"openPath":42,"url":"   "}"#, "", #"{"attachmentId":"a"}"#, #"{"url":"javascript:alert(1)"}"#] { t.expectNil(link(nil, none), none) }
        },

        // theirs: ui/src/lib/issue-artifacts.test.ts › documentDisplayTitle › prefers the stored title
        // theirs: ui/src/lib/issue-artifacts.test.ts › documentDisplayTitle › humanizes the key when no title is set
        TestCase("files :221, :227: a document's title, else its key in words") { t in
            t.expectEqual(ProductWords.title("Findings Synthesis", key: "synthesis"), "Findings Synthesis")
            t.expectEqual(ProductWords.title(nil, key: "synthesis"), "Synthesis")
            t.expectEqual(ProductWords.title("  ", key: "design_notes-v2"), "Design notes v2")
            t.expectEqual(ProductWords.title(nil, key: "--"), "")
        },

        // theirs: ui/src/hooks/useTaskArtifactArrival.test.tsx › new task artifacts › registers existing artifacts as their queries load
        // theirs: ui/src/hooks/useTaskArtifactArrival.test.tsx › new task artifacts › reveals new %s after the initial load
        TestCase("arrival :51, :59: what is there is registered as it is read; something new is said once, whichever it is") { t in
            var w = Watch()
            w.look { ($0.files, $0.products, $0.documents) = (nil, nil, nil) }
            w.look { $0.files = [file()] }
            w.look { $0.documents = [(id: "doc-report", key: "report")] }
            w.look { $0.products = [row()] }
            t.expectEqual(w.said, 2)
            let changes: [(inout Watch) -> Void] = [{ $0.files = [file()] }, { $0.products = [row()] }, { $0.documents = [(id: "r", key: "report")] }]
            for (n, change) in changes.enumerated() {
                var one = Watch()
                one.look()
                one.look(change)
                t.expectEqual(one.said, 1, "\(n)")
            }
        },

        // theirs: ui/src/hooks/useTaskArtifactArrival.test.tsx › new task artifacts › does not reopen for upload promotion, revisions, removals, or retry snapshots
        // theirs: ui/src/hooks/useTaskArtifactArrival.test.tsx › new task artifacts › deduplicates a file when its work product arrives before its attachment
        // theirs: ui/src/hooks/useTaskArtifactArrival.test.tsx › new task artifacts › opens again for a later, different artifact
        TestCase("arrival :65, :76, :83: not again when it is delivered too, has another title, goes away or is read again; a later one is") { t in
            var w = Watch()
            w.look()
            w.look { $0.files = [file()] }
            w.look { $0.products = [row()] }
            w.look { $0.products = [row(title: "Updated title")] }
            w.look { $0.files = nil }
            w.look { $0.files = [] }
            w.look { $0.files = [file()] }
            t.expectEqual(w.said, 1)
            w.look { $0.files = [file(), file("second-file")] }
            t.expectEqual(w.said, 2)
            var first = Watch()
            first.look()
            first.look { $0.products = [row()] }
            first.look { $0.files = [file()] }
            t.expectEqual(first.said, 1, "delivered before it is attached")
        },

        // theirs: ui/src/hooks/useTaskArtifactArrival.test.tsx › new task artifacts › registers a newly navigated task and detects its subsequent additions
        // theirs: ui/src/hooks/useTaskArtifactArrival.test.tsx › new task artifacts › leaves Plan handling and user input uploads alone, but reveals a published user file
        // theirs: ui/src/hooks/useTaskArtifactArrival.test.tsx › new task artifacts › ignores document revision changes and watches non-file work products
        TestCase("arrival :90, :99, :107: another item is its own; a plan and a person's file are not new, one delivered is; a revision is not") { t in
            var w = Watch()
            w.look()
            w.look { ($0.item, $0.files, $0.products, $0.documents) = ("task-2", nil, nil, nil) }
            w.look { ($0.files, $0.products, $0.documents) = ([file()], [], []) }
            t.expectEqual(w.said, 1)
            w.look { $0.documents = [(id: "r", key: "report")] }
            t.expectEqual(w.said, 2)
            w.look { $0.item = "task-1" }
            t.expectEqual(w.said, 3, "back on the first, whose files are its own")
            w.look { $0.item = nil }
            t.expectEqual(w.said, 3)
            var mine = Watch()
            mine.look()
            mine.look { ($0.files, $0.documents) = ([file(sum, .person, words: true)], [(id: "1", key: "plan"), (id: "2", key: "artifact-review-x")]) }
            t.expectEqual(mine.said, 0)
            mine.look { $0.products = [row()] }
            t.expectEqual(mine.said, 1)
            mine.look { $0.documents = [(id: "1", key: "plan"), (id: "3", key: "report")] }
            mine.look { $0.documents = [(id: "3", key: "report")] }
            t.expectEqual(mine.said, 2)
            mine.look { $0.products = [row(.pullRequest, path: nil, sha: nil, kept: false, provider: "github")] }
            t.expectEqual(mine.said, 3)
        },
    ])
}
