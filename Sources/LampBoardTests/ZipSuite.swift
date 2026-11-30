import Foundation
import LampBoardCore
import TestKit

/// A zip read whole or refused (F30).
enum ZipSuite {

    static func le16(_ n: Int) -> Data { Data([UInt8(n & 0xFF), UInt8(n >> 8 & 0xFF)]) }
    static func le32(_ n: UInt32) -> Data { Data((0..<4).map { UInt8(n >> UInt32($0 * 8) & 0xFF) }) }
    static func crc(_ data: Data) -> UInt32 {
        var c = UInt32.max
        for b in data {
            c ^= UInt32(b)
            for _ in 0..<8 { c = c & 1 == 1 ? c >> 1 ^ 0xEDB8_8320 : c >> 1 }
        }
        return ~c
    }
    struct Entry {
        var path: String
        var bytes: Data
        /// The body as zlib made it, for a DEFLATE entry.
        var deflated: Data?
        var sum: UInt32?
        var mode: UInt32 = 0
    }

    /// The writer of their cases.
    static func zip(_ entries: [Entry], root: String = "demo") -> Data {
        var out = Data(), directory = Data()
        for e in entries {
            let name = Data((root.isEmpty ? e.path : "\(root)/\(e.path)").utf8), body = e.deflated ?? e.bytes
            let common = le16(20) + le16(0x0800) + le16(e.deflated == nil ? 0 : 8) + le32(0) + le32(e.sum ?? crc(e.bytes)) + le32(UInt32(body.count))
                + le32(UInt32(e.bytes.count)) + le16(name.count) + le16(0)
            directory += le32(0x0201_4B50) + Data([20, e.mode == 0 ? 0 : 3]) + common + le16(0) + le16(0) + le16(0) + le32(e.mode << 16) + le32(UInt32(out.count)) + name
            out += le32(0x0403_4B50) + common + name + body
        }
        let start = out.count
        return out + directory + le32(0x0605_4B50) + le32(0) + le16(entries.count) + le16(entries.count) + le32(UInt32(directory.count)) + le32(UInt32(start)) + le16(0)
    }
    static func text(_ path: String, _ s: String) -> Entry { Entry(path: path, bytes: Data(s.utf8)) }
    static func why(_ data: Data, _ limits: ZipArchive.Limits = .init()) -> String {
        do { _ = try ZipArchive.read(data, limits: limits); return "read" } catch { return "\(error)" }
    }
    static func firstCentral(_ d: Data) -> Int { d.range(of: Data([0x50, 0x4B, 1, 2]))?.lowerBound ?? -1 }
    static let one = zip([text("TEAM.md", "---\nname: Demo\n---\n")])
    static let long = "# Weekly report\n" + String(repeating: "lampboard ", count: 512) + "\n"
    static let deflatedLong = Data(base64Encoded: "7caxCYAwEADAPlM8OJR1xK+MJDw2bu8eclfdFnvmNd6oXLOeNvq9jtnrDDMzMzMzMzMzM/vb2gc=")!
    static let bomb = Data(base64Encoded: "7cEBDQAAAMKgrO9fwhxuQAEAAAAAAAAA7wY=")!
    /// Three thousand letters by zlib, with Huffman tables of its own.
    static let dynamic = Data(base64Encoded: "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")!

    static let suite = TestSuite("Zip", [

        // MARK: packages/shared/src/portability-zip.test.ts (Paperclip, MIT)

        TestCase("portability-zip :98 round-trips STORE and DEFLATE entries byte-exactly and strips the shared root") { t in
            let odd = Data([0x68, 0x69, 0xFF, 0xFE, 0xC0])
            let made = zip([text("TEAM.md", "---\nname: Demo\n---\n"), Entry(path: "reports/weekly.md", bytes: Data(long.utf8), deflated: deflatedLong),
                            Entry(path: "blobs/4f2d1c9a", bytes: Data([0x68, 0x69])), text("tasks/one/TASK.md", "# Notes\n\ncafé ✅\n"), Entry(path: "notes/raw", bytes: odd)])
            t.expectEqual(try? ZipArchive.read(made), ZipArchive.Contents(root: "demo", files: [
                "TEAM.md": Data("---\nname: Demo\n---\n".utf8), "reports/weekly.md": Data(long.utf8), "blobs/4f2d1c9a": Data([0x68, 0x69]),
                "tasks/one/TASK.md": Data("# Notes\n\ncafé ✅\n".utf8), "notes/raw": odd]))
            t.expectNil((try? ZipArchive.read(zip([text("a.md", "x"), text("b/c.md", "y")], root: "")))?.root)
        },
        TestCase("a body with tables of its own, made by zlib, letter for letter") { t in
            let read = try? ZipArchive.read(zip([Entry(path: "d", bytes: Data(), deflated: dynamic, sum: 0xD509_D171)]))
            t.expectEqual(read?.files["d"].map { CatalogInventory.sha256($0) }, "0e55d05859c1a8a4b7df830e29a251c46ec32418102858098f0829303f1efb34")
            for cut in [1, 100, dynamic.count / 2, dynamic.count - 1] {
                t.expectEqual(why(zip([Entry(path: "d", bytes: Data(), deflated: dynamic.prefix(cut), sum: 0xD509_D171)])), "Invalid zip archive: an entry's contents are corrupt.", "\(cut)")
            }
            // A copy of what is not there yet: the first thing a block says.
            t.expectEqual(why(zip([Entry(path: "d", bytes: Data(), deflated: Data([0x03, 0x02, 0x00]))])), "Invalid zip archive: an entry's contents are corrupt.")
            // Never a crash, whatever the bytes are.
            for i in 0..<200 {
                var bad = [UInt8](dynamic)
                bad[(i * 37) % bad.count] ^= UInt8(1 + i % 255)
                t.expect(why(zip([Entry(path: "d", bytes: Data(), deflated: Data(bad), sum: 0xD509_D171)])) != "read", "\(i)")
            }
        },
        TestCase("portability-zip :136 throws on a truncated archive so a partial one fails closed") { t in
            t.expectEqual(why(one.prefix(40)), "Invalid zip archive: truncated file contents.")
            for n in 0..<one.count { t.expect(why(one.prefix(n)) != "read", "\(n) bytes") }
        },
        TestCase("portability-zip :146 rejects data-descriptor entries") { t in
            var d = [UInt8](one)
            d[6] |= 0x08
            t.expect(why(Data(d)).contains("data descriptors"), why(Data(d)))
            d = [UInt8](one)
            d[6] |= 0x01
            t.expect(why(Data(d)).contains("encrypted"), why(Data(d)))
        },
        TestCase("portability-zip :167 rejects an archive truncated before the central directory") { t in
            let two = zip([text("TEAM.md", "a"), text("agents/ceo/AGENTS.md", "b")])
            t.expectEqual(why(two.prefix(firstCentral(two))), "Invalid zip archive: truncated before the central directory.")
        },
        TestCase("portability-zip :181 rejects an archive whose end-of-central-directory record is missing") { t in
            t.expectEqual(why(one.prefix(one.count - 22)), "Invalid zip archive: missing end-of-central-directory record.")
        },
        TestCase("portability-zip :192 rejects an archive whose central directory count does not match the entries read") { t in
            var d = [UInt8](one)
            d[d.count - 12] = 5
            t.expect(why(Data(d)).contains("central directory declares 5 entries"), why(Data(d)))
        },
        TestCase("portability-zip :204 rejects a truncated archive re-terminated with a forged end that matches the surviving entries") { t in
            let forged = one.prefix(firstCentral(one)) + le32(0x0605_4B50) + le32(0) + le16(1) + le16(1) + le32(0) + le32(0) + le16(0)
            t.expect(why(forged).contains("central directory location is inconsistent"), why(forged))
        },
        TestCase("portability-zip :228 rejects a forged end whose offset points at non-directory bytes") { t in
            let first = one.prefix(firstCentral(one))
            let forged = first + le32(0x0605_4B50) + le32(0) + le16(1) + le16(1) + le32(46) + le32(UInt32(first.count - 46)) + le16(0)
            t.expect(why(forged).contains("malformed central directory record"), why(forged))
        },
        TestCase("portability-zip :247 rejects two entries that normalize to the same path") { t in
            t.expectEqual(why(zip([text("docs/x.md", "first"), text("docs//x.md", "second")])), "Invalid zip archive: duplicate entry path \"docs/x.md\".")
        },
        TestCase("portability-zip :258 :268 :276 bounds one entry, compressed or stored, and all of them together") { t in
            let a = Data(repeating: 0x61, count: 8192)
            t.expect(why(zip([Entry(path: "b", bytes: a, deflated: bomb)]), .init(entry: 1024, total: 1 << 30)).contains("per-entry limit"), "a bomb")
            t.expectEqual(why(zip([Entry(path: "b", bytes: a, deflated: bomb)])), "read")
            t.expect(why(zip([Entry(path: "b", bytes: a.prefix(4096))]), .init(entry: 1024, total: 1 << 30)).contains("per-entry limit"), "stored")
            let c = Data(repeating: 0x63, count: 600)
            t.expect(why(zip([Entry(path: "a", bytes: c), Entry(path: "b", bytes: c)]), .init(entry: 4096, total: 1000)).contains("exceed the 1000-byte limit"), "together")
            t.expect(why(zip((0..<5).map { text("\($0)", "x") }), .init(entries: 4)).contains("more than 4 entries"), "many")
        },
        TestCase("a path that leaves, a link, a sum that is not the contents', another method: refused") { t in
            for path in ["../x", "a/../../x", "a/./x", "a\\..\\x"] { t.expect(why(zip([text(path, "x")])).contains("leaves the archive"), path) }
            t.expect(why(zip([text("/etc/x", "x")], root: "")).contains("leaves the archive"), "absolute")
            // A mark drawn on the slash is on the slash: what comes after it is another part (D303).
            for path in ["agents/..\u{2F}\u{301}x.md"] { t.expect(why(zip([text(path, "x")])).contains("leaves the archive"), path.debugDescription) }
            for path in ["a\u{2F}\u{302}../x", "a\nb.md", "a\u{200B}.md", "x/\u{202E}y"] { t.expect(why(zip([text(path, "x")])).contains("letters that are none of a file's name"), path.debugDescription) }
            t.expectEqual(why(zip([text("caffe\u{301}.md", "x")])), "read")
            t.expect(why(zip([Entry(path: "l", bytes: Data("/etc/passwd".utf8), mode: 0xA1FF)])).contains("is a link"), "a link")
            t.expect(why(zip([Entry(path: "x", bytes: Data("x".utf8), sum: 1)])).contains("is not what its sum says"), "the sum")
            var d = [UInt8](one)
            d[8] = 12
            t.expect(why(Data(d)).contains("only STORE and DEFLATE"), "method")
        },
        TestCase("what is written is read back, and is the same bytes every time") { t in
            let files = ["TEAM.md": Data("x".utf8), "a/é.md": Data(repeating: 7, count: 70_000), "empty": Data()]
            t.expectEqual(try? ZipArchive.read(ZipArchive.write(files, root: "r")), ZipArchive.Contents(root: "r", files: files))
            let many = Dictionary(uniqueKeysWithValues: (0..<60).map { ("f\($0)", Data("x".utf8)) })
            let again = Dictionary(uniqueKeysWithValues: (0..<60).reversed().map { ("f\($0)", Data("x".utf8)) })
            t.expectEqual(ZipArchive.write(many, root: "r"), ZipArchive.write(again, root: "r"))
            let names = many.keys.sorted().map { ZipArchive.write(many, root: "r").range(of: Data("r/\($0)x".utf8))?.lowerBound ?? -1 }
            t.expectEqual(names, names.sorted(), "in the order of the paths")
        },
    ])
}
