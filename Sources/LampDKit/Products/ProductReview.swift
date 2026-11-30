// Follows Paperclip's server/src/services/artifact-review-documents.ts at dadbc495. MIT, Copyright
// (c) 2025 Paperclip AI. Changed: a revision is a file's bytes kept by their sum; a comment is the
// person's word on the item, with the passage it is about. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A delivered text as it was each time it was read for a review, and the person's words on its
/// passages (A-W10).
public struct ProductReview {
    let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    public struct Document: Equatable, Sendable {
        public var key: String
        public var title: String
        public var revision: Int
        public var sha: String
        /// This look wrote a revision.
        public var isNew: Bool
        public var text: String
    }

    /// With their codes: what a reader is told.
    public enum Refusal: Error, Equatable {
        case notFound(String), notReviewable(String), notMarkdown(String), tooLarge(String), notText(String), conflict(String)
        public var why: String {
            switch self {
            case .notFound(let why), .notReviewable(let why), .notMarkdown(let why), .tooLarge(let why), .notText(let why), .conflict(let why): return why
            }
        }
        public var code: Int {
            switch self {
            case .notFound: return 404
            case .notReviewable, .notText: return 422
            case .notMarkdown: return 415
            case .tooLarge: return 413
            case .conflict: return 409
            }
        }
    }

    // theirs: server/src/services/artifact-review-documents.ts#ensureForWorkProduct at dadbc495
    /// The review of a product as its file is now: a revision more only where its bytes, its
    /// title or its run are others.
    public func ensure(_ product: String, item: String? = nil, now: Date) throws -> Document {
        guard Store.exists(paths), let row = try Store.open(paths).read({ try $0.get(Engine.Product.self, product) }), item == nil || row.item == item else { throw Refusal.notFound("no such product: \(product)") }
        guard let file = MarkdownProduct.file(row) else { throw Refusal.notReviewable("\(product) is not a file an agent delivered") }
        guard MarkdownProduct.isReviewable(row) else { throw Refusal.notMarkdown("\(file.path) is not Markdown") }
        let asker = RequestAsker(scope: RunScope(project: row.project, run: row.run))
        if let why = WorkFolder(paths: paths, asker: asker, project: row.project).refusal(file.folder) { throw Refusal.notReviewable(why) }
        guard let data = TargetReader.file(file.folder, file.path) else { throw Refusal.notReviewable("\(file.path) is not a file of its folder any more") }
        guard data.count <= MarkdownProduct.maxBytes else { throw Refusal.tooLarge("\(file.path) is over \(MarkdownProduct.maxBytes / 1024) KB") }
        guard let text = String(data: data, encoding: .utf8) else { throw Refusal.notText("\(file.path) is not text") }
        let sha = TargetReader.sha256(data)
        _ = try TargetCopies(paths: paths).keep(data)
        return try Store.open(paths).write { tx in
            let last = try tx.query("SELECT n, sha, title, run FROM reviewRevisions WHERE product = ? ORDER BY n DESC LIMIT 1", [.text(product)]).first
            if let last, last["sha"]?.text == sha, last["title"]?.text == row.title, last["run"]?.text == row.run {
                return Document(key: MarkdownProduct.key(product), title: row.title, revision: last["n"]?.int ?? 1, sha: sha, isNew: false, text: text)
            }
            if try !tx.query("SELECT 1 FROM reviews WHERE product = ? AND locked IS NOT NULL", [.text(product)]).isEmpty { throw Refusal.conflict("the review of \(product) is locked, and its file changed") }
            let n = (last?["n"]?.int ?? 0) + 1
            try tx.query("INSERT INTO reviews (product, item, createdAt) VALUES (?, ?, ?) ON CONFLICT (product) DO NOTHING", [.text(product), .text(row.item), .text(EngineRowCodec.stamp(now))])
            try tx.query("INSERT INTO reviewRevisions (product, n, sha, title, run, at) VALUES (?, ?, ?, ?, ?, ?)",
                         [.text(product), .int(Int64(n)), .text(sha), .text(row.title), row.run.map(SQLValue.text) ?? .null, .text(EngineRowCodec.stamp(now))])
            try carry(product, to: n, text, tx)
            return Document(key: MarkdownProduct.key(product), title: row.title, revision: n, sha: sha, isNew: true, text: text)
        }
    }

    /// Each open comment whose passage is still there sits on the new revision; the others stay
    /// where they were made.
    private func carry(_ product: String, to n: Int, _ text: String, _ tx: StoreTransaction) throws {
        for note in try tx.query("SELECT id, quote FROM reviewNotes WHERE product = ? AND resolvedAt IS NULL", [.text(product)]) {
            guard let quote = note["quote"]?.text, text.contains(quote), let id = note["id"] else { continue }
            try tx.query("UPDATE reviewNotes SET revision = ? WHERE id = ?", [.int(Int64(n)), id])
        }
    }

    /// A revision as it was, whatever the file is now.
    public func text(_ product: String, revision n: Int) throws -> String? {
        guard Store.exists(paths), let sha = try Store.open(paths).read({ try $0.query("SELECT sha FROM reviewRevisions WHERE product = ? AND n = ?", [.text(product), .int(Int64(n))]) }).first?["sha"]?.text else { return nil }
        return TargetCopies(paths: paths).read(sha).flatMap { String(data: $0, encoding: .utf8) }
    }

    public func lock(_ product: String, by device: String?, now: Date) throws {
        guard try Store.open(paths).read({ try !$0.query("SELECT 1 FROM reviews WHERE product = ?", [.text(product)]).isEmpty }) else { throw Refusal.notFound("no review of \(product)") }
        try Store.open(paths).write { _ = try $0.query("UPDATE reviews SET locked = ? WHERE product = ?", [device.map(SQLValue.text) ?? .null, .text(product)]) }
    }

    public struct Note: Equatable, Sendable {
        public var id: String
        public var quote: String
        public var revision: Int
    }

    /// The person's word on a passage: a word of theirs on the item, with the passage quoted, so
    /// that its agent reads it as any.
    public func comment(_ product: String, quote: String, text: String, device: String, now: Date) throws -> Note {
        let document = try ensure(product, now: now)
        guard !quote.trimmed.isEmpty, document.text.contains(quote) else { throw Refusal.notReviewable("that passage is not in revision \(document.revision)") }
        guard let words = text.trimmed.nilIfEmpty else { throw Refusal.notReviewable("say something of it") }
        let store = try Store.open(paths)
        let note = Note(id: "m-" + UUID().uuidString.lowercased(), quote: quote, revision: document.revision)
        try store.write { tx in
            guard let item = try tx.get(Engine.Product.self, product)?.item else { throw Refusal.notFound("no such product: \(product)") }
            try tx.query("INSERT INTO reviewNotes (id, product, revision, quote, at) VALUES (?, ?, ?, ?, ?)", [.text(note.id), .text(product), .int(Int64(note.revision)), .text(quote), .text(EngineRowCodec.stamp(now))])
            let said = "On «\(document.title)», revision \(note.revision):\n" + quote.components(separatedBy: "\n").map { "> \($0)" }.joined(separator: "\n") + "\n\(words)"
            try tx.post(RegistroEvent(at: now, .said(item: item, message: ItemMessage(id: note.id, by: "you", text: String(said.prefix(ItemMessage.maxText)), at: now, device: device), back: nil)))
        }
        _ = try? store.flush([.registro])
        return note
    }

    public func notes(_ product: String) throws -> [Note] {
        try Store.open(paths).read { try $0.query("SELECT id, quote, revision FROM reviewNotes WHERE product = ? ORDER BY at, id", [.text(product)]) }
            .map { Note(id: $0["id"]?.text ?? "", quote: $0["quote"]?.text ?? "", revision: $0["revision"]?.int ?? 0) }
    }
}

/// `lampd item review`: the person's reading of a delivered text, until a screen is there.
extension ProductCommand {
    static func review(_ args: [String], paths: LampDPaths, caller: Caller, now: Date) -> (output: Data, problem: String?) {
        let o = Options(args), review = ProductReview(paths: paths)
        guard let product = o.value("product") else { return (Data(), "item review needs --product") }
        do {
            if let n = o.value("revision") {
                guard let n = Int(n), let text = try review.text(product, revision: n) else { return (Data(), "that revision is not kept") }
                return (Data(text.utf8), nil)
            }
            if let quote = o.value("quote") {
                if case .agent(let why) = caller { return (Data(), "a comment is the person's (\(why)): reply with lampd item say") }
                let note = try review.comment(product, quote: quote, text: o.value("text") ?? "", device: o.value("device") ?? "lampd item", now: now)
                return (Data("\(note.id)\n".utf8), nil)
            }
            let document = try review.ensure(product, item: o.value("item"), now: now)
            let notes = try review.notes(product).map { ["id": $0.id, "quote": $0.quote, "revision": $0.revision] as [String: Any] }
            let object: [String: Any] = ["key": document.key, "title": document.title, "revision": document.revision, "sha256": document.sha, "new": document.isNew, "notes": notes]
            return ((try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data(), nil)
        } catch let refusal as ProductReview.Refusal {
            return (Data(), refusal.why)
        } catch { return (Data(), "\(error)") }
    }
}
