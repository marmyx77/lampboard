import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// T-I01 and T-I04's part here: a role's files on the disk. Paperclip's
/// agent-instructions-service.test.ts and instruction-file-date.test.ts; its roots
/// elsewhere and its metadata of old have no counterpart: the folder is the truth.
enum RoleFilesSuite {

    static func files(_ name: String, _ body: @escaping (Assertions, RoleFiles, String) throws -> Void) -> TestCase {
        TestCase(name) { t in
            let folder = NSTemporaryDirectory() + "role-files-\(UUID().uuidString)"
            defer { try? FileManager.default.removeItem(atPath: folder) }
            try? FileManager.default.createDirectory(atPath: folder + "/agents/qa", withIntermediateDirectories: true)
            put(folder + "/agents/qa/AGENTS.md", "---\nname: QA\nslug: qa\n---\n\nCheck it.\n")
            do { try body(t, RoleFiles(folder: folder, role: "qa")!, folder) } catch { t.fail("threw: \(error)") }
        }
    }
    static func put(_ path: String, _ text: String) { put(path, Data(text.utf8)) }
    static func put(_ path: String, _ data: Data) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        _ = FileManager.default.createFile(atPath: path, contents: data)
    }
    static func refused(_ body: () throws -> Void) -> String? {
        do { try body(); return nil } catch let refusal as RoleFiles.Refusal { return refusal.description } catch { return "another error: \(error)" }
    }

    static let suite = TestSuite("lampd: a role's files", listed + reached + read)

    static let listed: [TestCase] = [
        TestCase("instruction-file-date.test.ts :5 uses recorded creation until a modification date exists") { t in
            let made = ISO8601DateFormatter().date(from: "2026-11-01T12:00:00Z")!
            func label(_ f: RoleBundle.File?) -> String { RoleBundle.dateLabel(f) { ISO8601DateFormatter().string(from: $0) } }
            t.expectEqual(label(.init(path: "a", size: 1, createdAt: made, binary: false)), "Date created 2026-11-01T12:00:00Z")
            t.expectEqual(label(.init(path: "a", size: 1, updatedAt: made.addingTimeInterval(86_400), createdAt: made, binary: false)), "Last updated 2026-11-02T12:00:00Z")
        },
        // theirs: ui/src/pages/agent-detail/instruction-file-date.test.ts › Identity file dates › does not fabricate dates for old or invalid metadata
        TestCase("instruction-file-date.test.ts :10 does not fabricate dates for old or invalid metadata") { t in
            t.expectEqual(RoleBundle.dateLabel(nil) { "\($0)" }, "Date unavailable")
            t.expectEqual(RoleBundle.dateLabel(.init(path: "a", size: 1, binary: false)) { "\($0)" }, "Date unavailable")
        },
        // theirs: server/src/__tests__/agent-instructions-service.test.ts › agent instructions service › returns actual modification dates without inventing creation dates
        files("agent-instructions-service.test.ts :75 returns actual modification dates without inventing creation dates") { t, f, folder in
            let at = Date(timeIntervalSince1970: 1_700_000_000)
            try FileManager.default.setAttributes([.modificationDate: at], ofItemAtPath: folder + "/agents/qa/AGENTS.md")
            let file = try f.list().first
            t.expectEqual(file?.updatedAt, at)
            t.expectNil(file?.createdAt)
        },
        // theirs: server/src/__tests__/agent-instructions-service.test.ts › agent instructions service › lists external bundles containing large binary assets
        files(":89 lists bundles containing large binary assets, and reads the text beside them") { t, f, folder in
            put(folder + "/agents/qa/large.bin", Data(repeating: 0, count: RoleBundle.maxBytes + 1))
            put(folder + "/agents/qa/small.bin", Data([0x41, 0x00, 0x42]))
            put(folder + "/agents/qa/latin.txt", Data([0x63, 0x61, 0x66, 0xe9]))
            let list = try f.list()
            t.expectEqual(list.map(\.path), ["AGENTS.md", "large.bin", "latin.txt", "small.bin"])
            t.expectEqual(list.map(\.binary), [false, true, true, true])
            t.expectEqual(list[1].size, RoleBundle.maxBytes + 1)
            t.expectEqual(f.instructions(), "Check it.")
        },
        // theirs: server/src/__tests__/agent-instructions-service.test.ts › agent instructions service › filters junk files, dependency bundles, and python caches from bundle listings and exports
        files(":224 filters junk files, dependency bundles, and python caches from bundle listings") { t, f, folder in
            for path in [".gitignore", "docs/TOOLS.md", ".DS_Store", "Thumbs.db", "Desktop.ini", ".git/HEAD", "node_modules/pkg/index.js", "venv/lib.py", ".venv/x",
                         "__pycache__/x.pyc", ".nox/x", ".tox/x", ".pytest_cache/x", ".ruff_cache/x", "docs/module.pyc", "docs/._TOOLS.md", "python/__pycache__/module.cpython-313.pyc", ".pytest_cache/README.md", "docs/module.pyo", "docs/.DS_Store", ".lampboard/state"] {
                put(folder + "/agents/qa/" + path, "x")
            }
            t.expectEqual(try f.list().map(\.path), ["AGENTS.md", ".gitignore", "docs/TOOLS.md"])
        },
        // theirs: server/src/__tests__/agent-instructions-service.test.ts › agent instructions service › recovers a managed bundle from disk when bundle config metadata is missing
        // theirs: server/src/__tests__/agent-instructions-service.test.ts › agent instructions service › prefers the managed bundle on disk when managed metadata points at a stale root
        // theirs: server/src/__tests__/agent-instructions-service.test.ts › agent instructions service › recovers the managed bundle when stale root metadata is present but mode is missing
        files(":288, :319, :443 the files are what is on the disk: nothing else says which they are") { t, f, folder in
            try FileManager.default.removeItem(atPath: folder + "/agents/qa/AGENTS.md")
            t.expectEqual(try f.list(), [])
            t.expectNil(f.preamble())
            put(folder + "/agents/qa/AGENTS.md", "Again.")
            t.expectEqual(f.instructions(), "Again.")
            t.expectEqual(try RoleFiles(folder: folder, role: "gone")!.list(), [])
        },
    ]

    static let reached: [TestCase] = [
        // theirs: server/src/__tests__/agent-instructions-service.test.ts › agent instructions service › records creation on new unversioned supporting files, then modification on updates
        // theirs: server/src/__tests__/agent-instructions-service.test.ts › agent instructions service › heals stale managed metadata when writing bundle files
        files(":62, :361 a file written is there, whole, with its folders; written again it is the new one") { t, f, _ in
            try f.write("docs/deep/NOTES.md", "one")
            t.expectEqual(try f.read("docs/deep/NOTES.md"), Data("one".utf8))
            try f.write("docs/deep/NOTES.md", "two")
            t.expectEqual(try f.read("docs/deep/NOTES.md"), Data("two".utf8))
            t.expectNotNil(try f.list().last?.updatedAt)
        },
        // theirs: server/src/__tests__/agent-instructions-service.test.ts › agent instructions service › rejects reserved paths while initializing an unconfigured managed bundle
        files(":101 rejects reserved paths, and every way out of the folder; nothing is written") { t, f, folder in
            for path in ["", "/etc/passwd", "C:x", "c:\\x", "../cto/AGENTS.md", "a/../../x", "./x", "a//b", "a/", "a\\b", ".lampboard/state", ".LAMPBOARD.yaml", "node_modules/x", "docs/node_modules/pkg/x", ".git/config", String(repeating: "a/", count: 256) + "a",
                         "a\u{0}b", "a\nb", "../\u{301}evil.md", "/\u{301}etc", "a/..\u{2f}\u{301}b", "a\\\u{301}b", "a/\u{301}/../../x", "a\u{7f}b", "x/\u{20dd}/../y", "__pycache__/x", ".DS_Store", String(repeating: "a", count: 513)] {
                t.expectNotNil(refused { try f.write(path, "x") }, path.debugDescription)
                t.expectNotNil(refused { _ = try f.read(path) }, path.debugDescription)
                t.expectNotNil(refused { try f.delete(path) }, path.debugDescription)
            }
            t.expectNil(RoleBundle.problem(String(repeating: "a/", count: 255) + "ab"), "512 is a path")
            t.expectEqual(RoleBundle.problem(String(repeating: "a/", count: 256) + "a"), "a file has a path")
            t.expectEqual(RoleBundle.problem("docs/node_modules/pkg/x"), "docs/node_modules/pkg/x is not a file a role keeps")
            t.expectEqual(try FileManager.default.contentsOfDirectory(atPath: folder + "/agents"), ["qa"])
            t.expectEqual(try FileManager.default.contentsOfDirectory(atPath: folder + "/agents/qa"), ["AGENTS.md"])
        },
        // theirs: server/src/__tests__/agent-instructions-service.test.ts › agent instructions service › rejects instruction symlinks for immutable runner snapshots without changing legacy exports
        files(":265 a link is no file of the role's: not listed, not read, not written through, not removed") { t, f, folder in
            put(folder + "/secret", "s")
            let base = folder + "/agents/qa"
            try FileManager.default.createSymbolicLink(atPath: base + "/link.md", withDestinationPath: folder + "/secret")
            try FileManager.default.createSymbolicLink(atPath: base + "/out", withDestinationPath: folder)
            t.expectEqual(try f.list().map(\.path), ["AGENTS.md"])
            for path in ["link.md", "out/secret", "out/new.md"] {
                t.expectNotNil(refused { _ = try f.read(path) }, path)
                t.expectNotNil(refused { try f.write(path, "x") }, path)
                t.expectNotNil(refused { try f.delete(path) }, path)
            }
            t.expectEqual(try? String(contentsOfFile: folder + "/secret", encoding: .utf8), "s")
            t.expect(!FileManager.default.fileExists(atPath: folder + "/new.md"), "nothing outside")
            // The role's own folder, or agents itself, a link to another place.
            try FileManager.default.createSymbolicLink(atPath: folder + "/agents/cto", withDestinationPath: folder)
            let cto = RoleFiles(folder: folder, role: "cto")!
            t.expectNotNil(refused { _ = try cto.list() }, "list")
            t.expectNotNil(refused { try cto.write("x.md", "x") }, "write")
            t.expectNil(cto.preamble())
        },
        // theirs: server/src/__tests__/agent-instructions-service.test.ts › agent instructions service › heals stale managed metadata when deleting bundle files
        files(":401 a file removed is gone; the entry stays; what is not there is said") { t, f, _ in
            try f.write("a.md", "x")
            try f.delete("a.md")
            t.expectEqual(try f.list().map(\.path), ["AGENTS.md"])
            t.expectEqual(refused { try f.delete("AGENTS.md") }, "AGENTS.md is what the role is: it goes with the role")
            t.expectEqual(refused { try f.delete("a.md") }, "a.md is not there")
            t.expectEqual(refused { try f.write("AGENTS.md", " \n") }, "a role's AGENTS.md cannot be empty")
            t.expectNotNil(refused { try f.write("big.md", String(repeating: "x", count: RoleBundle.maxBytes + 1)) }, "too large")
            t.expectNotNil(refused { try f.write("AGENTS.md/x", "x") }, "a file is not a folder")
            for twin in ["agents.md", "Agents.MD"] { t.expect(refused { try f.write(twin, "x") }?.contains("is AGENTS.md on some disks") == true, twin); t.expectNotNil(refused { try f.delete(twin) }, twin) }
            try f.write("docs/agents.md", "x")
        },
        TestCase("a role's name is a slug, its team's folder absolute") { t in
            for role in ["", "QA", "../x", "a/b", "a--b", "-a", "a\n"] { t.expectNil(RoleFiles(folder: "/work", role: role), role.debugDescription) }
            t.expectNil(RoleFiles(folder: "work", role: "qa"))
            t.expectEqual(RoleFiles(folder: "/work/", role: "qa")?.root, "/work/agents/qa")
        },
    ]

    static let read: [TestCase] = [
        TestCase("the verbs: an agent lists and reads, and changes nothing; words that would leave the team unreadable are refused, whole") { t in
            let b = RoleKeeperSuite.Bench()
            defer { b.remove() }
            func ask(_ ask: RoleCommand.FileAsk, _ caller: Caller = .person) -> TeamCommand.Output {
                RoleCommand.files(paths: b.paths, project: b.project, role: "qa", ask: ask, caller: caller).output
            }
            /// The file as `role files` names it now.
            func token(_ path: String) -> String? {
                let rows = (try? JSONSerialization.jsonObject(with: Data(ask(.list(json: true)).text.utf8))) as? [[String: Any]]
                return rows?.first { $0["path"] as? String == path }?["token"] as? String
            }
            let agent = Caller.agent("x"), entry = b.folder + "/agents/qa/AGENTS.md"
            let was = try? String(contentsOfFile: entry, encoding: .utf8)
            t.expectEqual(ask(.write("a.md", Data("x".utf8))).code, 0)
            for change in [RoleCommand.FileAsk.write("a.md", Data("y".utf8)), .write("b.md", Data("y".utf8)), .write("AGENTS.md", Data("y".utf8)), .remove("a.md")] {
                let out = ask(change, agent)
                t.expectEqual(out.code, 2); t.expect(out.text.contains("are the person's to change"), out.text)
            }
            t.expectEqual(try? String(contentsOfFile: b.folder + "/agents/qa/a.md", encoding: .utf8), "x")
            t.expect(!FileManager.default.fileExists(atPath: b.folder + "/agents/qa/b.md"))
            t.expectEqual(ask(.list(json: false), agent).code, 0)
            t.expectEqual(ask(.read("a.md"), agent).code, 0)
            for text in ["no header", "---\nname: Other\nslug: other\n---\n\nx\n", "---\nname: QA\nslug: qa\nreportsTo: nobody-there\n---\n\nx\n"] {
                let out = ask(.write("AGENTS.md", Data(text.utf8), expect: token("AGENTS.md")))
                t.expectEqual(out.code, 2, text)
                t.expect(out.text.hasPrefix("nothing was written: "), out.text)
            }
            t.expectEqual(try? String(contentsOfFile: entry, encoding: .utf8), was)
            t.expectEqual(ask(.write("AGENTS.md", Data((was! + "\nMore.\n").utf8), expect: token("AGENTS.md"))).code, 0)
            t.expectNotNil(TeamFolder.check(folder: b.folder).team)
            // A team that is wrong already may be mended.
            try? "broken".write(toFile: entry, atomically: true, encoding: .utf8)
            t.expectEqual(ask(.write("AGENTS.md", Data(was!.utf8), expect: token("AGENTS.md"))).code, 0)
            t.expectNotNil(TeamFolder.check(folder: b.folder).team)
            // As it was read, and no other: another's words since, another file's token, or none.
            let read = token("a.md")
            t.expectEqual(ask(.write("a.md", Data("theirs".utf8), expect: read)).code, 0)
            for stale in [read, token("AGENTS.md"), "none", "c1:0", nil] {
                let out = ask(.write("a.md", Data("mine".utf8), expect: stale))
                t.expectEqual(out.code, 3, stale ?? "-"); t.expect(out.text.hasPrefix("a.md") == false && out.text.contains("read"), out.text)
                t.expectEqual(ask(.remove("a.md", expect: stale)).code, 3, stale ?? "-")
            }
            t.expectEqual(try? String(contentsOfFile: b.folder + "/agents/qa/a.md", encoding: .utf8), "theirs")
            let same = ask(.write("a.md", Data("theirs".utf8)))
            t.expectEqual(same.code, 0, "the same words are no change of anybody's"); t.expectEqual(same.text, "a.md is that already")
            t.expectEqual(ask(.write("new.md", Data("n".utf8), expect: "c1:0")).code, 3, "what was read is not there")
            t.expectEqual(ask(.write("new.md", Data("n".utf8), expect: "none")).code, 0)
            t.expectEqual(ask(.remove("a.md")).code, 3, "unread, it is not taken away")
            t.expectEqual(ask(.remove("a.md", expect: token("a.md"))).code, 0)
            t.expect(!FileManager.default.fileExists(atPath: b.folder + "/agents/qa/a.md"))
        },
        files("what a fresh session begins with: the instructions without their header, and the other files by name") { t, f, _ in
            t.expectEqual(f.preamble(), "Who you are (agents/qa/AGENTS.md):\n\nCheck it.")
            try f.write("docs/TOOLS.md", "x")
            t.expect(f.preamble()?.hasSuffix("to read when you need them: docs/TOOLS.md") == true, f.preamble() ?? "")
            try f.write("AGENTS.md", "No header.\n---\nStill text.")
            t.expectEqual(f.instructions(), "No header.\n---\nStill text.")
            try f.write("AGENTS.md", "---\nname: x\n---\n")
            t.expectNil(f.preamble(), "a header alone is no instructions")
        },
        files("a change of any text a role reads is another fingerprint: its own, its files', the project's; another role's is not") { t, f, folder in
            func print() -> String? { RoleFiles.fingerprint(folder: folder, role: "qa") }
            var seen: [String?] = [print()]
            func changed(_ what: String) { t.expect(!seen.contains(print()), what); seen.append(print()) }
            try f.write("AGENTS.md", "Another."); changed("AGENTS.md")
            try f.write("docs/T.md", "x"); changed("a new file")
            try f.write("docs/T.md", "y"); changed("its text")
            try f.write("docs/U.md", "y"); try f.delete("docs/T.md"); changed("its name")
            put(folder + "/CLAUDE.md", "p"); changed("the project's")
            put(folder + "/agents/cto/AGENTS.md", "x")
            t.expectEqual(print(), seen.last!, "another role's")
            t.expectNil(RoleFiles.fingerprint(folder: folder + "/nowhere", role: "qa"))
        },
    ]
}
