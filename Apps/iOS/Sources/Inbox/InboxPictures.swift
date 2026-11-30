import Foundation
import ImageIO
import LampBoardCore
import UIKit
import UniformTypeIdentifiers

/// A picture made ready to go to a machine (docs/10, Pictures): what an agent can
/// read, small enough, and with nothing in it of where and when it was taken.
enum InboxPictures {

    /// The longest side of one that has to be made again.
    static let longest = 2560

    static func size(_ bytes: Int) -> String {
        let mega = Double(bytes) / 1024 / 1024
        return mega >= 1 ? "\(mega == mega.rounded() ? String(Int(mega)) : String(format: "%.1f", mega)) MB" : "\(max(1, bytes / 1024)) KB"
    }

    /// As it goes: a PNG, a GIF or a WebP small enough is sent as it is. A photo
    /// (HEIC, JPEG) is made again as a JPEG, without its place and its date, and an
    /// agent that cannot read HEIC can read it. What is too big is made smaller.
    static func ready(_ data: Data) -> Result<Data, InboxDraftStore.Problem> {
        if let kind = ItemFile.kind(data.prefix(16)), ["png", "gif", "webp"].contains(kind.ext), data.count <= ItemFile.maxBytes { return .success(data) }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            return .failure(.init(why: "Not a picture this takes: PNG, JPEG, GIF, WebP or HEIC."))
        }
        for longest in [longest, 2048, 1600, 1200] {
            for quality in [0.85, 0.7, 0.5] {
                guard let made = jpeg(source, longest: longest, quality: quality) else { continue }
                if made.count <= ItemFile.maxBytes { return .success(made) }
            }
        }
        return .failure(.init(why: "That picture cannot be made smaller than \(size(ItemFile.maxBytes))."))
    }

    private static func jpeg(_ source: CGImageSource, longest: Int, quality: Double) -> Data? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: longest,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }

    /// A picture for the tests, as the mock draws its own sample.
    static var sample: Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 220, height: 130), format: format).pngData { context in
            UIColor(RGBA(hex: 0xF5F6F8)).setFill()
            context.fill(CGRect(x: 0, y: 0, width: 220, height: 130))
            UIColor(RGBA(hex: 0xCFD6DD)).setFill()
            for line in 0..<5 { context.fill(CGRect(x: 14, y: 18 + line * 21, width: 60 + (line * 53) % 120, height: 9)) }
        }
    }

    /// As tall as it is ever drawn: a whole screenshot is not kept in memory.
    static func small(_ data: Data, longest: Int = 480) -> UIImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: longest,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    /// What the pasteboard holds, as pictures; nothing is read before a press.
    @MainActor static func pasted() -> [Data] {
        let board = UIPasteboard.general
        let types = [UTType.png, .jpeg, .heic, .gif, .webP].map(\.identifier)
        var found: [Data] = []
        for index in 0..<min(board.numberOfItems, ItemFile.maxPerMessage) {
            let set = IndexSet(integer: index)
            guard let type = types.first(where: { board.contains(pasteboardTypes: [$0], inItemSet: set) }),
                  let data = board.data(forPasteboardType: type, inItemSet: set)?.first else { continue }
            found.append(data)
        }
        return found.isEmpty ? (board.images ?? []).prefix(ItemFile.maxPerMessage).compactMap { $0.pngData() } : found
    }
}
