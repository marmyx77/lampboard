// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/shared/src/markdown-work-products.ts at dadbc495. MIT, Copyright (c) 2025 Paperclip
// AI. Changed: the type of a file of this machine is its name's, unless its maker says one. See
// Ported/PAPERCLIP.md.
import Foundation

/// Which products are a text the person may read and comment by the passage (A-W10).
public enum MarkdownProduct {

    public static let types: Set<String> = ["text/markdown", "text/x-markdown", "application/markdown", "application/x-markdown"]
    static let generic: Set<String> = ["text/plain", "application/octet-stream", "binary/octet-stream", "application/x-binary"]
    static let endings = [".md", ".markdown"]
    public static let maxBytes = 512 * 1024
    public static let keyPrefix = "artifact-review-"

    // theirs: packages/shared/src/markdown-work-products.ts#isMarkdownAttachmentContent at dadbc495
    /// By its type; by its name only where its type says nothing.
    public static func isMarkdown(type: String?, name: String?) -> Bool {
        let type = (type ?? "").lowercased().split(separator: ";", omittingEmptySubsequences: false).first.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        if types.contains(type) { return true }
        guard endings.contains(where: { (name ?? "").lowercased().hasSuffix($0) }) else { return false }
        return generic.contains(type)
    }

    /// A file an agent delivered, on this machine.
    public struct File: Sendable, Equatable {
        public var folder: String
        public var path: String
        public var type: String?
        public init(folder: String, path: String, type: String?) {
            self.folder = folder
            self.path = path
            self.type = type
        }
    }

    // theirs: packages/shared/src/markdown-work-products.ts#getAttachmentArtifactWorkProductMetadata at dadbc495
    /// The file behind a product, or nil when it is no file of ours as it should be written.
    public static func file(_ row: Engine.Product) -> File? {
        guard row.type == .artifact || row.type == .document, row.provider == "agent", case .object(let fields)? = row.metadata, case .object(let ref)? = fields["resourceRef"],
              case .string(let folder)? = ref["folder"], folder.hasPrefix("/"), case .string(let path)? = ref["relativePath"], FileRef.problem(path) == nil else { return nil }
        var type: String?
        if case .string(let said)? = fields["contentType"] { type = said }
        return File(folder: folder, path: path, type: type)
    }

    /// Where a product's file is on its machine, whoever saw it: the agent that delivered it, git, or the folder.
    /// The same file seen three ways is one file (real use, 5 December 2026, item 86).
    public static func place(_ row: Engine.Product) -> (folder: String, path: String)? {
        if let file = file(row) { return (file.folder, file.path) }
        guard case .object(let fields)? = row.metadata, case .object(let ref)? = fields["resourceRef"], case .string(let folder)? = ref["folder"],
              folder.hasPrefix("/"), case .string(let path)? = ref["relativePath"], FileRef.problem(path) == nil else { return nil }
        return (folder, path)
    }

    // theirs: packages/shared/src/markdown-work-products.ts#isMarkdownArtifactWorkProduct at dadbc495
    public static func isReviewable(_ row: Engine.Product) -> Bool { file(row).map { isMarkdown(type: $0.type ?? "text/plain", name: $0.path) } ?? false }

    public static func key(_ product: String) -> String { keyPrefix + product }
    public static func isKey(_ key: String) -> Bool { key.hasPrefix(keyPrefix) && key.count > keyPrefix.count }
    public static func product(_ key: String) -> String? { isKey(key) ? String(key.dropFirst(keyPrefix.count)) : nil }
}
