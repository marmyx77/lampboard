// Ported from Paperclip (github.com/paperclipai/paperclip), ui/src/lib/artifact-card-data.ts at
// dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: a card's thumbnail and its table are
// bytes its own machine keeps, asked for by the product's id over the link the app already has;
// there is no address at all to fetch, local or remote. See Ported/PAPERCLIP.md.
import Foundation

/// What a product's card shows of its bytes (A-W13): a picture's thumbnail or a table's first rows,
/// asked of the machine that keeps the item, a piece at a time, and never more than its bound.
public enum ProductPreview {

    /// What a card asks for.
    public enum Want: String, Sendable, Equatable {
        case picture, table

        /// The most bytes taken: a table as `CsvPreview` reads it, a picture as a conversation's.
        public var maxBytes: Int { self == .table ? CsvPreview.maxBytes : ItemFile.maxBytes }
    }

    // theirs: ui/src/lib/artifact-card-data.ts#artifactPreviewUrl at dadbc495
    /// A product's id as its machine names it, and nothing that could be an address or a path.
    public static func isId(_ text: String) -> Bool {
        func plain(_ c: Unicode.Scalar) -> Bool { c.isASCII && CharacterSet.alphanumerics.contains(c) }
        guard (1...128).contains(text.utf8.count), let first = text.unicodeScalars.first, plain(first) else { return false }
        return text.unicodeScalars.allSatisfy { plain($0) || $0 == "-" || $0 == "_" }
    }

    // theirs: ui/src/lib/artifact-card-data.ts#loadArtifactCsv at dadbc495
    /// What its card asks its machine for: a file an agent delivered that is a picture or a table.
    /// A link, a draft, or what was put away asks nothing, and its address is never read.
    public static func want(_ product: ItemReview.Product) -> Want? {
        guard let file = product.file, isId(product.id), !ProductGallery.hidden.contains(product.status) else { return nil }
        if CsvPreview.isCsv(name: file) { return .table }
        return product.kind == ProductArt.Kind.image.rawValue ? .picture : nil
    }

    /// What a list of things made asks (A-W11, m3): a picture's thumbnail, never a table's rows.
    public static func thumbnail(_ product: ItemReview.Product) -> Want? { want(product) == .picture ? .picture : nil }

    /// The bytes of one product coming down, in order, bounded however many come.
    public struct Bytes: Sendable, Equatable {
        public let want: Want
        public private(set) var data = Data()

        public init(_ want: Want) { self.want = want }

        /// What became of a piece.
        public enum Step: Sendable, Equatable {
            /// Ask for the next piece from this offset.
            case more(Int)
            case whole(Data)
            case refused(String)
        }

        public static let tooLarge = "It is too large to preview. Open the file to see it."
        public static let unavailable = "Its preview is unavailable. Open the file to see it."

        // theirs: ui/src/lib/artifact-card-data.ts#loadArtifactCsv at dadbc495
        /// - Returns: what to do next. A piece out of its place, or one past the bound however
        ///   little was said of the size, ends it.
        public mutating func take(_ piece: ItemPiece) -> Step {
            if let why = piece.why { return .refused(why) }
            guard piece.offset == data.count, let bytes = piece.data.flatMap({ Data(base64Encoded: $0) }) else { return .refused(Self.unavailable) }
            guard data.count + bytes.count <= want.maxBytes else {
                data = Data()
                return .refused(Self.tooLarge)
            }
            data.append(bytes)
            if piece.last == true { return .whole(data) }
            return bytes.isEmpty ? .refused(Self.unavailable) : .more(data.count)
        }
    }

    /// A table's first rows as a card draws them, or why not.
    public static func table(_ data: Data) -> Result<CsvPreview, CsvPreview.Refusal> {
        do { return .success(try CsvPreview(data)) } catch let refusal as CsvPreview.Refusal { return .failure(refusal) } catch { return .failure(.malformed) }
    }

    /// The most rows and columns a card shows at once; the rest is the file's.
    public static let shownRows = 8
    public static let shownColumns = 6
}
