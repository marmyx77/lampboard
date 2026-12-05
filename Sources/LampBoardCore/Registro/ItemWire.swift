import Foundation

/// A picture going up, a piece at a time: the machine that keeps the item puts
/// them together, checks what they are, and answers with the file.
public struct ItemUpload: Codable, Equatable, Sendable {
    /// The upload, named by the app: a UUID.
    public var id: String
    public var item: String
    public var name: String
    public var index: Int
    public var last: Bool
    /// Base64.
    public var data: String

    public init(id: String, item: String, name: String, index: Int, last: Bool, data: String) {
        self.id = id
        self.item = item
        self.name = name
        self.index = index
        self.last = last
        self.data = data
    }

    /// A piece, before base64: it fits a line of the Mac's link.
    public static let maxPiece = 512 * 1024

    public var problem: String? {
        if UUID(uuidString: id) == nil { return "an upload is named by a UUID" }
        if !V1Validation.isSessionId(item) { return "not an item id" }
        if name.count > 200 || V1Validation.hasControlCharacters(name) { return "not a file's name" }
        if index < 0 || index > ItemFile.maxBytes / 1024 { return "not a piece's place" }
        if data.utf8.count > (Self.maxPiece + 2) / 3 * 4 { return "a piece is at most \(Self.maxPiece / 1024) KB" }
        return nil
    }
}

/// A picture asked for, from an offset; or, with `product`, the bytes its machine keeps of what an
/// agent delivered, for its card (A-W13): asked by the product's id, never by a path or an address.
public struct ItemFetch: Codable, Equatable, Sendable {
    public var item: String
    public var file: String
    public var offset: Int
    public var product: String?

    public init(item: String, file: String, offset: Int = 0, product: String? = nil) {
        self.item = item
        self.file = file
        self.offset = offset
        self.product = product
    }

    /// A product's bytes, for its card.
    public static func product(_ id: String, item: String, offset: Int = 0) -> ItemFetch { ItemFetch(item: item, file: "", offset: offset, product: id) }

    public var problem: String? {
        if !V1Validation.isSessionId(item) { return "not an item id" }
        if let product {
            if !ProductPreview.isId(product) { return "not a product's id" }
        } else if !ItemFile.isId(file) { return "not a picture's id" }
        return offset < 0 ? "not an offset" : nil
    }
}

/// An answer about a picture: one kept (`file`), a piece of it, or why not.
public struct ItemPiece: Codable, Equatable, Sendable {
    /// The upload it answers, for one that went up.
    public var id: String?
    public var item: String
    public var file: ItemFile?
    public var offset: Int?
    public var data: String?
    public var last: Bool?
    public var why: String?
    /// The product whose bytes these are, when a card asked (`ItemFetch.product`).
    public var product: String?

    public init(id: String? = nil, item: String, file: ItemFile? = nil, offset: Int? = nil, data: String? = nil,
                last: Bool? = nil, why: String? = nil, product: String? = nil) {
        self.id = id
        self.item = item
        self.file = file
        self.offset = offset
        self.data = data
        self.last = last
        self.why = why
        self.product = product
    }
}

/// The language agents write to the person in. `system` is the Mac's, which says
/// what it is; with no Mac heard and nothing chosen, none is asked for.
public enum ItemLanguage {
    public static let system = "system"

    public static func isTag(_ text: String) -> Bool {
        text.range(of: #"^[A-Za-z]{2,3}(-[A-Za-z0-9]{2,8})*$"#, options: .regularExpression) != nil
    }

    /// The tag to ask for, or nil.
    public static func tag(chosen: String?, mac: String?) -> String? {
        let chosen = chosen ?? system
        let tag = chosen == system ? mac : chosen
        return tag.flatMap { isTag($0) ? $0 : nil }
    }

    /// «Write new items in Italian; …», or nil. Only what is new is in the chosen language: a
    /// reply goes in the language of the message it answers (100, the person's rule of 29/11).
    public static func sentence(_ tag: String?) -> String? {
        guard let tag else { return nil }
        return "Write new items in \(name(tag)); reply to the person in the language of their message."
    }

    static func name(_ tag: String) -> String {
        Locale(identifier: "en_US").localizedString(forIdentifier: tag) ?? tag
    }
}
