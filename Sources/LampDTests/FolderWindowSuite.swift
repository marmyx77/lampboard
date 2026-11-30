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

        // theirs: server/src/__tests__/git-workspace-expiration.test.ts › reconstructable Git expiration › nested checkouts as worktrees of a shared base › saves history kept only in the nested worktree's reflog and restores it there
        TestCase("the same commit with no reflog kept, with the reflog expired, dated 2020 by its author, its file's time set back, and packed: nothing reaches it, and it stays; an old one nothing reaches is no work of its") { t in
            for variant in ["no reflog", "expired", "backdated", "touched", "packed"] {
                FolderSuite.with(t) { p, repo in
                    let remote = p.home + "/remote.git"
                    try FileManager.default.createDirectory(atPath: remote, withIntermediateDirectories: true)
                    F.git(remote, ["init", "-q", "--bare"]); F.git(repo, ["remote", "add", "origin", remote])
                    // An old one, before the worktree: amended away in the person's own checkout.
                    F.commit(repo, "old.txt", "old", "old"); F.git(repo, ["commit", "-q", "--amend", "-m", "old again"]); F.git(repo, ["push", "-q", "origin", "main"])
                    F.git(repo, ["reflog", "expire", "--expire=now", "--all"])
                    if variant == "no reflog" { F.git(repo, ["config", "core.logAllRefUpdates", "false"]) }
                    usleep(2_100_000)
                    try F.whole(p, F.record("a", repo))
                    guard let row = F.worktrees(p).first else { return t.fail("no worktree") }
                    t.expectEqual(try W.stays(p, row), "", "\(variant): the old one is nobody's here")
                    F.git(row.path, ["checkout", "-q", "--detach"])
                    F.write(row.path + "/lost.txt", "only here"); F.git(row.path, ["add", "lost.txt"])
                    // Its date is its author's word: an agent's says 2020.
                    let old = ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_COMMITTER_DATE": "2020-01-01T00:00:00Z", "GIT_AUTHOR_DATE": "2020-01-01T00:00:00Z"]
                    _ = try Command.run(WorktreeGit.locate() ?? "/usr/bin/git", ["-C", row.path, "-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-q", "-m", "lost"],
                                        deadline: 60, environment: variant == "backdated" || variant == "touched" ? old : ["GIT_CONFIG_GLOBAL": "/dev/null"])
                    let lost = F.git(row.path, ["rev-parse", "HEAD"])
                    F.git(row.path, ["checkout", "-q", "a-a"])
                    if variant != "no reflog" { F.git(repo, ["reflog", "expire", "--expire=now", "--all"]) }
                    if variant == "packed" {
                        // Into a pack of what nothing reaches: no file of its own any more.
                        F.git(repo, ["repack", "-q", "-a", "-d", "--cruft"])
                        t.expect(!FileManager.default.fileExists(atPath: WorktreeGit.real(repo) + "/.git/objects/" + lost.prefix(2) + "/" + lost.dropFirst(2)), "packed")
                    }
                    if variant == "touched" {
                        _ = try Command.run("/usr/bin/touch", ["-d", "2020-01-01", WorktreeGit.real(repo) + "/.git/objects/" + lost.prefix(2) + "/" + lost.dropFirst(2)], deadline: 10)
                    }
                    let why = try W.refused(p, row)
                    t.expect(why.contains("reachable from no branch, tag or remote, and was written since it was"), "\(variant): \(why)")
                    t.expect(FileManager.default.fileExists(atPath: row.path + "/.git"), variant)
                }
            }
        },

        TestCase("a commit written where the repository's alternates say: in its own folder of git's, or in one added since: it stays; an old one elsewhere, untouched, is nobody's way") { t in
            for variant in ["in its own git folder", "added elsewhere", "old"] {
                FolderSuite.with(t) { p, repo in
                    let remote = p.home + "/remote.git", common = WorktreeGit.real(repo) + "/.git/objects"
                    try FileManager.default.createDirectory(atPath: remote, withIntermediateDirectories: true)
                    F.git(remote, ["init", "-q", "--bare"]); F.git(repo, ["remote", "add", "origin", remote]); F.git(repo, ["push", "-q", "origin", "main"])
                    let old = p.home + "/old-objects"
                    if variant == "old" {
                        try FileManager.default.createDirectory(atPath: old + "/info", withIntermediateDirectories: true)
                        F.write(common + "/info/alternates", old + "\n")
                        usleep(2_100_000)
                    }
                    try F.whole(p, F.record("a", repo))
                    guard let row = F.worktrees(p).first else { return t.fail("no worktree") }
                    let admin = F.git(row.path, ["rev-parse", "--absolute-git-dir"])
                    if variant == "old" { t.expectEqual(try W.stays(p, row), "", "an old alternate, nothing in it since"); return }
                    let place = variant == "added elsewhere" ? p.home + "/new-objects" : admin + "/objs"
                    try FileManager.default.createDirectory(atPath: place, withIntermediateDirectories: true)
                    F.write(common + "/info/alternates", place + "\n")
                    F.git(row.path, ["checkout", "-q", "--detach"]); F.write(row.path + "/lost.txt", "only there"); F.git(row.path, ["add", "lost.txt"])
                    _ = try Command.run(WorktreeGit.locate() ?? "/usr/bin/git", ["-C", row.path, "-c", "user.name=T", "-c", "user.email=t@example.com", "commit", "-q", "-m", "lost"], deadline: 60,
                                        environment: ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_OBJECT_DIRECTORY": place, "GIT_ALTERNATE_OBJECT_DIRECTORIES": common])
                    F.git(row.path, ["checkout", "-q", "a-a"]); F.git(repo, ["reflog", "expire", "--expire=now", "--all"])
                    let why = try W.refused(p, row)
                    t.expect(why.contains("which goes with it") || why.contains("was changed since it was made"), "\(variant): \(why)")
                    t.expect(FileManager.default.fileExists(atPath: place), variant)
                }
            }
        },

        TestCase("its HEAD at more commits than can be looked at one by one: it stays") { t in
            W.with(t) { p, repo, row in
                let head = F.git(row.path, ["rev-parse", "HEAD"]), log = F.git(row.path, ["rev-parse", "--absolute-git-dir"]) + "/logs/HEAD"
                var stream = ""
                for n in 0..<2_001 { stream += "commit refs/heads/many\nmark :\(n + 1)\ncommitter T <t@example.com> \(1_800_000_000 + n) +0000\ndata 1\nx\n\n" }
                F.write(p.home + "/stream", stream)
                _ = try Command.run("/bin/sh", ["-c", "git -C '\(repo)' fast-import --quiet < '\(p.home)/stream'"], deadline: 120)
                let all = F.git(repo, ["rev-list", "refs/heads/many"]).split(separator: "\n")
                t.expectEqual(all.count, 2_001)
                F.write(log, (F.text(log) ?? "") + all.map { "\(head) \($0) T <t@example.com> 1800000000 +0000\tmany\n" }.joined())
                t.expect(try W.refused(p, row).contains("too many to say each is kept elsewhere"))
                t.expect(FileManager.default.fileExists(atPath: row.path))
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
