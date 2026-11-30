// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/shared/src/portability-zip.ts, `readZipArchive` and `validateCentralDirectory`,
// at dadbc495. MIT, Copyright (c) 2025 Paperclip AI.
// Changed: bytes are bytes, no blobs; smaller limits; what is stored is checked against its
// sum; a path that leaves the archive, a link, an encrypted entry are refused; the writer
// stores. See Ported/PAPERCLIP.md.
import Foundation

/// A zip of a team or of a skill, read whole or refused: a partial one is never taken.
public enum ZipArchive {

    public struct Limits: Sendable {
        public var entry: Int
        public var total: Int
        public var entries: Int
        public init(entry: Int = 1 << 20, total: Int = 16 << 20, entries: Int = 2000) {
            self.entry = entry
            self.total = total
            self.entries = entries
        }
    }

    public struct Problem: Error, Equatable, CustomStringConvertible {
        public var description: String
        init(_ text: String) { description = text }
    }

    public struct Contents: Sendable, Equatable {
        /// The folder everything was in, taken off the paths.
        public var root: String?
        public var files: [String: Data]
        public init(root: String?, files: [String: Data]) {
            self.root = root
            self.files = files
        }
    }

    private static let local: UInt32 = 0x0403_4B50, central: UInt32 = 0x0201_4B50, end: UInt32 = 0x0605_4B50

    public static func read(_ data: Data, limits: Limits = Limits()) throws -> Contents {
        let bytes = [UInt8](data)
        var entries: [(path: String, body: Data)] = []
        var offset = 0, locals = 0, total = 0
        var reached = false
        while offset + 4 <= bytes.count {
            let signature = u32(bytes, offset)
            if signature == central || signature == end {
                reached = true
                break
            }
            guard signature == local else { throw Problem("Invalid zip archive: unsupported local file header.") }
            guard offset + 30 <= bytes.count else { throw Problem("Invalid zip archive: truncated local file header.") }
            let flags = u16(bytes, offset + 6)
            guard flags & 0x0008 == 0 else { throw Problem("Unsupported zip archive: data descriptors are not supported.") }
            guard flags & 0x0001 == 0 else { throw Problem("Unsupported zip archive: an entry is encrypted.") }
            let size = Int(u32(bytes, offset + 18)), nameEnd = offset + 30 + u16(bytes, offset + 26)
            let body = nameEnd + u16(bytes, offset + 28)
            guard body + size <= bytes.count else { throw Problem("Invalid zip archive: truncated file contents.") }
            locals += 1
            guard locals <= limits.entries else { throw Problem("Unsupported zip archive: more than \(limits.entries) entries.") }
            let raw = String(decoding: bytes[(offset + 30)..<nameEnd], as: UTF8.self)
            if let path = try normalized(raw) {
                let plain = try expanded(u16(bytes, offset + 8), Array(bytes[body..<(body + size)]), limits.entry)
                total += plain.count
                guard total <= limits.total else { throw Problem("Unsupported zip archive: decompressed contents exceed the \(limits.total)-byte limit.") }
                guard crc(plain) == u32(bytes, offset + 14) else { throw Problem("Invalid zip archive: \"\(path)\" is not what its sum says.") }
                entries.append((path, Data(plain)))
            }
            offset = body + size
        }
        guard reached else { throw Problem("Invalid zip archive: truncated before the central directory.") }
        try validate(bytes, locals)
        return try contents(entries)
    }

    private static func contents(_ entries: [(path: String, body: Data)]) throws -> Contents {
        let firsts = Set(entries.map { $0.path.split(separator: "/").first.map(String.init) ?? "" })
        let root = firsts.count == 1 && entries.allSatisfy({ $0.path.contains("/") }) ? firsts.first : nil
        var files: [String: Data] = [:]
        for entry in entries {
            let path = root.map { String(entry.path.dropFirst($0.count + 1)) } ?? entry.path
            guard files[path] == nil else { throw Problem("Invalid zip archive: duplicate entry path \"\(path)\".") }
            files[path] = entry.body
        }
        return Contents(root: root, files: files)
    }

    /// nil for a folder.
    private static func normalized(_ raw: String) throws -> String? {
        let path = raw.replacingOccurrences(of: "\\", with: "/", options: .literal)
        let parts = PlainPath.parts(path)
        guard parts.first != "", !parts.contains(".."), !parts.contains("."), !PlainPath.has(path, "\0") else {
            throw Problem("Invalid zip archive: an entry's path leaves the archive.")
        }
        let named = parts.filter { !$0.isEmpty }
        guard parts.last != "", !named.isEmpty else { return nil }
        guard let plain = PlainPath.read(named.joined(separator: "/")) else {
            throw Problem("Invalid zip archive: an entry's path has letters that are none of a file's name.")
        }
        return plain
    }

    private static func expanded(_ method: Int, _ body: [UInt8], _ limit: Int) throws -> [UInt8] {
        switch method {
        case 0:
            guard body.count <= limit else { throw Problem("Unsupported zip archive: a stored entry exceeds the \(limit)-byte per-entry limit.") }
            return body
        case 8:
            do { return try Inflate.raw(body, limit: limit) } catch Inflate.Problem.tooLarge {
                throw Problem("Unsupported zip archive: a compressed entry expands beyond the \(limit)-byte per-entry limit.")
            } catch { throw Problem("Invalid zip archive: an entry's contents are corrupt.") }
        default: throw Problem("Unsupported zip archive: only STORE and DEFLATE entries are supported.")
        }
    }

    /// The directory the end names is there, whole, right before the end, and
    /// is of the entries that were read: an archive cut short and closed again by
    /// hand is refused.
    private static func validate(_ bytes: [UInt8], _ locals: Int) throws {
        let lowest = max(0, bytes.count - (22 + 0xFFFF))
        var at = bytes.count - 22
        while at >= lowest, u32(bytes, at) != end { at -= 1 }
        guard at >= lowest, at >= 0 else { throw Problem("Invalid zip archive: missing end-of-central-directory record.") }
        let declared = u16(bytes, at + 10), size = Int(u32(bytes, at + 12)), start = Int(u32(bytes, at + 16))
        guard start <= at, start + size == at else { throw Problem("Invalid zip archive: central directory location is inconsistent (truncated or forged).") }
        var cursor = start, records = 0
        while cursor < at {
            guard cursor + 46 <= at, u32(bytes, cursor) == central else { throw Problem("Invalid zip archive: malformed central directory record.") }
            let header = Int(u32(bytes, cursor + 42))
            guard header + 4 <= bytes.count, u32(bytes, header) == local else {
                throw Problem("Invalid zip archive: central directory references a missing local entry.")
            }
            // Made on a Unix, with a link's mode.
            if bytes[cursor + 5] == 3, u32(bytes, cursor + 38) >> 28 == 0xA { throw Problem("Unsupported zip archive: an entry is a link.") }
            cursor += 46 + u16(bytes, cursor + 28) + u16(bytes, cursor + 30) + u16(bytes, cursor + 32)
            records += 1
        }
        guard cursor == at else { throw Problem("Invalid zip archive: central directory size does not match its records.") }
        guard records == declared, records == locals else {
            throw Problem("Invalid zip archive: central directory declares \(declared) entries but \(locals) local entries were read (truncated or corrupt).")
        }
    }

    // MARK: writing

    /// Every file stored, under `root`, in the order of its path: the same files
    /// give the same bytes.
    public static func write(_ files: [String: Data], root: String) -> Data {
        var out: [UInt8] = [], directory: [UInt8] = []
        for path in files.keys.sorted() {
            let name = Array("\(root)/\(path)".utf8), body = [UInt8](files[path]!)
            let common = le16(20) + le16(0x0800) + le16(0) + le16(0) + le16(33) + le32(crc(body)) + le32(UInt32(body.count)) + le32(UInt32(body.count))
                + le16(name.count) + le16(0)
            directory += le32(central) + le16(20) + common + le16(0) + le16(0) + le16(0) + le32(0) + le32(UInt32(out.count)) + name
            out += le32(local) + common + name + body
        }
        let start = out.count
        out += directory
        out += le32(end) + le16(0) + le16(0) + le16(files.count) + le16(files.count) + le32(UInt32(directory.count)) + le32(UInt32(start)) + le16(0)
        return Data(out)
    }

    private static func le16(_ n: Int) -> [UInt8] { [UInt8(n & 0xFF), UInt8(n >> 8 & 0xFF)] }
    private static func le32(_ n: UInt32) -> [UInt8] { (0..<4).map { UInt8(n >> UInt32($0 * 8) & 0xFF) } }
    private static func u16(_ b: [UInt8], _ at: Int) -> Int { Int(b[at]) | Int(b[at + 1]) << 8 }
    private static func u32(_ b: [UInt8], _ at: Int) -> UInt32 {
        UInt32(b[at]) | UInt32(b[at + 1]) << 8 | UInt32(b[at + 2]) << 16 | UInt32(b[at + 3]) << 24
    }

    private static let table: [UInt32] = (0..<256).map { i in
        (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? c >> 1 ^ 0xEDB8_8320 : c >> 1 }
    }

    static func crc(_ bytes: [UInt8]) -> UInt32 {
        ~bytes.reduce(UInt32.max) { c, b in c >> 8 ^ table[Int((c ^ UInt32(b)) & 0xFF)] }
    }
}
