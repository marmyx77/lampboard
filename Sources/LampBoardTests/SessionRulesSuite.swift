import Foundation
import LampBoardCore
import TestKit

/// Which session a run goes on with (E-S1, S2, S3, S7, S8, S11, S12) and where a piece of
/// work stands (E-S10), by rule.
enum SessionRulesSuite {

    static let suites = [keys, limits, fingerprints, summaries]

    static let keys = TestSuite("Which session: the key, and the wake", [

        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › deriveTaskKeyWithHeartbeatFallback › returns explicit taskKey when present
        TestCase("the explicit key is the session's") { t in t.expectEqual(SessionRules.key(task: "issue-123", timer: false), "issue-123") },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › deriveTaskKeyWithHeartbeatFallback › returns explicit issueId when no taskKey
        TestCase("with no explicit key, the piece of work") { t in t.expectEqual(SessionRules.key(task: nil, item: "issue-456", timer: false), "issue-456") },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › deriveTaskKeyWithHeartbeatFallback › returns __heartbeat__ for timer wakes with no explicit key
        TestCase("a look at the clock has a session of its own") { t in t.expectEqual(SessionRules.key(task: nil, timer: true), "__heartbeat__") },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › deriveTaskKeyWithHeartbeatFallback › prefers explicit key over heartbeat fallback even on timer wakes
        TestCase("an explicit key over the clock's") { t in t.expectEqual(SessionRules.key(task: "issue-789", timer: true), "issue-789") },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › deriveTaskKeyWithHeartbeatFallback › returns null for non-timer wakes with no explicit key
        TestCase("asked for, about nothing: none") { t in t.expectEqual(SessionRules.key(task: nil, timer: false), nil) },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › deriveTaskKeyWithHeartbeatFallback › returns null for empty context
        TestCase("nothing at all: none") { t in t.expectEqual(SessionRules.key(task: " ", item: "", timer: false), nil) },

        // theirs: server/src/__tests__/heartbeat-timer-wake-session-reset-pf4.test.ts › PF-4 shouldResetTaskSessionForWake › resets the session for an unscoped heartbeat_timer wake
        // theirs: server/src/__tests__/heartbeat-timer-wake-session-reset-pf4.test.ts › PF-4 shouldResetTaskSessionForWake › reuses the task session for an issue-scoped heartbeat_timer wake
        // theirs: server/src/__tests__/heartbeat-timer-wake-session-reset-pf4.test.ts › PF-4 describeSessionResetReason › describes unscoped heartbeat_timer wakes explicitly so run logs explain the reset
        // theirs: server/src/__tests__/heartbeat-timer-wake-session-reset-pf4.test.ts › PF-4 describeSessionResetReason › does not describe an issue-scoped heartbeat_timer wake as a reset
        TestCase("a timer about nothing begins a fresh session and says so; one about a piece of work goes on") { t in
            t.expectEqual(SessionRules.reset(reason: "heartbeat_timer", scoped: false), "woken by its timer, for nothing in particular")
            t.expectEqual(SessionRules.reset(reason: "heartbeat_timer", scoped: true), nil)
        },
        // theirs: server/src/__tests__/heartbeat-timer-wake-session-reset-pf4.test.ts › PF-4 shouldResetTaskSessionForWake › keeps assignment, approval, and review-participant recovery as fresh boundaries
        // theirs: server/src/__tests__/heartbeat-timer-wake-session-reset-pf4.test.ts › PF-4 describeSessionResetReason › returns reasons for wake reasons that still force a fresh task session
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldResetTaskSessionForWake › resets session context on assignment wake
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldResetTaskSessionForWake › resets session context on execution approval wakes
        TestCase("an assignment, an approval asked, a reviewer recovered: each begins a fresh one, with its reason") { t in
            for reason in ["issue_assigned", "execution_approval_requested", "execution_review_participant_recovery"] {
                t.expectEqual(SessionRules.reset(reason: reason, scoped: true), "woken by \(reason)")
            }
        },
        // theirs: server/src/__tests__/heartbeat-timer-wake-session-reset-pf4.test.ts › PF-4 shouldResetTaskSessionForWake › does not reset execution handoffs by wake reason alone
        // theirs: server/src/__tests__/heartbeat-timer-wake-session-reset-pf4.test.ts › PF-4 describeSessionResetReason › does not report review/change-request handoffs as reset reasons
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldResetTaskSessionForWake › preserves session context on execution review handoff wakes
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldResetTaskSessionForWake › preserves session context on execution changes-requested handoff wakes
        TestCase("a review asked, changes asked: the session goes on") { t in
            for reason in ["execution_review_requested", "execution_changes_requested"] { t.expectEqual(SessionRules.reset(reason: reason, scoped: true), nil, reason) }
        },
        // theirs: server/src/__tests__/heartbeat-timer-wake-session-reset-pf4.test.ts › PF-4 shouldResetTaskSessionForWake › still respects forceFreshSession === true
        // theirs: server/src/__tests__/heartbeat-timer-wake-session-reset-pf4.test.ts › PF-4 describeSessionResetReason › returns the forceFreshSession message when explicitly requested
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldResetTaskSessionForWake › resets session context when a fresh session is explicitly requested
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldResetTaskSessionForWake › resets session context for accepted planning confirmations that refresh workspace selection
        TestCase("a fresh session asked for is fresh, whatever woke it") { t in
            for reason in [nil, "issue_commented", "person_message"] as [String?] { t.expectEqual(SessionRules.reset(reason: reason, scoped: true, forced: true), "a fresh session was asked for") }
        },
        // theirs: server/src/__tests__/heartbeat-timer-wake-session-reset-pf4.test.ts › PF-4 shouldResetTaskSessionForWake › does not reset for transient_failure_retry (resume in-flight work)
        // theirs: server/src/__tests__/heartbeat-timer-wake-session-reset-pf4.test.ts › PF-4 shouldResetTaskSessionForWake › does not reset for unknown wake reasons
        // theirs: server/src/__tests__/heartbeat-timer-wake-session-reset-pf4.test.ts › PF-4 shouldResetTaskSessionForWake › does not reset when context is null/undefined
        // theirs: server/src/__tests__/heartbeat-timer-wake-session-reset-pf4.test.ts › PF-4 describeSessionResetReason › returns null for non-resetting wake reasons
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldResetTaskSessionForWake › preserves session context on timer heartbeats
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldResetTaskSessionForWake › preserves session context on manual on-demand invokes by default
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldResetTaskSessionForWake › does not reset session context on mention wake comment
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldResetTaskSessionForWake › does not reset session context when commentId is present
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldResetTaskSessionForWake › does not reset for comment wakes
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldResetTaskSessionForWake › does not reset when wake reason is missing
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldResetTaskSessionForWake › does not reset session context on callback on-demand invokes
        TestCase("a retry, a message, an unknown reason, no reason: the session goes on") { t in
            for reason in ["transient_failure_retry", "unknown_reason", "issue_commented", "issue_comment_mentioned", "person_message", "", nil] as [String?] {
                for scoped in [true, false] { t.expectEqual(SessionRules.reset(reason: reason, scoped: scoped), nil, reason ?? "none") }
            }
        },
        // theirs: server/src/__tests__/heartbeat-timer-wake-session-reset-pf4.test.ts › PF-4 describeSessionResetReason › agrees with shouldResetTaskSessionForWake on every input — non-null reason iff should reset
        TestCase("the words and the rule agree on every reason there is") { t in
            for reason in WakeReason.allCases { for scoped in [true, false] {
                t.expectEqual(SessionRules.reset(reason: reason.rawValue, scoped: scoped) != nil, reason.needsFreshSession(scoped: scoped), "\(reason) \(scoped)")
            } }
        },
    ])

    static let limits = TestSuite("Which session: how long, in which folder, what it spent", [

        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › parseSessionCompactionPolicy › keeps conservative defaults for adapters without confirmed native compaction
        TestCase("an adapter that does not keep its own context has limits; one that does has none") { t in
            for adapter in ["command", "opencode", "gemini"] { t.expectEqual(SessionRules.policy(adapter: adapter), .init(enabled: true, maxRuns: 200, maxInput: 2_000_000, maxHours: 72), adapter) }
            for adapter in ["claude", "codex"] { t.expect(!SessionRules.policy(adapter: adapter).hasLimits, adapter) }
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › parseSessionCompactionPolicy › lets explicit agent overrides win over adapter defaults
        TestCase("what the person says of a role wins, and no more than what they say") { t in
            t.expectEqual(SessionRules.policy(adapter: "codex", .init(maxRuns: 25, maxInput: 500_000)), .init(enabled: true, maxRuns: 25, maxInput: 500_000, maxHours: 0))
            t.expectEqual(SessionRules.policy(adapter: "command", .init(enabled: false)).enabled, false)
            t.expectEqual(SessionRules.policy(adapter: "command", .init(maxRuns: -4)).maxRuns, 0)
        },
        // theirs: server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › counts cached prompt input for $adapterType session rotation ($inputTokens + $cachedInputTokens; raw includes cache: $rawInputIncludesCached)
        // theirs: server/src/services/heartbeat/run-state.test.ts › heartbeat run state › uses the selected session's usage and summary for compaction
        TestCase("rotated past its runs, its input or its hours; the cache counts where it is kept apart") { t in
            let t0 = Date(timeIntervalSince1970: 0)
            func use(_ runs: Int = 1, _ input: Int? = 0, hours: Double = 0) -> SessionRules.Use { .init(runs: runs, input: input, first: t0, last: t0 + hours * 3600) }
            let p = SessionRules.Policy.conservative
            t.expectEqual(SessionRules.rotate(use(200), p), nil)
            t.expectEqual(SessionRules.rotate(use(201), p), "its session had more than 200 runs")
            t.expectEqual(SessionRules.input(90, cached: 20, includesCached: false), 110)
            t.expectEqual(SessionRules.input(90, cached: 20, includesCached: true), 90)
            t.expectEqual(SessionRules.rotate(use(1, 110), .init(maxInput: 100)), "its session's input reached 110 tokens of 100")
            t.expectEqual(SessionRules.rotate(use(1, 99), .init(maxInput: 100)), nil)
            t.expectEqual(SessionRules.rotate(use(1, nil), .init(maxInput: 1)), nil, "unknown is not over")
            t.expectEqual(SessionRules.rotate(use(2, 0, hours: 72), p), "its session was 72 hours old")
            t.expectEqual(SessionRules.rotate(use(2, 0, hours: 71.9), p), nil)
            t.expectEqual(SessionRules.rotate(use(2, 0, hours: -5), p), nil, "a clock that went back")
            t.expectEqual(SessionRules.rotate(use(900, 9_000_000, hours: 900), .itsOwn), nil)
            t.expectEqual(SessionRules.rotate(use(900), .init(enabled: false)), nil)
            t.expectEqual(SessionRules.rotate(nil, p), nil)
        },
        TestCase("the note of a rotation: what it was, of which piece, why, the last run, where the work stands, and no more than is needed (E-S8)") { t in
            let note = SessionRules.note(previous: "s-1", item: "a", why: "its session was 72 hours old", lastRun: "Continue our task", summary: String(repeating: "x", count: 5000))
            for part in ["- Previous session: s-1", "- Piece of work: a", "- Why this one is fresh: its session was 72 hours old", "- The last run: Continue our task", "Rebuild only the minimum context you need."] { t.expect(note.contains(part), part) }
            t.expectEqual(note.components(separatedBy: "\n").first { $0.hasPrefix("- Where the work stands: ") }.map { $0.dropFirst("- Where the work stands: ".count).count }, 1500)
            t.expect(!SessionRules.note(previous: "s", item: nil, why: "w", lastRun: " ", summary: nil).contains("Piece of work"))
        },
        // theirs: server/src/services/session-workspace-cwd.test.ts › isUnsafeSessionWorkspaceCwd › rejects system roots that can poison remote sandbox session resumes
        TestCase("a folder of the system's is no folder of a session") { t in
            for path in ["/", "/tmp", "/tmp/", "/private/tmp", "/var/tmp", "/var/run", "/proc", "/sys", "/dev", "/run", "/tmp/.", "/tmp/..", "/var/./run", "/home/../tmp"] { t.expect(SessionRules.isUnsafe(folder: path), path) }
        },
        // theirs: server/src/services/session-workspace-cwd.test.ts › isUnsafeSessionWorkspaceCwd › allows concrete workspace descendants
        TestCase("a folder inside one is") { t in
            for path in ["/tmp/a-workspace", "/srv/somebody/work", nil] as [String?] { t.expect(!SessionRules.isUnsafe(folder: path), path ?? "none") }
        },
        // theirs: packages/adapters/claude-local/src/server/execute.remote.test.ts › claude remote execution › explains a remote-to-local session reset even when the cwd matches
        TestCase("a session of another folder is not taken up, and why is said") { t in
            t.expectEqual(SessionRules.moved(saved: "/a/b", now: "/a/b/"), nil)
            t.expectEqual(SessionRules.moved(saved: "/a/b", now: "/a/c"), "its session was of another folder")
            t.expectEqual(SessionRules.moved(saved: nil, now: "/a/c"), nil, "unknown is not another")
            t.expectEqual(SessionRules.moved(saved: "/tmp", now: "/tmp"), "its session has no folder of its own")
        },
        // theirs: server/src/services/heartbeat/run-state.test.ts › heartbeat run state › subtracts prior cumulative usage while excluding the current run
        TestCase("a session that counts for itself: a run's own part; one that says run by run is never taken apart") { t in
            let now = SessionRules.Counters(1000, 125, 100), before = SessionRules.Counters(800, 100, 80)
            t.expectEqual(SessionRules.ofRun(now, before: before, basis: .session), .init(200, 25, 20))
            t.expectEqual(SessionRules.ofRun(now, before: before, basis: .run), now)
            t.expectEqual(SessionRules.ofRun(now, before: before, basis: nil), now)
            t.expectEqual(SessionRules.ofRun(now, before: nil, basis: .session), now)
            t.expectEqual(SessionRules.ofRun(nil, before: before, basis: .session), nil)
            t.expectEqual(SessionRules.ofRun(.init(10, 125, 5), before: before, basis: .session), .init(10, 25, 5), "a counter that went back began again")
        },
    ])

    private typealias F = SessionFingerprint
    private static func env(_ fields: [String: Engine.JSON]) -> Engine.JSON { .object(["env": .object(fields)]) }

    static let fingerprints = TestSuite("Which session: what it was begun with", [

        // theirs: server/src/__tests__/effective-run-config-fingerprints.test.ts › effective run config fingerprints › emits versioned deterministic fingerprints with stable object ordering
        TestCase("a fingerprint has its version and is the same in whatever order things are said") { t in
            let a = F.of(.environment, .object(["b": .bool(true), "a": .number(1), "env": .object(["ZETA": .string("z"), "ALPHA": .string("a"), "LAMPBOARD_RUN_MARK": .string("one")])]))
            let b = F.of(.environment, .object(["env": .object(["LAMPBOARD_RUN_MARK": .string("two"), "ALPHA": .string("a"), "ZETA": .string("z")]), "a": .number(1), "b": .bool(true)]))
            t.expectEqual(a, b)
            t.expect(a.hasPrefix("v1:sha256:") && a.count == 74, a)
        },
        // theirs: server/src/__tests__/effective-run-config-fingerprints.test.ts › effective run config fingerprints › reports changed categories independently
        TestCase("each part changes on its own") { t in
            let base = F.of([.model: .string("a"), .adapter: .string("claude"), .skills: .array([])])
            t.expectEqual(F.changed(saved: base, now: F.of([.model: .string("b"), .adapter: .string("claude"), .skills: .array([])])), [.model])
            t.expectEqual(F.changed(saved: base, now: F.of([.model: .string("a"), .adapter: .string("claude"), .skills: .array([.string("x")])])), [.skills])
            t.expectEqual(F.changed(saved: base, now: F.of([.model: .string("a"), .adapter: .string("command"), .skills: .array([])])), [.adapter])
            t.expectEqual(F.changed(saved: base, now: base), [])
            t.expectEqual(F.words([.model, .skills]), "its model changed, its skills changed")
        },
        // theirs: server/src/__tests__/effective-run-config-fingerprints.test.ts › effective run config fingerprints › uses resolved secret version metadata without raw secret values
        // theirs: server/src/__tests__/effective-run-config-fingerprints.test.ts › configured Paperclip environment freshness › detects custom namespaced secret version changes
        TestCase("a secret is the version it has, never its value") { t in
            let one = env(["KEY": .string("the-value")]), other = env(["KEY": .string("another-value")])
            t.expectEqual(F.of(.environment, one, secrets: ["KEY": "7"]), F.of(.environment, other, secrets: ["KEY": "7"]))
            t.expect(F.of(.environment, one, secrets: ["KEY": "7"]) != F.of(.environment, one, secrets: ["KEY": "8"]))
            t.expect(!"\(F.canonical(one, secrets: ["KEY": "7"]))".contains("the-value"))
        },
        // theirs: server/src/__tests__/effective-run-config-fingerprints.test.ts › effective run config fingerprints › detects plain env value drift without storing raw values
        // theirs: server/src/__tests__/effective-run-config-fingerprints.test.ts › configured Paperclip environment freshness › detects additions, changes, and removals without recording values
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › resolveTaskSessionConfigFreshness › does not include raw secret or plain env values in canonical session metadata
        TestCase("a variable added, changed or taken away is a change; its value is written nowhere") { t in
            let none = F.of(.environment, env([:])), first = F.of(.environment, env(["FLAG": .string("enabled")])), second = F.of(.environment, env(["FLAG": .string("disabled")]))
            t.expect(none != first && first != second)
            t.expect(!"\(F.canonical(env(["FLAG": .string("enabled")])))".contains("enabled\""))
            for key in ["LAMPBOARD_RUN_MARK", "CLAUDE_CODE_SESSION_ID"] { t.expectEqual(F.of(.environment, env([key: .string("a")])), F.of(.environment, env([key: .string("b")])), key) }
        },
        // theirs: server/src/__tests__/effective-run-config-fingerprints.test.ts › effective run config fingerprints › excludes generated run values, sensitive tokens, timestamps, and session path noise
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › resolveTaskSessionConfigFreshness › does not reset for project row timestamps (%s) but still resets for project policy
        TestCase("ids of a run, moments, paths and tokens are no change; what is configured is") { t in
            func of(_ n: String, flag: String = "x") -> String {
                F.of(.connections, .object(["sessionId": .string(n), "runId": .string(n), "cwd": .string(n), "updatedAt": .string(n), "configRevisionAt": .string("same"), "token": .string(n),
                                            "nested": .object(["authorization": .string("Bearer " + n), "flag": .string(flag)])]))
            }
            t.expectEqual(of("one"), of("two"))
            t.expect(of("one") != of("one", flag: "y"))
            t.expect(F.of(.connections, .object(["configRevisionAt": .string("a")])) != F.of(.connections, .object(["configRevisionAt": .string("b")])), "a revision is no noise")
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldResetTaskSessionForModelChange › resets when configured model differs from persisted session model
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldResetTaskSessionForModelChange › does not reset when models match
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldResetTaskSessionForModelChange › does not reset when persisted session model is missing
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldResetTaskSessionForModelChange › does not reset when configured model is missing
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › shouldResetTaskSessionForModelChange › does not reset when task session params are missing
        TestCase("the model of a session of before: another is a change only where both are said") { t in
            t.expect(F.modelChanged(saved: "a", configured: "b"))
            t.expect(!F.modelChanged(saved: "a", configured: "a") && !F.modelChanged(saved: nil, configured: "a") && !F.modelChanged(saved: "a", configured: nil) && !F.modelChanged(saved: " ", configured: "a"))
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › resolveTaskSessionConfigFreshness › freshens legacy task sessions that lack versioned config metadata
        TestCase("a session an older lampd began goes on, and is asked from its next run (theirs begins every one of them again)") { t in
            t.expectEqual(F.changed(saved: nil, now: F.of([.model: .string("a")])), [])
        },
        // theirs: server/src/__tests__/heartbeat-workspace-session.test.ts › resolveTaskSessionConfigFreshness › detects instructions content drift without storing the contents
        TestCase("the instructions' content is a change, and is not kept") { t in
            t.expect(F.of(.instructions, .string(F.of(.instructions, .string("one")))) != F.of(.instructions, .string(F.of(.instructions, .string("two")))))
        },
    ])

    private typealias C = ContinuationSummary
    private static func at(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }

    static let summaries = TestSuite("Where a piece of work stands, after each run", [

        // theirs: server/src/__tests__/issue-continuation-summary.test.ts › issue continuation summaries › builds bounded issue-local handoff context with required sections
        TestCase("bounded, with its sections") { t in
            let work = C.Work(item: "i-1", title: "Add continuation summaries", detail: "## Objective\n\nKeep work resumable after a reset.\n\n## Acceptance Criteria\n\n- Summary is local\n- A wake includes it", state: .inProgress)
            let body = C.build(work, run: .init(state: .succeeded, endedAt: Date(timeIntervalSince1970: 0), result: "Updated server/src/heartbeat.ts and packages/utils/server.ts."), role: "cto", at: at)
            for part in ["# Continuation summary", "## Objective", "Keep work resumable after a reset.", "## Acceptance criteria", "- Summary is local", "## Recent concrete actions",
                         "The latest run finished with status `succeeded` at 1970-01-01", "`server/src/heartbeat.ts`", "## Blockers", "## Next action"] { t.expect(body.contains(part), part) }
            t.expect(body.count <= C.maxBody)
            let long = C.build(.init(item: "i", title: "t", detail: String(repeating: "word ", count: 4000), state: .inProgress), run: .init(state: .succeeded, result: String(repeating: "y ", count: 9000)), role: "r", at: at)
            t.expect(long.count <= C.maxBody && long.contains("[truncated]"), "\(long.count)")
        },
        // theirs: server/src/__tests__/issue-continuation-summary.test.ts › issue continuation summaries › lists the latest run's paths before older ones once the list is full
        TestCase("the latest run's paths before the older ones, and no more than twelve") { t in
            let older = (0..<12).map { "- `server/src/old-\($0).ts`" }.joined(separator: "\n")
            let body = C.build(.init(item: "i", title: "Paths", state: .inProgress), run: .init(state: .succeeded, result: "Updated server/src/new.ts."), role: "r",
                               before: "# Continuation summary\n\n## Files touched\n\n\(older)\n", at: at)
            t.expect(body.contains("## Files touched\n\n- `server/src/new.ts`\n- `server/src/old-0.ts`"), body)
            t.expect(!body.contains("old-11.ts"))
        },
        // theirs: server/src/__tests__/issue-continuation-summary.test.ts › issue continuation summaries › uses failure state to point the next run at the error
        TestCase("a run that failed points the next one at the error") { t in
            let body = C.build(.init(item: "i", title: "t", state: .inProgress), run: .init(state: .failed, error: "adapter failed", code: "adapter_failed"), role: "r", at: at)
            t.expect(body.contains("Latest run error (adapter_failed): adapter failed") && body.contains("look at the run that failed, fix the cause".capitalizedFirst), body)
        },
        // theirs: server/src/__tests__/issue-continuation-summary.test.ts › issue continuation summaries › detects continuation summaries that explicitly park executor work for review
        TestCase("one that waits for review says so, and parks its role") { t in
            let body = C.build(.init(item: "i", title: "t", state: .inReview), run: .init(state: .succeeded), role: "r", at: at)
            t.expectEqual(C.nextAction(body), "Wait for review or approval before going on with the work.")
            t.expect(C.parks(body))
            t.expect(C.parks("## Next action\n\n- Wait for reviewer feedback or approval before continuing executor work."))
            t.expect(C.parks("## Next action\n- Waiting for the board"))
        },
        // theirs: server/src/__tests__/issue-continuation-summary.test.ts › issue continuation summaries › does not park executor work when the next action is still runnable
        TestCase("one whose next step can be taken does not") { t in
            t.expect(!C.parks("## Next action\n\n- Re-check run `25`, then move the item to `in_review` if the final step is green."))
            t.expect(!C.parks("## Next action\n\n- Await the overview") && !C.parks(nil) && !C.parks("") && !C.parks("## Next action\n- Wait for the preview to build"))
            t.expect(!C.parks("## Next action\n- wait for \(String(repeating: "x", count: 200)) review"), "too far to be one sentence")
        },
        // theirs: server/src/__tests__/issue-continuation-summary.test.ts › issue continuation summaries › keeps provider diagnostic instructions out of continuation prompts
        TestCase("the step of before goes on while nothing says another; a stopped one asks why first") { t in
            let before = "## Next action\n\n- Write the migration."
            t.expectEqual(C.nextAction(C.build(.init(item: "i", title: "t", state: .inProgress), run: .init(state: .succeeded), role: "r", before: before, at: at)), "Write the migration.")
            t.expectEqual(C.nextAction(C.build(.init(item: "i", title: "t", state: .inProgress), run: .init(state: .cancelled), role: "r", before: before, at: at)), "Make sure why it was stopped before starting another run.")
            t.expect(C.build(.init(item: "i", title: "t", state: .done), run: .init(state: .succeeded), role: "r", at: at).contains("Current mode: review"))
        },
    ])
}

private extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }
