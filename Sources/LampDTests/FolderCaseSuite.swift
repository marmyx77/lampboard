import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The rest of Paperclip's cases with a transition, each by its name.
enum FolderCaseSuite {

    typealias F = FolderF

    static let suite = TestSuite("lampd folders: their cases", [

        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › assertGitSensitiveAdapterWorkspaceValid › rejects a workspace-linked issue when no execution workspace was persisted
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › assertGitSensitiveAdapterWorkspaceValid › rejects a persisted execution workspace linked to a different project workspace
        // theirs: server/src/__tests__/heartbeat-workspace-branch-containment.test.ts › heartbeat workspace branch containment › does not dispatch or rebind a retained source with %s authority
        TestCase("E-K2: nothing written down of its folder, or written down of another repository: no work, and what was written stays") { t in
            FolderSuite.with(t) { p, repo in
                let executor = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
                let a = try F.whole(p, F.record("a", repo)) { F.write($0 + "/kept.txt", "kept") }
                let run = try F.run(p, F.record("a", repo))
                t.expectEqual(executor.folderGate(run, F.record("a", repo)), "no folder was made ready for it")
                try F.end(p, run, .failed)
                // Its line says another repository: somebody else's word is not taken for it.
                let other = F.repository(p.home + "/other"), id = F.worktrees(p)[0].id
                try Store.open(p).write { tx in _ = try tx.move(worktree: id, from: [.ready], to: .ready) { $0.repository = other + "/.git" } }
                let before = F.worktrees(p)
                t.expectEqual(try F.whole(p, F.record("a", repo)).reason, "wrong_repository_root")
                t.expectEqual(F.worktrees(p), before, "not bound again")
                t.expectEqual(F.text((a.path ?? "") + "/kept.txt"), "kept"); t.expect(!FileManager.default.fileExists(atPath: other + "/kept.txt"))
            }
        },

        // theirs: server/src/__tests__/heartbeat-workspace-branch-containment.test.ts › heartbeat workspace branch containment › reuses a %s workspace when a private historical task worktree shares its Git root
        // theirs: server/src/services/heartbeat/workspace-preparation.test.ts › heartbeat workspace preparation boundary › prepares, reuses, and reopens a selected source containing an inaccessible private worktree
        TestCase("E-K2: another's worktree of the same repository, there, gone or closed, is in nobody's way") { t in
            FolderSuite.with(t) { p, repo in
                for name in ["hers", "gone", "closed"] { F.git(repo, ["worktree", "add", "-q", p.home + "/" + name, "-b", name]) }
                try FileManager.default.removeItem(atPath: p.home + "/gone")
                try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: p.home + "/closed")
                defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: p.home + "/closed") }
                let a = try F.whole(p, F.record("a", repo)) { F.write($0 + "/kept.txt", "kept") }
                t.expectEqual(try F.whole(p, F.record("a", repo)).path, a.path, a.reason)
                t.expectEqual(F.text(p.home + "/hers/README.md"), "one\n")
                t.expect(F.git(repo, ["worktree", "list"]).contains(p.home + "/gone"), "not pruned")
            }
        },

        // theirs: server/src/__tests__/heartbeat-retry-scheduling.test.ts › heartbeat bounded retry scheduling › does not quarantine an owned workspace that is no longer attached to the issue
        // theirs: server/src/services/heartbeat/workspace-preparation.test.ts › heartbeat workspace preparation boundary › a fresh retry creates independent files and Git storage instead of reopening a configured task branch
        // theirs: server/src/services/heartbeat/workspace-preparation.test.ts › heartbeat workspace preparation boundary › reuses a successful fresh task attempt for the next ordinary user turn
        // theirs: server/src/services/heartbeat/workspace-preparation.test.ts › heartbeat workspace preparation boundary › re-prepares the same fresh attempt after a restart in the directory that run bound (RC-35)
        // theirs: server/src/services/heartbeat/workspace-preparation.test.ts › heartbeat workspace preparation boundary › rejects a retained task attempt after its %s changes
        TestCase("E-K4: a fresh attempt is files and a branch of its own, and the next turn's; asked twice of one run it is one; what is wrong with the one left is nobody's; what is wrong with it is said") { t in
            FolderSuite.with(t) { p, repo in
                let one = try F.whole(p, F.record("a", repo)) { F.commit($0, "a.txt", "first") }
                F.write((one.path ?? "") + "/hand.txt", "the person's")
                let record = F.record("a", repo), run = try F.run(p, record)
                let two = F.place(p, run, record)
                t.expectEqual(two.path, repo + "/.claude/worktrees/a-a-2", two.reason)
                t.expectEqual(F.place(p, run, record).path, two.path, "asked again after a restart")
                t.expect(!FileManager.default.fileExists(atPath: (two.path ?? "") + "/a.txt"), "from the base, not from the first's branch")
                FolderMemory.ran(run.id)
                ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p)).folderLeft(run, now: Date())
                try F.end(p, run)
                F.git(one.path ?? "", ["checkout", "-q", "-b", "elsewhere"])
                t.expectEqual(try F.whole(p, record).path, two.path, "the one left is on another branch, and that is nothing")
                t.expectEqual(F.text((one.path ?? "") + "/hand.txt"), "the person's")
                F.git(two.path ?? "", ["checkout", "-q", "-b", "away"])
                t.expectEqual(try F.whole(p, record).reason, "git_worktree_branch_mismatch")
                t.expectEqual(F.worktrees(p).map(\.state), [.left, .ready])
            }
        },

        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › mergeExecutionWorkspaceMetadataForPersistence › persists branch ownership independently of fresh worktree creation
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › mergeExecutionWorkspaceMetadataForPersistence › does not downgrade recorded runtime ownership after worktree reuse
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › mergeExecutionWorkspaceMetadataForPersistence › records the resolved base ref SHA for newly realized workspaces
        TestCase("E-K4: what is written of a worktree: whose its branch is, the commit it began at; taken up again it is not written over") { t in
            FolderSuite.with(t, FolderPolicy(mode: .isolated, strategy: FolderStrategy(.worktree, baseRef: .said("main")))) { p, repo in
                F.git(repo, ["branch", "fix"])
                let at = F.git(repo, ["rev-parse", "main"])
                try F.set(p, FolderPlan.scope(task: "b"), FolderPolicy(mode: .isolated, strategy: FolderStrategy(.worktree, existingBranch: "fix")))
                for id in ["a", "b"] { try F.whole(p, F.record(id, repo)) }
                F.commit(repo, "later.txt", "later")
                for id in ["a", "b"] { try F.whole(p, F.record(id, repo)) }
                t.expectEqual(F.worktrees(p).map(\.branchMade), [true, false])
                t.expectEqual(F.worktrees(p).map(\.base), [at, at]); t.expectEqual(F.worktrees(p).first?.baseRef, "main")
            }
        },

        // theirs: server/src/services/heartbeat/workspaces.test.ts › heartbeat workspace module › releases a failed checkout attempt so the next caller can retry
        TestCase("E-K4: a making that failed keeps nobody from the next, and is written down as failed") { t in
            FolderSuite.with(t) { p, repo in
                let parent = repo + "/.claude/worktrees"
                try FileManager.default.createDirectory(atPath: parent, withIntermediateDirectories: true)
                try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent)
                t.expectEqual(try F.whole(p, F.record("a", repo)).reason, "worktree_not_made")
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent)
                t.expectEqual(F.worktrees(p).map(\.state), [.failed])
                let got = try F.whole(p, F.record("a", repo))
                t.expect(got.path?.hasPrefix(parent + "/a-a") == true, got.reason)
            }
        },

        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › assertGitWorktreeBaseWorkspaceReady › allows operator-branch workspace with no explicit strategy type even when base is agent_home
        TestCase("E-K4: a branch the person chose, with no strategy said, is the project's folder as it is") { t in
            FolderSuite.with(t, FolderPolicy(mode: .operatorBranch)) { p, repo in
                t.expectEqual(try F.whole(p, F.record("a", repo)).path, repo); t.expectEqual(F.worktrees(p).count, 0)
            }
        },

        // theirs: server/src/services/heartbeat/retries.test.ts › heartbeat retry module database wiring › records a workspace wait only for the deferral's workspace (task moved after cancel: %s)
        // theirs: server/src/services/heartbeat/agent-directory-busy.test.ts › agent directory preparation while another run of the agent holds it › defers an ordinary start at once, with no wait added to the run-start path
        TestCase("E-T13, E-T17: told to wait at once, and only for that folder: its task moved to a worktree meanwhile, the wait is nothing") { t in
            FolderSuite.with(t, FolderPolicy(concurrency: .serialize)) { p, repo in
                let first = F.record("a", repo), second = F.record("b", repo)
                let launcher = ExecutorSuite.FakeLauncher(paths: p), executor = ExecutorSuite.executor(p, launcher)
                _ = try F.run(p, first, state: .running)
                let from = Date()
                guard case .queued(_, let why) = executor.start(second.spec, origin: .person, now: Date()) else { return t.fail("not queued") }
                t.expect(Date().timeIntervalSince(from) < 2, "no wait in it")
                t.expect(why.contains("a#1 works in"), why)
                t.expectEqual(launcher.units.count, 0)
                try F.set(p, FolderPlan.scope(task: "b"), FolderPolicy(mode: .isolated, concurrency: .serialize, strategy: FolderStrategy(.worktree)))
                guard case .launched = executor.dispatch("b#1", now: Date()) else { return t.fail("still waiting") }
                t.expectEqual(launcher.units.first?.directory, repo + "/.claude/worktrees/b-b")
                t.expectEqual(try Store.open(p).read { try $0.query("SELECT run FROM folderWaits").count }, 0)
            }
        },

        // theirs: server/src/services/heartbeat/agent-directory-busy.test.ts › agent directory preparation while another run of the agent holds it › does not retry other failures
        TestCase("E-T17: a folder that cannot be made ready is no wait: it ends there, once, with its reason, and nothing is tried again") { t in
            FolderSuite.with(t, FolderPolicy(mode: .isolated, strategy: FolderStrategy(.worktree, baseRef: .said("nowhere")))) { p, repo in
                let launcher = ExecutorSuite.FakeLauncher(paths: p), executor = ExecutorSuite.executor(p, launcher)
                guard case .launchFailed(let why) = executor.start(F.record("a", repo).spec, origin: .person, now: Date()) else { return t.fail("not refused") }
                t.expect(why.contains("«nowhere»"), why)
                let runs = try Store.open(p).read { try $0.all(Engine.Run.self) }
                t.expectEqual(runs.map { "\($0.state.rawValue) \($0.errorCode ?? "-")" }, ["failed workspace_validation_failed"])
                t.expect(executor.folderRefused(runs[0]), "part A is told it is not one to try again")
                t.expectEqual(launcher.units.count, 0)
                t.expectEqual(executor.dispatchDue(now: Date(), enabled: []).count, 0)
            }
        },
    ])
}
