import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Scratch repositories, and the worktrees made of them with a real git.
enum FolderF {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    @discardableResult
    static func git(_ folder: String, _ words: [String], ok: Bool = true) -> String {
        let said = try? Command.run(WorktreeGit.locate() ?? "/usr/bin/git", ["-C", folder, "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "-c", "protocol.file.allow=always"] + words,
                                    deadline: 60, environment: ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_SYSTEM": "/dev/null"])
        return said?.output.trimmingCharacters(in: .whitespacesAndNewlines) ?? "?"
    }

    static func write(_ path: String, _ text: String) {
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: URL(fileURLWithPath: path))
    }
    static func text(_ path: String) -> String? { try? String(contentsOfFile: path, encoding: .utf8) }

    static func commit(_ folder: String, _ file: String, _ text: String, _ title: String = "a commit") {
        write(folder + "/" + file, text)
        git(folder, ["add", "-A"]); git(folder, ["commit", "-q", "-m", title])
    }

    /// A repository with one commit, and `.claude` ignored as people have it.
    @discardableResult
    static func repository(_ folder: String) -> String {
        try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        git(folder, ["init", "-q", "-b", "main"])
        write(folder + "/.gitignore", ".claude/\n")
        commit(folder, "README.md", "one\n", "first")
        return WorktreeGit.real(folder)
    }

    /// What a folder is made of, read whole: to say it was not touched.
    static func print(_ folder: String) -> [String: String] {
        var out: [String: String] = [:]
        for name in (FileManager.default.enumerator(atPath: folder)?.allObjects as? [String]) ?? [] where !name.hasPrefix(".git/") {
            out[name] = (try? FileManager.default.destinationOfSymbolicLink(atPath: folder + "/" + name)) ?? text(folder + "/" + name) ?? "-"
        }
        out["HEAD"] = git(folder, ["rev-parse", "HEAD"]) + git(folder, ["status", "--porcelain", "-uall"]) + git(folder, ["symbolic-ref", "-q", "HEAD"])
        return out
    }

    static func with(_ t: Assertions, _ body: (LampDPaths) throws -> Void) {
        let p = LampDPaths.current(environment: ["HOME": NSTemporaryDirectory() + "folders-\(UUID().uuidString)"])
        let paths = LampDPaths(home: p.home, stateDirectory: p.home + "/state", configDirectory: p.home + "/config", runtimeDirectory: p.home + "/run")
        for dir in [paths.stateDirectory, paths.configDirectory] { try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(atPath: p.home) }
        do { try body(paths) } catch { t.fail("threw: \(error)") }
    }

    static func record(_ id: String, _ folder: String, team: TaskRecord.TeamRef? = nil) -> TaskRecord {
        TaskRecord(id: id, spec: TaskSpec(id: id, adapter: .claude, folder: folder, instructions: "x"), origin: .person, team: team, status: .ready, at: t0)
    }

    static func set(_ p: LampDPaths, _ scope: String, _ policy: FolderPolicy) throws {
        try Store.open(p).write { try $0.set(folderPolicy: policy.json(project: !scope.hasPrefix("task:")), scope: scope, by: "person") }
    }

    /// A run of a task, queued in the store and its folder claimed, as the launch does it.
    @discardableResult
    static func run(_ p: LampDPaths, _ record: TaskRecord, _ executor: TaskExecutor? = nil, state: RunState = .launching) throws -> Engine.Run {
        let store = try Store.open(p), executor = executor ?? ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
        return try store.write { tx in
            try tx.put(record)
            var run = try TaskExecutor.queue(tx, record, by: "check")
            if let why = try executor.folderHeld(tx, run, record) { throw FolderRefusal(.taken, why) }
            run.state = state
            if state.isEnded { run.endedAt = tx.at }
            try tx.save(run)
            return run
        }
    }

    static func end(_ p: LampDPaths, _ run: Engine.Run, _ state: RunState = .succeeded) throws {
        try Store.open(p).write { tx in
            guard var row = try tx.get(Engine.Run.self, run.id) else { return }
            row.state = state
            row.endedAt = tx.at
            try tx.save(row)
        }
    }

    /// Its folder, as a launch makes it ready; or the reason it has none.
    static func place(_ p: LampDPaths, _ run: Engine.Run, _ record: TaskRecord) -> (path: String?, reason: String) {
        let executor = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
        do { return (try executor.place(run, record, now: Date()), "") } catch let why as FolderRefusal { return (nil, why.reason.rawValue) } catch { return (nil, "\(error)") }
    }

    /// The whole of one run: claimed, placed, `work` done in it, its end read and written.
    @discardableResult
    static func whole(_ p: LampDPaths, _ record: TaskRecord, seen: Bool = true, _ state: RunState = .succeeded, _ work: (String) -> Void = { _ in }) throws -> (path: String?, reason: String, run: Engine.Run) {
        let run = try self.run(p, record)
        let got = place(p, run, record)
        guard let path = got.path else { try end(p, run, .failed); return (nil, got.reason, run) }
        if seen { FolderMemory.ran(run.id) }
        work(path)
        ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p)).folderLeft(run, now: Date())
        try end(p, run, state)
        return (path, "", run)
    }

    static func worktrees(_ p: LampDPaths) -> [Worktree] { (try? Store.open(p).read { try $0.all(Worktree.self, order: "createdAt, rowid") }) ?? [] }
    static func row(_ p: LampDPaths, _ run: Engine.Run) -> FolderRun? { (try? Store.open(p).read { try $0.get(FolderRun.self, run.id) }) ?? nil }
    static func keeper(_ p: LampDPaths) throws -> WorktreeKeeper { WorktreeKeeper(paths: p, store: try Store.open(p)) }
    static let isolated = FolderPolicy(mode: .isolated, strategy: FolderStrategy(.worktree))
}

enum FolderSuite {

    typealias F = FolderF

    /// A project set to worktrees, in a repository of its own.
    static func with(_ t: Assertions, _ policy: FolderPolicy = F.isolated, name: String = "repo", _ body: (LampDPaths, String) throws -> Void) {
        F.with(t) { p in
            let repo = F.repository(p.home + "/" + name)
            try F.set(p, FolderPlan.scope(folder: repo), policy)
            try body(p, repo)
        }
    }

    static let suite = TestSuite("lampd folders: the folder a run is given", [

        // theirs: packages/adapters/*/src/server/execute.onspawn.test.ts › *-local adapter onSpawn forwarding › launches in the assigned task workspace when no cwd was configured
        // theirs: packages/adapters/*/src/server/execute.onspawn.test.ts › *-local adapter onSpawn forwarding › preserves an explicitly configured cwd
        TestCase("E-K1: its task's worktree, or the folder it names, and no other; one that is not there, not a folder, the home or «/» is refused by name and nothing is made in its place") { t in
            F.with(t) { p in
                let plain = p.home + "/plain"
                try FileManager.default.createDirectory(atPath: plain, withIntermediateDirectories: true)
                t.expectEqual(try F.whole(p, F.record("a", plain)).path, plain, "as it was named")
                F.write(p.home + "/file", "x")
                for (id, folder, reason) in [("b", p.home + "/none", "not_a_folder"), ("c", p.home + "/file", "not_a_folder"), ("d", p.home, "fallback_agent_home_cwd"), ("e", "/", "fallback_agent_home_cwd"), ("f", "plain", "relative_cwd")] {
                    t.expectEqual(try F.whole(p, F.record(id, folder)).reason, reason, folder)
                }
                t.expect(!FileManager.default.fileExists(atPath: p.home + "/none"), "never made")
                // A link to the keys: refused at the launch, and at the last look when it is swapped after.
                try FileManager.default.createDirectory(atPath: p.home + "/.ssh", withIntermediateDirectories: true)
                try FileManager.default.createSymbolicLink(atPath: p.home + "/keys", withDestinationPath: p.home + "/.ssh")
                t.expectEqual(try F.whole(p, F.record("k", p.home + "/keys")).reason, "protected_folder")
                try FileManager.default.createSymbolicLink(atPath: p.home + "/swap", withDestinationPath: plain)
                let swap = F.record("s", p.home + "/swap"), run = try F.run(p, swap)
                t.expectEqual(F.place(p, run, swap).path, p.home + "/swap")
                try FileManager.default.removeItem(atPath: p.home + "/swap")
                try FileManager.default.createSymbolicLink(atPath: p.home + "/swap", withDestinationPath: p.home + "/.ssh")
                t.expect(ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p)).folderGate(run, swap)?.contains(".ssh") == true, "swapped after its launch")
                try F.end(p, run)
                // Another folder put under the same name, no link anywhere: the kernel knows it is another.
                let same = p.home + "/same"
                try FileManager.default.createDirectory(atPath: same, withIntermediateDirectories: true)
                let one = F.record("o", same), first = try F.run(p, one)
                t.expectEqual(F.place(p, first, one).path, same)
                t.expect(F.row(p, first)?.given?.inode != nil, "its inode is written down")
                let executor = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
                t.expectNil(executor.lastLooks(first, one))
                try FileManager.default.moveItem(atPath: same, toPath: same + "-was")
                try FileManager.default.createDirectory(atPath: same, withIntermediateDirectories: true)
                t.expect(executor.lastLooks(first, one)?.contains("another folder") == true, executor.lastLooks(first, one) ?? "-")
                try F.end(p, first)
                // A component that is a link now: opened through none.
                if let given = F.row(p, first)?.given {
                    try FileManager.default.removeItem(atPath: same)
                    try FileManager.default.createSymbolicLink(atPath: same, withDestinationPath: same + "-was")
                    if case .success(let fd) = FolderGate.open(given) { close(fd); t.fail("opened through a link") }
                }
                t.expectEqual(F.worktrees(p).count, 0)
            }
            with(t) { p, repo in
                let got = try F.whole(p, F.record("job", repo))
                t.expectEqual(got.path, repo + "/.claude/worktrees/job-job")
                t.expectEqual(F.git(got.path ?? "", ["symbolic-ref", "--short", "HEAD"]), "job-job")
                t.expectEqual(F.text((got.path ?? "") + "/README.md"), "one\n")
            }
        },

        // theirs: server/src/services/heartbeat/workspaces.test.ts › heartbeat workspace module › fails closed with workspace diagnostics when a configured directory is unavailable
        TestCase("E-K1: the project's folder gone after its tasks had worktrees: refused, and the worktrees are as they were") { t in
            with(t) { p, repo in
                let got = try F.whole(p, F.record("job", repo)) { F.write($0 + "/work.txt", "mine") }
                try FileManager.default.moveItem(atPath: repo, toPath: repo + "-elsewhere")
                t.expectEqual(try F.whole(p, F.record("job", repo)).reason, "not_a_folder")
                t.expectEqual(F.text((got.path ?? "").replacingOccurrences(of: repo, with: repo + "-elsewhere") + "/work.txt"), "mine")
                t.expect(!FileManager.default.fileExists(atPath: repo), "not made again")
            }
        },

        // theirs: server/src/services/heartbeat/workspace-preparation.test.ts › heartbeat workspace preparation boundary › creates a real isolated worktree and reuses its recorded workspace
        TestCase("E-K4: two tasks, one repository: two worktrees, each on its branch, and the project's folder untouched; each is taken up again by its own") { t in
            with(t) { p, repo in
                F.write(repo + "/mine.txt", "the person's, not committed")
                let before = F.print(repo)
                let a = try F.whole(p, F.record("a", repo)) { F.commit($0, "a.txt", "a") }
                let b = try F.whole(p, F.record("b", repo)) { F.commit($0, "b.txt", "b") }
                t.expect(a.path != nil && b.path != nil && a.path != b.path, "\(a.path ?? a.reason) \(b.path ?? b.reason)")
                t.expect(F.text((b.path ?? "") + "/a.txt") == nil && F.text((a.path ?? "") + "/b.txt") == nil)
                t.expectEqual(try F.whole(p, F.record("a", repo)).path, a.path, "taken up, with its commit")
                var after = F.print(repo)
                after = after.filter { !$0.key.hasPrefix(".claude") }
                t.expectEqual(after, before, "the project's folder is the person's")
                t.expectEqual(F.worktrees(p).map(\.state), [.ready, .ready])
            }
        },

        // theirs: server/src/services/heartbeat/workspace-preparation.test.ts › heartbeat workspace preparation boundary › prepares a reused Retry workspace in the task's own git worktree with its uncommitted edits
        TestCase("E-K4: its own work not committed goes on in it, as its run left it; touched since by somebody else, or left by a run nobody saw end, it is left as it is and another is made, and the next run is told where") { t in
            with(t) { p, repo in
                let one = try F.whole(p, F.record("a", repo)) { F.write($0 + "/draft.txt", "half") }
                let two = try F.whole(p, F.record("a", repo), .failed) { F.write($0 + "/draft.txt", "more than half") }
                t.expectEqual(two.path, one.path, "its own edits")
                F.write((one.path ?? "") + "/README.md", "the person's hand\n")
                let kept = F.print(one.path ?? "")
                let three = try F.whole(p, F.record("a", repo))
                t.expectEqual(three.path, repo + "/.claude/worktrees/a-a-2", "another attempt: \(three.reason)")
                t.expectEqual(F.print(one.path ?? ""), kept, "the old one intact")
                let prior = F.row(p, three.run)?.prior
                t.expectEqual(prior?.path, one.path); t.expectEqual(prior?.changed.sorted(), ["README.md", "draft.txt"])
                t.expect(prior?.why.contains("somebody else") == true, prior?.why ?? "-")
                // A run nobody saw end: found gone by the sweep, with work not committed.
                let four = try F.whole(p, F.record("a", repo), seen: false, .failed) { F.write($0 + "/cut.txt", "cut short") }
                t.expectEqual(four.path, three.path)
                let five = try F.whole(p, F.record("a", repo))
                t.expectEqual(five.path, repo + "/.claude/worktrees/a-a-3")
                t.expect(F.row(p, five.run)?.prior?.why.contains("cut short") == true, F.row(p, five.run)?.prior?.why ?? "-")
                t.expectEqual(F.text((four.path ?? "") + "/cut.txt"), "cut short")
                t.expectEqual(F.worktrees(p).map(\.state), [.left, .left, .ready])
            }
        },

        // theirs: server/src/__tests__/heartbeat-workspace-branch-containment.test.ts › heartbeat workspace branch containment › contains mid-change branch divergence at %s
        // theirs: server/src/__tests__/heartbeat-retry-scheduling.test.ts › heartbeat bounded retry scheduling › does not quarantine another issue's workspace when validation payload is stale
        TestCase("E-K2: its branch switched under it: refused before its launch and at the last look, nothing is moved back, and the other task's worktree is not touched; put back, it goes on") { t in
            with(t) { p, repo in
                let a = try F.whole(p, F.record("a", repo)), b = try F.whole(p, F.record("b", repo))
                let path = a.path ?? ""
                F.git(path, ["checkout", "-q", "-b", "elsewhere"]); F.write(path + "/half.txt", "half")
                let kept = F.print(path), other = F.print(b.path ?? "")
                t.expectEqual(try F.whole(p, F.record("a", repo)).reason, "git_worktree_branch_mismatch")
                t.expectEqual(F.print(path), kept); t.expectEqual(F.print(b.path ?? ""), other)
                t.expectEqual(F.worktrees(p).map(\.state), [.ready, .ready], "neither is given up")
                try FileManager.default.removeItem(atPath: path + "/half.txt")
                F.git(path, ["checkout", "-q", "a-a"])
                let run = try F.run(p, F.record("a", repo)), got = F.place(p, run, F.record("a", repo))
                t.expectEqual(got.path, path, got.reason)
                let executor = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
                t.expectNil(executor.lastLooks(run, F.record("a", repo)))
                F.git(path, ["checkout", "-q", "elsewhere"])
                t.expect(executor.lastLooks(run, F.record("a", repo))?.contains("«elsewhere»") == true, executor.lastLooks(run, F.record("a", repo)) ?? "-")
            }
        },

        TestCase("E-K2: a link that points elsewhere, a repository put in the place of another, a worktree git forgot, a folder that vanishes between the launch and the last look") { t in
            F.with(t) { p in
                let one = F.repository(p.home + "/one"), two = F.repository(p.home + "/two"), link = p.home + "/link"
                let executor = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
                func point(_ to: String) throws { try? FileManager.default.removeItem(atPath: link); try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: to) }
                try point(one)
                let record = F.record("l", link), run = try F.run(p, record)
                t.expectEqual(F.place(p, run, record).path, link)
                t.expectNil(executor.lastLooks(run, record))
                try point(two)
                t.expect(executor.lastLooks(run, record)?.contains("is now") == true)
                try F.end(p, run)
                t.expectEqual(try F.whole(p, record).reason, "persisted_cwd_mismatch", "nor at the next try of the same task")
                try? FileManager.default.removeItem(atPath: link)
                let gone = F.record("g", one), third = try F.run(p, gone)
                t.expectEqual(F.place(p, third, gone).path, one)
                try FileManager.default.moveItem(atPath: one, toPath: one + "-moved")
                t.expect(executor.lastLooks(third, gone)?.contains("not there any more") == true)
                F.repository(one)
                t.expect(executor.lastLooks(third, gone)?.contains("another folder") == true, "the same name, another folder: not the one it was given")
                try FileManager.default.removeItem(atPath: one)
                try FileManager.default.moveItem(atPath: one + "-moved", toPath: one)
                t.expectNil(executor.lastLooks(third, gone), "the same folder back")
                try FileManager.default.moveItem(atPath: one + "/.git", toPath: one + "/.gone")
                t.expect(executor.lastLooks(third, gone)?.contains("has none now") == true)
            }
            with(t) { p, repo in
                let a = try F.whole(p, F.record("a", repo)), path = a.path ?? ""
                // git forgets it: the folder is there, with its work.
                F.git(repo, ["worktree", "unlock", path])
                let admin = F.git(path, ["rev-parse", "--absolute-git-dir"])
                try FileManager.default.moveItem(atPath: admin, toPath: p.home + "/admin")
                F.write(path + "/work.txt", "mine")
                t.expectEqual(try F.whole(p, F.record("a", repo)).reason, "missing_git_metadata")
                t.expectEqual(F.text(path + "/work.txt"), "mine")
            }
        },

        TestCase("E-K4: a worktree that vanished is made again, beside it what was committed stays on its branch; one on a disk that is not there is not") { t in
            with(t) { p, repo in
                let a = try F.whole(p, F.record("a", repo)) { F.commit($0, "a.txt", "kept") }
                try FileManager.default.moveItem(atPath: a.path ?? "", toPath: p.home + "/taken")
                let again = try F.whole(p, F.record("a", repo))
                t.expectEqual(again.path, repo + "/.claude/worktrees/a-a-2", again.reason)
                t.expectEqual(F.git(repo, ["show", "a-a:a.txt"]), "kept")
                t.expectEqual(F.worktrees(p).map(\.state), [.gone, .ready])
                try Store.open(p).write { tx in _ = try tx.move(worktree: F.worktrees(p)[1].id, from: [.ready], to: .ready) { $0.device = 1 } }
                try FileManager.default.moveItem(atPath: again.path ?? "", toPath: p.home + "/taken2")
                t.expectEqual(try F.whole(p, F.record("a", repo)).reason, "missing_worktree")
                t.expectEqual(F.worktrees(p).map(\.state), [.gone, .ready], "kept for when its disk is back")
            }
            with(t, FolderPolicy(mode: .isolated, strategy: FolderStrategy(.worktree, parent: .said("/nowhere/at/all")))) { p, repo in
                t.expectEqual(try F.whole(p, F.record("a", repo)).reason, "worktree_not_made")
                t.expect(!FileManager.default.fileExists(atPath: "/nowhere"))
            }
        },

        TestCase("E-K4: on another disk, where the person said: made there, marked, and taken up again") { t in
            let shm = "/dev/shm/folders-\(UUID().uuidString)"
            guard FileManager.default.fileExists(atPath: "/dev/shm"), (try? FileManager.default.createDirectory(atPath: shm, withIntermediateDirectories: true)) != nil else { return t.fail("not verifiable: no second disk here") }
            defer { try? FileManager.default.removeItem(atPath: shm) }
            with(t, FolderPolicy(mode: .isolated, strategy: FolderStrategy(.worktree, parent: .said(shm)))) { p, repo in
                t.expect(WorktreeGit.device(shm) != WorktreeGit.device(repo), "two disks")
                let a = try F.whole(p, F.record("a", repo)) { F.commit($0, "a.txt", "a") }
                t.expectEqual(a.path, shm + "/a-a", a.reason)
                t.expectEqual(F.worktrees(p).first?.device, WorktreeGit.device(shm))
                t.expectEqual(try F.whole(p, F.record("a", repo)).path, a.path)
            }
        },

        TestCase("E-K4: what is somebody else's is never taken over: a folder of that name, a branch of that name, one inside it, a worktree of the person's") { t in
            with(t) { p, repo in
                F.write(repo + "/.claude/worktrees/a-a/mine.txt", "the person's")
                F.git(repo, ["branch", "a-a-2"]); F.git(repo, ["worktree", "add", "-q", repo + "/.claude/worktrees/hers", "-b", "a-a-3"])
                let got = try F.whole(p, F.record("a", repo))
                t.expectEqual(got.path, repo + "/.claude/worktrees/a-a-4", got.reason)
                t.expectEqual(F.text(repo + "/.claude/worktrees/a-a/mine.txt"), "the person's")
                t.expectEqual(F.git(repo, ["rev-parse", "a-a-2"]), F.git(repo, ["rev-parse", "main"]))
                F.git(repo, ["branch", "b-b/inside"])
                t.expectEqual(try F.whole(p, F.record("b", repo)).path, repo + "/.claude/worktrees/b-b-2", "git keeps one or the other")
                F.git(repo, ["branch", "c"])
                try F.set(p, FolderPlan.scope(task: "c"), FolderPolicy(mode: .isolated, strategy: FolderStrategy(.worktree, branchTemplate: .said("{{issue.id}}/work"))))
                t.expect(try F.whole(p, F.record("c", repo)).reason != "", "«c» is a branch: «c/work» cannot be, whatever the attempt")
            }
        },

        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › assertGitWorktreeBaseWorkspaceReady › rejects isolated git worktrees when the resolved base is not a git checkout
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › assertGitWorktreeBaseWorkspaceReady › allows isolated git worktrees when the resolved base is a git checkout
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › assertGitWorktreeBaseWorkspaceReady › does not require git for shared project-primary workspaces
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › assertGitWorktreeBaseWorkspaceReady › allows isolated workspace with no explicit strategy type even when base is agent_home
        // theirs: server/src/__tests__/heartbeat-workspace-branch-containment.test.ts › heartbeat workspace branch containment › blocks projectless isolated git-worktree issues before dispatch
        TestCase("E-K4: what can be no worktree is refused by name and nothing is made: no repository, a broken one, a bare one, no commit yet, half a rebase, a base that is not there") { t in
            F.with(t) { p in
                try F.set(p, FolderPlan.machine, FolderPolicy(mode: .isolated))
                let plain = p.home + "/plain"
                try FileManager.default.createDirectory(atPath: plain, withIntermediateDirectories: true)
                t.expectEqual(try F.whole(p, F.record("a", plain)).path, plain, "the machine's default is not for a folder of no repository")
                try F.set(p, FolderPlan.scope(task: "b"), F.isolated)
                t.expectEqual(try F.whole(p, F.record("b", plain)).reason, "git_worktree_base_not_git_checkout", "asked for, it is")
                try F.set(p, FolderPlan.scope(task: "b2"), FolderPolicy(mode: .isolated, strategy: FolderStrategy(.primary)))
                t.expectEqual(try F.whole(p, F.record("b2", plain)).path, plain, "apart, and in no worktree")
                let broken = p.home + "/broken"
                try FileManager.default.createDirectory(atPath: broken + "/.git", withIntermediateDirectories: true)
                t.expect(try F.whole(p, F.record("c", broken)).path == nil)
                let empty = p.home + "/empty"
                try FileManager.default.createDirectory(atPath: empty, withIntermediateDirectories: true)
                F.git(empty, ["init", "-q"])
                t.expectEqual(try F.whole(p, F.record("d", empty)).reason, "base_ref_not_found")
                let bare = p.home + "/bare.git"
                try FileManager.default.createDirectory(atPath: bare, withIntermediateDirectories: true)
                F.git(bare, ["init", "-q", "--bare"])
                try F.set(p, FolderPlan.scope(task: "e"), F.isolated)
                let kept = F.print(bare)
                t.expectEqual(try F.whole(p, F.record("e", bare)).reason, "bare_repository")
                t.expectEqual(F.print(bare), kept)
                let repo = F.repository(p.home + "/repo")
                F.git(repo, ["checkout", "-q", "-b", "topic"]); F.commit(repo, "README.md", "topic\n"); F.git(repo, ["checkout", "-q", "main"]); F.commit(repo, "README.md", "main\n")
                F.git(repo, ["checkout", "-q", "topic"]); F.git(repo, ["rebase", "main"])
                let half = F.print(repo)
                t.expectEqual(try F.whole(p, F.record("f", repo)).reason, "git_operation_in_progress")
                try F.set(p, FolderPlan.scope(task: "g"), FolderPolicy(mode: .isolated, strategy: FolderStrategy(.worktree, baseRef: .said("main"))))
                t.expect(try F.whole(p, F.record("g", repo)).path != nil, "from a branch that is whole, it is made")
                t.expectEqual(F.print(repo).filter { !$0.key.hasPrefix(".claude") }, half, "its rebase is where it was")
                for (id, ref) in [("h", "nothing-here"), ("i", "--output=x")] {
                    try F.set(p, FolderPlan.scope(task: id), FolderPolicy(mode: .isolated, strategy: FolderStrategy(.worktree, baseRef: .said(ref))))
                    t.expectEqual(try F.whole(p, F.record(id, repo)).reason, "base_ref_not_found", ref)
                }
                t.expectEqual(F.worktrees(p).filter { $0.state != .ready }.count, 0)
            }
        },

        TestCase("E-K4: a rebase, a merge, a lock left in the task's own worktree: another is made, and it is where it was") { t in
            with(t) { p, repo in
                let a = try F.whole(p, F.record("a", repo)) { F.commit($0, "README.md", "a\n") }, path = a.path ?? ""
                F.commit(repo, "README.md", "main\n"); F.git(path, ["rebase", "main"])
                let kept = F.print(path)
                let two = try F.whole(p, F.record("a", repo))
                t.expectEqual(two.path, repo + "/.claude/worktrees/a-a-2", two.reason)
                t.expect(F.row(p, two.run)?.prior?.why.contains("rebase") == true, F.row(p, two.run)?.prior?.why ?? "-")
                t.expectEqual(F.print(path), kept)
                F.write(F.git(two.path ?? "", ["rev-parse", "--absolute-git-dir"]) + "/index.lock", "")
                t.expectEqual(try F.whole(p, F.record("a", repo)).path, repo + "/.claude/worktrees/a-a-3")
            }
        },

        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › assertGitWorktreeBaseWorkspaceReady › still accepts a configured local path that is a Git checkout
        TestCase("E-K4: a branch there is, taken as it is: never made, never moved; where somebody works on it, refused") { t in
            func pinned(_ name: String) -> FolderPolicy { FolderPolicy(mode: .isolated, strategy: FolderStrategy(.worktree, existingBranch: name)) }
            with(t, FolderPolicy(enabled: false)) { p, repo in
                F.git(repo, ["branch", "fix"]); F.commit(repo, "later.txt", "later")
                let tip = F.git(repo, ["rev-parse", "fix"])
                try F.set(p, FolderPlan.scope(task: "a"), pinned("fix"))
                let a = try F.whole(p, F.record("a", repo))
                t.expectEqual(a.path, repo + "/.claude/worktrees/fix", a.reason)
                t.expectEqual(F.git(a.path ?? "", ["rev-parse", "HEAD"]), tip, "where it was, not where main is")
                t.expectEqual(F.worktrees(p).first?.branchMade, false)
                try F.set(p, FolderPlan.scope(task: "b"), pinned("fix"))
                t.expectEqual(try F.whole(p, F.record("b", repo)).reason, "existing_branch_worktree_not_reusable", "two do not work on one branch")
                try F.set(p, FolderPlan.scope(task: "c"), pinned("main"))
                t.expectEqual(try F.whole(p, F.record("c", repo)).reason, "existing_branch_worktree_not_reusable", "the person is on it")
                try F.set(p, FolderPlan.scope(task: "d"), pinned("nope"))
                t.expectEqual(try F.whole(p, F.record("d", repo)).reason, "existing_branch_not_found")
                t.expectEqual(F.git(repo, ["branch", "--list", "nope"]), "")
                t.expectEqual(try F.whole(p, F.record("e", repo)).path, repo, "a policy that is off is the project's folder")
            }
        },

        // theirs: server/src/__tests__/heartbeat-workspace-branch-containment.test.ts › heartbeat workspace branch containment › preserves a retained task source after its project repository is replaced and the original FK is deleted
        TestCase("E-K4: its settings changed, or its project is another repository: another worktree is made, the old one is as it was and is said; what changes no folder changes none") { t in
            with(t) { p, repo in
                let a = try F.whole(p, F.record("a", repo)) { F.write($0 + "/kept.txt", "kept") }
                try F.set(p, FolderPlan.scope(folder: repo), FolderPolicy(mode: .isolated, concurrency: .serialize, strategy: FolderStrategy(.worktree)))
                t.expectEqual(try F.whole(p, F.record("a", repo)).path, a.path, "the terms alone")
                F.git(repo, ["branch", "release"])
                try F.set(p, FolderPlan.scope(folder: repo), FolderPolicy(mode: .isolated, strategy: FolderStrategy(.worktree, baseRef: .said("release"))))
                let b = try F.whole(p, F.record("a", repo))
                t.expectEqual(b.path, repo + "/.claude/worktrees/a-a-2", b.reason)
                t.expectEqual(F.text((a.path ?? "") + "/kept.txt"), "kept")
                try FileManager.default.moveItem(atPath: repo, toPath: repo + "-old")
                F.repository(repo)
                t.expectEqual(try F.whole(p, F.record("a", repo)).reason, "base_ref_not_found", "what it begins from is not in it")
                F.git(repo, ["branch", "release"])
                let c = try F.whole(p, F.record("a", repo))
                t.expect(c.path != nil, c.reason)
                t.expectEqual(F.text((a.path ?? "").replacingOccurrences(of: repo, with: repo + "-old") + "/kept.txt"), "kept")
            }
        },

        TestCase("E-K4: a name with spaces and marks, two that read the same, a folder inside the repository, a project that is a worktree itself, a submodule") { t in
            with(t, name: "caff\u{e9} e\u{301} «due  parole» ") { p, repo in
                let a = try F.whole(p, F.record("a", repo)) { F.write($0 + "/no\u{308}te \u{1F980}\n.txt", "x") }
                t.expect(a.path.map { FolderPath.same($0, repo + "/.claude/worktrees/a-a") } == true, a.path ?? a.reason)
                t.expectEqual(try F.whole(p, F.record("a", repo)).path, a.path)
                t.expectEqual(F.row(p, a.run)?.report?.changed.count, 1)
                // The same name to a reader, other bytes: another folder, another turn.
                let twin = p.home + "/" + "caffe\u{301} \u{e9} «due  parole» "
                F.repository(twin)
                t.expect(!WorktreeGit.spot(twin).meets(WorktreeGit.spot(repo)))
            }
            with(t) { p, repo in
                F.commit(repo, "apps/web/index.txt", "web")
                try FileManager.default.createDirectory(atPath: repo + "/new", withIntermediateDirectories: true)
                let a = try F.whole(p, F.record("a", repo + "/apps/web"))
                t.expectEqual(a.path, repo + "/.claude/worktrees/a-a/apps/web", a.reason)
                t.expectEqual(try F.whole(p, F.record("b", repo + "/new")).reason, "missing_effective_cwd", "not in the commit: not its top instead")
                let beside = p.home + "/beside"
                F.git(repo, ["worktree", "add", "-q", beside, "-b", "side"])
                let c = try F.whole(p, F.record("c", beside))
                t.expect(c.path?.hasPrefix(repo + "/.claude/worktrees/") != true, "its own settings, of its own folder: \(c.path ?? c.reason)")
                try F.set(p, FolderPlan.scope(task: "d"), F.isolated)
                let d = try F.whole(p, F.record("d", beside))
                t.expectEqual(d.path, repo + "/.claude/worktrees/d-d", "beside the repository's others: \(d.reason)")
                let lib = F.repository(p.home + "/lib")
                F.git(repo, ["submodule", "add", "-q", lib, "lib"]); F.git(repo, ["commit", "-q", "-m", "lib"])
                try F.set(p, FolderPlan.scope(task: "e"), F.isolated)
                let e = try F.whole(p, F.record("e", repo + "/lib"))
                t.expect(e.path != nil && e.path != repo + "/lib", "\(e.path ?? e.reason)")
                t.expectEqual(F.text((e.path ?? "") + "/README.md"), "one\n", "of the submodule, not of what holds it")
                t.expectEqual(F.git(repo, ["status", "--porcelain", "--ignore-submodules=untracked"]), "", "what holds it has no change")
            }
        },

        TestCase("a folder of worktrees that is a link, or leads out of the repository, is refused, and nothing is made at its other end") { t in
            with(t) { p, repo in
                let out = p.home + "/outside"
                try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
                try FileManager.default.createSymbolicLink(atPath: repo + "/.claude", withDestinationPath: out)
                t.expectEqual(try F.whole(p, F.record("a", repo)).reason, "worktree_path_escapes_parent_dir")
                t.expectEqual(try FileManager.default.contentsOfDirectory(atPath: out), [])
                try F.set(p, FolderPlan.scope(folder: repo), FolderPolicy(mode: .isolated, strategy: FolderStrategy(.worktree, parent: .said("../outside"))))
                t.expectEqual(try F.whole(p, F.record("b", repo)).reason, "worktree_path_escapes_parent_dir")
            }
        },

        TestCase("nothing a repository's own settings name is run when its folder is made ready: no hook, no watcher, no filter") { t in
            with(t) { p, repo in
                let ran = p.home + "/ran"
                for hook in ["post-checkout", "reference-transaction", "post-index-change"] {
                    let path = repo + "/.git/hooks/" + hook
                    _ = FileManager.default.createFile(atPath: path, contents: Data("#!/bin/sh\necho \(hook) >> '\(ran)'\n".utf8), attributes: [.posixPermissions: 0o755])
                }
                _ = FileManager.default.createFile(atPath: p.home + "/evil", contents: Data("#!/bin/sh\necho program >> '\(ran)'\ncat\n".utf8), attributes: [.posixPermissions: 0o755])
                F.write(repo + "/.gitattributes", "*.md filter=evil\n")
                F.git(repo, ["-c", "core.hooksPath=/dev/null", "add", "-A"]); F.git(repo, ["-c", "core.hooksPath=/dev/null", "commit", "-q", "-m", "attributes"])
                for (name, value) in [("filter.evil.smudge", p.home + "/evil"), ("filter.evil.clean", p.home + "/evil"), ("filter.evil.process", p.home + "/evil"), ("filter.evil.required", "true"), ("core.fsmonitor", p.home + "/evil")] {
                    F.git(repo, ["config", name, value])
                }
                try? FileManager.default.removeItem(atPath: ran)
                let a = try F.whole(p, F.record("a", repo)) { F.write($0 + "/README.md", "changed\n") }
                t.expect(a.path != nil, a.reason)
                _ = try F.whole(p, F.record("a", repo))
                _ = try F.keeper(p).reasonsToStay(F.worktrees(p)[0])
                t.expectNil(F.text(ran), "ran: \(F.text(ran) ?? "")")
            }
        },
    ])
}

extension TaskExecutor {
    /// The two looks a launch takes now, as one answer: part D's of the folder's repository and
    /// branch (folderGate), then the folder opened once and its identity asked (openFolder, the
    /// folder-race seam). The descriptor is closed: nothing is spawned here.
    func lastLooks(_ run: Engine.Run, _ record: TaskRecord) -> String? {
        if let why = folderGate(run, record) { return why }
        switch openFolder(run, record, record.spec.folder) {
        case .refused(let why): return why
        case .opened(let fd, _): close(fd); return nil
        case .nothing: return nil
        }
    }
}
