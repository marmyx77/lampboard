import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// The New project sheet on a machine (the fault of 1 December): its folder starts
/// where that machine's projects are, as lampd knows them, and «Choose…» looks
/// through the machine's folders by `lampd folders`, which reads and writes nothing.
enum NewProjectFolderSuite {

    static let suite = TestSuite("lampd: where a new project goes on a machine", cases)

    static func make(_ path: String) { try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true) }

    /// `sh -c` as a machine's login shell runs what ssh brings it, with the person's HOME.
    static func loginShell(_ script: String, home: String) -> String {
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script]
        process.environment = ["HOME": home, "PATH": "/usr/bin:/bin"]
        (process.standardOutput, process.standardError, process.standardInput) = (out, FileHandle.nullDevice, FileHandle.nullDevice)
        guard (try? process.run()) != nil else { return "" }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return text
    }

    static let cases: [TestCase] = [
        TestCase("the Hub's test seam: a script reaches the test machine whole, under sh in the test's home; the login shell there expands none of it, so nothing is read or written in the person's home") { t in
            let person = NSTemporaryDirectory() + "lb-person-\(UUID().uuidString)", test = "/tmp/lb-seam-\(UUID().uuidString)"
            defer { try? FileManager.default.removeItem(atPath: person); try? FileManager.default.removeItem(atPath: test) }
            make(person + "/.lampboard/moving/s1")
            make(test + "/.lampboard/moving/s1")
            let said = loginShell(NewSession.inHome(test, #"printf '%s|%s|' "$HOME" "$LAMPBOARD_HOME"; rmdir "$HOME"/.lampboard/moving/s1 2>/dev/null; true"#), home: person)
            t.expectEqual(said, "\(test)|\(test)|")
            t.expect(FileManager.default.fileExists(atPath: person + "/.lampboard/moving/s1"), "the person's lock folder is where it was")
            t.expect(!FileManager.default.fileExists(atPath: test + "/.lampboard/moving/s1"), "the test's is the one taken away")
            let quoted = loginShell(NewSession.inHome(test, "sh -c " + NewSession.shellQuoted(#"printf %s "$HOME""#)), home: person)
            t.expectEqual(quoted, test, "a script that is sh -c already, the same")
        },
        TestCase("the Hub's test seam: a home of /tmp that is a link out of /tmp is refused, as its machine resolves it; one that stays in /tmp goes") { t in
            let id = UUID().uuidString
            guard let base = ["/var/tmp", "/dev/shm"].first(where: { FileManager.default.isWritableFile(atPath: $0) }) else { return t.fail("no folder outside /tmp to plant the link to") }
            let outside = base + "/lb-fake-home-\(id)", link = "/tmp/lb-link-\(id)", inside = "/tmp/lb-real-\(id)", linkIn = "/tmp/lb-link-in-\(id)"
            defer { for p in [outside, link, inside, linkIn] { try? FileManager.default.removeItem(atPath: p) } }
            make(outside); make(inside)
            try? FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: outside)
            try? FileManager.default.createSymbolicLink(atPath: linkIn, withDestinationPath: inside)
            t.expectNotNil(NewSession.testHome(link), "by its words alone it looks a test's home")
            let real = loginShell(NewSession.realpathScript(link), home: "/nonexistent")
            t.expect(real.hasPrefix(outside), real)
            t.expectNil(NewSession.resolvedTestHome(link, real: real), "a link out of /tmp")
            t.expectEqual(NewSession.resolvedTestHome(inside, real: loginShell(NewSession.realpathScript(inside), home: "/nonexistent")), inside)
            t.expectEqual(NewSession.resolvedTestHome(linkIn, real: loginShell(NewSession.realpathScript(linkIn), home: "/nonexistent")), inside, "a link that stays in /tmp: where it leads")
            t.expectNil(NewSession.resolvedTestHome("/tmp/lb-missing-\(id)", real: loginShell(NewSession.realpathScript("/tmp/lb-missing-\(id)"), home: "/nonexistent")), "not there")
            t.expectEqual(NewSession.resolvedTestHome("/tmp/x", real: "/private/tmp/x\n"), "/tmp/x", "this Mac's /tmp")
            t.expectNil(NewSession.resolvedTestHome("/home/you", real: "/tmp/x"), "what is asked must be a test's home too")
        },
        TestCase("the Hub's test seam: its home is standardized, under /tmp/, never /tmp itself, never a way out of it") { t in
            t.expectEqual(NewSession.testHome("/tmp/lbprobe-goal-node"), "/tmp/lbprobe-goal-node")
            t.expectEqual(NewSession.testHome("/tmp//a/b/"), "/tmp/a/b")
            for bad in ["/tmp/../home/you", "/tmp/a/../../home/you", "/tmp/./a", "/tmp/", "/tmp", "/", "/home/you", "tmp/a", "/tmp/a'b", "/tmp/a\nb", "/tmpx/a", "/private/../tmp/a"] {
                t.expectNil(NewSession.testHome(bad), bad)
            }
        },
        TestCase("the projects folder: what the known projects have in common inside the home, else ~/Development, else the home") { t in
            let known: (String) -> Bool = { ["/h", "/h/Development", "/h/Development/a", "/h/Development/a/b"].contains($0) }
            t.expectEqual(FolderBrowse.projectsFolder(home: "/h", known: ["/h/Development/a/x", "/h/Development/b/y"], isFolder: known), "/h/Development")
            t.expectEqual(FolderBrowse.projectsFolder(home: "/h", known: ["/h/Development/a/b/x"], isFolder: known), "/h/Development/a/b", "one project: its parent")
            t.expectEqual(FolderBrowse.projectsFolder(home: "/h", known: ["/h/x", "/h/Development/y"], isFolder: known), "/h/Development", "in common is the home itself")
            t.expectEqual(FolderBrowse.projectsFolder(home: "/h", known: ["/srv/x", "/srv/y"], isFolder: known), "/h/Development", "outside the home is not where the person keeps projects")
            t.expectEqual(FolderBrowse.projectsFolder(home: "/h/", known: [], isFolder: { $0 == "/h" }), "/h", "no Development: the home")
            t.expectEqual(FolderBrowse.projectsFolder(home: "/h", known: ["/h/gone/x"], isFolder: known), "/h/Development", "a folder that is not there any more is not proposed")
        },
        TestCase("a listing: folders only, hidden ones left out, in order, at most the limit; a path that may not be asked is said, never read") { t in
            let root = NSTemporaryDirectory() + "lb-browse-\(UUID().uuidString)"
            defer { try? FileManager.default.removeItem(atPath: root) }
            for name in ["b", "A", "c10", "c9", ".hidden"] { make(root + "/" + name) }
            _ = FileManager.default.createFile(atPath: root + "/file.txt", contents: Data())
            let listed = FolderBrowse.read(root, home: "/h", projects: "/h/Development")
            t.expectEqual(listed.folders, ["A", "b", "c9", "c10"])
            t.expectEqual(listed.parent, (root as NSString).deletingLastPathComponent)
            t.expectNil(listed.problem)
            t.expectEqual(listed.child("A"), root + "/A")
            t.expectEqual(FolderBrowse.read("/", home: "/h", projects: "/h").parent, nil)
            t.expectEqual(FolderBrowse.read(nil, home: "/h", projects: root).path, root, "nothing asked: the projects folder")
            for bad in ["relative/x", root + "/../etc", root + "/a\nb"] {
                let refused = FolderBrowse.read(bad, home: "/h", projects: "/h")
                t.expectNotNil(refused.problem, bad)
                t.expectEqual(refused.folders, [], bad)
                t.expectNil(FolderBrowse.script(bad), bad)
            }
            t.expectEqual(FolderBrowse.read(root + "/file.txt", home: "/h", projects: "/h").problem, root + "/file.txt is not a folder here")
            for i in 0...FolderBrowse.limit { make(root + "/A/\(i)") }
            let many = FolderBrowse.read(root + "/A", home: "/h", projects: "/h")
            t.expectEqual(many.folders.count, FolderBrowse.limit)
            t.expect(many.more, "more than were said")
        },
        TestCase("the script a Mac sends: lampd folders, the path quoted, nothing else") { t in
            t.expectEqual(FolderBrowse.script(nil), "sh -c " + NewSession.shellQuoted(#"exec "$HOME/.local/bin/lampd" folders 2>&1"#))
            t.expect(FolderBrowse.script("/home/you/it's")?.contains("folders --in") == true)
            let round = FolderListing(path: "/h/D", parent: "/h", home: "/h", projects: "/h/D", folders: ["a b"], more: false)
            t.expectEqual(FolderBrowse.decode(Data(FolderBrowse.encode(round).utf8)), round)
        },
        TestCase("the real lampd: the projects folder from its attached projects and its teams, a folder listed, an agent refused, nothing written") { t in
            guard let lampd = RealLampD(t) else { return }
            let dev = lampd.home + "/Development"
            for folder in ["work/one", "own/two", "own/two/inner", "own/.secret"] { make(dev + "/" + folder) }
            let attached = lampd.run(["projects", "attach", "--", dev + "/work/one"])
            t.expectEqual(attached.code, 0, attached.err)
            t.expectEqual(lampd.run(["projects", "attach", "--", dev + "/own/two"]).code, 0)
            let before = Set(FileManager.default.subpaths(atPath: lampd.home) ?? [])
            let first = lampd.run(["folders"])
            t.expectEqual(first.code, 0, first.err)
            guard let listing = FolderBrowse.decode(Data(first.out.utf8)) else { return t.fail("not a listing: \(first.out) \(first.err)") }
            t.expectEqual(listing.projects, dev, "where the two projects are")
            t.expectEqual(listing.path, dev)
            t.expectEqual(listing.folders, ["own", "work"])
            let inner = FolderBrowse.decode(Data(lampd.run(["folders", "--in", dev + "/own"]).out.utf8))
            t.expectEqual(inner?.folders, ["two"], "the hidden one is not shown")
            let missing = lampd.run(["folders", "--in", dev + "/nothing"])
            t.expectEqual(missing.code, 3)
            t.expectEqual(FolderBrowse.decode(Data(missing.out.utf8))?.problem, dev + "/nothing is not a folder here")
            t.expectEqual(Set(FileManager.default.subpaths(atPath: lampd.home) ?? []), before, "it wrote nothing")
            let agent = lampd.run(["folders"], session: "s-1")
            t.expectEqual(agent.code, 1)
            t.expect(agent.err.contains("the person's to look through"), agent.err)
            t.expectEqual(lampd.run(["folders", "--at", "/"]).code, 2, "an option it does not know: its usage, nothing read")
        },
    ]
}
