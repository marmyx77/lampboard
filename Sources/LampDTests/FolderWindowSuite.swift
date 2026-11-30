import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// What happens to a folder between two looks, and what only one check stands for.
enum FolderWindowSuite {

    typealias F = FolderF
    typealias W = FolderRemovalSuite

    /// `body` at `point`, in this process, once.
    static func at(_ point: FolderFault, _ body: @escaping () -> Void, _ run: () throws -> Void) rethrows {
        var done = false
        FolderFault.at = { if $0 == point, !done { done = true; body() } }
        defer { FolderFault.at = nil }
        try run()
    }

    static let suite = TestSuite("lampd folders: between two looks", [

        // theirs: server/src/__tests__/git-workspace-expiration.test.ts › reconstructable Git expiration › nested checkouts as worktrees of a shared base › saves history kept only in the nested worktree's reflog and restores it there
        TestCase("a commit made on no branch, and one a rebase left behind: only its HEAD remembers them, and it stays") { t in
            W.with(t) { p, repo, row in
                F.git(row.path, ["checkout", "-q", "--detach"]); F.commit(row.path, "lost.txt", "only here"); F.git(row.path, ["checkout", "-q", "a-a"])
                let why = try W.refused(p, row)
                t.expect(why.contains("is on no branch, tag or remote"), why)
                t.expect(FileManager.default.fileExists(atPath: row.path))
            }
            W.with(t) { p, repo, row in
                F.commit(row.path, "a.txt", "a"); F.git(row.path, ["push", "-q", "origin", "a-a"])
                F.commit(row.path, "b.txt", "b"); F.git(row.path, ["reset", "-q", "--hard", "HEAD~1"])
                t.expect(try W.refused(p, row).contains("is on no branch, tag or remote"))
                // Kept on a branch of its own, it may go.
                F.git(repo, ["branch", "kept", F.git(row.path, ["rev-parse", "HEAD@{1}"])])
                t.expectEqual(try W.stays(p, row), "")
            }
        },

        TestCase("refused at the first look, nothing is touched: not moved, not unlocked") { t in
            W.with(t) { p, repo, row in
                F.write(row.path + "/README.md", "changed\n")
                var reached: [FolderFault] = []
                FolderFault.at = { reached.append($0) }
                defer { FolderFault.at = nil }
                t.expect(try W.refused(p, row).contains("README.md"))
                t.expectEqual(reached, [])
                t.expect(F.git(repo, ["worktree", "list", "--porcelain"]).contains("locked lampd \(row.id)"))
            }
        },

        TestCase("an ignored file written after the first look, after its own write, or after it was moved aside: it stays, where it was, with the file") { t in
            for point in [FolderFault.looked, .removing, .moved] {
                W.with(t) { p, repo, row in
                    let path = row.path
                    var written = ""
                    try at(point, {
                        let now = WorktreeGit.exists(WorktreeKeeper.aside(row)) ? WorktreeKeeper.aside(row) : path
                        written = now
                        // Ignored, the only copy of a key: git, unforced, would take it with the rest.
                        F.write(now + "/.claude/key", "late")
                    }) {
                        t.expect(try W.refused(p, row) != "removed", "\(point)")
                    }
                    t.expect(!written.isEmpty, "\(point)")
                    t.expectEqual(F.text(path + "/.claude/key"), "late", "\(point)")
                    t.expect(!WorktreeGit.exists(WorktreeKeeper.aside(row)), "\(point): put back")
                    t.expectEqual(F.worktrees(p).first?.state, .ready, "\(point)")
                    t.expect(F.git(repo, ["worktree", "list", "--porcelain"]).contains("locked lampd \(row.id)"), "\(point): marked again")
                }
            }
        },

        TestCase("a change in what it tracks, written in the last moment before git is asked: git, never forced, keeps it, and it is put back") { t in
            W.with(t) { p, repo, row in
                try at(.unlocked, { F.write(WorktreeKeeper.aside(row) + "/README.md", "last\n") }) {
                    t.expect(try W.refused(p, row).contains("git would not"))
                }
                t.expectEqual(F.text(row.path + "/README.md"), "last\n")
                t.expectEqual(F.worktrees(p).first?.state, .ready)
                t.expect(F.git(repo, ["worktree", "list", "--porcelain"]).contains("locked lampd \(row.id)"))
            }
        },

        TestCase("a run that comes between the first look and the removal's own write keeps it; a run that has it is said by the look itself") { t in
            W.with(t) { p, repo, row in
                var run: Engine.Run?
                try at(.looked, { run = try? F.run(p, F.record("a", repo)); if let run { _ = F.place(p, run, F.record("a", repo)) } }) {
                    t.expect(try W.refused(p, row).contains("a#2 is working in it"))
                }
                t.expect(FileManager.default.fileExists(atPath: row.path))
                t.expect(try W.stays(p, row).contains("a#2 is working in it"), "the look alone")
                if let run { try F.end(p, run) }
            }
        },

        TestCase("another disk, a copy of it put in its place, git that will not move it: it stays, marked, where it was") { t in
            W.with(t) { p, repo, row in
                try Store.open(p).write { tx in _ = try tx.move(worktree: row.id, from: [.ready], to: .ready) { $0.device = -1 } }
                t.expect(try W.refused(p, F.worktrees(p)[0]).contains("another disk"))
            }
            W.with(t) { p, repo, row in
                // Moved by git, and a copy of it where it was: its .git points to another's.
                F.git(repo, ["worktree", "unlock", row.path]); F.git(repo, ["worktree", "move", row.path, p.home + "/moved"])
                try FileManager.default.copyItem(atPath: p.home + "/moved", toPath: row.path)
                t.expectEqual(try F.whole(p, F.record("a", repo)).reason, "not_registered")
                t.expect(try W.refused(p, row).contains("no worktree of its repository"))
            }
            W.with(t) { p, repo, row in
                let lib = F.repository(p.home + "/lib")
                F.git(row.path, ["-c", "protocol.file.allow=always", "submodule", "add", "-q", lib, "lib"]); F.git(row.path, ["commit", "-q", "-m", "lib"])
                F.git(row.path, ["push", "-q", "origin", "a-a"])
                let why = try W.refused(p, row)
                t.expect(why.contains("git would not"), why)
                t.expect(FileManager.default.fileExists(atPath: row.path + "/lib/README.md"))
                t.expect(F.git(repo, ["worktree", "list", "--porcelain"]).contains("locked lampd \(row.id)"), "marked again")
                t.expectEqual(F.worktrees(p).first?.state, .ready)
            }
        },

        TestCase("cut short while moved aside: the next that asks puts it back, marked, and it is taken up again") { t in
            W.with(t) { p, repo, row in
                let store = try Store.open(p)
                try store.write { tx in _ = try tx.move(worktree: row.id, from: [.ready], to: .removing) { $0.why = "was ready" } }
                F.git(repo, ["worktree", "unlock", row.path]); F.git(repo, ["worktree", "move", row.path, WorktreeKeeper.aside(row)])
                t.expectEqual(try F.whole(p, F.record("a", repo)).path, row.path)
                t.expect(!WorktreeGit.exists(WorktreeKeeper.aside(row)))
                t.expect(F.git(repo, ["worktree", "list", "--porcelain"]).contains("locked lampd \(row.id)"))
            }
        },

        TestCase("stashes nobody can say whose: one with no branch's words, one with a branch and no work's words, one of a branch inside its name") { t in
            for (message, keeps) in [("kept", true), ("On a-a", true), ("WIP on a-a: x", true), ("On a-a-other: x", false), ("On main: for a-a: no", false)] {
                W.with(t) { p, repo, row in
                    F.write(repo + "/README.md", "s\n")
                    let id = F.git(repo, ["stash", "create"])
                    F.git(repo, ["checkout", "-q", "README.md"]); F.git(repo, ["stash", "store", "-m", message, id])
                    t.expectEqual(try W.stays(p, row).contains("a stash"), keeps, message)
                }
            }
        },

        TestCase("git's own look, lampd's, is nobody inside; git another program runs there is somebody") { t in
            W.with(t) { p, repo, row in
                func hold(_ tool: String, _ words: [String]) throws -> Process {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: tool)
                    process.arguments = words
                    process.currentDirectoryURL = URL(fileURLWithPath: row.path)
                    process.standardInput = Pipe()
                    process.standardOutput = FileHandle.nullDevice
                    try process.run()
                    return process
                }
                let git = WorktreeGit.locate() ?? "/usr/bin/git"
                let mine = try hold(git, ["cat-file", "--batch"])
                defer { kill(mine.processIdentifier, SIGKILL); mine.waitUntilExit() }
                usleep(200_000)
                t.expectEqual(try W.stays(p, row), "", "this process's own git")
                let theirs = try hold("/bin/sh", ["-c", "\(git) cat-file --batch; true"])
                defer {
                    // Its git first: nothing is left behind.
                    for pid in WorktreeGit.processes(in: row.path) ?? [] where pid != mine.processIdentifier { kill(pid, SIGKILL) }
                    kill(theirs.processIdentifier, SIGKILL); theirs.waitUntilExit()
                }
                usleep(200_000)
                t.expect(try W.stays(p, row).contains("process"), "a shell's git")
            }
        },

        TestCase("making: a folder or a branch of that name costs no attempt; what is wrong once it is made is said and left; a parent outside the repository is not made") { t in
            FolderSuite.with(t) { p, repo in
                F.write(repo + "/.claude/worktrees/a-a/mine.txt", "the person's"); F.git(repo, ["branch", "a-a-2"])
                t.expectEqual(try F.whole(p, F.record("a", repo)).path, repo + "/.claude/worktrees/a-a-3")
                t.expectEqual(F.worktrees(p).map(\.state), [.ready], "no attempt that git refused")
                try at(.made, { F.git(repo + "/.claude/worktrees/b-b", ["checkout", "-q", "-b", "else"]) }) {
                    t.expectEqual(try F.whole(p, F.record("b", repo)).reason, "git_worktree_branch_mismatch")
                }
                t.expectEqual(F.worktrees(p).last?.state, .left)
                try F.set(p, FolderPlan.scope(task: "c"), FolderPolicy(mode: .isolated, strategy: FolderStrategy(.worktree, parent: .said(p.home + "/elsewhere/trees"))))
                t.expectEqual(try F.whole(p, F.record("c", repo)).reason, "worktree_not_made")
                t.expect(!FileManager.default.fileExists(atPath: p.home + "/elsewhere"))
            }
        },
    ])
}
