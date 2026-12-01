// Follows Paperclip (github.com/paperclipai/paperclip), ui/src/lib/artifact-card-data.ts at
// dadbc495: a card's thumbnail and its CSV are the authenticated content of an attachment, bounded,
// never a producer's address. MIT, Copyright (c) 2025 Paperclip AI. Changed: the bytes are those
// this machine kept when the agent delivered them, given a piece at a time on the app's own link.
// See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// The bytes of a product's preview, as an app's card asks for them (A-W13): only of a file an
/// agent delivered on that item and this machine kept, only a picture it can tell by its bytes or a
/// table, and never past the bound of what the card draws.
public struct ProductBytes: Sendable {
    public let paths: LampDPaths
    public init(paths: LampDPaths) { self.paths = paths }

    // theirs: ui/src/lib/artifact-card-data.ts#loadArtifactCsv at dadbc495
    public func give(_ fetch: ItemFetch) -> ItemPiece {
        guard let id = fetch.product else { return ItemPiece(item: fetch.item, why: ProductPreview.Bytes.unavailable) }
        func no(_ why: String) -> ItemPiece { ItemPiece(item: fetch.item, why: why, product: id) }
        if let problem = fetch.problem { return no(problem) }
        let data: Data
        switch bytes(id, item: fetch.item) {
        case .success(let found): data = found.data
        case .failure(let refusal): return no(refusal.why)
        }
        guard fetch.offset <= data.count else { return no(ProductPreview.Bytes.unavailable) }
        let piece = data.dropFirst(fetch.offset).prefix(ItemUpload.maxPiece)
        return ItemPiece(item: fetch.item, offset: fetch.offset, data: piece.base64EncodedString(), last: fetch.offset + piece.count >= data.count, product: id)
    }

    public struct Refusal: Error, Equatable { public let why: String }

    /// What a card of this product may draw, and its bytes.
    func bytes(_ id: String, item: String) -> Result<(want: ProductPreview.Want, data: Data), Refusal> {
        guard Store.exists(paths), let row = try? Store.open(paths).read({ try $0.get(Engine.Product.self, id) }), row.item == item else {
            return .failure(Refusal(why: "no such product on \(item)"))
        }
        let product = ItemReview.Product(row)
        guard let want = ProductPreview.want(product), MarkdownProduct.file(row) != nil else { return .failure(Refusal(why: "it has no preview: open it to see it")) }
        guard let sum = ProductFiles.sum(row), let data = TargetCopies(paths: paths).read(sum) else { return .failure(Refusal(why: "its bytes are not kept here")) }
        guard data.count <= want.maxBytes else { return .failure(Refusal(why: ProductPreview.Bytes.tooLarge)) }
        // A picture is what its bytes say, whatever its name: an SVG or a page named .png draws nothing.
        if want == .picture, ItemFile.kind(data) == nil { return .failure(Refusal(why: "it is not a PNG, JPEG, GIF, WebP or HEIC picture")) }
        return .success((want, data))
    }
}
