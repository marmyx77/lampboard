import Foundation
import LampBoardCore

/// What the work made, on the items of the Registro (A-W01): written by the agent's verb
/// and by the end of a run. Follows Paperclip's `server/src/services/work-products.ts`
/// (MIT, Ported/PAPERCLIP.md).
public struct ProductDesk {
    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    public enum Wrote: Equatable {
        case written(Engine.Product)
        /// The same provider and external id on the item: the one there is, brought up to date.
        case again(Engine.Product)
        case refused(String)
    }

    // MARK: written

    public func add(_ draft: ProductDraft, item: String, run: String? = nil, id: String? = nil, now: Date) throws -> Wrote {
        guard let entry = RegistroStore(paths: paths).state()[item] else { return .refused("no such item: \(item)") }
        let store = try Store.open(paths)
        return try store.write { tx in
            // A run the store does not know is written as nobody's.
            let run = try run.flatMap { try tx.get(Engine.Run.self, $0) == nil ? nil : $0 }
            return try Self.add(draft, item: item, project: entry.item.owner.project, run: run, id: id, tx, now: now)
        }
    }

    // theirs: server/src/services/run-liveness.ts#RunLivenessEvidenceInput.workProductsCreated at dadbc495
    /// When each product a run made was last written, oldest first: what it left to be looked at.
    static func made(by run: String, _ tx: StoreTransaction) throws -> [Date] {
        try tx.query("SELECT updatedAt FROM products WHERE run = ? ORDER BY updatedAt", [.text(run)]).compactMap { $0["updatedAt"]?.text.flatMap(EngineRowCodec.date) }
    }

    private static func add(_ draft: ProductDraft, item: String, project: String, run: String?, id: String?, _ tx: StoreTransaction, now: Date) throws -> Wrote {
        if let external = draft.externalId,
           let known = try tx.all(Engine.Product.self, where: "item = ? AND provider = ? AND externalId = ?", [.text(item), .text(draft.provider), .text(external)]).first {
            guard known.type == draft.type else {
                return .refused("\(draft.provider) \(external) is there already, as a \(known.type.rawValue)")
            }
            let patch = ProductPatch(title: draft.title, url: draft.url.map(ProductPatch.Change.set) ?? .keep, summary: draft.summary.map(ProductPatch.Change.set) ?? .keep,
                                     health: draft.health == "unknown" ? nil : draft.health, isPrimary: draft.isPrimary ? true : nil)
            return try change(known, patch, tx, now: now).map(Wrote.again) ?? .refused("\(known.id) was changed a moment ago from elsewhere")
        }
        if draft.isPrimary { try demote(item: item, type: draft.type, except: nil, tx) }
        var row = Engine.Product(id: id ?? "p-" + UUID().uuidString.lowercased(), item: item, project: project, type: draft.type,
                                 provider: draft.provider, externalId: draft.externalId, title: draft.title, url: draft.url, state: draft.state,
                                 run: run, at: now)
        row.summary = draft.summary
        row.health = draft.health
        row.isPrimary = draft.isPrimary
        row.metadata = draft.metadata
        try tx.insert(row)
        return .written(row)
    }

    /// The fields a patch names, over the row as it is now; the others as they were.
    public func update(_ id: String, _ patch: ProductPatch, now: Date) throws -> Wrote {
        let store = try Store.open(paths)
        return try store.write { tx in
            guard let row = try tx.get(Engine.Product.self, id) else { return .refused("no such product: \(id)") }
            return try Self.change(row, patch, tx, now: now).map(Wrote.written) ?? .refused("\(id) was changed a moment ago from elsewhere")
        }
    }

    private static func change(_ row: Engine.Product, _ patch: ProductPatch, _ tx: StoreTransaction, now: Date) throws -> Engine.Product? {
        if patch.isPrimary == true { try demote(item: row.item, type: row.type, except: row.id, tx) }
        var set: [String: SQLValue] = [:]
        if let title = patch.title { set["title"] = .text(title) }
        if patch.url != .keep { set["url"] = patch.url.over(nil).map(SQLValue.text) ?? .null }
        if patch.summary != .keep { set["summary"] = patch.summary.over(nil).map(SQLValue.text) ?? .null }
        if let health = patch.health { set["health"] = .text(health) }
        if let primary = patch.isPrimary { set["isPrimary"] = .int(primary ? 1 : 0) }
        guard try tx.claim(Engine.Product.self, row.id, column: "version", seen: .int(Int64(row.version)), set: set, by: "item product") else { return nil }
        return try tx.get(Engine.Product.self, row.id)
    }

    /// One primary a type on an item: the last in the same write.
    private static func demote(item: String, type: Engine.ProductType, except id: String?, _ tx: StoreTransaction) throws {
        for row in try tx.all(Engine.Product.self, where: "item = ? AND type = ? AND isPrimary = 1", [.text(item), .text(type.rawValue)]) where row.id != id {
            _ = try tx.claim(Engine.Product.self, row.id, column: "version", seen: .int(Int64(row.version)), set: ["isPrimary": .int(0)], by: "item product")
        }
    }

    /// Its state moved, by the table of docs/11.
    public func move(_ id: String, _ event: ProductState.Event, by: String) throws -> Wrote {
        let store = try Store.open(paths)
        return try store.write { tx in
            guard let row = try tx.get(Engine.Product.self, id) else { return .refused("no such product: \(id)") }
            switch try tx.move(Engine.Product.self, id, seen: row.state, version: row.version, event: event, by: by) {
            case .moved(let row): return .written(row)
            case .same(let row): return .again(row)
            case .refused(_, let why): return .refused(why)
            case .lost: return .refused("\(id) was changed a moment ago from elsewhere")
            }
        }
    }

    // theirs: server/src/services/work-products.ts#remove at dadbc495
    /// Taken off its item; what was said of it on the item stays. One the person has read for a
    /// review keeps its review: it is archived, not removed.
    public func remove(_ id: String) throws -> Wrote {
        guard Store.exists(paths) else { return .refused("no such product: \(id)") }
        return try Store.open(paths).write { tx in
            guard let row = try tx.get(Engine.Product.self, id) else { return .refused("no such product: \(id)") }
            if try !tx.query("SELECT 1 FROM reviews WHERE product = ? LIMIT 1", [.text(id)]).isEmpty {
                return .refused("\(id) has a review of the person's: move it to archived instead")
            }
            try tx.query("DELETE FROM products WHERE id = ?", [.text(id)])
            return .written(row)
        }
    }

    // MARK: read

    /// An item's products, the primary first, then the latest.
    public func list(item: String) throws -> [Engine.Product] {
        guard Store.exists(paths) else { return [] }
        return try Store.open(paths).read { try $0.all(Engine.Product.self, where: "item = ?", [.text(item)], order: "isPrimary DESC, updatedAt DESC, id") }
    }

    public func item(of product: String) throws -> String? {
        guard Store.exists(paths) else { return nil }
        return try Store.open(paths).read { try $0.get(Engine.Product.self, product)?.item }
    }

    // MARK: the end of a run

    /// What a run made, on the item it carried out, else on the items it wrote. A run with
    /// neither leaves none: a product is of an item.
    /// - Returns: how many it wrote.
    @discardableResult
    public func adopt(execution: String, run n: Int, result: TaskResult, folder: String, now: Date) throws -> Int {
        let drafts = RunProducts.drafts(files: result.products, folder: folder, text: result.text)
        guard !drafts.isEmpty, Store.exists(paths) else { return 0 }
        let state = RegistroStore(paths: paths).state()
        let store = try Store.open(paths)
        return try store.write { tx in
            let run = "\(execution)#\(n)"
            let row = try tx.get(Engine.Run.self, run)
            let carried = try tx.get(Engine.Execution.self, execution)?.item
            let items = (carried.map { [$0] } ?? row?.items ?? []).filter { state[$0] != nil }
            var wrote = 0
            for item in items {
                for draft in drafts {
                    if case .refused = try Self.add(draft, item: item, project: state[item]?.item.owner.project ?? "", run: row == nil ? nil : run, id: nil, tx, now: now) { continue }
                    wrote += 1
                }
            }
            return wrote
        }
    }
}
