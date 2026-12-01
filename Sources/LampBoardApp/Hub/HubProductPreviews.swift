import AppKit
import Combine
import Foundation
import LampBoardCore

/// What a product's card shows of its bytes (A-W13): a picture's thumbnail, a table's first rows.
/// Asked of the machine that keeps the item, by the product's id, over the link the Inbox already
/// has: never a path of this Mac's, never an address (`ProductPreview`).
@MainActor
final class HubProductPreviews: ObservableObject {

    enum Shown {
        case coming
        case picture(NSImage)
        case table(CsvPreview)
        case refused(String)
    }

    /// By product and version: a revision is asked again.
    @Published private(set) var shown: [String: Shown] = [:]

    private struct Coming {
        let key: String
        let host: String
        let item: String
        var bytes: ProductPreview.Bytes
    }
    /// By product id: what has come of each so far.
    private var coming: [String: Coming] = [:]
    private let link: HubInboxLink
    private var watch: AnyCancellable?

    init(link: HubInboxLink) {
        self.link = link
        watch = link.pieces.receive(on: RunLoop.main).sink { [weak self] host, piece in
            guard piece.product != nil else { return }
            self?.arrived(host, piece)
        }
    }

    static func key(_ product: ItemReview.Product) -> String { product.id + "@" + String(product.updatedAt.timeIntervalSince1970) }

    /// What is shown of it, asked once.
    /// - Parameter row: the merged id, `host/item`.
    func preview(_ product: ItemReview.Product, row: String) -> Shown? {
        guard let want = ProductPreview.want(product) else { return nil }
        let key = Self.key(product)
        if let known = shown[key] { return known }
        guard let (host, item) = HubInboxFeed.split(row), coming[product.id]?.key != key else { return .coming }
        // Asked as the page draws: the answer is published after this pass.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.shown[key] == nil, self.coming[product.id]?.key != key else { return }
                self.coming[product.id] = Coming(key: key, host: host, item: item, bytes: .init(want))
                if !self.link.send(MacToNode(fetch: .product(product.id, item: item), at: Date()), host) {
                    self.end(product.id, .refused("\(host) is not connected: its preview comes when it is."))
                }
            }
        }
        return .coming
    }

    private func arrived(_ host: String, _ piece: ItemPiece) {
        guard let id = piece.product, var going = coming[id], going.host == host else { return }
        switch going.bytes.take(piece) {
        case .more(let offset):
            coming[id] = going
            if !link.send(MacToNode(fetch: .product(id, item: going.item, offset: offset), at: Date()), host) { end(id, .refused(ProductPreview.Bytes.unavailable)) }
        case .whole(let data):
            if going.bytes.want == .table {
                switch ProductPreview.table(data) {
                case .success(let table): end(id, .table(table))
                case .failure(let refusal): end(id, .refused(refusal.description))
                }
            } else {
                end(id, HubInboxFiles.small(data).map(Shown.picture) ?? .refused(ProductPreview.Bytes.unavailable))
            }
        case .refused(let why): end(id, .refused(why))
        }
    }

    private func end(_ id: String, _ what: Shown) {
        guard let going = coming.removeValue(forKey: id) else { return }
        shown[going.key] = what
    }

    /// For the tests' report.
    var report: [String: String] {
        shown.mapValues { shown in
            switch shown {
            case .coming: return "coming"
            case .picture(let image): return "picture \(Int(image.size.width))x\(Int(image.size.height))"
            case .table(let table): return "table \(table.columns.joined(separator: ",")) · \(table.rows.count) rows" + (table.isTruncated ? " (more)" : "")
            case .refused(let why): return "refused: " + why
            }
        }
    }
}
