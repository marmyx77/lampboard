// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/services/teams-catalog.ts, the listing and detail, `readCatalogTeamProvenance` and
// `listInstalledCatalogTeams`, at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: one lookup for teams and skills; where a team came from is kept by `lampd`, not in
// the agent's own file. See Ported/PAPERCLIP.md.
import Foundation

public protocol CatalogListed {
    var place: CatalogPlace { get }
    var name: String { get }
    var description: String { get }
    var tags: [String] { get }
}

extension CatalogTeam: CatalogListed {}
extension CatalogSkill: CatalogListed {}

public enum CatalogLookup {

    public enum Found<T> {
        case one(T)
        case none
        /// More than one has that slug: its keys, for who asked to choose.
        case ambiguous([String])
    }

    /// By id, by key, or by slug when one only has it.
    public static func look<T: CatalogListed>(_ ref: String, _ all: [T]) -> Found<T> {
        if let exact = all.first(where: { $0.place.id == ref || $0.place.key == ref }) { return .one(exact) }
        let named = all.filter { $0.place.slug == ref }
        if named.count > 1 { return .ambiguous(named.map(\.place.key).sorted()) }
        return named.first.map(Found.one) ?? .none
    }

    public static func find<T: CatalogListed>(_ ref: String, _ all: [T]) -> T? {
        if case .one(let found) = look(ref, all) { return found }
        return nil
    }

    /// Every word said, somewhere in what is shown.
    public static func search<T: CatalogListed>(_ all: [T], _ text: String? = nil, kind: CatalogKind? = nil, category: String? = nil,
                                                tag: String? = nil) -> [T] {
        let words = (text ?? "").lowercased().split(whereSeparator: { $0.isWhitespace })
        return all.filter { one in
            guard kind == nil || one.place.kind == kind, category == nil || one.place.category == category,
                  tag.map({ one.tags.contains($0) }) ?? true else { return false }
            let hay = ([one.name, one.description, one.place.slug, one.place.category] + one.tags).joined(separator: "\n").lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }
}

/// Where an installed team came from: its place in the catalog, and what it was then.
public struct CatalogOrigin: Codable, Sendable, Equatable {
    public var id: String
    public var key: String?
    public var hash: String?

    public init(id: String, key: String? = nil, hash: String? = nil) {
        self.id = id
        self.key = key
        self.hash = hash
    }

    /// `origin:` of a sidecar, for a team that travels with its own; nil without an id.
    public init?(_ value: Frontmatter.Value?) {
        guard let table = value?.map, let id = table["id"]?.text else { return nil }
        self.init(id: id, key: table["key"]?.text, hash: table["hash"]?.text)
    }
}

/// An installed team against the catalog as it is now.
public struct InstalledTeam: Codable, Sendable, Equatable {
    public var id: String
    public var key: String?
    /// Still in the catalog.
    public var present: Bool
    public var currentHash: String?
    public var installedHashes: [String]
    public var roles: Int
    public var outOfDate: Bool

    public init(id: String, key: String?, present: Bool, currentHash: String?, installedHashes: [String], roles: Int, outOfDate: Bool) {
        self.id = id
        self.key = key
        self.present = present
        self.currentHash = currentHash
        self.installedHashes = installedHashes
        self.roles = roles
        self.outOfDate = outOfDate
    }

    /// - Parameter origins: one for each role installed.
    public static func list(_ origins: [CatalogOrigin?], catalog: [CatalogTeam]) -> [InstalledTeam] {
        Dictionary(grouping: origins.compactMap { $0 }, by: \.id).map { id, all in
            let current = catalog.first { $0.id == id }
            let hashes = Array(Set(all.compactMap(\.hash))).sorted()
            return InstalledTeam(id: id, key: all.compactMap(\.key).first ?? current?.key, present: current != nil,
                                 currentHash: current?.contentHash, installedHashes: hashes, roles: all.count,
                                 outOfDate: current != nil && hashes.contains { $0 != current?.contentHash })
        }.sorted { $0.id < $1.id }
    }
}
