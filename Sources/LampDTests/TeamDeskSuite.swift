import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit
#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif

/// T-L21, T-L23, T-I02, T-I03: the one door to a team's files — what was read is what is
/// changed, every change is kept, and only the person's. Paperclip's lifecycle.test.ts,
/// agent-configuration-revision.test.ts, agent-configuration-save.test.ts,
/// agent-instruction-revisions.test.ts, agent-instruction-save-history.test.ts,
/// agent-instructions-routes.test.ts and agent-permissions-routes.test.ts.
enum TeamDeskSuite {

    typealias Bench = RoleKeeperSuite.Bench
    typealias Edit = TeamDesk.Edit

    static func bench(_ name: String, _ body: @escaping (Assertions, Bench, TeamDesk) throws -> Void) -> TestCase {
        TestCase(name) { t in
            let b = Bench()
            defer { b.remove() }
            do { try body(t, b, desk(b)) } catch { t.fail("threw: \(error)") }
        }
    }

    static func desk(_ b: Bench) -> TeamDesk { TeamDesk(paths: b.paths, folder: b.folder, now: { b.now }) }
    static let entry = "agents/qa/AGENTS.md", note = "agents/qa/notes.md"
    static func text(_ b: Bench, _ path: String) -> String? { try? String(contentsOfFile: b.folder + "/" + path, encoding: .utf8) }
    static func put(_ b: Bench, _ path: String, _ text: String) { RoleFilesSuite.put(b.folder + "/" + path, text) }
    static func no(_ body: () throws -> Void) -> TeamDesk.Refusal? { do { try body(); return nil } catch let r as TeamDesk.Refusal { return r } catch { return .init("another error: \(error)") } }
    /// `AGENTS.md` with another last line.
    static func words(_ b: Bench, _ line: String, _ path: String = entry) -> String { (text(b, path) ?? "").trimmed + "\n" + line + "\n" }
    static func rows(_ b: Bench) -> [TeamSave] { (try? Store.open(b.paths).read { try $0.all(TeamSave.self, order: "seq") }) ?? [] }
    static func lampd(_ b: Bench, _ words: [String], input: String? = nil, agent: Bool = false) -> (code: Int32, out: String, err: String) {
        guard let binary = ProcessInfo.processInfo.environment["LAMPD_BIN"] else { return (99, "", "no LAMPD_BIN") }
        let process = Process(), out = Pipe(), err = Pipe(), stdin = Pipe()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = words
        var environment = ["HOME": b.paths.home, "PATH": b.probe.bin + ":/usr/bin:/bin", "LAMPBOARD_HOME": b.paths.home].merging(b.environment) { $1 }
        if agent { environment["CLAUDECODE"] = "1" }
        process.environment = environment
        process.standardOutput = out; process.standardError = err; process.standardInput = stdin
        do { try process.run() } catch { return (98, "", "\(error)") }
        // One refused before it reads says so, and leaves its input unread.
        if let input { try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8)) }
        try? stdin.fileHandleForWriting.close()
        let o = out.fileHandleForReading.readDataToEndOfFile(), e = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: o, as: UTF8.self), String(decoding: e, as: UTF8.self))
    }

    static let suite = TestSuite("lampd: a team's files", tokens + stale + saves + restores + cut + agents + prepared + commands)

    // MARK: what they are

    static let tokens: [TestCase] = [
        // theirs: server/src/__tests__/agent-configuration-revision.test.ts › agent configuration revisions and redactions › keys revisions with the private instance secret while detecting hidden credential edits
        // theirs: server/src/__tests__/agent-configuration-revision.test.ts › agent configuration revisions and redactions › uses a signing key rotated in place without restarting the process
        bench("agent-configuration-revision.test.ts :20, :31 what the files are is under this machine's key: another key is another token, read each time; the old key again, the old token") { t, b, d in
            let first = try d.token()
            t.expect(first.hasPrefix("t1:") && first.count == 67, first)
            let path = b.paths.stateDirectory + "/role-proof.key", key = FileManager.default.contents(atPath: path)!
            try Data(repeating: 7, count: 32).write(to: URL(fileURLWithPath: path))
            t.expect(try d.token() != first)
            try key.write(to: URL(fileURLWithPath: path))
            t.expectEqual(try d.token(), first)
            t.expectEqual(try d.read().token, first)
        },
        // theirs: server/src/__tests__/agent-configuration-revision.test.ts › agent configuration revisions and redactions › normalizes raw and presented rows and ignores live bookkeeping
        bench("agent-configuration-revision.test.ts :46 any file of the team's is in it, by its place and its bytes; what is live, what is nobody's and the rest of the project are not") { t, b, d in
            var seen: [String] = [try d.token()]
            func changed(_ what: String) throws { let now = try d.token(); t.expect(!seen.contains(now), what); seen.append(now) }
            put(b, entry, words(b, "More.")); try changed("a role's words")
            put(b, ".lampboard.yaml", words(b, "# c", ".lampboard.yaml")); try changed("the sidecar")
            put(b, "TEAM.md", words(b, "x", "TEAM.md")); try changed("TEAM.md")
            put(b, note, "a"); try changed("another file of a role's")
            put(b, note, "b"); try changed("its bytes")
            put(b, "agents/qa/other.md", "b"); try FileManager.default.removeItem(atPath: b.folder + "/" + note); try changed("its name")
            RoleFilesSuite.put(b.folder + "/skills/x/run.bin", Data([0, 1])); try changed("what is no text")
            t.expectNil(d.disk()["skills/x/run.bin"]?.text)
            RoleFilesSuite.put(b.folder + "/skills/x/latin.txt", Data([0x63, 0xE9])); try changed("what is no UTF-8")
            t.expectNil(d.disk()["skills/x/latin.txt"]?.text)
            RoleFilesSuite.put(b.folder + "/skills/x/run.bin", Data([0, 2])); try changed("its bytes too")
            _ = b.ask(.pause, "qa"); b.later(60)
            put(b, "README.md", "x"); put(b, "src/a.md", "x"); put(b, "agents/qa/.git/HEAD", "x"); put(b, "agents/.DS_Store", "x")
            t.expectEqual(try d.token(), seen.last!, "none of these is the team's configuration")
            put(b, "projects/one/PROJECT.md", "x"); try changed("starter work")
            put(b, "projects/one/PROJECT.md", "y"); try changed("its words")
            let link = b.folder + "/agents/qa/link.md"
            try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "/etc/hostname"); try changed("a link, which is not followed")
            t.expectNil(d.disk()["agents/qa/link.md"]?.text)
            try FileManager.default.removeItem(atPath: link)
            try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "/etc/passwd"); try changed("where it points")
        },
        bench("a large file is told apart by its size and its time, and is never read") { t, b, d in
            let path = b.folder + "/agents/qa/big.md"
            RoleFilesSuite.put(path, Data(repeating: 65, count: TeamFormat.maxFileBytes + 1))
            let first = try d.token()
            t.expectNil(d.disk()["agents/qa/big.md"]?.text)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: path)
            t.expect(try d.token() != first)
            RoleFilesSuite.put(b.folder + "/agents/qa/edge.md", Data(repeating: 65, count: TeamFormat.maxFileBytes))
            t.expectEqual(d.disk()["agents/qa/edge.md"]?.text?.utf8.count, TeamFormat.maxFileBytes)
        },
    ]

    // MARK: what was read

    static let stale: [TestCase] = [
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › fences YAML saves under the write lock without treating runtime bookkeeping as an edit
        // theirs: server/src/__tests__/agent-configuration-save.test.ts › agent configuration save latency › saves a roster connection edit without a runtime probe and rejects a stale retry
        bench("lifecycle.test.ts :90, agent-configuration-save.test.ts :211 saved against what was read; again with the same reading it is refused, and nothing of it is written; a role's life is no edit") { t, b, d in
            let read = try d.token()
            _ = b.ask(.pause, "qa")
            let receipt = try d.commit(Edit(write: [note: "one"], expect: read), by: "person", source: "apply")
            t.expectEqual(receipt.seq, 1)
            t.expectEqual(receipt.token, try d.token())
            let refusal = no { try d.commit(Edit(write: [note: "two", "agents/qa/x.md": "x"], expect: read), by: "person", source: "apply") }
            t.expectEqual(refusal?.stale, true)
            t.expect(refusal?.description.contains("changed since you read them") == true)
            t.expectEqual(text(b, note), "one")
            t.expectNil(text(b, "agents/qa/x.md"))
            t.expectEqual(rows(b).count, 1)
            t.expectEqual(try d.commit(Edit(write: [note: "two"], expect: receipt.token), by: "person", source: "apply").seq, 2)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › rejects an outdated configuration snapshot under the write lock
        // theirs: ui/src/lib/agent-configuration/save.test.ts › complete agent configuration › does not undo a concurrent change to an unedited resource section
        // theirs: ui/src/lib/agent-configuration/save.test.ts › complete agent configuration › checks the entire plan before making any writes
        bench("lifecycle.test.ts :81, save.test.ts :248, :269 with the files as they were read: one of those it changes that is another by now refuses all of it; one it leaves alone keeps the other's change") { t, b, d in
            let base = d.disk().compactMapValues(\.text)
            put(b, "agents/cto/AGENTS.md", words(b, "By another.", "agents/cto/AGENTS.md"))
            // Sent whole, as a sheet sends it: what it did not change is what it read, and stays another's.
            var mine = base
            mine[entry] = words(b, "Mine.")
            let refusal = no { try d.commit(Edit(write: mine, base: base), by: "person", source: "apply") }
            t.expectEqual(refusal?.stale, true, "the CTO's words would be written over with what they were")
            t.expect(refusal?.description.hasPrefix("agents/cto/AGENTS.md changed") == true, refusal?.description ?? "")
            t.expect(text(b, entry)?.contains("Mine.") == false, "nothing of it")
            t.expectEqual(try d.commit(Edit(write: [entry: mine[entry]!], base: base), by: "person", source: "apply").changed, true)
            t.expect(text(b, "agents/cto/AGENTS.md")?.contains("By another.") == true)
            // One that was not there is not written over, one that went is not brought back.
            put(b, note, "by another")
            t.expectEqual(no { try d.commit(Edit(write: [note: "mine"], base: [:]), by: "person", source: "apply") }?.stale, true)
            try FileManager.default.removeItem(atPath: b.folder + "/" + note)
            t.expectEqual(no { try d.commit(Edit(write: [note: "mine"], base: [note: "by another"]), by: "person", source: "apply") }?.stale, true)
            t.expectEqual(try d.commit(Edit(write: [note: "mine"], base: [:]), by: "person", source: "apply").changed, true)
        },
        // theirs: server/src/__tests__/agent-instruction-revisions.test.ts › canonical instruction revisions › requires a matching initial content token and serializes competing saves
        bench("agent-instruction-revisions.test.ts :228 of eight saves of the same reading at once, one is saved and the others are told") { t, b, d in
            let read = try d.token()
            let lock = NSLock()
            var saved = 0, refused = 0
            DispatchQueue.concurrentPerform(iterations: 8) { n in
                do { _ = try desk(b).commit(Edit(write: [note: "\(n)"], expect: read), by: "person", source: "apply"); lock.lock(); saved += 1; lock.unlock() }
                catch { lock.lock(); if (error as? TeamDesk.Refusal)?.stale == true { refused += 1 }; lock.unlock() }
            }
            t.expectEqual([saved, refused], [1, 7])
            t.expectEqual(rows(b).count, 1)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › rejects identity, accounting, and unknown fields through every configuration entry point
        // theirs: server/src/__tests__/agent-instructions-routes.test.ts › agent instructions bundle routes › requires a base revision and rejects client-supplied responsible identity
        bench("lifecycle.test.ts :1057, agent-instructions-routes.test.ts :696 a field it does not know, or a path that is not the team's, changes nothing") { t, b, d in
            for field in ["by", "author", "state", "spent", "role", "expects"] {
                t.expect((try? JSONDecoder().decode(TeamCommand.Change.self, from: Data(#"{"files":{},"\#(field)":"x"}"#.utf8))) == nil, field)
            }
            let whole = try JSONDecoder().decode(TeamCommand.Change.self, from: Data(#"{"files":{"a":"b"},"remove":["qa"],"directorSession":"s","base":{"a":"c"},"expect":"t"}"#.utf8))
            t.expectEqual(whole, TeamCommand.Change(files: ["a": "b"], remove: ["qa"], directorSession: "s", base: ["a": "c"], expect: "t"))
            t.expectEqual(try JSONDecoder().decode(TeamCommand.Change.self, from: JSONEncoder().encode(whole)), whole)
            for path in ["../x.md", "/etc/x.md", "agents/../../x.md", ""] { t.expect(no { try d.commit(Edit(write: [path: "x"]), by: "person", source: "apply") }?.description.contains("not a path inside") == true, path) }
            t.expectEqual(rows(b).count, 0)
        },
        // theirs: ui/src/lib/agent-configuration-yaml.test.ts › agent configuration YAML › rejects %s before saving
        // theirs: ui/src/lib/agent-configuration/save.test.ts › compact agent configuration › validates references before applying any core changes
        // theirs: ui/src/lib/agent-configuration/save.test.ts › compact agent configuration › rejects explicit deletion of read-only instruction files before any writes
        bench("agent-configuration-yaml.test.ts :37, save.test.ts :400, :474 words that would leave the team with problems are refused whole, with each problem") { t, b, d in
            for bad in ["mode: [", "mode: org\n\tx: y", ""] { t.expect(no { try d.commit(Edit(write: [".lampboard.yaml": bad, note: "x"]), by: "person", source: "apply") } != nil, bad) }
            let refusal = no { try d.commit(Edit(write: [note: "x", entry: "no header"]), by: "person", source: "apply") }
            t.expect(refusal?.problems.contains { $0.contains(entry) } == true, "\(refusal?.problems ?? [])")
            t.expectEqual(refusal?.stale, false)
            t.expectNil(text(b, note))
            t.expectEqual(rows(b).count, 0)
            t.expect(no { try d.commit(Edit(delete: [entry]), by: "person", source: "apply") } != nil)
            t.expect(no { try d.commit(Edit(retire: ["cto"]), by: "person", source: "apply") } != nil, "qa answers to cto")
        },
        // theirs: ui/src/lib/agent-configuration/save.test.ts › compact agent configuration › keeps explicit empty lists and nulls as real clears
        // theirs: ui/src/lib/agent-configuration/save.test.ts › compact agent configuration › edits individual instruction files and deletes only explicit null entries
        // theirs: ui/src/lib/agent-configuration/save.test.ts › complete agent configuration › preserves omitted fields inside resource updates
        bench("save.test.ts :172, :431, :451 what is not named is left, what is named and empty is emptied, what is named to go goes") { t, b, d in
            put(b, note, "a"); put(b, "agents/qa/two.md", "b"); put(b, "agents/qa/three.md", "c")
            let was = text(b, entry)
            try d.commit(Edit(write: [note: ""], delete: ["agents/qa/two.md"]), by: "person", source: "apply")
            t.expectEqual(text(b, note), "")
            t.expectNil(text(b, "agents/qa/two.md"))
            t.expectEqual(text(b, "agents/qa/three.md"), "c")
            t.expectEqual(text(b, entry), was)
            t.expectEqual(try d.save(1).files.map(\.path), [note, "agents/qa/two.md"])
        },
        bench("a script that a reading holds empty is not written over with nothing; a markdown file may be emptied") { t, b, d in
            put(b, "skills/x/run.sh", "echo hi\n")
            put(b, note, "words")
            t.expectEqual(try d.commit(Edit(write: ["skills/x/run.sh": ""]), by: "person", source: "apply").changed, false)
            t.expectEqual(text(b, "skills/x/run.sh"), "echo hi\n")
            t.expectEqual(try d.commit(Edit(write: [note: ""]), by: "person", source: "apply").changed, true)
            t.expectEqual(text(b, note), "")
        },
    ]

    // MARK: what is kept

    static let saves: [TestCase] = [
        // theirs: server/src/__tests__/agent-instruction-revisions.test.ts › canonical instruction revisions › reads and replaces current bytes using content tokens without storing revisions
        // theirs: server/src/__tests__/agent-instruction-revisions.test.ts › canonical instruction revisions › names the writer, run and save time of the current bytes, never the reader
        bench("agent-instruction-revisions.test.ts :165, :175 a save is on the disk as it is kept, and names who made it; the same words again save nothing and take nothing over") { t, b, d in
            t.expectNil(try d.writer(of: entry), "nobody's save is of these bytes")
            let changed = words(b, "Changed.\r\n☃")
            t.expectEqual(try d.commit(Edit(write: [entry: changed]), by: "person", source: "write", run: "r#1").seq, 1)
            t.expectEqual(text(b, entry), changed)
            b.later(60)
            t.expectEqual(try d.commit(Edit(write: [entry: changed]), by: "lampd", source: "apply").seq, nil)
            let writer = try d.writer(of: entry)
            t.expectEqual(writer?.by, "person"); t.expectEqual(writer?.run, "r#1"); t.expectEqual(writer?.source, "write")
            t.expectEqual(writer?.at.timeIntervalSince1970.rounded(), b.now.addingTimeInterval(-60).timeIntervalSince1970.rounded())
            t.expectEqual(try d.history(path: entry).saves.count, 1)
            put(b, entry, words(b, "Elsewhere."))
            t.expectNil(try d.writer(of: entry), "bytes nobody saved")
        },
        // theirs: server/src/__tests__/agent-instruction-revisions.test.ts › canonical instruction revisions › records an identical save over unrecorded bytes as an adoption, not a save
        bench("agent-instruction-revisions.test.ts :189 the same words over bytes nobody saved are taken note of, and are no save") { t, b, d in
            t.expectEqual(try d.commit(Edit(write: [entry: text(b, entry)!]), by: "person", source: "write").changed, false)
            t.expectEqual(try d.history().saves.count, 0)
            t.expectNil(try d.writer(of: entry))
        },
        // theirs: server/src/__tests__/agent-instruction-revisions.test.ts › canonical instruction revisions › lists every save newest first with its writer and pages through them
        bench("agent-instruction-revisions.test.ts :196 every save newest first with its writer, a page at a time; each content is kept, the oldest too") { t, b, d in
            for (n, by) in ["person", "lampd", "person"].enumerated() { b.later(60); try d.commit(Edit(write: [note: "\(n + 1)"]), by: by, source: "write") }
            try d.commit(Edit(write: ["agents/cto/x.md": "x"]), by: "person", source: "apply")
            t.expectEqual(try d.history().saves.map(\.seq), [4, 3, 2, 1])
            t.expectEqual(try d.history(path: note).saves.map(\.by), ["person", "lampd", "person"])
            t.expectEqual(try d.history(role: "qa").saves.map(\.seq), [3, 2, 1])
            t.expectEqual(try d.history(role: "q").saves.map(\.seq), [], "a role's folder, not its beginning")
            t.expectNil(try d.history().next)
            var pages: [Int] = [], next: Int?
            repeat { let page = try d.history(before: next, limit: 1); t.expectEqual(page.saves.count, 1); pages += page.saves.map(\.seq); next = page.next } while next != nil
            t.expectEqual(pages, [4, 3, 2, 1])
            t.expectEqual(try d.history(limit: 2).next, 3)
            t.expectEqual(try d.history(limit: 4).next, nil, "no page after the last")
            t.expectEqual(try d.history(limit: 0).saves.count, 1, "at least one")
            t.expect(no { _ = try d.history(before: 9) } != nil)
            for n in 1...3 { t.expectEqual(try d.read(note, at: n), "\(n)") }
            t.expectEqual(try d.read(note, at: 4), "3", "as it was then")
            t.expectEqual(try d.save(2).files.map { [$0.path, $0.beforeText ?? "-", $0.afterText ?? "-", "\($0.bytes)"] }, [[note, "1", "2", "1"]])
            t.expect(no { _ = try d.save(5) } != nil)
        },
        // theirs: server/src/__tests__/agent-instructions-routes.test.ts › agent instructions bundle routes › opens a listed save against the current content token
        // theirs: server/src/__tests__/agent-instructions-routes.test.ts › agent instructions bundle routes › exposes scoped history, diff and restore with the server actor
        bench("agent-instructions-routes.test.ts :664, :680 what a save changed, and what is between two; of a path it did not touch, or a save that is not there, it is said") { t, b, d in
            try d.commit(Edit(write: [note: "a\nb\nc"]), by: "person", source: "write")
            try d.commit(Edit(write: [note: "a\nx\nc"]), by: "person", source: "write")
            try d.commit(Edit(delete: [note]), by: "person", source: "remove")
            func diff(_ from: Int?, _ to: Int) throws -> String { let x = try d.diff(note, from: from, to: to); return x.removed.joined(separator: "|") + " > " + x.added.joined(separator: "|") }
            t.expectEqual(try diff(nil, 2), "b > x")
            t.expectEqual(try diff(1, 2), "b > x")
            t.expectEqual(try diff(2, 1), "x > b")
            t.expectEqual(try diff(1, 1), " > ")
            t.expectEqual(try diff(nil, 3), "a|x|c > ")
            t.expect(no { _ = try d.diff(entry, to: 2) }?.description == "2 did not change \(entry)")
            t.expect(no { _ = try d.diff(note, from: 9, to: 2) } != nil)
            t.expect(no { _ = try d.read(note, at: 3) }?.description == "\(note) was not there at 3")
            t.expect(no { _ = try d.read(entry, at: 2) }?.description.contains("is not kept") == true)
        },
        // theirs: server/src/__tests__/agent-instruction-save-history.test.ts › instruction save history › accepts the latest save from history as the base of the next edit
        bench("agent-instruction-save-history.test.ts :60 what the last save left is what the next one is of") { t, b, d in
            let first = try d.commit(Edit(write: [note: "saved"]), by: "person", source: "write")
            let read = try d.read(note, at: first.seq!)
            t.expectEqual(try d.commit(Edit(write: [note: "edited"], expect: first.token, base: [note: read]), by: "person", source: "write").changed, true)
        },
        // theirs: server/src/__tests__/agent-instruction-save-history.test.ts › instruction save history › keeps the first run as the writer when a later run collects the same bytes
        bench("agent-instruction-save-history.test.ts :71 what somebody changed on the disk is one change, kept before the next save, with nobody's name; found again it is none") { t, b, d in
            try d.commit(Edit(write: [note: "one"]), by: "person", source: "write")
            put(b, note, "on the disk")
            try d.commit(Edit(write: ["agents/cto/x.md": "x"]), by: "person", source: "apply")
            t.expectEqual(rows(b).map { "\($0.by) \($0.source)" }, ["person write", "disk disk", "person apply"])
            t.expectEqual(try d.save(2).files.map { [$0.path, $0.beforeText ?? "-", $0.afterText ?? "-"] }, [[note, "one", "on the disk"]])
            t.expectEqual(try d.save(3).files.map(\.path), ["agents/cto/x.md"], "it is not in the next one")
            try d.commit(Edit(write: ["agents/cto/x.md": "y"]), by: "person", source: "apply")
            t.expectEqual(rows(b).count, 4)
            // A save that is refused keeps what it found all the same.
            put(b, note, "again")
            t.expect(no { try d.commit(Edit(write: [entry: "no header"]), by: "person", source: "apply") } != nil)
            t.expectEqual(rows(b).last?.by, "disk")
        },
        // theirs: server/src/__tests__/agent-instruction-revisions.test.ts › canonical instruction revisions › rejects invalid content, symlinks, traversal and external bundles without changing canonical bytes
        TestCase("agent-instruction-revisions.test.ts :322 no save through a link, out of the folder, of what is no text or too large; nothing is kept of it") { t in
            let b = Bench()
            defer { b.remove() }
            func ask(_ path: String, _ data: Data, _ expect: String? = "none") -> TeamCommand.Output {
                RoleCommand.files(paths: b.paths, project: b.project, role: "qa", ask: .write(path, data, expect: expect), caller: .person).output
            }
            for path in ["../AGENTS.md", "/etc/passwd", "a/../AGENTS.md", "a\\b", "a//b"] { t.expectEqual(ask(path, Data("x".utf8)).code, 2, path) }
            t.expectEqual(ask("a.md", Data([0xFF])).code, 2)
            t.expectEqual(ask("a.md", Data([0x41, 0])).code, 2)
            t.expectEqual(ask("a.md", Data(repeating: 65, count: RoleBundle.maxBytes + 1)).code, 2)
            t.expectEqual(ask("a.md", Data(repeating: 65, count: RoleBundle.maxBytes)).code, 0)
            let home = b.folder + "/agents/qa"
            try? FileManager.default.createSymbolicLink(atPath: home + "/l.md", withDestinationPath: "/tmp/outside-\(UUID().uuidString)")
            t.expectEqual(ask("l.md", Data("x".utf8)).code, 2)
            try? FileManager.default.createSymbolicLink(atPath: home + "/d", withDestinationPath: b.paths.home)
            t.expectEqual(ask("d/x.md", Data("x".utf8)).code, 2)
            t.expect(!FileManager.default.fileExists(atPath: b.paths.home + "/x.md"))
            t.expectEqual(rows(b).count, 1)
        },
    ]

    // MARK: put back

    static let restores: [TestCase] = [
        // theirs: tests/e2e/agent-configuration-revisions.spec.ts › revision restore is an explicit separate save and reloads the restored configuration
        // theirs: ui/src/lib/agent-configuration/save.test.ts › complete agent configuration › requires revision restore to be the only change and never replays history
        bench("agent-configuration-revisions.spec.ts :93 change, change, put back: the files are as they were then, as another change that says so; nothing of the history goes") { t, b, d in
            try d.commit(Edit(write: [entry: words(b, "One."), note: "n1"]), by: "person", source: "apply")
            let one = text(b, entry)
            try d.commit(Edit(write: [entry: words(b, "Two."), "agents/qa/more.md": "m"]), by: "person", source: "apply")
            let out = TeamCommand.restore(paths: b.paths, project: b.project, seq: 1, path: nil, expect: nil, caller: .person, now: b.now)
            t.expectEqual(out.code, 0, out.text)
            t.expectEqual(text(b, entry), one)
            t.expectEqual(text(b, note), "n1")
            t.expectNil(text(b, "agents/qa/more.md"), "what was not there then is not there")
            t.expectEqual(rows(b).map(\.restoredFrom), [nil, nil, 1])
            t.expectEqual(rows(b).last?.source, "restore")
            t.expectEqual(try d.history().saves.map(\.seq), [3, 2, 1])
            let said = TeamCommand.history(paths: b.paths, project: b.project, json: false)
            t.expect(said.text.contains("Restored an earlier version"), said.text)
            t.expect(said.text.contains("Changed qa: instructions"), said.text)
            t.expectEqual(TeamCommand.restore(paths: b.paths, project: b.project, seq: 1, path: nil, expect: nil, caller: .person, now: b.now).text, "nothing to put back: it is as it was")
            t.expectEqual(rows(b).count, 3)
            // One file alone; and back to what the second left.
            t.expectEqual(TeamCommand.restore(paths: b.paths, project: b.project, seq: 2, path: entry, expect: nil, caller: .person, now: b.now).code, 0)
            t.expect(text(b, entry)?.contains("Two.") == true)
            t.expectNil(text(b, "agents/qa/more.md"), "only the one named")
            t.expectEqual(TeamCommand.restore(paths: b.paths, project: b.project, seq: 9, path: nil, expect: nil, caller: .person, now: b.now).code, 2)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › rolls back configuration and its revision when the requested transition fails
        // theirs: tests/e2e/agent-configuration-revisions.spec.ts › stale drafts and invalid commands leave saved configuration unchanged
        bench("lifecycle.test.ts :812, agent-configuration-revisions.spec.ts :7 against another reading, or to a team that would have problems, nothing is put back and nothing is kept") { t, b, d in
            let first = try d.commit(Edit(write: [note: "n1"]), by: "person", source: "apply")
            try d.commit(Edit(write: [note: "n2"]), by: "person", source: "apply")
            t.expectEqual(TeamCommand.restore(paths: b.paths, project: b.project, seq: 1, path: nil, expect: first.token, caller: .person, now: b.now).code, 3)
            t.expectEqual(text(b, note), "n2")
            t.expectEqual(rows(b).count, 2)
            t.expectEqual(TeamCommand.restore(paths: b.paths, project: b.project, seq: 1, path: nil, expect: try d.token(), caller: .person, now: b.now).code, 0)
        },
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › blocks agent-authenticated rollback into process adapter configuration
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › blocks agent-authenticated rollback into local adapter command configuration
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › allows an agent to restore a non-process revision for a process peer
        bench("agent-permissions-routes.test.ts :1102, :1116, :1159 an agent puts nothing back; a restore changes no cap that holds and nothing of what a role may do") { t, b, d in
            t.expectEqual(RoleSwitches.may(paths: b.paths, project: b.project, role: "qa", patch: .init(deny: ["canEditOtherTasks"], propose: false), json: false, caller: .person).code, 0)
            try Store.open(b.paths).write { try RoleCaps.set(b.project, "qa", 50, by: "person", in: $0) }
            try d.commit(Edit(write: [note: "n1"]), by: "person", source: "apply")
            try d.commit(Edit(write: [".lampboard.yaml": text(b, ".lampboard.yaml")!.replacingOccurrences(of: "600000", with: "900000")]), by: "person", source: "apply")
            let no = TeamCommand.restore(paths: b.paths, project: b.project, seq: 1, path: nil, expect: nil, caller: .agent("x"), now: b.now)
            t.expectEqual(no.code, 2); t.expect(no.text.contains("the person's to ask"), no.text)
            t.expectEqual(TeamCommand.restore(paths: b.paths, project: b.project, seq: 1, path: nil, expect: nil, caller: .person, now: b.now).code, 0)
            t.expect(text(b, ".lampboard.yaml")?.contains("900000") == true, "a cap in the files stays as it is now")
            t.expectEqual(try Store.open(b.paths).write { try BudgetBook($0).policies().map(\.amount) }, [50])
            let may = try RoleSwitches.state(paths: b.paths, project: b.project, role: "qa")
            t.expect(!may.proposes && may.overrides == ["canEditOtherTasks": false])
        },
        bench("a role that a restore brings back is in the team again, and one it takes away is ended, as by «Change team»") { t, b, d in
            _ = TeamCommand.apply(paths: b.paths, folder: b.folder, change: nil, now: b.now)
            try d.commit(Edit(write: [note: "n1"]), by: "person", source: "apply")
            let without = TeamDraft(TeamFolder.check(folder: b.folder).team!)
            var draft = without
            draft.roles.removeAll { $0.slug == "qa" }
            t.expectEqual(TeamCommand.apply(paths: b.paths, folder: b.folder, change: .init(files: draft.files(slug: b.project), remove: ["qa"]), now: b.now).code, 0)
            t.expectEqual(TeamsConfig.load(b.paths.teamsFile).projects[b.project]?.roles, ["ceo", "cto"])
            t.expectNil(text(b, entry))
            t.expect(try d.save(2).files.contains { $0.path == entry && $0.afterSha == nil && $0.beforeText != nil }, "what it was is kept")
            let out = TeamCommand.restore(paths: b.paths, project: b.project, seq: 1, path: nil, expect: nil, caller: .person, now: b.now)
            t.expectEqual(out.code, 0, out.text)
            t.expectEqual(TeamsConfig.load(b.paths.teamsFile).projects[b.project]?.roles?.sorted(), ["ceo", "cto", "qa"])
            t.expectEqual(text(b, note), "n1")
        },
    ]

    // MARK: cut short

    static func cutting(_ b: Bench, at mark: String) -> TeamDesk {
        var d = desk(b)
        d.cut = { if $0 == mark { throw LampDError.io("cut") } }
        return d
    }

    static let cut: [TestCase] = [
        // theirs: server/src/__tests__/agent-instruction-revisions.test.ts › canonical instruction revisions › does not claim a save when atomic file replacement fails
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › rolls back a root configuration command when dependent records fail
        bench("agent-instruction-revisions.test.ts :235, lifecycle.test.ts :1095 a save that fails before, between or after its files leaves them as they were, and is no save; the next one goes") { t, b, d in
            put(b, note, "old")
            let was = try d.token()
            let edit = Edit(write: [entry: words(b, "New."), note: "new", "agents/qa/z.md": "z"])
            for mark in ["begun", entry, note, "agents/qa/z.md"] {
                t.expect(no { try cutting(b, at: mark).commit(edit, by: "person", source: "apply") } != nil, mark)
                t.expectEqual(try d.token(), was, "cut at \(mark)")
                t.expectEqual(try d.history().saves.filter { $0.state == .saved }.count, 0)
            }
            t.expectEqual(rows(b).map(\.state), [.failed, .failed, .failed, .failed])
            t.expectEqual(try d.commit(edit, by: "person", source: "apply").changed, true)
            t.expectEqual(try d.history().saves.map(\.state), [.saved, .failed, .failed, .failed, .failed], "what came to nothing is said")
            let said = TeamCommand.history(paths: b.paths, project: b.project, json: false).text.components(separatedBy: "\n")
            t.expectEqual(said.filter { $0.contains("Not done: taken back.") }.count, 4)
            t.expectNotNil(no { _ = try d.save(1) }, "nor is it one to go back to")
            t.expectEqual(try d.history(before: 5).saves.map(\.seq), [4, 3, 2, 1])
        },
        bench("killed between the row and the files: what is all there is a save, what is half there is taken back, what is another's by now is left") { t, b, d in
            put(b, note, "old")
            _ = try d.commit(Edit(write: ["agents/cto/x.md": "x"]), by: "person", source: "apply")
            func begin(_ files: [String: String]) throws -> Int {
                try d.locked { store in
                    let before = d.disk(), after = try d.applied(Edit(write: files), to: before)
                    return try d.begin(store, files.keys.sorted(), before, after, [], "person", "apply", nil, nil)
                }
            }
            // All of it landed.
            let whole = try begin([note: "new", "agents/qa/z.md": "z"])
            put(b, note, "new"); put(b, "agents/qa/z.md", "z")
            t.expectEqual(try d.history().saves.map(\.seq), [1], "not read as one yet")
            _ = try d.token()
            t.expectEqual(try d.history().saves.map(\.seq), [whole, 1])
            // Half of it.
            let half = try begin([note: "newer", "agents/qa/z.md": "zz"])
            put(b, note, "newer")
            _ = try d.token()
            t.expectEqual(text(b, note), "new")
            t.expectEqual(text(b, "agents/qa/z.md"), "z")
            t.expectEqual(rows(b).first { $0.seq == half }?.state, .failed)
            // Half of it, and another since.
            _ = try begin([note: "third", "agents/qa/z.md": "third"])
            put(b, note, "somebody's")
            _ = try d.token()
            t.expectEqual(text(b, note), "somebody's")
            t.expectEqual(text(b, "agents/qa/z.md"), "z")
            t.expectEqual(rows(b).filter { $0.state == .writing }.count, 0)
        },
        TestCase("a lampd killed at any moment of a change of the team leaves all of it or none, and the next one goes on") { t in
            let b = Bench()
            defer { b.remove() }
            guard ProcessInfo.processInfo.environment["LAMPD_BIN"] != nil else { return t.fail("LAMPD_BIN is not set") }
            t.expectEqual(lampd(b, ["team", "apply", "--folder", b.folder]).code, 0)
            var landed = 0
            for n in 1...30 {
                let paths = (0..<6).map { "agents/qa/f\($0).md" }
                let change = try? JSONEncoder().encode(TeamCommand.Change(files: Dictionary(uniqueKeysWithValues: paths.map { ($0, "\(n)") })))
                let file = b.probe.root + "/change.json"
                try? change?.write(to: URL(fileURLWithPath: file))
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.arguments = ["-c", "exec \"$LAMPD_BIN\" team apply --folder \"$1\" --files - < \"$2\" >/dev/null 2>&1", "sh", b.folder, file]
                var environment = ["HOME": b.paths.home, "LAMPBOARD_HOME": b.paths.home].merging(b.environment) { $1 }
                environment["LAMPD_BIN"] = ProcessInfo.processInfo.environment["LAMPD_BIN"]
                environment["PATH"] = "/usr/bin:/bin"
                process.environment = environment
                try? process.run()
                usleep(UInt32.random(in: 20_000...300_000))
                kill(process.processIdentifier, SIGKILL)
                process.waitUntilExit()
                do {
                    _ = try desk(b).token()
                    let texts = Set(paths.map { text(b, $0) ?? "-" })
                    t.expectEqual(texts.count, 1, "\(n): \(texts)")
                    if texts == ["\(n)"] { landed += 1 }
                    let last = try desk(b).history(path: paths[0]).saves.first { $0.state == .saved }
                    if let last { t.expectEqual(try desk(b).read(paths[0], at: last.seq), texts.first, "\(n): the history is the disk") }
                    t.expectEqual(rows(b).filter { $0.state == .writing }.count, 0)
                } catch { t.fail("\(n): threw \(error)") }
            }
            t.expect(landed > 0, "some were whole: \(landed)")
            t.expectEqual(lampd(b, ["team", "apply", "--folder", b.folder]).code, 0)
        },
    ]

    // MARK: who

    static let agents: [TestCase] = [
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › blocks agent-authenticated self-updates that set host-executed workspace commands
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › blocks agent-authenticated process adapter %s updates
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › blocks an agent from switching a peer onto the process adapter
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › blocks agent-authenticated host settings for %s
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › blocks agent-supplied %s on native Claude updates
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › blocks an agent from activating inherited host settings by switching onto a local adapter
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › blocks agent-authenticated self-updates that set instructions bundle roots
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › blocks agent-authenticated instructions-path updates
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › rejects accounting fields before applying an agent update: %j
        bench("agent-permissions-routes.test.ts :703, :927, :952, :973, :991, :1038, :1058, :1183, :1206 an agent changes no file of a team that is there: its cap, its permissions, its agent, its machine, its account, another's words, its own, a skill, who is in it") { t, b, d in
            let there = TeamFolder.read(folder: b.folder).files, agent = Caller.agent("x")
            func refused(_ files: [String: String], removing: [String] = [], _ folder: String? = nil) -> String? {
                RoleGate.applyRefusal(paths: b.paths, folder: folder ?? b.folder, files: files, removing: removing, caller: agent)
            }
            let yaml = there[".lampboard.yaml"]!
            for (what, text) in [("cap", yaml.replacingOccurrences(of: "600000", with: "900000")), ("permissions", yaml + "\n# p"), ("account", yaml.replacingOccurrences(of: "account: default", with: "account: work"))] {
                t.expect(text != yaml, what)
                t.expect(refused([".lampboard.yaml": text])?.contains("the person's to change") == true, what)
            }
            for path in [entry, "agents/cto/AGENTS.md", "TEAM.md"] { t.expect(refused([path: there[path]! + "\nmore"]) != nil, path) }
            t.expect(refused(["skills/new/SKILL.md": "x"]) != nil)
            t.expect(refused([:], removing: ["qa"]) != nil)
            t.expectNil(refused(there), "as it is, it is no change")
            t.expectNil(refused([entry: there[entry]!]))
            // By another way to the same folder, or from another folder under its name.
            let link = b.probe.root + "/link/core-exec-team"
            try FileManager.default.createDirectory(atPath: b.probe.root + "/link", withIntermediateDirectories: true)
            try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: b.folder)
            t.expect(refused([entry: "x"], nil ?? link) != nil, "a link to it")
            let other = b.probe.root + "/elsewhere/core-exec-team"
            try FileManager.default.createDirectory(atPath: b.probe.root + "/elsewhere", withIntermediateDirectories: true)
            try FileManager.default.copyItem(atPath: b.folder, toPath: other)
            t.expect(refused(there, nil ?? other) != nil, "another folder would take its place in teams.json")
            let renamed = b.probe.root + "/elsewhere/renamed"
            try FileManager.default.createSymbolicLink(atPath: renamed, withDestinationPath: b.folder)
            t.expect(refused([entry: "x"], renamed) != nil, "the same folder by another name")
            t.expectNil(RoleGate.applyRefusal(paths: b.paths, folder: b.folder, files: ["TEAM.md": "x"], caller: .person))
        },
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › blocks agent-authenticated hires that set instructions bundle config
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › blocks agent-authenticated process adapter commands on %s
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › blocks agent-authenticated local adapter commands on %s
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › rejects agent-supplied Codex host commands before resolving the runner via %s
        TestCase("agent-permissions-routes.test.ts :1074, :1088, :1224, :1318 a proposal carries no command, no folder, no account and no variables: none is a field of a role") { t in
            for field in ["command", "folder", "configDir", "account", "env", "adapterConfig", "instructionsRootPath", "onHired", "maxTurns", "model"] {
                let json = RoleHireSuite.payload.replacingOccurrences(of: "{\"role\"", with: "{\"\(field)\":\"/bin/x\",\"role\"")
                guard case .failure(let problems) = RoleProposal.read(Data(json.utf8), project: "x") else { t.fail(field); continue }
                t.expect(problems.lines.contains("\(field) is not a field of a role"), field)
            }
        },
        bench("G9: an agent's team apply of a team that is not registered is a proposal for the person, the real lampd: nothing registered until their yes; their yes registers it, Not now nothing; an agent may not answer it") { t, b, d in
            func copy(_ name: String) -> String {
                let folder = b.probe.root + "/" + name
                try? FileManager.default.copyItem(atPath: TeamSuite.fixtures + "/core-exec-team", toPath: folder)
                let team = folder + "/TEAM.md"
                try? ((try? String(contentsOfFile: team, encoding: .utf8)) ?? "").replacingOccurrences(of: "slug: core-exec-team", with: "slug: \(name)")
                    .write(toFile: team, atomically: true, encoding: .utf8)
                return folder
            }
            func teams() -> Set<String> { Set(TeamsConfig.load(b.paths.teamsFile).projects.keys) }
            func item(_ name: String) -> RegistroState.Entry? { RegistroStore(paths: b.paths).state().all.last { $0.item.source.via == TeamRegistration.via && $0.item.owner.project == name } }
            let fresh = copy("fresh-team")
            let asked = lampd(b, ["team", "apply", "--folder", fresh], agent: true)
            t.expectEqual(asked.code, 3, asked.out + asked.err)
            t.expect(asked.out.contains("proposed to the person"), asked.out)
            t.expect(!teams().contains("fresh-team"), "nothing registered")
            guard let proposal = item("fresh-team") else { return t.fail("no proposal") }
            t.expectEqual(proposal.item.title, "Register the team fresh-team?")
            t.expectEqual(proposal.item.options.map(\.id), ["register", "not_now"])
            t.expect(proposal.item.detail?.contains("an Org chart under ceo") == true, proposal.item.detail ?? "")
            t.expectEqual(lampd(b, ["team", "apply", "--folder", fresh], agent: true).code, 3, "asked again: the same one")
            t.expectEqual(RegistroStore(paths: b.paths).state().all.filter { $0.item.source.via == TeamRegistration.via }.count, 1)
            let mine = lampd(b, ["item", "answer", "--item", proposal.item.id, "--option", "register", "--device", "mac"], agent: true)
            t.expect(mine.code != 0, mine.out + mine.err)
            t.expect(!teams().contains("fresh-team"))
            let yes = lampd(b, ["item", "answer", "--item", proposal.item.id, "--option", "register", "--device", "mac"])
            t.expectEqual(yes.code, 0, yes.out + yes.err)
            t.expect(teams().contains("fresh-team"), "registered by the person's yes")
            t.expectEqual(item("fresh-team")?.result, "Registered")
            // Not now: nothing.
            let other = copy("other-team")
            _ = lampd(b, ["team", "apply", "--folder", other], agent: true)
            guard let second = item("other-team") else { return t.fail("no second proposal") }
            _ = lampd(b, ["item", "answer", "--item", second.item.id, "--option", "not_now", "--device", "mac"])
            t.expect(!teams().contains("other-team"))
            t.expectEqual(item("other-team")?.result, "Not registered")
            // Changed after it was proposed: the yes registers nothing.
            let late = copy("late-team")
            _ = lampd(b, ["team", "apply", "--folder", late], agent: true)
            guard let third = item("late-team") else { return t.fail("no third proposal") }
            put(b, "../late-team/" + entry, "changed after the proposal\n")
            _ = lampd(b, ["item", "answer", "--item", third.item.id, "--option", "register", "--device", "mac"])
            t.expect(!teams().contains("late-team"), "not what was proposed")
            // The person's own apply registers at once.
            let own = copy("own-team")
            t.expectEqual(lampd(b, ["team", "apply", "--folder", own]).code, 0)
            t.expect(teams().contains("own-team"))
        },
        bench("what an agent wrote on the disk by hand is not registered by it: the director, the shape, the account, who is in the team") { t, b, d in
            _ = TeamCommand.apply(paths: b.paths, folder: b.folder, change: nil, now: b.now)
            func refused() -> String? { RoleGate.applyRefusal(paths: b.paths, folder: b.folder, files: nil, caller: .agent("x")) }
            t.expectNil(refused())
            let yaml = text(b, ".lampboard.yaml")!
            for (a, c) in [("account: default", "account: work"), ("director: ceo", "director: cto")] {
                put(b, ".lampboard.yaml", yaml.replacingOccurrences(of: a, with: c))
                if TeamFolder.check(folder: b.folder).team != nil { t.expect(refused() != nil, c) }
            }
            put(b, ".lampboard.yaml", yaml)
            t.expectNil(refused())
            // Each by itself, as teams.json would come to say it.
            for change in [{ $0.director = "cto" }, { $0.mode = .flat }, { $0.account = "work" }, { $0.roles = ["ceo", "cto", "qa", "gone"] }] as [(inout TeamsConfig.Team) -> Void] {
                let was = TeamsConfig.load(b.paths.teamsFile).projects[b.project]!
                _ = try TeamCommand.updateTeams(b.paths) { change(&$0.projects[b.project]!) }
                t.expect(refused() != nil)
                _ = try TeamCommand.updateTeams(b.paths) { $0.projects[b.project] = was }
                t.expectNil(refused())
            }
        },
        // theirs: server/src/__tests__/agent-instructions-routes.test.ts › agent instructions bundle routes › commits entry bytes through the canonical service with the authenticated actor
        // theirs: server/src/__tests__/agent-instruction-revisions.test.ts › canonical instruction revisions › allows self and board reads without requiring instruction edit permission
        // theirs: server/src/__tests__/agent-instruction-revisions.test.ts › canonical instruction revisions › exposes recorded creation dates and update dates for root and supporting files
        // theirs: server/src/__tests__/agent-instructions-routes.test.ts › agent instructions bundle routes › returns bundle metadata
        // theirs: server/src/__tests__/agent-instructions-routes.test.ts › agent instructions bundle routes › allows agents to read their own instructions bundles
        TestCase("agent-instructions-routes.test.ts :268, :525 an agent reads a role's files, with what each is and who last wrote it, and the whole history; by the real binary it changes none of it") { t in
            let b = Bench()
            defer { b.remove() }
            let p = ["--project", b.project, "--role", "qa"]
            t.expectEqual(lampd(b, ["role", "write"] + p + ["--path", "a.md"], input: "one").code, 0)
            let list = lampd(b, ["role", "files", "--json"] + p, agent: true)
            t.expectEqual(list.code, 0, list.err)
            let rows = (try? JSONSerialization.jsonObject(with: Data(list.out.utf8))) as? [[String: Any]]
            t.expectEqual(rows?.map { $0["path"] as? String }, ["AGENTS.md", "a.md"])
            t.expectEqual(rows?.map { $0["writer"] as? String }, [nil, "person"])
            t.expectEqual(rows?.map { $0["savedAt"] != nil }, [false, true])
            t.expectEqual(rows?.map { $0["updatedAt"] != nil }, [true, true])
            t.expectEqual(lampd(b, ["role", "read"] + p + ["--path", "a.md"], agent: true).out, "one")
            t.expect(lampd(b, ["team", "history", "--project", b.project], agent: true).out.contains("person"))
            t.expect(lampd(b, ["team", "diff", "--project", b.project, "--path", "agents/qa/a.md", "--to", "1"], agent: true).out.contains("+ one"))
            let token = rows?.last?["token"] as? String ?? ""
            t.expect(token.hasPrefix("c1:") && token.count == 35, token)
            let twin = TeamDeskSuite.lampd(b, ["role", "write"] + p + ["--path", "b.md"], input: "one")
            t.expectEqual(twin.code, 0)
            let both = (try? JSONSerialization.jsonObject(with: Data(lampd(b, ["role", "files", "--json"] + p).out.utf8))) as? [[String: Any]]
            t.expectEqual(Set(both?.compactMap { $0["token"] as? String } ?? []).count, 3, "the same words in another file are another")
            for (words, input) in [(["role", "write"] + p + ["--path", "a.md", "--expect", token], "two"), (["role", "remove"] + p + ["--path", "a.md", "--expect", token, "--yes"], nil),
                                   (["team", "restore", "--project", b.project, "--to", "1", "--yes"], nil), (["team", "account", "--name", "work", "--folder", "/tmp"], nil),
                                   (["role", "may"] + p + ["--propose", "on"], nil), (["role", "may"] + p + ["--assign", "project"], nil), (["role", "purge"] + p + ["--yes"], nil),
                                   (["role", "terminate"] + p + ["--yes"], nil), (["role", "duplicate"] + p, nil), (["role", "revise"] + p + ["--note", "x"], nil),
                                   (["role", "draft", "new", "--project", b.project, "--name", "X"], nil), (["role", "test", "--draft", "-"] + p, "{}"), (["resume"], nil),
                                   (["resume", "--project", b.project], nil), (["mac-link"], ""), (["v1-stdio", "--device", "d", "--role", "action"], ""),
                                   (["devices", "add", "--name", "n", "--read", "r", "--action", "a"], nil)] as [([String], String?)] {
                let out = lampd(b, words, input: input, agent: true)
                t.expect(out.code != 0 && (out.err.contains("person") || out.err.contains("your")), "\(words.joined(separator: " ")): \(out.code) \(out.err)")
            }
            t.expectEqual(text(b, "agents/qa/a.md"), "one")
            let change = #"{"files":{"agents/qa/AGENTS.md":"x"}}"#
            let apply = lampd(b, ["team", "apply", "--folder", b.folder, "--files", "-"], input: change, agent: true)
            t.expect(apply.code == 1 && apply.err.contains("the person's to change"), apply.err)
            // The person's, with what they read said on the command line; and with what they did not.
            let mine = ["role", "write"] + p + ["--path", "a.md"]
            t.expectEqual(lampd(b, mine + ["--expect", token], input: "two").code, 0)
            t.expectEqual(lampd(b, mine + ["--expect", token], input: "three").code, 3)
            t.expectEqual(lampd(b, ["role", "remove"] + p + ["--path", "a.md", "--expect", token, "--yes"]).code, 3)
            t.expectEqual(text(b, "agents/qa/a.md"), "two")
            t.expectEqual(lampd(b, ["resume"]).code, 0, "the person's own")
        },
    ]

    // MARK: what it makes of a role being prepared

    static let prepared: [TestCase] = [
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › fences verification when the saved configuration changes
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › agent lifecycle commands › invalidates only changed execution configuration during setup
        bench("lifecycle.test.ts :1030, :1040 a role being prepared, tried or started again is at it anew when what it runs changes: who was at it is not heard; by its words alone, or one that stands, nothing changes") { t, b, d in
            func settings(_ value: String) -> String {
                var draft = TeamDraft(TeamFolder.check(folder: b.folder).team!)
                let i = draft.roles.firstIndex { $0.slug == "qa" }!
                draft.roles[i].settings.permissions = value == "skip" ? .skip : .deny
                return draft.files(slug: b.project)[".lampboard.yaml"]!
            }
            for state in [RoleState.preparing, .verifying, .resuming, .ready, .paused, .pausing, .terminating] {
                let id = "core-exec-team/qa"
                try Store.open(b.paths).write { for table in ["roles", "roleWork"] { try $0.query("DELETE FROM \(table)") } }
                var op = RoleOperation(id: "op", resumeState: .verifying)
                op.hostComplete = true; op.leaseOwner = "me"; op.leaseUntil = b.now.addingTimeInterval(100); op.leaseHolder = .init(bootId: "b", pid: 1); op.attempts = 3; op.retryRequired = true; op.verificationFailures = 2
                op.pendingReason = "p"; op.pendingPasses = 2
                var s = RoleStanding(id: id, state: state, operation: op, updatedAt: b.now)
                s.error = "e"; s.requiredSteps = []
                try b.store.update(id) { _ in s }
                let before = try b.store.standing(id)!
                try d.commit(Edit(write: [entry: words(b, "Words \(state).")]), by: "person", source: "apply")
                t.expectEqual(try b.store.standing(id), before, "\(state): its words")
                // theirs: ui/src/lib/agent-configuration-yaml.test.ts › agent configuration YAML › treats formatting, comments and reordered maps as a no-op
                try d.commit(Edit(write: [".lampboard.yaml": text(b, ".lampboard.yaml")! + "# a comment, \(state)\n"]), by: "person", source: "apply")
                t.expectEqual(try b.store.standing(id), before, "\(state): a comment")
                t.expectEqual(rows(b).last?.changes, [], "kept, and no role's")
                let want = TeamFolder.check(folder: b.folder).team!.role("qa")!.settings.permissions == .skip ? "deny" : "skip"
                try d.commit(Edit(write: [".lampboard.yaml": settings(want)]), by: "person", source: "apply")
                let after = try b.store.standing(id)!
                if [.preparing, .verifying, .resuming].contains(state) {
                    t.expectEqual(after.state, state)
                    t.expectEqual(after.version, before.version + 1, "\(state)")
                    t.expectNil(after.error)
                    t.expectEqual(after.operation.map { $0.id != "op" && !$0.hostComplete && $0.leaseOwner == nil && $0.leaseHolder == nil && $0.attempts == 0 && !$0.retryRequired && $0.verificationFailures == 0 }, true, "\(state)")
                    t.expectNil(after.operation?.pendingReason); t.expectEqual(after.operation?.pendingPasses, 0)
                    t.expectEqual(after.operation?.resumeState, .verifying, "where it goes back to stays")
                    t.expectEqual(before.changed(.complete, .init(version: before.version, owner: "me", operationId: "x"), now: b.now).standing != nil, true, "it would have been done")
                    t.expectEqual(after.changed(.complete, .init(version: before.version, owner: "me", operationId: "x"), now: b.now), .stale)
                } else { t.expectEqual(after, before, "\(state) goes on as it is") }
            }
        },
        bench("the cap that a change of the team changes is the cap that holds, by who said it; one it does not change is left") { t, b, d in
            _ = TeamCommand.apply(paths: b.paths, folder: b.folder, change: nil, now: b.now)
            func caps() throws -> [String] { try Store.open(b.paths).write { try BudgetBook($0).policies().map { "\($0.scope.id) \($0.metric.rawValue) \($0.window.rawValue) \($0.amount) \($0.isActive)" } } }
            t.expectEqual(try caps(), [], "registered, a team says no cap anew")
            var draft = TeamDraft(TeamFolder.check(folder: b.folder).team!)
            let i = draft.roles.firstIndex { $0.slug == "qa" }!
            draft.roles[i].settings.tokens = 123
            let out = TeamCommand.apply(paths: b.paths, folder: b.folder, change: .init(files: draft.files(slug: b.project)), now: b.now)
            t.expect(out.text.contains("qa: cap 123 tokens a week"), out.text)
            // theirs: server/src/__tests__/agent-configuration-save.test.ts › agent configuration save latency › saves model edits against an existing healthy account without a runtime probe
            t.expectEqual(b.probe.calls, [], "saved, nothing is started")
            t.expectEqual(try caps(), ["role:core-exec-team/qa tokens week 123 true"])
            t.expectEqual(try Store.open(b.paths).read { try $0.query("SELECT by FROM budgetLog").first?["by"]?.text }, "person")
            draft.roles[i].settings.tokens = nil
            _ = TeamCommand.apply(paths: b.paths, folder: b.folder, change: .init(files: draft.files(slug: b.project)), now: b.now)
            t.expectEqual(try caps(), ["role:core-exec-team/qa tokens week 0 false"])
        },
    ]

    // MARK: by the real binary

    static let commands: [TestCase] = [
        TestCase("two editors of one team: the second, with what the first left behind, is told and writes nothing; with a new reading it writes") { t in
            let b = Bench()
            defer { b.remove() }
            t.expectEqual(lampd(b, ["team", "apply", "--folder", b.folder]).code, 0)
            func read() -> (token: String, files: [String: String]) {
                let out = lampd(b, ["team", "files", "--folder", b.folder, "--token"])
                let object = (try? JSONSerialization.jsonObject(with: Data(out.out.utf8))) as? [String: Any]
                return (object?["token"] as? String ?? "", object?["files"] as? [String: String] ?? [:])
            }
            func change(_ files: [String: String], _ more: [String: Any] = [:]) -> String {
                var object: [String: Any] = ["files": files]
                object.merge(more) { $1 }
                return String(decoding: (try? JSONSerialization.data(withJSONObject: object)) ?? Data(), as: UTF8.self)
            }
            let one = read(), two = read()
            t.expectEqual(one.token, two.token)
            t.expectEqual(lampd(b, ["team", "apply", "--folder", b.folder, "--files", "-", "--expect", one.token], input: change([note: "first"])).code, 0)
            let late = lampd(b, ["team", "apply", "--folder", b.folder, "--files", "-", "--expect", two.token], input: change([note: "second"]))
            t.expectEqual(late.code, 3); t.expect(late.out.contains("changed since you read them") && late.out.contains("nothing written"), late.out)
            let base = lampd(b, ["team", "apply", "--folder", b.folder, "--files", "-"], input: change([note: "second"], ["base": [String: String]()]))
            t.expectEqual(base.code, 3); t.expect(base.out.contains(note + " changed since"), base.out)
            t.expectEqual(text(b, note), "first")
            t.expectEqual(lampd(b, ["team", "apply", "--folder", b.folder, "--files", "-", "--expect", read().token], input: change([note: "second"])).code, 0)
            t.expectEqual(text(b, note), "second")
            t.expect(lampd(b, ["team", "apply", "--folder", b.folder, "--files", "-"], input: change([note: "x"], ["who": "me"])).err.contains("standard input is not"))
            let files = lampd(b, ["team", "files", "--folder", b.folder])
            t.expect(files.out.hasPrefix("{\""), "without a token it is what it was: the files alone")
            t.expectEqual(((try? JSONSerialization.jsonObject(with: Data(files.out.utf8))) as? [String: String])?[note], "second")
            let restore = lampd(b, ["team", "restore", "--project", b.project, "--to", "1"])
            t.expect(restore.code == 2 && restore.err.contains("--yes"), restore.err)
            t.expectEqual(lampd(b, ["team", "restore", "--project", b.project, "--to", "1", "--yes"]).code, 0)
            t.expectEqual(text(b, note), "first")
            let history = lampd(b, ["team", "history", "--project", b.project, "--json"])
            let rows = ((try? JSONSerialization.jsonObject(with: Data(history.out.utf8))) as? [String: Any])?["changes"] as? [[String: Any]]
            t.expectEqual(rows?.map { $0["seq"] as? Int }, [3, 2, 1])
            t.expectEqual(rows?.first?["restoredFrom"] as? Int, 1)
            t.expectEqual(rows?.first?["summary"] as? String, "Restored an earlier version")
            t.expectEqual(rows?.last?["files"] as? [String], [note])
        },
        TestCase("T-H15 the account a team says is the folder its runs sign in with, on this machine: known, unknown, said later, forgotten") { t in
            let b = Bench()
            defer { b.remove() }
            func entry() -> TeamsConfig.Team? { TeamsConfig.load(b.paths.teamsFile).projects[b.project] }
            func account(_ name: String) -> String {
                var draft = TeamDraft(TeamFolder.check(folder: b.folder).team!)
                draft.account = name
                return TeamCommand.apply(paths: b.paths, folder: b.folder, change: .init(files: draft.files(slug: b.project)), now: b.now).text
            }
            let work = b.probe.root + "/claude-work"
            try? FileManager.default.createDirectory(atPath: work, withIntermediateDirectories: true)
            t.expect(account("work").contains("account work has no folder on this machine: its roles run on the default account"), "said, not guessed")
            t.expectNil(entry()?.configDir)
            t.expect(TeamAccount.set(paths: b.paths, name: "work", folder: b.probe.root + "/nowhere", forget: false, caller: .person).code == 2)
            for (name, folder, forget) in [("default", work, false), ("work", nil, false), ("work", work, true), ("a/b", work, false)] as [(String, String?, Bool)] {
                t.expectEqual(TeamAccount.set(paths: b.paths, name: name, folder: folder, forget: forget, caller: .person).code, 2, name)
            }
            t.expectEqual(TeamAccount.set(paths: b.paths, name: "work", folder: work, forget: false, caller: .agent("x")).code, 2)
            t.expectNil(entry()?.configDir)
            t.expect(TeamAccount.set(paths: b.paths, name: "work", folder: work, forget: false, caller: .person).text.contains("runs of core-exec-team"))
            t.expectEqual(entry()?.configDir, work)
            if case .success(let found) = RoleCommand.config(paths: b.paths, project: b.project, role: "qa") { t.expectEqual(found.config.environment["CLAUDE_CONFIG_DIR"], work) } else { t.fail("no config") }
            t.expect(!account("work").contains("has no folder"))
            t.expectEqual(entry()?.configDir, work)
            // Written by hand in the map: the default one is still nobody's folder, and a folder is a whole path.
            try? Data(#"{"default":"\#(work)","work":"\#(work)","half":"claude-half"}"#.utf8).write(to: URL(fileURLWithPath: TeamAccount.file(b.paths)))
            t.expectEqual(TeamAccount.known(b.paths).keys.sorted(), ["default", "work"])
            t.expect(account("half").contains("account half has no folder on this machine"))
            t.expectNil(entry()?.configDir)
            _ = account("default")
            t.expectNil(entry()?.configDir, "the default one is nobody's folder")
            try? Data(#"{"work":"\#(work)"}"#.utf8).write(to: URL(fileURLWithPath: TeamAccount.file(b.paths)))
            _ = account("work")
            t.expectEqual(entry()?.configDir, work)
            t.expectEqual(TeamAccount.set(paths: b.paths, name: "work", folder: nil, forget: true, caller: .person).code, 0)
            t.expectNil(entry()?.configDir)
            t.expectEqual(TeamAccount.known(b.paths), [:])
            // Set by hand before there was a map, for an account that does not change: left.
            _ = try? TeamCommand.updateTeams(b.paths) { $0.projects[b.project]?.configDir = "/by/hand" }
            _ = account("work")
            t.expectEqual(entry()?.configDir, "/by/hand")
        },
    ]
}
