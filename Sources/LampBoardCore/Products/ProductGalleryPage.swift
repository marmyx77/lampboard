// Ported from Paperclip (github.com/paperclipai/paperclip) at dadbc495:
// packages/shared/src/validators/artifact.ts (`companyArtifactsQuerySchema`), the cursor and the
// starred view of server/src/services/company-artifacts.ts, and the arrival rule of
// ui/src/hooks/useTaskArtifactArrival.ts. MIT, Copyright (c) 2025 Paperclip AI. Changed: «Made»
// pages groups of an item's products, starred by the viewer on their own device; an arrival is a
// product new on an item already looked at. See Ported/PAPERCLIP.md.
import Foundation

/// «Made», a page at a time (A-W11): what to show, and where the next page starts.
public struct GalleryQuery: Sendable, Equatable {
    public static let defaultLimit = 30
    public static let maxLimit = 100
    public static let maxSearch = 160

    public var project: String?
    public var kind: String?
    public var agent: String?
    public var search: String
    /// Only what the viewer starred.
    public var starred: Bool
    public var limit: Int
    public var cursor: GalleryCursor?

    // theirs: packages/shared/src/validators/artifact.ts#companyArtifactsQuerySchema at dadbc495
    /// The query as the page asks it, or why it is not one.
    public static func read(project: String? = nil, kind: String? = nil, agent: String? = nil, search: String? = nil, starred: Bool = false,
                            limit: Int? = nil, cursor: String? = nil) -> Result<GalleryQuery, GalleryCursor.Invalid> {
        let words = (search ?? "").trimmed
        guard words.count <= maxSearch else { return .failure(.init(why: "a search is at most \(maxSearch) characters")) }
        let limit = limit ?? defaultLimit
        guard (1...maxLimit).contains(limit) else { return .failure(.init(why: "a page is of 1 to \(maxLimit)")) }
        var read: GalleryCursor?
        if let cursor {
            guard let decoded = GalleryCursor(cursor) else { return .failure(.init(why: "that is no cursor of this list")) }
            read = decoded
        }
        return .success(GalleryQuery(project: project, kind: kind == "all" ? nil : kind, agent: agent, search: words, starred: starred, limit: limit, cursor: read))
    }
}

/// Where a page ends: the last group's moment and id, as Paperclip's cursor is.
public struct GalleryCursor: Codable, Sendable, Equatable {
    public var id: String
    public var at: Date

    public struct Invalid: Error, Equatable, Sendable { public let why: String }

    public init(id: String, at: Date) { self.id = id; self.at = at }

    // theirs: server/src/services/company-artifacts.ts#decodeCursor at dadbc495
    public init?(_ text: String) {
        var base = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while base.count % 4 != 0 { base += "=" }
        guard let data = Data(base64Encoded: base), let read = try? JSONDecoder().decode(Wire.self, from: data), !read.id.isEmpty else { return nil }
        self.init(id: read.id, at: Date(timeIntervalSince1970: read.ms / 1000))
    }

    // theirs: server/src/services/company-artifacts.ts#encodeCursor at dadbc495
    public var text: String {
        let data = (try? JSONEncoder().encode(Wire(id: id, ms: (at.timeIntervalSince1970 * 1000).rounded()))) ?? Data()
        return data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private struct Wire: Codable { var id: String; var ms: Double }

    // theirs: server/src/services/company-artifacts.ts#isAfterCursor at dadbc495
    func isBefore(_ at: Date, _ id: String) -> Bool { at < self.at || (at == self.at && id < self.id) }
}

extension ProductGallery {

    /// One page of «Made» and the cursor of the next; nil when there is no more.
    /// - Parameter starred: the groups the viewer starred, with when: the starred view is ordered by it.
    public static func page(_ rows: [RegistroInboxJSON.RowPayload], _ query: GalleryQuery, starred: [String: Date] = [:]) -> (groups: [Group], next: String?) {
        let all = ProductGallery(rows, project: query.project, kind: query.kind, search: query.search, agent: query.agent).groups
        // theirs: server/src/__tests__/company-artifacts-service.test.ts › returns only the caller's starred documents, including plan and human-authored documents, with cursor order
        let sorted: [(group: Group, at: Date)] = query.starred
            ? all.compactMap { group in starred[group.id].map { (Self.starredCards(group), $0) } }.sorted { $0.at != $1.at ? $0.at > $1.at : $0.group.id > $1.group.id }
            : all.map { ($0, $0.latest) }
        let after = sorted.filter { query.cursor?.isBefore($0.at, $0.group.id) ?? true }
        let page = Array(after.prefix(query.limit))
        let next = after.count > page.count ? page.last.map { GalleryCursor(id: $0.group.id, at: $0.at).text } : nil
        return (page.map(\.group), next)
    }

    /// Of «Made»'s rows (`<machine>/<item>`), those of a project its machine still has: a project taken
    /// away with Remove leaves its closed items in the History, and «Made» no longer shows what they made
    /// (decided 5 December 2026). A machine not heard from takes nothing away.
    public static func kept(_ rows: [RegistroInboxJSON.RowPayload], projects: [String: Set<String>]) -> [RegistroInboxJSON.RowPayload] {
        rows.filter { row in
            guard let slash = row.id.firstIndex(of: "/"), let has = projects[String(row.id[..<slash])] else { return true }
            return has.contains(row.project)
        }
    }

    /// Each machine's projects, by the names its `lampd` gives them: its teams', and the folders kept of it.
    public static func projects(teams: [String: TeamsWire], kept: [AttachedProject]) -> [String: Set<String>] {
        var out = teams.mapValues { Set($0.teams.map(\.project)) }
        for project in kept {
            guard let host = project.host, out[host] != nil else { continue }
            out[host]?.insert((project.path as NSString).lastPathComponent)
        }
        return out
    }

    /// In the starred view, a group starred card by card shows those cards; one starred whole, all (m3).
    static func starredCards(_ group: Group) -> Group {
        let own = group.products.filter { $0.starredAt != nil }
        guard group.starredAt == nil, !own.isEmpty else { return group }
        var out = group
        out.products = own
        return out
    }
}

/// «Made»'s cards in rows (m3): as many a row as fit at 200 points or more, 8 apart, never none.
public enum MadeGrid {
    public static let least: Double = 200
    public static let gap: Double = 8

    public static func columns(width: Double) -> Int { max(1, Int(((width + gap) / (least + gap)).rounded(.down))) }

    /// The cards' places, row by row.
    public static func rows(_ count: Int, columns: Int) -> [[Int]] {
        stride(from: 0, to: count, by: max(1, columns)).map { Array($0..<min(count, $0 + max(1, columns))) }
    }
}

/// Whether something new arrived on the item looked at (A-W13): its products' card opens by
/// itself for it, and for nothing else.
public struct ProductArrival: Sendable {
    private var item: String?
    private var seen: Set<String> = []

    public init() {}

    // theirs: ui/src/hooks/useTaskArtifactArrival.ts#useTaskArtifactArrival at dadbc495
    /// - Returns: true when a product not seen before on this item is there: as the item's list
    ///   first loads, or later. A removal, a revision, a draft or the same list again is none, and
    ///   what was seen stays seen across them.
    public mutating func look(item: String?, products: [ItemReview.Product]?) -> Bool {
        if self.item != item { self.item = item; seen = [] }
        guard item != nil, let products else { return false }
        var arrived = false
        for product in ProductGallery.once(products) where !ProductGallery.hidden.contains(product.status) {
            // A file and the product made of it are one arrival, whichever comes first.
            let keys = ["product:\(product.id)"] + (product.file.map { ["file:\($0)"] } ?? [])
            if !keys.contains(where: seen.contains) { arrived = true }
            seen.formUnion(keys)
        }
        return arrived
    }
}
