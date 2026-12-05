import Foundation
import LampBoardCore
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// The pictures and documents of the items' conversations (docs/10), beside the Registro: a
/// folder an item, `0700`, each file `0600` and named by what it holds. Told by
/// their first bytes, never by a name; none taken that would leave the disk short.
public struct ItemFiles: Sendable {

    public let root: String
    /// The bytes free where they go, or nil when it cannot be read.
    let free: @Sendable (String) -> Int64?

    /// What must be left free after an upload.
    public static let floor: Int64 = 5 * 1024 * 1024 * 1024
    /// How long an upload may stay unfinished.
    static let unfinished: TimeInterval = 24 * 3600

    public init(paths: LampDPaths, free: @escaping @Sendable (String) -> Int64? = ItemFiles.freeBytes) {
        root = paths.stateDirectory + "/registro-files"
        self.free = free
    }

    @Sendable public static func freeBytes(_ path: String) -> Int64? {
        ((try? FileManager.default.attributesOfFileSystem(forPath: path))?[.systemFreeSize] as? NSNumber)?.int64Value
    }

    public struct Refusal: Error, Equatable { public let why: String }

    private func folder(_ item: String) throws -> String {
        guard V1Validation.isSessionId(item) else { throw Refusal(why: "not an item id") }
        return root + "/" + item
    }

    /// Why this many bytes are not taken now, or nil.
    func short(_ bytes: Int) -> String? {
        try? LampDPaths.makeDirectory(root)
        guard let free = free(root) else { return "the free space of this machine could not be read" }
        return free - Int64(bytes) < Self.floor ? "this machine's disk is nearly full: under 5 GB would be left" : nil
    }

    /// Keeps a picture, once however many times it comes.
    public func store(_ data: Data, item: String, name: String) throws -> ItemFile {
        let folder = try folder(item)
        guard data.count <= ItemFile.maxBytes else { throw Refusal(why: "a file is at most \(ItemFile.maxBytes / 1024 / 1024) MB") }
        guard let kind = ItemFile.file(data, complete: true) else {
            throw Refusal(why: "not a picture (PNG, JPEG, GIF, WebP, HEIC), a PDF, a ZIP or Office document, or UTF-8 text")
        }
        if let why = short(data.count) { throw Refusal(why: why) }
        let id = SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined() + "." + kind.ext
        try LampDPaths.makeDirectory(root)
        try LampDPaths.makeDirectory(folder)
        let path = folder + "/" + id
        if !FileManager.default.fileExists(atPath: path) { try AtomicFile.write(data, to: path) }
        let shown = ProjectAttachments.attachmentName(name.isEmpty ? id : name, taken: [])
        return ItemFile(id: id, name: String(shown.prefix(80)), type: kind.type, bytes: data.count)
    }

    /// One piece of an upload; the file, once the last is in.
    public func take(_ upload: ItemUpload) -> ItemPiece {
        func refused(_ why: String) -> ItemPiece { ItemPiece(id: upload.id, item: upload.item, why: why) }
        guard let piece = Data(base64Encoded: upload.data) else { return refused("a piece that is not base64") }
        let parts = root + "/.parts"
        let path = parts + "/" + upload.id.lowercased()
        do {
            return try FileLock.with(try lock()) {
                if let why = short(piece.count) { return refused(why) }
                try LampDPaths.makeDirectory(parts)
                // The count of pieces taken so far is the first line's: a piece out
                // of its place ends the upload.
                var taken = Data()
                if upload.index > 0 {
                    guard let kept = FileManager.default.contents(atPath: path + ".\(upload.index - 1)") else { return refused("a piece out of its place") }
                    taken = kept
                    try? FileManager.default.removeItem(atPath: path + ".\(upload.index - 1)")
                }
                taken.append(piece)
                guard taken.count <= ItemFile.maxBytes else { return refused("a file is at most \(ItemFile.maxBytes / 1024 / 1024) MB") }
                guard upload.last else {
                    try AtomicFile.write(taken, to: path + ".\(upload.index)")
                    return ItemPiece(id: upload.id, item: upload.item)
                }
                return ItemPiece(id: upload.id, item: upload.item, file: try store(taken, item: upload.item, name: upload.name))
            }
        } catch let refusal as Refusal {
            return refused(refusal.why)
        } catch {
            return refused("it could not be kept: \(error)")
        }
    }

    private func lock() throws -> String {
        try LampDPaths.makeDirectory(root)
        return root + "/.lock"
    }

    public func path(item: String, file: String) -> String? {
        guard V1Validation.isSessionId(item), ItemFile.isId(file) else { return nil }
        let path = root + "/" + item + "/" + file
        return FileManager.default.fileExists(atPath: path) ? path : nil
    }

    public func read(item: String, file: String) -> Data? { path(item: item, file: file).flatMap(FileManager.default.contents) }

    // theirs: server/src/services/attention.ts#issueImageMap at dadbc495 (oldest first)
    /// The pictures kept with an item, oldest first, each told by its first bytes (A-A26).
    public func kept(item: String) -> [ItemFile] {
        guard V1Validation.isSessionId(item), let names = try? FileManager.default.contentsOfDirectory(atPath: root + "/" + item) else { return [] }
        let found = names.filter(ItemFile.isId).compactMap { id -> (ItemFile, Date)? in
            let path = root + "/" + item + "/" + id
            guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
            defer { try? handle.close() }
            let attributes = try? FileManager.default.attributesOfItem(atPath: path)
            let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
            guard let kind = ItemFile.file(handle.readData(ofLength: ItemFile.headBytes), complete: size <= ItemFile.headBytes) else { return nil }
            return (ItemFile(id: id, name: id, type: kind.type, bytes: size),
                    attributes?[.modificationDate] as? Date ?? .distantPast)
        }
        return found.sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0.id < $1.0.id }.map(\.0)
    }

    /// A file as a message carries it, when it is here.
    func file(item: String, id: String) -> ItemFile? {
        guard let data = read(item: item, file: id), let kind = ItemFile.file(data, complete: true) else { return nil }
        return ItemFile(id: id, name: id, type: kind.type, bytes: data.count)
    }

    public func give(_ fetch: ItemFetch) -> ItemPiece {
        guard let data = read(item: fetch.item, file: fetch.file), fetch.offset <= data.count else {
            return ItemPiece(item: fetch.item, why: "that picture is not kept here any more")
        }
        let piece = data.dropFirst(fetch.offset).prefix(ItemUpload.maxPiece)
        return ItemPiece(item: fetch.item, file: file(item: fetch.item, id: fetch.file), offset: fetch.offset,
                         data: piece.base64EncodedString(), last: fetch.offset + piece.count >= data.count)
    }

    /// The pictures whose item has been done for longer than they are kept, and
    /// the uploads nobody finished.
    public func sweep(_ state: RegistroState, now: Date) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: root)) ?? [] where V1Validation.isSessionId(name) {
            guard let entry = state[name], let done = entry.settledAt ?? entry.closed?.at, !entry.isOpen, !entry.isPending,
                  now.timeIntervalSince(done) > ItemFile.kept else { continue }
            try? fm.removeItem(atPath: root + "/" + name)
        }
        for name in (try? fm.contentsOfDirectory(atPath: root + "/.parts")) ?? [] {
            let path = root + "/.parts/" + name
            guard let at = (try? fm.attributesOfItem(atPath: path))?[.modificationDate] as? Date, now.timeIntervalSince(at) > Self.unfinished else { continue }
            try? fm.removeItem(atPath: path)
        }
    }
}
