// Follows Paperclip's packages/shared/src/validators/work-product.ts and
// workspace-file-resource.ts at dadbc495. MIT, Copyright (c) 2025 Paperclip AI. See
// Ported/PAPERCLIP.md.
import Foundation

/// A file in a folder of work, as a product points at it (A-W06): where it is on the
/// machine that has it, never a path out of its folder.
public struct FileRef: Sendable, Equatable {
    public static let kind = "workspace_file"

    public enum Workspace: String, Sendable, CaseIterable {
        case execution = "execution_workspace"
        case project = "project_workspace"
    }

    public var workspace: Workspace
    /// The folder the path is relative to, absolute on its machine.
    public var folder: String
    public var path: String
    public var line: Int?
    public var column: Int?

    public init(workspace: Workspace, folder: String, path: String, line: Int? = nil, column: Int? = nil) {
        self.workspace = workspace
        self.folder = folder
        self.path = path
        self.line = line
        self.column = column
    }

    /// `src/App.swift:42:10`.
    public var display: String { path + (line.map { ":\($0)" } ?? "") + (line != nil ? column.map { ":\($0)" } ?? "" : "") }

    public var json: Engine.JSON {
        var out: [String: Engine.JSON] = ["kind": .string(Self.kind), "workspaceKind": .string(workspace.rawValue), "folder": .string(folder),
                                          "relativePath": .string(path), "displayPath": .string(display)]
        if let line { out["line"] = .number(Double(line)) }
        if let column { out["column"] = .number(Double(column)) }
        return .object(out)
    }

    /// Why a path is not one inside its folder, or nil.
    public static func problem(_ path: String) -> String? {
        if path.isEmpty { return "a path is needed" }
        if path.hasPrefix("/") || path.hasPrefix("~") { return "is relative to its folder" }
        if path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) { return "holds a character no path has" }
        if path.split(separator: "/", omittingEmptySubsequences: false).contains("..") { return "goes out of its folder" }
        return nil
    }

    static func read(_ shape: RequestShape) -> FileRef? {
        if shape.text("kind", max: 40, needed: true) != kind, shape.has("kind") { shape.fail("kind", "is \(kind)") }
        let workspace = shape.choice("workspaceKind", Workspace.self, needed: true)
        let folder = shape.text("folder", max: 2000, min: 1, needed: true, verbatim: true)
        if let folder, !folder.hasPrefix("/") { shape.fail("folder", "is absolute on its machine") }
        let path = shape.text("relativePath", max: 2000, min: 1, needed: true, verbatim: true)
        if let path, let why = problem(path) { shape.fail("relativePath", why) }
        let line = shape.whole("line", 1...10_000_000), column = shape.whole("column", 1...1_000_000)
        _ = shape.text("displayPath", max: 2100, verbatim: true)
        guard let workspace, let folder, let path else { return nil }
        return FileRef(workspace: workspace, folder: folder, path: path, line: line, column: column)
    }
}

/// A product as an agent writes it: one of seven types, on an item.
public struct ProductDraft: Sendable, Equatable {
    public var type: Engine.ProductType
    public var provider: String
    public var externalId: String?
    public var title: String
    public var url: String?
    public var summary: String?
    public var state: ProductState
    public var health: String
    public var isPrimary: Bool
    public var file: FileRef?
    public var metadata: Engine.JSON?

    public static let healths = ["unknown", "healthy", "unhealthy"]
    /// What a product may be born as; the others are reached by a move.
    public static let births: [ProductState] = [.draft, .active, .readyForReview]

    // theirs: packages/shared/src/validators/work-product.ts#createIssueWorkProductSchema at dadbc495
    /// Read and checked: every problem.
    public static func read(_ json: Engine.JSON, strict: Bool = true) -> (draft: ProductDraft?, problems: [RequestProblem]) {
        var problems: [RequestProblem] = []
        guard let shape = RequestShape(json, "", strict: strict, into: &problems) else { return (nil, problems) }
        let type = shape.choice("type", Engine.ProductType.self, needed: true)
        let provider = shape.text("provider", max: 80, min: 1, needed: true)
        let external = shape.text("externalId", max: 500, min: 1)
        let title = shape.text("title", max: 240, min: 1, needed: true)
        let url = url(shape)
        let summary = shape.text("summary", max: 4000)
        let state = shape.choice("status", ProductState.self) ?? .active
        if !births.contains(state) { shape.fail("status", "a product is born draft, active or ready_for_review") }
        let health = shape.text("healthStatus", max: 20) ?? "unknown"
        if !healths.contains(health) { shape.fail("healthStatus", "is one of \(healths.joined(separator: ", "))") }
        let primary = shape.flag("isPrimary") ?? false
        var metadata = shape.raw("metadata")
        let file = metadata.flatMap { _ in reference(shape) }
        shape.finish()
        problems += shape.problems
        guard problems.isEmpty, let type, let provider, let title else { return (nil, problems) }
        // The reference as it was read: its shown path is this one's to write.
        if let file, case .object(var fields)? = metadata {
            fields["resourceRef"] = file.json
            metadata = .object(fields)
        }
        return (ProductDraft(type: type, provider: provider, externalId: external, title: title, url: url, summary: summary?.nilIfEmpty,
                             state: state, health: health, isPrimary: primary, file: file, metadata: metadata), [])
    }

    static func url(_ shape: RequestShape) -> String? {
        guard let text = shape.text("url", max: 2000, min: 1) else { return nil }
        guard let link = ItemLink(text) else { shape.fail("url", "is an http(s) address") ; return nil }
        return link.url
    }

    /// `metadata.resourceRef`, checked; the rest of the metadata is the writer's own.
    private static func reference(_ shape: RequestShape) -> FileRef? {
        shape.object("metadata") { metadata in
            metadata.passOver()
            return metadata.object("resourceRef", FileRef.read)
        }
    }
}

/// What an update says: a field it names, a field it empties, and what it leaves as it was.
public struct ProductPatch: Sendable, Equatable {
    public enum Change<Value: Sendable & Equatable>: Sendable, Equatable {
        /// Not said: as it was.
        case keep
        /// Said to be nothing.
        case clear
        case set(Value)

        public func over(_ value: Value?) -> Value? {
            switch self {
            case .keep: return value
            case .clear: return nil
            case .set(let new): return new
            }
        }
    }

    public var title: String?
    public var url: Change<String> = .keep
    public var summary: Change<String> = .keep
    public var health: String?
    public var isPrimary: Bool?

    public init(title: String? = nil, url: Change<String> = .keep, summary: Change<String> = .keep, health: String? = nil, isPrimary: Bool? = nil) {
        self.title = title
        self.url = url
        self.summary = summary
        self.health = health
        self.isPrimary = isPrimary
    }

    public static func read(_ json: Engine.JSON) -> (patch: ProductPatch?, problems: [RequestProblem]) {
        var problems: [RequestProblem] = []
        guard case .object(let fields) = json, let shape = RequestShape(json, "", strict: true, into: &problems) else {
            return (nil, [RequestProblem("", "an object is needed")])
        }
        var out = ProductPatch(title: shape.text("title", max: 240, min: 1), health: shape.text("healthStatus", max: 20), isPrimary: shape.flag("isPrimary"))
        if let health = out.health, !ProductDraft.healths.contains(health) { shape.fail("healthStatus", "is one of \(ProductDraft.healths.joined(separator: ", "))") }
        let url = ProductDraft.url(shape), summary = shape.text("summary", max: 4000)
        out.url = fields["url"] == nil ? .keep : url.map(Change.set) ?? .clear
        out.summary = fields["summary"] == nil ? .keep : summary.map(Change.set) ?? .clear
        shape.finish()
        problems += shape.problems
        return problems.isEmpty ? (out, []) : (nil, problems)
    }
}

/// The products a run leaves, read off its answer: the files it wrote in its folder, and
/// the pull requests its words name.
public enum RunProducts {

    public static func drafts(files: [String], folder: String, text: String) -> [ProductDraft] {
        let root = folder.hasSuffix("/") ? folder : folder + "/"
        let written = files.compactMap { file -> ProductDraft? in
            let path = file.hasPrefix(root) ? String(file.dropFirst(root.count)) : file
            // Written out of its folder: not a file of this work.
            guard FileRef.problem(path) == nil else { return nil }
            let ref = FileRef(workspace: .execution, folder: folder, path: path)
            return ProductDraft(type: .artifact, provider: "workspace", externalId: path, title: String(path.suffix(240)), url: nil, summary: nil,
                                state: .active, health: "unknown", isPrimary: false, file: ref, metadata: .object(["resourceRef": ref.json]))
        }
        return unique(written + pulls(text))
    }

    /// What a run left in its folder (E-K8), as its item's products: each commit, with how much it
    /// changed, and each file it left changed and not committed, as a draft.
    public static func left(commits: [(id: String, title: String, diff: DiffTotals?)], changed: [String], folder: String) -> [ProductDraft] {
        let made = commits.map { commit in
            ProductDraft(type: .commit, provider: "git", externalId: commit.id, title: String((commit.title.isEmpty ? commit.id : commit.title).prefix(240)), url: nil, summary: nil,
                         state: .active, health: "unknown", isPrimary: false, file: nil, metadata: commit.diff?.enriched(nil))
        }
        let files = changed.compactMap { path -> ProductDraft? in
            guard FileRef.problem(path) == nil else { return nil }
            let ref = FileRef(workspace: .execution, folder: folder, path: path)
            return ProductDraft(type: .artifact, provider: "git", externalId: "file:" + path, title: String(path.suffix(240)), url: nil, summary: nil,
                                state: .draft, health: "unknown", isPrimary: false, file: ref, metadata: .object(["resourceRef": ref.json]))
        }
        return made + files
    }

    private static func pulls(_ text: String) -> [ProductDraft] {
        guard let pattern = try? NSRegularExpression(pattern: #"https://github\.com/([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)/pull/(\d{1,9})"#) else { return [] }
        return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let url = Range(match.range, in: text), let repo = Range(match.range(at: 1), in: text), let number = Range(match.range(at: 2), in: text) else { return nil }
            return ProductDraft(type: .pullRequest, provider: "github", externalId: "\(text[repo])#\(text[number])", title: "Pull request \(text[number])",
                                url: String(text[url]), summary: nil, state: .active, health: "unknown", isPrimary: false, file: nil, metadata: nil)
        }
    }

    private static func unique(_ drafts: [ProductDraft]) -> [ProductDraft] {
        drafts.reduce(into: []) { out, draft in
            if !out.contains(where: { $0.provider == draft.provider && $0.externalId == draft.externalId }) { out.append(draft) }
        }
    }
}
