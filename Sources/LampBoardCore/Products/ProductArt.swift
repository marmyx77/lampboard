// Ported from Paperclip (github.com/paperclipai/paperclip), ui/src/components/artifacts/v1/kinds.ts,
// ArtifactPrint.tsx and geometry.ts at dadbc495. MIT, Copyright (c) 2025 Paperclip AI. Changed: a
// product of this machine instead of a company's artifact, the system's symbols instead of
// lucide's, and the picture is a file that is kept here, never an address. See Ported/PAPERCLIP.md.
import Foundation

// theirs: ui/src/components/artifacts/v1/kinds.ts#ArtifactSubject at dadbc495
/// What a product looks like on its card, before anything is drawn (A-W13).
public struct ProductArt: Sendable, Equatable {

    public enum Kind: String, Sendable, CaseIterable { case document, pdf, slides, sheet, archive, code, file, link, image, video }

    // theirs: ui/src/components/artifacts/v1/kinds.ts#Treatment at dadbc495
    public enum Treatment: String, Sendable {
        /// A text whose words are known, its title set on the sheet.
        case preview
        /// The sheet with its glyph and its type in capitals.
        case icon
        /// A picture or a film that can be shown.
        case media
        /// One that cannot: the glyph and a play button.
        case mediaFallback = "media-fallback"
    }

    // theirs: ui/src/components/artifacts/v1/kinds.ts#MediaKind at dadbc495
    public enum Media: String, Sendable { case image, video, document, text, file }

    public var kind: Kind
    public var title: String
    public var filename: String?
    public var ext: String?
    public var contentType: String?
    /// The sum of the bytes a picture is drawn from, when they are kept here.
    public var picture: String?
    public var video: String?
    public var aspect: Double?
    public var hasText: Bool
    /// The task's own document, with versions, and not a file that is a text.
    public var isDocument: Bool

    public init(kind: Kind, title: String = "", filename: String? = nil, ext: String? = nil, contentType: String? = nil, picture: String? = nil, video: String? = nil,
                aspect: Double? = nil, hasText: Bool = false, isDocument: Bool = false) {
        self.kind = kind; self.title = title; self.filename = filename; self.ext = ext; self.contentType = contentType
        self.picture = picture; self.video = video; self.aspect = aspect; self.hasText = hasText; self.isDocument = isDocument
    }

    // theirs: ui/src/components/artifacts/v1/kinds.ts#extOf at dadbc495
    public var `extension`: String? { (ext ?? filename.flatMap(Self.ending))?.lowercased() }

    /// The letters and digits after the last point.
    static func ending(_ name: String) -> String? {
        guard let dot = name.lastIndex(of: "."), case let end = name[name.index(after: dot)...], !end.isEmpty, end.utf8.allSatisfy(isAlphanumeric) else { return nil }
        return String(end)
    }
    private static func isAlphanumeric(_ c: UInt8) -> Bool { (0x30...0x39).contains(c) || (0x41...0x5A).contains(c) || (0x61...0x7A).contains(c) }

    static let audio: Set<String> = ["mp3", "wav", "m4a", "aac", "flac", "ogg", "aif", "aiff"]
    public var isAudio: Bool { kind == .file && Self.audio.contains(self.extension ?? "") }
    public var isMedia: Bool { kind == .image || kind == .video || isAudio }

    // theirs: ui/src/components/artifacts/v1/kinds.ts#previewSourceOf at dadbc495
    public var source: String? { picture ?? (kind == .video ? video : nil) }

    // theirs: ui/src/components/artifacts/v1/kinds.ts#treatmentOf at dadbc495
    public var treatment: Treatment {
        if kind == .image || kind == .video { return source == nil ? .mediaFallback : .media }
        if isAudio { return .mediaFallback }
        return kind == .document && hasText ? .preview : .icon
    }

    // theirs: ui/src/components/artifacts/v1/kinds.ts#isPortrait at dadbc495
    /// A square lies.
    public static func isPortrait(_ aspect: Double?) -> Bool { (aspect ?? 1) < 1 }

    static let fallback: [Kind: String] = [.document: "MD", .pdf: "PDF", .slides: "PPTX", .sheet: "CSV", .archive: "ZIP", .code: "CODE", .file: "FILE", .link: "URL", .image: "IMG", .video: "VIDEO"]
    static let symbols: [Kind: String] = [.document: "doc.text", .slides: "rectangle.on.rectangle", .sheet: "tablecells", .archive: "archivebox", .code: "chevron.left.forwardslash.chevron.right",
                                          .file: "doc", .link: "globe", .image: "photo", .video: "film"]

    // theirs: ui/src/components/artifacts/v1/kinds.ts#labelOf at dadbc495
    public var label: String { kind == .link ? "URL" : (self.extension ?? Self.fallback[kind] ?? "FILE").uppercased() }

    // theirs: ui/src/components/artifacts/v1/kinds.ts#glyphOf at dadbc495
    /// The system's symbol; nil for a PDF, which is drawn as three bars.
    public var symbol: String? { isAudio ? "music.note" : Self.symbols[kind] }

    static let textTypes: Set<String> = ["application/json", "application/xml", "application/markdown"]
    private static func isText(_ type: String) -> Bool { type.hasPrefix("text/") || textTypes.contains(type) || type.hasSuffix("+json") || type.hasSuffix("+xml") }

    // theirs: ui/src/components/artifacts/v1/kinds.ts#mediaKindOf at dadbc495
    public var media: Media {
        if kind == .document, isDocument { return .document }
        let type = (contentType ?? "").lowercased()
        if type.hasPrefix("image/") { return .image }
        if type.hasPrefix("video/") { return .video }
        if Self.isText(type) { return .text }
        if type.isEmpty, kind == .image { return .image }
        if type.isEmpty, kind == .video { return .video }
        return .file
    }

    static let byExtension: [String: Kind] = [
        "md": .document, "markdown": .document, "txt": .document, "pdf": .pdf, "ppt": .slides, "pptx": .slides, "key": .slides,
        "csv": .sheet, "tsv": .sheet, "xls": .sheet, "xlsx": .sheet, "numbers": .sheet,
        "zip": .archive, "tar": .archive, "gz": .archive, "tgz": .archive, "7z": .archive, "rar": .archive,
        "html": .code, "htm": .code, "css": .code, "js": .code, "ts": .code, "tsx": .code, "jsx": .code, "json": .code, "xml": .code, "yml": .code, "yaml": .code,
        "py": .code, "rb": .code, "go": .code, "rs": .code, "sh": .code, "sql": .code, "swift": .code,
        // A file of this machine has a name and no type its sender said.
        "png": .image, "jpg": .image, "jpeg": .image, "gif": .image, "webp": .image, "heic": .image, "svg": .image, "mp4": .video, "mov": .video, "webm": .video, "m4v": .video,
    ]

    // theirs: ui/src/components/artifacts/v1/kinds.ts#kindFor at dadbc495
    public static func kind(_ ext: String?, _ contentType: String?, media: Media? = nil) -> Kind {
        let type = (contentType ?? "").lowercased()
        if type.hasPrefix("image/") || media == .image { return .image }
        if type.hasPrefix("video/") || media == .video { return .video }
        if let known = ext.flatMap({ byExtension[$0] }) { return known }
        if type == "application/pdf" { return .pdf }
        return isText(type) ? .code : .file
    }

    // theirs: ui/src/components/artifacts/v1/kinds.ts#subjectFromCompanyArtifact at dadbc495
    /// A product as its card sees it.
    /// - Parameter hasText: its text is kept, and its first words are known.
    public init(_ row: Engine.Product, hasText: Bool = false) {
        let file = MarkdownProduct.file(row)
        var fields: [String: Engine.JSON] = [:]
        if case .object(let object)? = row.metadata { fields = object }
        let name = file.map { ($0.path as NSString).lastPathComponent } ?? (Self.ending(row.title) == nil ? nil : row.title)
        let ext = name.flatMap(Self.ending)?.lowercased(), isKept = fields["kept"] == .bool(true)
        var sum: String?
        if isKept, case .string(let sha)? = fields["sha256"], ItemTarget.isHex(sha, 64) { sum = sha }
        let isDocument = row.type == .document && file == nil
        let isLink = file == nil && [.previewUrl, .runtimeService, .pullRequest, .branch, .commit].contains(row.type)
        let kind: Kind = isDocument ? .document : isLink ? .link : Self.kind(ext, file?.type)
        self.init(kind: kind, title: row.title, filename: isDocument || isLink ? nil : name, ext: isDocument || isLink ? nil : ext, contentType: file?.type,
                  picture: kind == .image ? sum : nil, video: kind == .video ? sum : nil, hasText: hasText, isDocument: isDocument)
    }
}

// theirs: ui/src/components/artifacts/v1/ArtifactPrint.tsx#PrintSize at dadbc495
/// A print inside a box, its border within, its picture's ratio kept.
public struct PrintSize: Sendable, Equatable {
    public struct Box: Sendable {
        public var width: Double, height: Double, border: Double
        // theirs: ui/src/components/artifacts/v1/geometry.ts#SINGLE_BOX at dadbc495
        public static let single = Box(width: 240, height: 240, border: 4)
        // theirs: ui/src/components/artifacts/v1/geometry.ts#STACK_BOX at dadbc495
        public static let stack = Box(width: 245, height: 220, border: 3.3)
    }
    public var width: Double, height: Double, border: Double

    public init(width: Double, height: Double, border: Double) { self.width = width; self.height = height; self.border = border }

    // theirs: ui/src/components/artifacts/v1/ArtifactPrint.tsx#fitPrint at dadbc495
    /// 4:3 until the picture's ratio is known.
    public init(_ aspect: Double?, in box: Box) {
        let ratio = aspect.flatMap { $0 > 0 && $0.isFinite ? $0 : nil } ?? 4.0 / 3
        let scale = min(box.width / ratio, box.height)
        self.init(width: (scale * ratio * 100).rounded() / 100, height: (scale * 100).rounded() / 100, border: box.border)
    }
}
