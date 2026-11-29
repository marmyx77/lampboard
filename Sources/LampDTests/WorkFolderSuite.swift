import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The folder an agent's files may come from (A-I09, A-W12): `lampd` reads with the person's
/// rights, and gives an agent no file it names outside its own work.
enum WorkFolderSuite {

    typealias Q = RequestCircuitSuite
    typealias T = RequestTargetSuite

    /// A home with a key in it, a project's folder, and one item of the project.
    static func setUp(_ t: Assertions) -> (RealLampD, String)? {
        guard let (lampd, folder) = ProductDeliverSuite.setUp(t) else { return nil }
        try? FileManager.default.createDirectory(atPath: lampd.home + "/.ssh", withIntermediateDirectories: true)
        T.write("a key", lampd.home + "/.ssh/id")
        return (lampd, folder)
    }
    static func inside(_ lampd: RealLampD, _ words: String, cwd: String, run: String? = nil, project: String = "shop") -> RealLampD.Out {
        let told = "cd '\(cwd)'; LAMPBOARD_RUN_PROJECT=\(project) \(run.map { "LAMPBOARD_RUN_ID='\($0)' " } ?? "")"
        return RealLampD.run("/bin/bash", ["-c", told + "'\(lampd.binary)' " + words], home: lampd.home)
    }
    static func isKept(_ lampd: RealLampD) -> Bool { TargetCopies(paths: Q.desk(lampd).paths).read(T.sha("a key")) != nil }

    static let suite = TestSuite("lampd: the folder of an agent's files", [

        TestCase("a run in the home folder, or in a folder of another, delivers nothing of it, and nothing is kept") { t in
            guard let (lampd, folder) = setUp(t) else { return }
            for (cwd, file) in [(lampd.home, ".ssh/id"), (lampd.home + "/.ssh", "id"), ("/", String(lampd.home.dropFirst()) + "/.ssh/id")] {
                let out = inside(lampd, "item deliver --item d1 --file '\(file)'", cwd: cwd)
                t.expectEqual(out.code, 1, cwd + out.out)
                t.expect(!out.err.isEmpty && !isKept(lampd), cwd)
            }
            T.write("a report", folder + "/r.md")
            let sub = folder + "/.claude/worktrees/w/sub"
            try? FileManager.default.createDirectory(atPath: sub, withIntermediateDirectories: true)
            T.write("in a worktree", sub + "/r.md")
            for cwd in [folder, sub] {
                let out = inside(lampd, "item deliver --item d1 --file r.md", cwd: cwd)
                t.expectEqual(out.code, 0, out.err)
            }
        },

        TestCase("a hard link and a symbolic link into the folder are no file of it, and a folder that is a link is where it leads") { t in
            guard let (lampd, folder) = setUp(t) else { return }
            t.expectEqual(link(lampd.home + "/.ssh/id", folder + "/hard"), 0)
            t.expectEqual(symlink(lampd.home + "/.ssh/id", folder + "/soft"), 0)
            t.expectEqual(symlink(lampd.home + "/.ssh", folder + "/dir"), 0)
            try? FileManager.default.createDirectory(atPath: lampd.home + "/x", withIntermediateDirectories: true)
            t.expectEqual(symlink(lampd.home + "/.ssh", lampd.home + "/x/shop"), 0)
            for (cwd, file) in [(folder, "hard"), (folder, "soft"), (folder, "dir/id"), (folder + "/dir", "id"), (lampd.home + "/x/shop", "id")] {
                t.expectEqual(inside(lampd, "item deliver --item d1 --file \(file)", cwd: cwd).code, 1, cwd + "/" + file)
            }
            for path in ["soft", "dir/id"] { t.expectNil(TargetReader.inside(folder, path), path) }
            t.expect(!isKept(lampd), "not a byte")
        },

        TestCase("a run binds no file of a folder that is not its own, whatever it names; a run of a task, only of that task's") { t in
            guard let (lampd, folder) = setUp(t) else { return }
            T.write("v1", folder + "/PLAN.md")
            let other = lampd.home + "/other/shop"
            try? FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
            T.write("theirs", other + "/PLAN.md")
            T.run(lampd, "t9", .running, folder: folder)
            func ask(_ id: String, _ at: String, _ path: String = "PLAN.md", run: String? = nil) -> RealLampD.Out {
                let request = T.confirm(T.file(at, path), prompt: "Approve \(id)?", more: #","parallel":true"#)
                return inside(lampd, "item new --project shop --kind question --id \(id) --request '\(request)'", cwd: folder, run: run)
            }
            t.expectEqual(ask("k1", lampd.home + "/.ssh", "id").code, 1)
            t.expectEqual(ask("k2", lampd.home, ".ssh/id").code, 1)
            t.expectEqual(ask("k3", lampd.home + "/.ssh", "id", run: "t9#1").code, 1)
            t.expectEqual(ask("k4", other, run: "t9#1").code, 1, "the same name elsewhere is another folder")
            t.expectEqual(ask("k5", folder + "/../.ssh", "id", run: "t9#1").code, 1)
            t.expect(!isKept(lampd), "not a byte")
            t.expectEqual(ask("k6", folder, run: "t9#1").code, 0)
            t.expectEqual(ask("k7", folder).code, 0)
            t.expect(RegistroStore(paths: Q.desk(lampd).paths).state()["k4"] == nil, "and nothing is asked")
        },

        TestCase("a product that points out of its project's folder is not read for its review") { t in
            guard let (lampd, folder) = setUp(t) else { return }
            T.write("# k", lampd.home + "/.ssh/a.md")
            let metadata = #"{"resourceRef":{"kind":"workspace_file","workspaceKind":"project","folder":"\#(lampd.home)/.ssh","relativePath":"a.md","displayPath":"a.md"},"sha256":"x","bytes":3,"kept":true}"#
            try? Q.store(lampd)?.write { tx in
                var row = Engine.Product(id: "p", item: "d1", project: "shop", type: .document, provider: "agent", title: "T", at: Date())
                row.metadata = Q.json(metadata)
                try tx.insert(row)
                row.id = "p2"
                row.metadata = Q.json(metadata.replacingOccurrences(of: lampd.home + "/.ssh", with: folder))
                try tx.insert(row)
            }
            T.write("# fine", folder + "/a.md")
            let review = ProductReview(paths: Q.desk(lampd).paths)
            t.expect((try? review.ensure("p", now: Date())) == nil, "not its project's")
            t.expectEqual((try? review.ensure("p2", now: Date()))?.text, "# fine")
        },

        TestCase("the person's own hands ask about any file") { t in
            guard let (lampd, _) = setUp(t) else { return }
            let desk = RequestDesk(paths: Q.desk(lampd).paths)
            let place = WorkFolder(paths: desk.paths, asker: RequestAsker(isPerson: true), project: "shop")
            t.expectNil(place.refusal(lampd.home + "/.ssh"))
            let above = (TargetReader.real(lampd.home) ?? "") as NSString, parent = above.deletingLastPathComponent
            t.expect(WorkFolder(paths: desk.paths, asker: RequestAsker(session: "s"), project: (parent as NSString).lastPathComponent).refusal(parent)?.contains("holds it") == true, "what holds the home folder")
            let agent = WorkFolder(paths: desk.paths, asker: RequestAsker(session: "s"), project: ".ssh")
            t.expect(agent.refusal(lampd.home + "/.ssh") != nil, "a hidden folder is no project's")
            t.expect(WorkFolder(paths: desk.paths, asker: RequestAsker(session: "s"), project: "shop").refusal(lampd.home + "/nowhere/shop") != nil, "one that is not there")
        },
    ])
}
