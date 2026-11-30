import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// A worktree taken away at the person's word, and everything that keeps it (D342).
enum FolderRemovalSuite {

    typealias F = FolderF

    /// A worktree of a task, its commit on a remote: it may go.
    static func with(_ t: Assertions, _ body: (LampDPaths, String, Worktree) throws -> Void) {
        FolderSuite.with(t) { p, repo in
            let remote = p.home + "/remote.git"
            try FileManager.default.createDirectory(atPath: remote, withIntermediateDirectories: true)
            F.git(remote, ["init", "-q", "--bare"])
            F.git(repo, ["remote", "add", "origin", remote]); F.git(repo, ["push", "-q", "origin", "main"])
            try F.whole(p, F.record("a", repo))
            guard let row = F.worktrees(p).first, row.state == .ready else { return t.fail("no worktree") }
            try body(p, repo, row)
        }
    }

    static func stays(_ p: LampDPaths, _ row: Worktree) throws -> String { try F.keeper(p).reasonsToStay(row).joined(separator: " | ") }
    static func refused(_ p: LampDPaths, _ row: Worktree) throws -> String {
        if case .stays(let why) = try F.keeper(p).remove(row.id) { return why.joined(separator: " | ") }
        return "removed"
    }

    static let suite = TestSuite("lampd folders: what may be taken away", [

        TestCase("clean, its commit on the remote, nobody inside: git takes it away, its branch stays, its line stays; asked again it is not there") { t in
            with(t) { p, repo, row in
                t.expectEqual(try stays(p, row), "")
                t.expectEqual(try refused(p, row), "removed")
                t.expect(!FileManager.default.fileExists(atPath: row.path))
                t.expect(F.git(repo, ["branch", "--list", "a-a"]).contains("a-a"), "its branch")
                t.expect(!F.git(repo, ["worktree", "list"]).contains(row.path))
                t.expectEqual(F.worktrees(p).map(\.state), [.removed])
                t.expect(try refused(p, row).contains("it is removed"))
                t.expectEqual(F.text(repo + "/README.md"), "one\n")
                t.expectEqual(try F.whole(p, F.record("a", repo)).path, repo + "/.claude/worktrees/a-a-2", "another, when it is run again: its branch is there")
            }
        },

        TestCase("each thing in it keeps it, whole and as it was: a change, a staged one, a file git has not, an ignored one, a commit, a stash, a rebase, a lock, a nested repository") { t in
            let things: [(String, (String, String) -> Void, String)] = [
                ("a change", { path, _ in F.write(path + "/README.md", "changed\n") }, "README.md"),
                ("a staged one", { path, _ in F.write(path + "/new.txt", "x"); F.git(path, ["add", "new.txt"]) }, "new.txt"),
                ("a file git has not", { path, _ in F.write(path + "/notes.txt", "x") }, "notes.txt"),
                ("an ignored one", { path, _ in F.write(path + "/.claude/keys", "x") }, ".claude"),
                ("a file deleted", { path, _ in try? FileManager.default.removeItem(atPath: path + "/README.md") }, "README.md"),
                ("a commit", { path, _ in F.commit(path, "c.txt", "c") }, "is on no remote"),
                ("a stash of its branch", { path, _ in F.write(path + "/README.md", "s\n"); F.git(path, ["stash", "push", "-q", "-m", "half: done"]) }, "a stash"),
                ("a stash nobody can say whose", { path, repo in
                    F.write(repo + "/README.md", "s\n")
                    let id = F.git(repo, ["stash", "create"])
                    F.git(repo, ["checkout", "-q", "README.md"]); F.git(repo, ["stash", "store", "-m", "kept", id])
                }, "a stash"),
                ("a stash of no branch", { path, _ in F.git(path, ["checkout", "-q", "--detach"]); F.write(path + "/README.md", "s\n"); F.git(path, ["stash", "-q"]); F.git(path, ["checkout", "-q", "a-a"]) }, "a stash"),
                ("a rebase", { path, _ in F.write(F.git(path, ["rev-parse", "--absolute-git-dir"]) + "/rebase-merge/head-name", "x") }, "a rebase"),
                ("a lock", { path, _ in F.write(F.git(path, ["rev-parse", "--absolute-git-dir"]) + "/index.lock", "") }, "git command"),
                ("a repository in it", { path, _ in F.repository(path + "/inner") }, "inner"),
                ("another branch", { path, _ in F.git(path, ["checkout", "-q", "-b", "other"]) }, "«other»"),
                ("no branch", { path, _ in F.git(path, ["checkout", "-q", "--detach"]) }, "no branch"),
                ("unlocked", { path, repo in F.git(repo, ["worktree", "unlock", path]) }, "the mark"),
                ("locked by somebody else", { path, repo in F.git(repo, ["worktree", "unlock", path]); F.git(repo, ["worktree", "lock", "--reason", "mine", path]) }, "the mark"),
            ]
            for (name, make, word) in things {
                with(t) { p, repo, row in
                    make(row.path, repo)
                    let before = F.print(row.path)
                    let why = try refused(p, row)
                    t.expect(why.contains(word), "\(name): \(why)")
                    t.expectEqual(F.print(row.path), before, "\(name): as it was")
                    t.expectEqual(F.worktrees(p).map(\.state), [.ready], name)
                }
            }
        },

        TestCase("a stash of another branch is not its own; a hidden untracked setting hides nothing") { t in
            with(t) { p, repo, row in
                F.write(repo + "/README.md", "s\n"); F.git(repo, ["stash", "push", "-q", "-m", "for a-a: no"])
                F.git(repo, ["config", "status.showUntrackedFiles", "no"])
                t.expectEqual(try stays(p, row), "")
                F.write(row.path + "/notes.txt", "x")
                t.expect(try stays(p, row).contains("notes.txt"))
            }
        },

        TestCase("a commit is on a remote when the remote says so now: one that does not answer, one that forgot it, none at all, one whose settings name a program") { t in
            with(t) { p, repo, row in
                F.commit(row.path, "c.txt", "c"); F.git(row.path, ["push", "-q", "origin", "a-a"])
                t.expectEqual(try stays(p, row), "", "pushed")
                F.git(p.home + "/remote.git", ["update-ref", "-d", "refs/heads/a-a"])
                t.expect(F.git(row.path, ["rev-parse", "refs/remotes/origin/a-a"]) == F.git(row.path, ["rev-parse", "HEAD"]), "this side still says it is there")
                t.expect(try refused(p, row).contains("is on no remote"), (try? stays(p, row)) ?? "-")
                try FileManager.default.moveItem(atPath: p.home + "/remote.git", toPath: p.home + "/off.git")
                t.expect(try refused(p, row).contains("did not answer"))
                try FileManager.default.moveItem(atPath: p.home + "/off.git", toPath: p.home + "/remote.git")
                F.git(row.path, ["push", "-q", "origin", "a-a"])
                t.expectEqual(try stays(p, row), "")
                let ran = p.home + "/ran"
                F.git(repo, ["config", "remote.origin.uploadpack", "touch '\(ran)'; git-upload-pack"])
                t.expect(try refused(p, row).contains("remote.origin.uploadpack"))
                t.expect(!FileManager.default.fileExists(atPath: ran), "and it was not run")
                F.git(repo, ["config", "--unset", "remote.origin.uploadpack"])
                F.git(repo, ["remote", "remove", "origin"])
                t.expect(try refused(p, row).contains("the repository has none"))
                t.expect(FileManager.default.fileExists(atPath: row.path))
            }
        },

        TestCase("a process inside, working there or with a file of it open, and a run that has it: it stays; nobody can say, it stays") { t in
            with(t) { p, repo, row in
                for words in [["-c", "cd '\(row.path)' && exec sleep 30"], ["-c", "exec sleep 30 < '\(row.path)/README.md'"]] {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/bin/sh")
                    process.arguments = words
                    process.standardOutput = FileHandle.nullDevice
                    try process.run()
                    defer { kill(process.processIdentifier, SIGKILL); process.waitUntilExit() }
                    let end = Date().addingTimeInterval(10)
                    while WorktreeGit.processes(in: row.path) == [], Date() < end { usleep(20_000) }
                    t.expect(try refused(p, row).contains("process \(process.processIdentifier)"), (try? stays(p, row)) ?? "-")
                }
                var keeper = try F.keeper(p)
                keeper.processes = { _ in nil }
                t.expect(keeper.reasonsToStay(row).joined().contains("nobody can say"))
                let run = try F.run(p, F.record("a", repo))
                _ = F.place(p, run, F.record("a", repo))
                t.expect(try refused(p, row).contains("a#2 is working in it"), (try? stays(p, row)) ?? "-")
                try F.end(p, run)
                t.expectEqual(try stays(p, row), "")
            }
        },

        TestCase("only of a folder this engine made and wrote down: the person's own worktree, the project's folder, a link put in its place, a folder moved there") { t in
            with(t) { p, repo, row in
                F.git(repo, ["worktree", "add", "-q", p.home + "/hers", "-b", "hers"])
                t.expectEqual(try F.keeper(p).remove("hers"), .stays(["no worktree hers"])); t.expectEqual(try F.keeper(p).remove(repo), .stays(["no worktree \(repo)"]))
                try FileManager.default.moveItem(atPath: row.path, toPath: p.home + "/moved")
                try FileManager.default.createSymbolicLink(atPath: row.path, withDestinationPath: p.home + "/hers")
                t.expect(try refused(p, row).contains("leads somewhere else"))
                t.expect(FileManager.default.fileExists(atPath: p.home + "/hers/README.md"))
                try FileManager.default.removeItem(atPath: row.path)
                // A repository of the person's where the worktree was.
                F.repository(row.path)
                t.expect(try refused(p, row) != "removed")
                t.expectEqual(F.text(row.path + "/README.md"), "one\n")
            }
        },

        TestCase("one that comes first keeps it, and one that comes after is never in half of it; what was cut short in the middle is put right by the next that asks") { t in
            with(t) { p, repo, row in
                let record = F.record("a", repo), store = try Store.open(p)
                try store.write { tx in _ = try tx.move(worktree: row.id, from: [.ready], to: .removing) { $0.why = "was ready" } }
                F.git(repo, ["worktree", "unlock", row.path])
                // Whoever was taking it away is gone: the next takes it up, marked again.
                let again = try F.whole(p, F.record("b", repo))
                t.expect(again.path != row.path)
                let run = try store.read { try $0.all(Engine.Run.self, where: "execution = 'a'", order: "n").last! }
                let plan = try store.read { try FolderPlan.of(record, teams: TeamsConfig(), tx: $0) }
                let made = try WorktreeMaker(paths: p, store: store).prepare(plan, run: run.id)
                t.expectEqual(made.row.path, row.path); t.expectEqual(made.row.state, .ready)
                t.expect(F.git(repo, ["worktree", "list", "--porcelain"]).contains("locked lampd \(row.id)"))
                try store.write { tx in _ = try tx.move(worktree: row.id, from: [.ready], to: .removing) }
                F.git(repo, ["worktree", "unlock", row.path]); F.git(repo, ["worktree", "remove", row.path])
                t.expectEqual(try F.keeper(p).remove(row.id), .removed, "it was already gone")
                t.expectEqual(F.worktrees(p).first?.state, .removed)
            }
        },
    ])
}
