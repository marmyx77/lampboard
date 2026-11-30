import Foundation
import LampBoardCore
import TestKit

/// Where tasks work: Paperclip's cases at dadbc495, by their names, and ours beside them.
enum FolderRulesSuite {

    typealias P = FolderPolicy
    typealias R = FolderRules
    typealias S = FolderStrategy

    static func json(_ text: String) -> Engine.JSON { try! JSONDecoder().decode(Engine.JSON.self, from: Data(text.utf8)) }

    /// Theirs: a project's strategy with every word set (what makes and unmakes a dev server is E-K7, not here).
    static let project = S(.worktree, baseRef: .said("origin/main"), branchTemplate: .said("{{issue.identifier}}-{{slug}}"), parent: .said(".claude/trees"))

    static func resolved(_ task: String, enabled: Bool = true) -> S? {
        R.strategy(project: P(enabled: enabled, mode: .isolated, strategy: project), task: P.task(json("{\"mode\":\"isolated_workspace\",\"workspaceStrategy\":\(task)}")), mode: .isolated)
    }

    static let policy = TestSuite("Folders: the policy (execution-workspace-policy.test.ts)", [
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › ignores operator-owned homeMode in stored task overrides while retaining task settings
        TestCase(":26 a word that is not a task's to say is not read, and the others are") { t in
            t.expectEqual(P.task(json(#"{"homeMode":"preconfigured","enabled":false,"mode":"isolated_workspace"}"#)), P(mode: .isolated))
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › defaults new issue settings from enabled project policy
        TestCase(":30 defaults new issue settings from enabled project policy") { t in
            t.expectEqual(R.taskDefault(of: P(mode: .isolated)), P(mode: .isolated))
            t.expectEqual(R.taskDefault(of: P(mode: .shared)), P(mode: .shared))
            t.expectNil(R.taskDefault(of: nil)); t.expectNil(R.taskDefault(of: P())); t.expectNil(R.taskDefault(of: P(enabled: false, mode: .isolated)))
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › prefers explicit issue mode over project policy and legacy overrides
        TestCase(":63 prefers explicit issue mode over project policy") { t in
            t.expectEqual(R.mode(project: P(mode: .shared), task: P(mode: .isolated)), .isolated)
            t.expectEqual(R.mode(project: P(mode: .isolated), task: P(mode: .shared)), .shared)
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › resolves shared-workspace concurrency from issue override, project policy, then auto
        TestCase(":73 resolves shared-workspace concurrency from issue override, project policy, then auto") { t in
            t.expectEqual(R.concurrency(project: P(concurrency: .serialize), task: P(concurrency: .allow)), .allow)
            t.expectEqual(R.concurrency(project: P(concurrency: .serialize), task: nil), .serialize)
            t.expectEqual(R.concurrency(project: P(enabled: false, concurrency: .allow), task: nil), .auto)
            t.expectEqual(R.concurrency(project: nil, task: nil), .auto)
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › validates the shared-workspace concurrency enum on project and issue settings
        TestCase(":95 validates the shared-workspace concurrency enum on project and issue settings") { t in
            t.expectEqual(P.project(json(#"{"enabled":true,"sharedWorkspaceConcurrency":"auto"}"#))?.concurrency, .auto)
            t.expectEqual(P.task(json(#"{"sharedWorkspaceConcurrency":"allow"}"#))?.concurrency, .allow)
            t.expectNil(P.project(json(#"{"enabled":true,"sharedWorkspaceConcurrency":"parallel"}"#))?.concurrency)
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › accepts an existing-branch pin only with isolated mode and a git_worktree strategy
        TestCase(":109 accepts an existing-branch pin only with isolated mode and a git_worktree strategy") { t in
            func problem(_ text: String) -> String? { P.task(json(text))?.problem }
            t.expectNil(problem(#"{"mode":"isolated_workspace","workspaceStrategy":{"type":"git_worktree","existingBranch":"fix-9514"}}"#))
            for bad in [#"{"workspaceStrategy":{"type":"git_worktree","existingBranch":"b"}}"#, #"{"mode":"shared_workspace","workspaceStrategy":{"type":"git_worktree","existingBranch":"b"}}"#,
                        #"{"mode":"isolated_workspace","workspaceStrategy":{"type":"project_primary","existingBranch":"b"}}"#,
                        #"{"mode":"isolated_workspace","workspaceStrategy":{"type":"git_worktree","existingBranch":"b","branchTemplate":"{{slug}}"}}"#] {
                t.expect(problem(bad) != nil, bad)
            }
            for name in ["-leading-dash", "a..b", "has space", "ends/", "back\\slash", "a.lock", "../escape"] {
                t.expect(P(mode: .isolated, strategy: S(.worktree, existingBranch: name)).problem != nil, name)
            }
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › carries the existing-branch pin through issue settings parsing
        TestCase(":148 carries the existing-branch pin through issue settings parsing") { t in
            t.expectEqual(P.task(json(#"{"mode":"isolated_workspace","workspaceStrategy":{"type":"git_worktree","existingBranch":" fix-14754 "}}"#))?.strategy, S(.worktree, existingBranch: "fix-14754"))
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › admits a fresh isolated continuation of a projectless task whose binding the fallback cleared
        TestCase(":157 admits a fresh isolated continuation of a projectless task") { t in
            t.expect(R.cannotRun(mode: .isolated, kind: .worktree, hasRepository: false))
            t.expect(!R.cannotRun(mode: .isolated, kind: .worktree, hasRepository: false, fresh: true))
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › centralizes unrunnable isolated worktree detection
        TestCase(":165 centralizes unrunnable isolated worktree detection") { t in
            t.expect(R.cannotRun(mode: .isolated, kind: .worktree, hasRepository: false))
            t.expect(!R.cannotRun(mode: .isolated, kind: .worktree, hasRepository: true))
            t.expect(!R.cannotRun(mode: .isolated, kind: .worktree, hasRepository: false, hasOwn: true), "a worktree of its own, or its last session's")
            t.expect(!R.cannotRun(mode: .shared, kind: .worktree, hasRepository: false))
            t.expect(!R.cannotRun(mode: .agentDefault, kind: .worktree, hasRepository: false))
            t.expect(R.cannotRun(mode: .operatorBranch, kind: .worktree, hasRepository: false))
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › mirrors runtime default (project_primary) when pinned settings omit strategy type
        TestCase(":253 mirrors runtime default (project_primary) when pinned settings omit strategy type") { t in
            t.expectEqual(R.pinnedKind(P(mode: .isolated)), .primary)
            t.expectEqual(R.pinnedKind(P(mode: .isolated, strategy: S(.worktree))), .worktree)
            t.expectEqual(R.pinnedKind(P(mode: .isolated, strategy: S(.primary))), .primary)
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › falls back to project policy before legacy project-workspace compatibility flag
        TestCase(":282 falls back to project policy") { t in
            t.expectEqual(R.mode(project: P(mode: .isolated), task: nil), .isolated)
            t.expectEqual(R.mode(project: nil, task: nil), .shared, "there is no older flag here: a task with no policy is in its project's folder")
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › applies project policy strategy and runtime defaults when isolation is enabled
        TestCase(":299 applies project policy strategy when isolation is enabled") { t in
            t.expectEqual(R.strategy(project: P(mode: .isolated, strategy: S(.worktree, baseRef: .said("origin/main"))), task: nil, mode: .isolated), S(.worktree, baseRef: .said("origin/main")))
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › partial issue workspace strategies › retains project hooks when an issue changes only its base branch
        TestCase(":364 retains the project's words when an issue changes only its base branch") { t in
            t.expectEqual(resolved(#"{"type":"git_worktree","baseRef":"origin/release"}"#), S(.worktree, baseRef: .said("origin/release"), branchTemplate: project.branchTemplate, parent: project.parent))
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › partial issue workspace strategies › honors an explicit provisioning override of %j
        TestCase(":371 honors an explicit override: a word, an empty one, none") { t in
            for (raw, word, value) in [(#""/mnt/trees""#, S.Word.said("/mnt/trees"), "/mnt/trees" as String?), (#""""#, .said(""), nil), ("null", .none, nil)] {
                let got = resolved("{\"type\":\"git_worktree\",\"worktreeParentDir\":\(raw)}")
                t.expectEqual(got?.parent, word, raw); t.expectEqual(got?.parent.value, value, raw)
                t.expectEqual(got?.baseRef, project.baseRef)
            }
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › partial issue workspace strategies › preserves explicit null clears through persisted JSON parsing
        TestCase(":378 preserves explicit null clears through persisted JSON parsing") { t in
            let cleared = S(.worktree, baseRef: .none, branchTemplate: .none, parent: .none)
            t.expectEqual(resolved(#"{"type":"git_worktree","baseRef":null,"branchTemplate":null,"worktreeParentDir":null}"#), cleared)
            let kept = P(mode: .isolated, strategy: cleared).json(project: false)
            let back = try? JSONDecoder().decode(Engine.JSON.self, from: JSONEncoder().encode(kept))
            t.expectEqual(P.task(back)?.strategy, cleared)
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › partial issue workspace strategies › does not carry project hooks into %s
        TestCase(":391 does not carry the project's words into another kind") { t in
            t.expectEqual(resolved(#"{"type":"project_primary"}"#), S(.primary))
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › partial issue workspace strategies › does not inherit a disabled project strategy
        TestCase(":395 does not inherit a disabled project strategy") { t in
            t.expectEqual(resolved(#"{"type":"git_worktree","baseRef":"origin/release"}"#, enabled: false), S(.worktree, baseRef: .said("origin/release")))
            t.expectEqual(resolved("{}", enabled: false), S(.worktree), "a role has no strategy of its own here")
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › partial issue workspace strategies › keeps project hooks for an exact branch pin without inheriting a branch template
        TestCase(":406 keeps the project's words for an exact branch pin without inheriting a branch template") { t in
            let got = resolved(#"{"type":"git_worktree","existingBranch":"fix/existing"}"#)
            t.expectEqual(got, S(.worktree, baseRef: project.baseRef, existingBranch: "fix/existing", parent: project.parent))
            t.expectNil(P(mode: .isolated, strategy: got).problem)
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › partial issue workspace strategies › does not mutate the project or issue strategy
        TestCase(":419 does not mutate the project or issue strategy") { t in
            let mine = S(.worktree, baseRef: .said("origin/release")), before = project
            _ = R.strategy(project: P(strategy: before), task: P(strategy: mine), mode: .isolated)
            t.expectEqual(mine, S(.worktree, baseRef: .said("origin/release"))); t.expectEqual(before, project)
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › clears managed workspace strategy when issue opts out to project primary or agent default
        TestCase(":451 clears managed workspace strategy when issue opts out to project primary or agent default") { t in
            t.expectNil(R.strategy(project: P(mode: .isolated, strategy: project), task: P(mode: .shared), mode: .shared))
            t.expectNil(R.strategy(project: nil, task: P(mode: .agentDefault, strategy: project), mode: .agentDefault))
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › parses persisted JSON payloads into typed project and issue workspace settings
        TestCase(":478 parses persisted JSON payloads into typed project and issue workspace settings") { t in
            t.expectEqual(P.project(json(#"{"enabled":true,"sharedWorkspaceConcurrency":"serialize","defaultMode":"isolated","workspaceStrategy":{"type":"git_worktree","worktreeParentDir":".claude/trees"}}"#)),
                          P(mode: .isolated, concurrency: .serialize, strategy: S(.worktree, parent: .said(".claude/trees"))))
            t.expectEqual(P.task(json(#"{"mode":"project_primary","environmentId":"11111111-1111-4111-8111-111111111111"}"#)), P(mode: .shared))
            t.expectEqual(P.task(json(#"{"mode":"isolated_workspace","sharedWorkspaceConcurrency":"allow"}"#)), P(mode: .isolated, concurrency: .allow))
            t.expectNil(P.project(json("{}"))); t.expectNil(P.task(json("[]"))); t.expectNil(P.task(nil))
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › maps persisted execution workspace modes back to issue settings
        TestCase(":643 maps persisted execution workspace modes back to issue settings") { t in
            for (kept, mode) in [("isolated_workspace", FolderMode.isolated), ("operator_branch", .operatorBranch), ("shared_workspace", .shared), ("adapter_managed", .agentDefault), ("cloud_sandbox", .agentDefault)] {
                t.expectEqual(R.mode(persisted: kept), mode, kept)
            }
            t.expectEqual(R.mode(persisted: nil), .agentDefault)
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › execution workspace policy helpers › disables project execution workspace policy when the instance flag is off
        TestCase(":653 disables project execution workspace policy when the instance flag is off") { t in
            t.expectNil(R.gated(P(mode: .isolated), worktreesOn: false)); t.expectEqual(R.gated(P(mode: .isolated), worktreesOn: true), P(mode: .isolated))
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › operator default isolated execution workspaces › substitutes an isolated policy for a project that stores none
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › operator default isolated execution workspaces › leaves everything alone while the operator default is off
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › operator default isolated execution workspaces › keeps a task that has no project on its existing behavior
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › operator default isolated execution workspaces › keeps a project without a configured workspace on its existing behavior
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › operator default isolated execution workspaces › never overrides a policy the project already stores
        TestCase(":683 the machine's default, each case by its name") { t in
            func with(_ p: P?, repository: Bool = true, on: Bool = true) -> P? { R.withDefault(p, isolateByDefault: on, hasRepository: repository) }
            t.expectEqual(with(nil), P(mode: .isolated), "substitutes an isolated policy for a project that stores none")
            t.expectNil(with(nil, on: false), "leaves everything alone while the operator default is off")
            t.expectNil(with(nil, repository: false), "keeps a task that has no project on its existing behavior")
            t.expectEqual(R.mode(project: with(nil, repository: false), task: nil), .shared, "keeps a project without a configured workspace on its existing behavior")
            t.expectEqual(with(P(mode: .isolated), repository: false), P(mode: .isolated))
            t.expectEqual(with(P(mode: .shared)), P(mode: .shared), "never overrides a policy the project already stores")
            t.expectEqual(with(P(enabled: false)), P(enabled: false), "a policy that is off is a choice")
        },
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › operator default isolated execution workspaces › resolves an unpolicied project's tasks to an isolated workspace
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › operator default isolated execution workspaces › still lets an explicit issue setting win over the operator default
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › operator default isolated execution workspaces › keeps mode and strategy coherent for the substituted policy
        // theirs: server/src/__tests__/execution-workspace-policy.test.ts › operator default isolated execution workspaces › does not strand a project-less task as an unrunnable worktree
        TestCase(":722 what the default comes to, each case by its name") { t in
            let p = R.withDefault(nil, isolateByDefault: true, hasRepository: true)
            t.expectEqual(R.mode(project: p, task: nil), .isolated, "resolves an unpolicied project's tasks to an isolated workspace")
            t.expectEqual(R.mode(project: p, task: P(mode: .shared)), .shared, "still lets an explicit issue setting win over the operator default")
            t.expectEqual(R.kind(R.strategy(project: p, task: nil, mode: .isolated)), .worktree, "keeps mode and strategy coherent for the substituted policy")
            let none = R.withDefault(nil, isolateByDefault: true, hasRepository: false), mode = R.mode(project: none, task: nil)
            t.expect(!R.cannotRun(mode: mode, kind: R.kind(R.strategy(project: none, task: nil, mode: mode)), hasRepository: false), "does not strand a project-less task as an unrunnable worktree")
        },
    ])

    static let branches = TestSuite("Folders: a branch's name", [
        TestCase("a template's words, and what git would refuse taken out") { t in
            let n = FolderBranch.Names(task: "T-7", title: "Ship the Fix!", project: "shop", role: "cto", ref: "main")
            t.expectEqual(FolderBranch.rendered(nil, n), "T-7-ship-the-fix")
            t.expectEqual(FolderBranch.rendered("{{ project.id }}/{{agent.name}}/{{slug}}", n), "shop/cto/ship-the-fix")
            t.expectEqual(FolderBranch.rendered("{{nothing}}{{issue.identifier", n), "issue.identifier", "a word nobody knows is empty, an open one is itself")
            for (raw, name) in [("a..b", "a.b"), ("a//b", "a/b"), ("../../etc", "etc"), ("a.lock", "a"), ("x/.hid", "x/hid"), ("--", "lampboard-work"), ("", "lampboard-work"), ("a b\u{7}c", "a-b-c"), ("caffe\u{301} a", "caffe-a")] {
                t.expectEqual(FolderBranch.sanitized(raw), name, raw)
                t.expectNil(FolderBranch.problem(FolderBranch.sanitized(raw)), raw)
            }
            t.expectNil(FolderBranch.problem(FolderBranch.sanitized(String(repeating: "a", count: 119) + ".lock")), "cut, and looked at again")
            t.expectEqual(FolderBranch.sanitized(String(repeating: "é", count: 300)), "lampboard-work")
        },
        TestCase("a folder a branch: flat, inside its parent, never another's") { t in
            t.expectEqual(FolderBranch.folder("a/b", in: "/r/w"), "/r/w/a+b")
            t.expectNil(FolderBranch.folder("../b", in: "/r/w")); t.expectNil(FolderBranch.folder("", in: "/r/w"))
            t.expectEqual(FolderBranch.attempt("x", 1), "x"); t.expectEqual(FolderBranch.attempt("x", 3), "x-3")
            t.expectEqual(FolderBranch.attempt(String(repeating: "x", count: 120), 12).count, 120)
        },
        TestCase("a ref: a branch, a tag, a commit some steps back; never an option or a range") { t in
            for ok in ["main", "origin/main", "v1.2", "HEAD", "HEAD~2", "main^", "0123456789abcdef"] { t.expectNil(FolderBranch.refProblem(ok), ok) }
            for bad in ["-x", "a..b", "--upload-pack=x", "a b", "", "@{-1}", ":/x", "a:b"] { t.expect(FolderBranch.refProblem(bad) != nil, bad) }
        },
    ])

    static let suites = [policy, branches]
}
