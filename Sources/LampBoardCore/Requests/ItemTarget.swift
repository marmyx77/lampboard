// Follows Paperclip's packages/shared/src/validators/issue.ts at dadbc495,
// `requestConfirmationTargetSchema`. MIT, Copyright (c) 2025 Paperclip AI. Changed: what is
// judged here is a file, a commit, a published page or a thing named by its author, where
// theirs is a document or an attachment of an issue. See Ported/PAPERCLIP.md.
import Foundation

/// What a request is about, at the version the person is shown (A-I09).
public struct ItemTarget: Sendable, Equatable {

    public enum Kind: String, Sendable, CaseIterable { case file, commit, artifact, custom }

    public var kind: Kind
    /// A file's or a commit's folder, absolute on its machine.
    public var folder: String?
    /// A file's path in it.
    public var path: String?
    /// A branch, a tag or a commit.
    public var ref: String?
    /// A published page's address.
    public var url: String?
    /// A thing's own name.
    public var key: String?
    /// The version it was asked of: a file's SHA-256, a commit's id, or the author's own words.
    public var revision: String?
    public var number: Int?
    public var label: String?
    public var href: String?

    public init(kind: Kind, folder: String? = nil, path: String? = nil, ref: String? = nil, url: String? = nil, key: String? = nil, revision: String? = nil,
                number: Int? = nil, label: String? = nil, href: String? = nil) {
        self.kind = kind
        self.folder = folder
        self.path = path
        self.ref = ref
        self.url = url
        self.key = key
        self.revision = revision
        self.number = number
        self.label = label
        self.href = href
    }

    /// Only a file and a commit can be looked at by `lampd`: the rest is as its author says.
    public var isLookedAt: Bool { kind == .file || kind == .commit }

    /// The same thing, whatever its version.
    public func isSameThing(_ other: ItemTarget) -> Bool {
        kind == other.kind && folder == other.folder && path == other.path && ref == other.ref && url == other.url && key == other.key
    }

    public var name: String { label ?? path ?? ref ?? key ?? url ?? "" }

    // MARK: read

    // theirs: packages/shared/src/validators/issue.ts#requestConfirmationTargetSchema at dadbc495
    static func read(_ s: RequestShape) -> ItemTarget? {
        guard let kind = s.choice("type", Kind.self, needed: true) else { return nil }
        var out = ItemTarget(kind: kind, number: s.whole("revisionNumber", 1...1_000_000_000), label: s.text("label", max: 120, min: 1), href: ItemRequest.href(s))
        switch kind {
        case .file:
            out.folder = folder(s)
            out.path = s.text("path", max: 2000, min: 1, needed: true, verbatim: true)
            if let path = out.path, let why = FileRef.problem(path) { s.fail("path", why) }
            out.revision = s.text("sha256", max: 64, min: 1)?.lowercased()
            if let sha = out.revision, !isHex(sha, 64) { s.fail("sha256", "is sixty-four hexadecimal digits") }
        case .commit:
            out.folder = folder(s)
            out.ref = s.text("ref", max: 255, min: 1, needed: true)
            if let ref = out.ref, ref.hasPrefix("-") || ref.contains(where: { $0.isWhitespace || ":~^?*[\\".contains($0) }) || ref.contains("..") { s.fail("ref", "is not a branch, a tag or a commit") }
            out.revision = s.text("sha", max: 64, min: 1)?.lowercased()
            if let sha = out.revision, !isHex(sha, 40), !isHex(sha, 64) { s.fail("sha", "is a whole commit id") }
        case .artifact:
            if let url = s.text("url", max: 2000, min: 1, needed: true) {
                if let link = ItemLink(url) { out.url = link.url } else { s.fail("url", ItemRequest.hrefRule) }
            }
            out.revision = s.text("version", max: 255, min: 1, needed: true)
        case .custom:
            out.key = s.text("key", max: 120, min: 1, needed: true)
            out.revision = s.text("revisionId", max: 255, min: 1)
        }
        return out
    }

    private static func folder(_ s: RequestShape) -> String? {
        let folder = s.text("folder", max: 2000, min: 1, needed: true, verbatim: true)
        if let folder, !folder.hasPrefix("/") { s.fail("folder", "is absolute on its machine") }
        return folder
    }

    public static func isHex(_ text: String, _ count: Int) -> Bool {
        text.utf8.count == count && text.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }

    // MARK: kept

    /// With its version: what a request is bound to, as the store keeps it.
    public var json: Engine.JSON {
        var out: [String: Engine.JSON] = ["type": .string(kind.rawValue)]
        let words: [(String, String?)] = [("folder", folder), ("path", path), ("ref", ref), ("url", url), ("key", key), (revisionName, revision), ("label", label), ("href", href)]
        for (name, value) in words { if let value { out[name] = .string(value) } }
        if let number { out["revisionNumber"] = .number(Double(number)) }
        return .object(out)
    }

    private var revisionName: String {
        switch kind {
        case .file: return "sha256"
        case .commit: return "sha"
        case .artifact: return "version"
        case .custom: return "revisionId"
        }
    }

    public static func read(_ json: Engine.JSON) -> ItemTarget? {
        var problems: [RequestProblem] = []
        guard let shape = RequestShape(json, "", strict: false, into: &problems) else { return nil }
        let out = read(shape)
        return shape.problems.isEmpty ? out : nil
    }
}

/// A target in its place in a request: its own (`target`), or one thing's (`items[a]`).
public struct PlacedTarget: Sendable, Equatable {
    public var place: String
    public var target: ItemTarget
    public init(place: String, target: ItemTarget) { self.place = place; self.target = target }

    /// The request's own.
    public static let whole = "target"
    public static func thing(_ id: String) -> String { "items.\(id)" }
}

extension ItemRequest {
    /// What it is about, in the order it is written.
    public var targets: [PlacedTarget] {
        switch payload {
        case .confirmation(let ask): return ask.target.map { [PlacedTarget(place: PlacedTarget.whole, target: $0)] } ?? []
        case .checkbox(let box): return box.ask.target.map { [PlacedTarget(place: PlacedTarget.whole, target: $0)] } ?? []
        case .verdicts(let list):
            return (list.target.map { [PlacedTarget(place: PlacedTarget.whole, target: $0)] } ?? [])
                + list.things.compactMap { thing in thing.target.map { PlacedTarget(place: PlacedTarget.thing(thing.id), target: $0) } }
        case .questions, .tasks, .decision: return []
        }
    }
}
