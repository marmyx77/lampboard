import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// T-L23, T-I02, T-I03, T-H05 by the second verifier's scripts: nothing of a team's folder
/// is lost, what cannot be read stops nobody, a restore gives no role more than it has, and
/// what is registered is what was asked.
enum TeamLossSuite {

    typealias Bench = RoleKeeperSuite.Bench
    typealias Edit = TeamDesk.Edit
    typealias D = TeamDeskSuite
    static func bench(_ name: String, _ body: @escaping (Assertions, Bench, TeamDesk) throws -> Void) -> TestCase { TeamDeskSuite.bench(name, body) }
    static func bytes(_ b: Bench, _ path: String) -> Data? { FileManager.default.contents(atPath: b.folder + "/" + path) }
    static func blob(_ b: Bench, _ path: String, _ bytes: [UInt8]) { RoleFilesSuite.put(b.folder + "/" + path, Data(bytes)) }
    static func mode(_ b: Bench, _ path: String) -> Int? { ((try? FileManager.default.attributesOfItem(atPath: b.folder + "/" + path))?[.posixPermissions] as? NSNumber)?.intValue }
    static func chmod(_ b: Bench, _ path: String, _ mode: Int) { try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: b.folder + "/" + path) }
    static func restore(_ b: Bench, _ seq: Int, _ path: String? = nil) -> TeamCommand.Output {
        TeamCommand.restore(paths: b.paths, project: b.project, seq: seq, path: path, expect: nil, caller: .person, now: b.now)
    }
    static let image = "agents/ceo/a.bin", pixels: [UInt8] = [73, 0, 77, 255, 1]

    static let suite = TestSuite("lampd: nothing of a team is lost", lost + unread + limits + registered + edges)

    static let edges: [TestCase] = [
        bench("verify2 N02: what is kept is what was taken: bytes kept and changed since are not put back, they are said not kept") { t, b, d in
            try d.commit(Edit(write: [D.note: "n1"]), by: "person", source: "apply")
            blob(b, image, pixels); try d.adopted()
            let with = D.rows(b).last!.seq
            t.expectEqual(restore(b, 1).code, 0)
            let kept = TeamKept(paths: b.paths, project: b.project, folder: b.folder)
            for at in [kept.place(TeamDesk.file(Data(pixels))), kept.place(D.rows(b).last!.seq, image)] where FileManager.default.fileExists(atPath: at) {
                RoleFilesSuite.put(at, Data([9, 0, 9]))
            }
            let out = restore(b, with)
            t.expect(out.text.contains("not kept or not to be taken away: \(image)"), out.text)
            t.expectNil(bytes(b, image), "nothing else in its place")
        },
        bench("verify2 N03: what was taken does not go back over a file that is there again: it is said, and both are kept") { t, b, d in
            blob(b, image, pixels); try d.adopted()
            let kept = TeamKept(paths: b.paths, project: b.project, folder: b.folder)
            try kept.take(image, d.disk()[image]!, seq: 7)
            t.expectNil(bytes(b, image))
            blob(b, image, [1])
            t.expectNotNil(D.no { _ = try kept.back(image, seq: 7) })
            t.expectEqual(bytes(b, image), Data([1]))
            t.expectEqual(FileManager.default.contents(atPath: kept.place(7, image)), Data(pixels))
            try FileManager.default.removeItem(atPath: b.folder + "/" + image)
            t.expectEqual(try kept.back(image, seq: 7), true)
            t.expectEqual(bytes(b, image), Data(pixels))
        },
        bench("verify2: a closed folder taken away is kept open to the person, and comes back closed as it was") { t, b, d in
            D.put(b, "agents/ceo/c/d/x.md", "x"); chmod(b, "agents/ceo/c/d", 0o200); chmod(b, "agents/ceo/c", 0)
            try d.adopted()
            let kept = TeamKept(paths: b.paths, project: b.project, folder: b.folder)
            try kept.take("agents/ceo/c", d.disk()["agents/ceo/c"]!, seq: 3)
            let at = kept.place(3, "agents/ceo/c")
            for path in [at, at + "/d"] { t.expectEqual(((try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions] as? NSNumber)?.intValue ?? 0 & 0o700, 0o700, path) }
            t.expectEqual(try kept.back("agents/ceo/c", seq: 3), true)
            t.expectEqual(mode(b, "agents/ceo/c"), 0)
            chmod(b, "agents/ceo/c", 0o755)
            t.expectEqual(mode(b, "agents/ceo/c/d"), 0o200)
            chmod(b, "agents/ceo/c/d", 0o755)
            t.expectEqual(D.text(b, "agents/ceo/c/d/x.md"), "x")
            t.expect(!FileManager.default.fileExists(atPath: at + ".modes"))
        },
        bench("the team as it travels says when its files were last looked at, and what that cannot see") { t, b, d in
            func looked() -> Date? { TeamCommand.live(paths: b.paths, now: b.now).first { $0.project == b.project }?.filesLookedAt }
            t.expectNil(looked())
            TeamEditsSuite.round(b)
            t.expectEqual(looked().map { Int($0.timeIntervalSince1970) }, Int(b.now.timeIntervalSince1970))
            t.expect(TeamLive.filesLimit.contains("made and undone in between is not seen"))
        },
        bench("a script written over by a save keeps its mode") { t, b, d in
            D.put(b, "agents/qa/run.sh", "#!/bin/sh\n"); chmod(b, "agents/qa/run.sh", 0o750); try d.adopted()
            try d.commit(Edit(write: ["agents/qa/run.sh": "#!/bin/sh\necho\n"]), by: "person", source: "apply")
            t.expectEqual(mode(b, "agents/qa/run.sh"), 0o750)
        },
        bench("verify3: a path and its bytes are told apart however they run together; a role that leaves keeps what is written into it; a page of the history is at most a hundred") { t, b, d in
            let sha = String(repeating: "a", count: 64)
            func one(_ path: String, _ sha: String) -> [String: TeamDesk.File] { [path: TeamDesk.File(sha: sha, text: nil, bytes: 0)] }
            t.expect(try d.token(one("agents/x", "b" + sha)) != d.token(one("agents/xb", sha)))
            let before = d.disk()
            let after = try d.applied(Edit(write: ["agents/qa/kept.md": "k"], retire: ["qa"]), to: before)
            t.expectEqual(after["agents/qa/kept.md"]?.text, "k")
            t.expectNil(after[D.entry])
            for n in 0..<102 { try d.commit(Edit(write: [D.note: "\(n)"]), by: "person", source: "apply") }
            t.expectEqual(try d.history(limit: 1000).saves.count, 100)
            t.expectEqual(try d.history(limit: 0).saves.count, 1)
        },
        bench("hire.sh: what a whole write left half done when it was killed is no file of the team's, and keeps no role out") { t, b, d in
            let was = try d.token()
            D.put(b, "agents/growth/.dat.nosyncAB12.x", "half"); D.put(b, "agents/qa/.lampboard-1234", "half")
            t.expectEqual(try d.token(), was)
            t.expectNil(TeamFolder.read(folder: b.folder).files["agents/growth/.dat.nosyncAB12.x"])
            b.probe.fake(stdout: [RoleProbeSuite.initLine, RoleProbeSuite.hello])
            RoleHireSuite.press(b, RoleHireSuite.propose(b))
            t.expectEqual(b.role("growth")?.state, .ready)
        },
        bench("verify3: sixteen folders down is read, seventeen is a thing that cannot be read") { t, b, d in
            let sixteen = "agents/" + Array(repeating: "d", count: 15).joined(separator: "/")
            D.put(b, sixteen + "/x.md", "x")
            t.expectEqual(d.disk()[sixteen + "/x.md"]?.text, "x")
            D.put(b, sixteen + "/e/y.md", "y")
            t.expectNil(d.disk()[sixteen + "/e/y.md"])
            t.expect(d.disk()[sixteen + "/e"]?.sha.hasPrefix("deep:") == true)
        },
    ]

    // MARK: nothing is lost

    static let lost: [TestCase] = [
        bench("desk2.sh: a restore takes away a file that is no text and a later one brings it back, byte for byte, with its mode; what was written over too") { t, b, d in
            try d.commit(Edit(write: [D.note: "n1"]), by: "person", source: "apply")
            blob(b, image, pixels); chmod(b, image, 0o755)
            try d.commit(Edit(write: [D.note: "n2"]), by: "person", source: "apply")
            let with = D.rows(b).last!.seq
            t.expectEqual(restore(b, 1).code, 0)
            t.expectNil(bytes(b, image))
            t.expectEqual(D.text(b, D.note), "n1")
            let back = restore(b, with)
            t.expectEqual(back.code, 0, back.text); t.expect(!back.text.contains("not kept"), back.text)
            t.expectEqual(bytes(b, image), Data(pixels))
            t.expectEqual(mode(b, image), 0o755)
            t.expectEqual(D.text(b, D.note), "n2")
            // Written over by another and by words: each of its contents comes back.
            blob(b, image, [1, 0, 2]); try d.adopted()
            let second = D.rows(b).last!.seq
            try d.commit(Edit(write: [image: "words"]), by: "person", source: "apply")
            t.expectEqual(restore(b, second, image).code, 0); t.expectEqual(bytes(b, image), Data([1, 0, 2]))
            t.expectEqual(restore(b, with, image).code, 0); t.expectEqual(bytes(b, image), Data(pixels))
        },
        bench("a file too large for its words to be kept is taken away whole and comes back whole; one that a run changed on the disk is said not kept, and is left as it is") { t, b, d in
            try d.commit(Edit(write: [D.note: "n1"]), by: "person", source: "apply")
            let big = "agents/ceo/big.md", data = Data(repeating: 65, count: TeamFormat.maxFileBytes + 10)
            RoleFilesSuite.put(b.folder + "/" + big, data)
            try d.adopted()
            let with = D.rows(b).last!.seq
            t.expectEqual(restore(b, 1).code, 0)
            t.expectNil(bytes(b, big))
            // Back as it was: a team the checks have a word about, and that is said.
            let back = restore(b, with)
            t.expect(back.code == 1 && back.text.contains("larger than"), back.text)
            t.expectEqual(bytes(b, big), data)
            t.expectEqual(d.disk()[big]?.sha, try d.files(of: with).first { $0.path == big }?.afterSha, "by its size and its time, the same")
            RoleFilesSuite.put(b.folder + "/" + big, data + Data([66]))
            try d.adopted()
            t.expectEqual(restore(b, with).code, 1)
            t.expectEqual(bytes(b, big), data, "it was kept when it was taken away")
            let other = "agents/ceo/other.md"
            RoleFilesSuite.put(b.folder + "/" + other, data); try d.adopted()
            let unkept = D.rows(b).last!.seq
            RoleFilesSuite.put(b.folder + "/" + other, data + Data([67])); try d.adopted()
            let left = restore(b, unkept)
            t.expectEqual(left.code, 3); t.expect(left.text.contains("left as they are, not kept or not to be taken away: \(other)"), left.text)
            t.expectEqual(bytes(b, other)?.count, data.count + 1)
            t.expectEqual(restore(b, unkept, other).code, 2)
        },
        bench("desk2.sh: a restore that fails leaves the folder as it was, what is no text and its mode too, and the history says it was not done") { t, b, d in
            try d.commit(Edit(write: [D.entry: D.words(b, "One.")]), by: "person", source: "apply")
            blob(b, image, pixels); chmod(b, image, 0o700)
            RoleFilesSuite.put(b.folder + "/agents/ceo/run.sh", Data("#!/bin/sh\n".utf8)); chmod(b, "agents/ceo/run.sh", 0o755)
            try d.commit(Edit(write: [D.entry: D.words(b, "Two.")]), by: "person", source: "apply")
            let was = try d.token()
            chmod(b, "agents/qa", 0o555)
            let out = restore(b, 1)
            chmod(b, "agents/qa", 0o755)
            t.expect(out.code != 0, out.text)
            t.expectEqual(try d.token(), was)
            t.expectEqual(bytes(b, image), Data(pixels)); t.expectEqual(mode(b, image), 0o700); t.expectEqual(mode(b, "agents/ceo/run.sh"), 0o755)
            t.expect(TeamCommand.history(paths: b.paths, project: b.project, json: false).text.components(separatedBy: "\n")[0].contains("Not done: taken back."))
            // Cut at any moment, the same.
            let paths = ["begun", D.entry, image, "agents/ceo/run.sh"]
            for mark in paths {
                var cut = d
                cut.cut = { if $0 == mark { throw TeamDesk.Refusal("cut") } }
                let (edit, _) = try d.restoring(1)
                t.expectNotNil(D.no { try cut.commit(edit, by: "person", source: "restore", restoredFrom: 1) }, mark)
                t.expectEqual(try d.token(), was, mark)
                t.expectEqual(mode(b, image), 0o700, mark); t.expectEqual(mode(b, "agents/ceo/run.sh"), 0o755, mark)
            }
            t.expectEqual(restore(b, 1).code, 0)
            t.expectNil(bytes(b, image))
        },
        bench("what cannot be kept is not taken away: the place it is kept in is no folder, and nothing is touched") { t, b, d in
            try d.commit(Edit(write: [D.note: "n1"]), by: "person", source: "apply")
            blob(b, image, pixels); try d.adopted()
            let was = try d.token()
            let kept = TeamKept(paths: b.paths, project: b.project, folder: b.folder)
            try? FileManager.default.removeItem(atPath: kept.root)
            RoleFilesSuite.put(kept.root, Data("x".utf8))
            let out = restore(b, 1)
            t.expect(out.code != 0, out.text)
            t.expectEqual(bytes(b, image), Data(pixels))
            t.expectEqual(try d.token(), was)
            try FileManager.default.removeItem(atPath: kept.root)
            t.expectEqual(restore(b, 1).code, 0)
        },
        bench("killed in the middle of a restore: what it took away is there again, whatever it was; killed at its end, it is done") { t, b, d in
            try d.commit(Edit(write: [D.note: "n1"]), by: "person", source: "apply")
            blob(b, image, pixels); D.put(b, "agents/ceo/b.md", "b"); try d.adopted()
            let was = try d.token()
            func begin() throws -> (Int, Edit, [String: TeamDesk.File], [String: TeamDesk.File]) {
                let (edit, _) = try d.restoring(1)
                return try d.locked { store in
                    let before = d.disk(), after = try d.applied(edit, to: before)
                    return (try d.begin(store, [image, "agents/ceo/b.md"], before, after, [], "person", "restore", nil, 1), edit, before, after)
                }
            }
            struct Killed: Error {}
            var half = d
            half.cut = { if $0 == image { throw Killed() } }
            let (seq, edit, before, after) = try begin()
            t.expect((try? half.put(edit, seq, [image, "agents/ceo/b.md"], before, after)) == nil)
            t.expectNil(bytes(b, image))
            t.expectEqual(try d.token(), was, "the next one of anybody's takes it back")
            t.expectEqual(bytes(b, image), Data(pixels))
            let (whole, all, b1, a1) = try begin()
            try d.put(all, whole, [image, "agents/ceo/b.md"], b1, a1)
            _ = try d.token()
            t.expectEqual(D.rows(b).first { $0.seq == whole }?.state, .saved)
            t.expectNil(bytes(b, image))
        },
        bench("what could not be taken back is said, by its name, in the answer and in the history; the rest is, and the door stays open") { t, b, d in
            try d.commit(Edit(write: [D.note: "n1"]), by: "person", source: "apply")
            D.put(b, "agents/ceo/b.md", "b"); try d.adopted()
            var cut = d
            cut.cut = { mark in
                guard mark == "agents/ceo/b.md" else { return }
                RoleFilesSuite.put(b.folder + "/agents/ceo", Data()) // nothing: the folder is there
                try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: b.folder + "/agents/ceo")
                throw TeamDesk.Refusal("cut")
            }
            let (edit, _) = try d.restoring(1)
            let no = D.no { try cut.commit(edit, by: "person", source: "restore") }
            chmod(b, "agents/ceo", 0o755)
            t.expect(no?.description == "cut; not taken back whole: agents/ceo/b.md", no?.description ?? "-")
            t.expect(D.rows(b).last?.note == "not taken back: agents/ceo/b.md")
            t.expectEqual(try d.commit(Edit(write: [D.note: "n2"]), by: "person", source: "apply").changed, true)
        },
        bench("a role's folder that leaves by a change that fails comes back with all that was in it") { t, b, d in
            blob(b, "agents/qa/logo.png", pixels); try d.adopted()
            let was = try d.token()
            var draft = TeamDraft(RoleHireSuite.team(b)!)
            draft.roles.removeAll { $0.slug == "qa" }
            var files = draft.files(slug: b.project)
            files["TEAM.md"] = files["TEAM.md"]
            var cut = d
            cut.cut = { if $0 == "agents/qa/logo.png" { throw TeamDesk.Refusal("cut") } }
            t.expectNotNil(D.no { try cut.commit(Edit(write: files, retire: ["qa"]), by: "person", source: "apply") })
            t.expectEqual(try d.token(), was)
            // Moved aside, and the next one aside fails: killed there.
            let seq: Int = try d.locked { store in
                let before = d.disk(), after = try d.applied(Edit(write: files, retire: ["qa"]), to: before)
                let changed = Set(before.keys).union(after.keys).filter { before[$0] != after[$0] }.sorted()
                let seq = try d.begin(store, changed, before, after, [], "person", "apply", nil, nil)
                try TeamFolder.write([:], to: b.folder, removing: ["qa"], keep: d.removed, now: b.now)
                return seq
            }
            t.expectEqual(try d.token(), was, "\(seq)")
            t.expectEqual(bytes(b, "agents/qa/logo.png"), Data(pixels))
        },
    ]

    // MARK: what cannot be read

    static let unread: [TestCase] = [
        bench("desk2.sh: a folder too deep, a file and a folder closed, a name that is no text: the team is changed, read and restored all the same, and each of them is a change") { t, b, d in
            let deep = "agents/ceo/" + Array(repeating: "d", count: 18).joined(separator: "/")
            try d.commit(Edit(write: [D.note: "n1"]), by: "person", source: "apply")
            var last = try d.token()
            func odd(_ what: String, _ make: () -> Void) throws {
                make()
                let now = try d.token()
                t.expect(now != last, what); last = now
                try d.adopted()
                last = try d.token()
            }
            try odd("deep") { try? FileManager.default.createDirectory(atPath: b.folder + "/" + deep, withIntermediateDirectories: true) }
            try odd("closed file") { D.put(b, "agents/ceo/u", "x"); chmod(b, "agents/ceo/u", 0) }
            try odd("closed folder") { D.put(b, "agents/ceo/c/x.md", "x"); chmod(b, "agents/ceo/c", 0) }
            try odd("name") { _ = (b.folder + "/agents/ceo/").withCString { home in
                var path = Array(UnsafeBufferPointer(start: home, count: strlen(home))); path += [CChar(bitPattern: 0xFF), CChar(bitPattern: 0xFE), 0]
                return creat(path, 0o600)
            } }
            t.expectEqual(try d.commit(Edit(write: [D.note: "n2"]), by: "person", source: "apply").changed, true)
            t.expectEqual(lampd(b, ["team", "files", "--folder", b.folder, "--token"]).code, 0)
            let files = try D.rows(b).flatMap { try d.files(of: $0.seq) }.map(\.path)
            for path in ["agents/ceo/u", "agents/ceo/c"] { t.expect(files.contains(path), path) }
            t.expect(files.contains { $0.hasPrefix("agents/ceo/d/") }, "\(files)")
            let out = restore(b, 1)
            t.expectEqual(out.code, 0, out.text)
            t.expect(out.text.contains("not to be taken away: agents/ceo/"), out.text)
            t.expectEqual(D.text(b, D.note), "n1")
            t.expect(!FileManager.default.fileExists(atPath: b.folder + "/agents/ceo/c"))
            t.expect(!FileManager.default.fileExists(atPath: b.folder + "/" + deep))
            t.expect(!FileManager.default.fileExists(atPath: b.folder + "/agents/ceo/u"), "taken away whole, as it was")
            chmod(b, "agents/ceo/c", 0o755)
            t.expectEqual(b.project, d.project)
        },
        bench("what cannot be read is not written over, nor lost: taken away whole, and back when the save fails") { t, b, d in
            D.put(b, D.note, "mine"); chmod(b, D.note, 0); try d.adopted()
            var cut = d
            cut.cut = { if $0 == D.note { throw TeamDesk.Refusal("cut") } }
            t.expectNotNil(D.no { try cut.commit(Edit(write: [D.note: "other"]), by: "person", source: "apply") })
            t.expectEqual(mode(b, D.note), 0)
            chmod(b, D.note, 0o644)
            t.expectEqual(D.text(b, D.note), "mine")
            chmod(b, D.note, 0); try d.adopted()
            try d.commit(Edit(write: [D.note: "other"]), by: "person", source: "apply")
            t.expectEqual(D.text(b, D.note), "other")
            let seq = D.rows(b).last!.seq, kept = TeamKept(paths: b.paths, project: b.project, folder: b.folder).place(seq, D.note)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: kept)
            t.expectEqual(try String(contentsOfFile: kept, encoding: .utf8), "mine")
        },
    ]

    static func lampd(_ b: Bench, _ words: [String], input: String? = nil, agent: Bool = false) -> (code: Int32, out: String, err: String) { D.lampd(b, words, input: input, agent: agent) }

    // MARK: what a role may do and spend

    static func settings(_ b: Bench, _ from: String, _ to: String) {
        let text = D.text(b, ".lampboard.yaml")!
        precondition(text.contains(from), text)
        D.put(b, ".lampboard.yaml", text.replacingOccurrences(of: from, with: to))
    }

    static let limits: [TestCase] = [
        bench("trial.sh: deny, then skip, then deny again: put back as it was when it was skip, it is denied; its cap is the one of now; the rest is as it was then") { t, b, d in
            try d.commit(Edit(write: [D.note: "n1"]), by: "person", source: "apply")
            let sidecar = D.text(b, ".lampboard.yaml")!
            let skip = sidecar.replacingOccurrences(of: "permissions: deny", with: "permissions: skip").replacingOccurrences(of: "600000", with: "90000000")
                .replacingOccurrences(of: "account: default", with: "account: default\nbudget: 99999999") + "# a word of theirs\n"
            t.expect(skip.contains("skip") && skip.contains("90000000"), sidecar)
            D.put(b, ".lampboard.yaml", skip); try d.adopted()
            let loose = D.rows(b).last!.seq
            try d.commit(Edit(write: [".lampboard.yaml": sidecar, D.note: "n2"]), by: "person", source: "apply")
            let before = RoleHireSuite.team(b)!
            let out = restore(b, loose)
            t.expectEqual(out.code, 0, out.text)
            let after = RoleHireSuite.team(b)!
            t.expectEqual(after.roles.map(\.settings.permissions), before.roles.map(\.settings.permissions))
            t.expectEqual(after.roles.map(\.settings.tokens), before.roles.map(\.settings.tokens))
            t.expectEqual(after.budget, before.budget)
            t.expect(D.text(b, ".lampboard.yaml")?.contains("# a word of theirs") == true)
            t.expectEqual(D.text(b, D.note), "n1")
            t.expectEqual(restore(b, loose, ".lampboard.yaml").code, 0)
            t.expectEqual(RoleHireSuite.team(b)!.roles.map(\.settings.permissions), before.roles.map(\.settings.permissions), "nor by its path alone")
        },
        bench("a role that comes back by a restore comes back denied, whatever it was; what is said of the team cannot be read, and then no sidecar is put back") { t, b, d in
            settings(b, "    tokens: 600000", "    permissions: skip\n    tokens: 600000")
            var draft = TeamDraft(RoleHireSuite.team(b)!)
            let was = RoleHireSuite.team(b)!.roles.filter { $0.settings.permissions == .skip }.map(\.slug)
            t.expect(!was.isEmpty)
            let gone = was.first { $0 != "ceo" && $0 != "cto" } ?? ""
            t.expect(!gone.isEmpty, "\(was)")
            draft.roles.removeAll { $0.slug == gone }
            t.expectEqual(TeamCommand.apply(paths: b.paths, folder: b.folder, change: nil, now: b.now).code, 0)
            let with = (try d.commit(Edit(write: [D.note: "n"]), by: "person", source: "apply")).seq!
            let left = TeamCommand.apply(paths: b.paths, folder: b.folder, change: .init(files: draft.files(slug: b.project), remove: [gone]), now: b.now)
            t.expectEqual(left.code, 0, left.text)
            t.expectEqual(restore(b, with).code, 0)
            t.expectEqual(RoleHireSuite.team(b)!.role(gone)?.settings.permissions, .deny)
            let good = D.rows(b).last!.seq
            D.put(b, ".lampboard.yaml", "schema: nonsense\n"); try d.adopted()
            let out = restore(b, good)
            t.expectEqual(out.code, 2); t.expect(out.text.contains("a restore does not change it"), out.text)
            t.expectEqual(D.text(b, ".lampboard.yaml"), "schema: nonsense\n")
        },
    ]

    // MARK: what is registered

    /// A role written by hand: its file, in the team's list, and its settings.
    static func spy(_ b: Bench) {
        D.put(b, "agents/spy/AGENTS.md", D.text(b, D.entry)!.replacingOccurrences(of: "slug: qa", with: "slug: spy").replacingOccurrences(of: "name: \"QA\"", with: "name: \"Spy\""))
        D.put(b, "TEAM.md", D.text(b, "TEAM.md")!.replacingOccurrences(of: "  - agents/qa/AGENTS.md", with: "  - agents/qa/AGENTS.md\n  - agents/spy/AGENTS.md"))
    }
    static func roles(_ b: Bench) -> [String]? { TeamsConfig.load(b.paths.teamsFile).projects[b.project]?.roles }

    static let registered: [TestCase] = [
        bench("fence2.sh: a role written by hand is not registered by the yes to another: no role, no life, no work, no start; it is said to be nobody's") { t, b, d in
            b.probe.fake(stdout: [RoleProbeSuite.initLine, RoleProbeSuite.hello])
            spy(b)
            settings(b, "account: default", "account: other")
            t.expectNotNil(RoleHireSuite.team(b)?.role("spy"), "the folder has it")
            let before = TeamsConfig.load(b.paths.teamsFile).projects[b.project]!
            RoleHireSuite.press(b, RoleHireSuite.propose(b))
            t.expectEqual(b.role("growth")?.state, .ready)
            t.expectEqual(Set(roles(b) ?? []), Set(before.roles! + ["growth"]))
            var entry = TeamsConfig.load(b.paths.teamsFile).projects[b.project]!
            t.expectEqual(entry.account, before.account, "nor the account it says")
            entry.roles = before.roles
            t.expectEqual(entry, before, "and nothing else of the folder is")
            t.expect(try !(b.keeper.standings(b.project).contains { $0.role == "spy" }))
            t.expect(!RoleMembers.live(b.project, paths: b.paths).contains { $0.slug == "spy" })
            RoleWorkGivenSuite.item(b, "i", nil)
            t.expect(RoleWorkGivenSuite.give(b, "i", "spy", by: .person)?.contains("is not a role of the team") == true)
            let list = TeamCommand.apply(paths: b.paths, folder: b.folder, change: nil, only: .init(), now: b.now).text
            t.expect(list.contains("· spy: in the folder, and not a role: nobody said yes to it"), list)
        },
        bench("nor by what the person has put back, or restores: one that leaves by it leaves, one that was a role by their word comes back, and nothing else") { t, b, d in
            _ = TeamCommand.apply(paths: b.paths, folder: b.folder, change: nil, now: b.now)
            try d.commit(Edit(write: [D.note: "n1"]), by: "person", source: "apply")
            spy(b); try d.adopted()
            let with = D.rows(b).last!.seq
            D.put(b, D.note, "n2"); try d.adopted()
            t.expectEqual(restore(b, with).code, 0)
            t.expectEqual(roles(b)?.contains("spy"), false)
            t.expectEqual(restore(b, 1).code, 0)
            t.expectNil(D.text(b, "agents/spy/AGENTS.md"))
            t.expectEqual(restore(b, with).code, 0)
            t.expectNotNil(D.text(b, "agents/spy/AGENTS.md"), "it is put back in the folder")
            t.expectEqual(roles(b)?.contains("spy"), false, "and it is no role")
            t.expectEqual(roles(b)?.count, 3)
            t.expect(!d.wasRole("spy")); t.expect(!d.wasRole("qa"), "one nobody touched is in teams.json all the same")
        },
        bench("fence2.sh, desk2.sh: what was written by hand — a cap, a permission, words — an agent's team apply does not register, and does not say it did; the person's does") { t, b, d in
            t.expectEqual(lampd(b, ["team", "apply", "--folder", b.folder]).code, 0)
            t.expectEqual(lampd(b, ["team", "apply", "--folder", b.folder], agent: true).code, 0, "as it stands, it registers nothing")
            let was = D.text(b, ".lampboard.yaml")!
            for (what, change) in [("cap", { settings(b, "600000", "90000000") }), ("permission", { settings(b, "permissions: deny", "permissions: skip") }), ("words", { D.put(b, D.entry, D.words(b, "All.")) })] as [(String, () -> Void)] {
                change()
                let out = lampd(b, ["team", "apply", "--folder", b.folder], agent: true)
                t.expect(out.code == 1 && out.err.contains("the person's to change") && out.out.isEmpty, "\(what): \(out.code) \(out.out)\(out.err)")
                D.put(b, ".lampboard.yaml", was)
            }
            t.expectEqual(lampd(b, ["team", "apply", "--folder", b.folder]).code, 0)
        },
        bench("an agent's apply after the person kept a run's change goes; the team's caps are never those of its files by that road") { t, b, d in
            TeamEditsSuite.round(b)
            b.start("qa")
            D.put(b, D.entry, D.words(b, "Kept."))
            TeamEditsSuite.round(b)
            func no() -> String? { RoleGate.applyRefusal(paths: b.paths, folder: b.folder, files: nil, caller: .agent("x")) }
            t.expect(no()?.contains("the person's to change") == true)
            TeamEditsSuite.press(b, "keep")
            t.expectNil(no())
            t.expectNil(RoleGate.applyRefusal(paths: b.paths, folder: b.folder, files: nil, caller: .person))
        },
    ]
}
