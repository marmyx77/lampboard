import Foundation
import LampBoardCore
import TestKit

/// Why a run ended, and what it was told of itself: Paperclip's cases,
/// server/src/services/heartbeat-stop-metadata.test.ts and
/// packages/adapter-utils/src/server-utils.test.ts at dadbc495.
enum RunStopSuite {
    typealias R = RunStopReason

    static func spec(timeout: Int? = nil) -> TaskSpec { TaskSpec(id: "t1", adapter: .claude, folder: "/w", instructions: "x", timeoutSeconds: timeout) }

    static let suite = TestSuite("Run stop", [

        TestCase("E-F10: the time it was given, and who said so") { t in
            // theirs: server/src/services/heartbeat-stop-metadata.test.ts › heartbeat stop metadata › keeps local coding adapters at no timeout by default
            t.expectEqual(RunTimeoutPolicy.of(spec(), else: 0, fired: false), RunTimeoutPolicy(seconds: 0, source: .default))
            t.expectEqual(RunTimeoutPolicy.of(spec(), else: 3600, fired: false), RunTimeoutPolicy(seconds: 3600, source: .default), "here there is one (D216)")
            // theirs: server/src/services/heartbeat-stop-metadata.test.ts › heartbeat stop metadata › records configured timeout policy and timeout stop reason
            t.expectEqual(RunTimeoutPolicy.of(spec(timeout: 45), else: 3600, fired: true), RunTimeoutPolicy(seconds: 45, source: .task, fired: true))
            t.expectEqual(R.infer(outcome: .cantTell, code: .timeout), .timeout)
            // theirs: server/src/services/heartbeat-stop-metadata.test.ts › heartbeat stop metadata › retains the resolved $target timeout for config $configured
            t.expectEqual(RunTimeoutPolicy.of(spec(timeout: 0), else: 3600, fired: false), RunTimeoutPolicy(seconds: 0, source: .task), "0 is the task's own, and no end")
            // theirs: server/src/services/heartbeat-stop-metadata.test.ts › heartbeat stop metadata › falls back to config for an invalid adapter resolution: %j
            t.expectEqual(RunTimeoutPolicy(seconds: -4, source: .task).seconds, 0)
            t.expectEqual(RunTimeoutPolicy.of(spec(), else: 2.9, fired: false).seconds, 2)
        },

        TestCase("E-F10: one word for each end, the first there is") { t in
            // theirs: server/src/services/heartbeat-stop-metadata.test.ts › heartbeat stop metadata › distinguishes budget cancellation from manual cancellation
            t.expectEqual(R.infer(outcome: .fail, code: .overBudget, stopBy: "budget"), .budgetPaused)
            t.expectEqual(R.infer(outcome: .cantTell, code: .killed, stopBy: "person"), .cancelled)
            t.expectEqual(R.infer(outcome: .cantTell, code: .killed, stopBy: "pause"), .paused)
            t.expectEqual(R.infer(outcome: .cantTell, code: .killed, stopBy: "reassigned"), .cancelled, "another name is a stop asked for")
            // theirs: server/src/services/heartbeat-stop-metadata.test.ts › heartbeat stop metadata › records graceful interruption separately from failure
            t.expectEqual(R.infer(outcome: .cantTell, code: .killed, asked: true), .interrupted)
            t.expectEqual(R.infer(outcome: .fail, code: .killed), .adapterFailed, "a signal nobody asked by")
            // theirs: server/src/services/heartbeat-stop-metadata.test.ts › heartbeat stop metadata › normalizes max-turn exhaustion stop reasons
            t.expectEqual(R.infer(outcome: .fail, code: .maxTurns), .maxTurns)
            t.expectEqual(R.infer(outcome: .fail, code: .maxTurns, stopBy: "person"), .maxTurns, "said before it was stopped")
            // theirs: server/src/services/heartbeat-stop-metadata.test.ts › heartbeat stop metadata › prioritizes succeeded outcome over inconsistent max-turn error metadata
            t.expectEqual(R.infer(outcome: .pass, code: .maxTurns, stopBy: "person", asked: true, background: true), .completed)
            t.expectEqual(R.infer(outcome: nil, code: nil, lost: true), .processLost)
            t.expectEqual(R.infer(outcome: .fail, code: .noResult, background: true), .backgroundStopped)
            t.expectEqual(R.infer(outcome: .fail, code: .timeout, background: true), .timeout, "its time, before what it left")
            t.expectEqual(R.infer(outcome: .fail, code: .unclassified), .adapterFailed)
            t.expectEqual(R.infer(outcome: .fail, code: nil), .adapterFailed)
            t.expectEqual(R.infer(outcome: .fail, code: .killed, stopBy: "budget", asked: true), .budgetPaused, "the name before the signal it took")
            t.expectEqual(R.allCases.map(\.rawValue), ["completed", "interrupted", "timeout", "cancelled", "budget_paused", "paused", "max_turns_exhausted", "process_lost",
                                                       "unmanaged_background_task_stopped", "adapter_failed"])
            t.expectEqual(R.allCases.filter { $0.words == nil }, [.completed, .adapterFailed], "what its outcome already says")
            t.expectEqual(try? JSONDecoder().decode([R].self, from: Data(#"["solar_flare"]"#.utf8)), [.adapterFailed])
        },

        TestCase("E-F10: what else a row's evidence says stays") { t in
            // theirs: server/src/services/heartbeat-stop-metadata.test.ts › heartbeat stop metadata › preserves existing result fields when merging stop metadata
            var e = RunEvidence(model: "m")
            e.stopReason = .timeout
            e.timeout = RunTimeoutPolicy(seconds: 9, source: .task, fired: true)
            e.liveness = RunLiveness.classify(ended: .failed("timeout"))
            let read = (try? TaskContract.encoder.encode(e)).flatMap { try? TaskContract.decoder.decode(RunEvidence.self, from: $0) }
            t.expectEqual(read, e)
            let later = #"{"liveness":{"state":"transcended","reason":"r","actionability":"zen"},"stopReason":"bored"}"#
            let odd = try? TaskContract.decoder.decode(RunEvidence.self, from: Data(later.utf8))
            t.expectEqual(odd?.liveness?.state, .needsFollowup)
            t.expectEqual(odd?.liveness?.actionability, .unknown)
        },

        TestCase("E-E3: what a run is told of itself, and what is never another's") { t in
            let v = RunVariables(run: "t1#2", task: "t1", project: "shop", role: " ", origin: "auto", reason: " item_moved ", items: ["a-1", " ", "b-2", "x,y"])
            t.expectEqual(v.values, ["LAMPBOARD_RUN_ID": "t1#2", "LAMPBOARD_TASK_ID": "t1", "LAMPBOARD_RUN_PROJECT": "shop", "LAMPBOARD_RUN_ORIGIN": "auto",
                                     "LAMPBOARD_WAKE_REASON": "item_moved", "LAMPBOARD_WAKE_ITEMS": "a-1,b-2"])
            t.expectEqual(RunVariables(run: "t1#1", task: "t1", project: "shop", role: "qa", origin: "person").values["LAMPBOARD_RUN_ROLE"], "qa")
            // theirs: packages/adapter-utils/src/server-utils.test.ts › reserves identity credentials even for mixed-case inherited or configured keys
            for name in ["LAMPBOARD_RUN_ID", "lampboard_run_token", "Lampboard_Run_Role", "LAMPBOARD_RUN_MARK", "LAMPBOARD_WAKE_ITEMS", "LAMPBOARD_RUN_SCRATCH"] { t.expect(RunVariables.isOwn(name), name) }
            for name in ["LAMPBOARD_HOME", "LAMPBOARD_SKILL", "PATH", "LAMPBOARD_RUN_IDS"] { t.expect(!RunVariables.isOwn(name), name) }
        },

        TestCase("E-F13: what is wrong in a run's setup has a remedy each") { t in
            func remedy(_ code: RunErrorClass, _ cause: String? = nil, model: String? = nil, config: String? = nil) -> RunWords.Remedy {
                RunWords.remedy(TaskFailure(code: code, detail: "x", cause: cause), spec: TaskSpec(id: "t", adapter: .claude, folder: "/w", instructions: "x", configDir: config, model: model))
            }
            t.expectEqual(remedy(.modelNotFound, "provider_http_404", model: "opus-9").title, "«opus-9» is not a model of the account")
            t.expectEqual(remedy(.configuration, "claude_cli_version_incompatible").step, "claude update")
            t.expectEqual(remedy(.couldNotStart, "config_dir_missing", config: "/home/dev/it's").step, #"CLAUDE_CONFIG_DIR='/home/dev/it'\''s' claude /login"#)
            t.expectEqual(remedy(.couldNotStart, "folder_missing").title, "its folder is not there")
            for cause in ["agent_missing", "ENOENT", "EACCES", "ENOEXEC"] { t.expect(remedy(.couldNotStart, cause).say.hasPrefix("Install it"), cause) }
            t.expect(remedy(.networkAction).say.contains("proxy"), "network")
            t.expectEqual(remedy(.configuration, "gateway").title, "what it is started with is wrong")
        },

        TestCase("E-E12: the parts of what a run is told, in one order; what only a fresh one hears") { t in
            func text(_ fresh: Bool, compact: String? = "Task in a line", assigned: Bool = false, history: String? = "H", events: String? = "E") -> String {
                RunPrompt.text(fresh: fresh, bootstrap: "B", history: history, events: events, task: "The whole\ntask", compact: compact, assigned: assigned)
            }
            // theirs: packages/adapter-utils/src/server-utils.test.ts › selectPaperclipTaskMarkdown › returns the full markdown for fresh sessions and assignment-shaped resumes
            t.expectEqual(text(true), "B\n\nWhat is left of the conversation before:\n\nH\n\nE\n\nThe whole\ntask")
            t.expectEqual(text(false, assigned: true), "E\n\nThe whole\ntask")
            // theirs: packages/adapter-utils/src/server-utils.test.ts › selectPaperclipTaskMarkdown › returns the compact markdown for non-assignment resume deltas
            t.expectEqual(text(false), "E\n\nTask in a line")
            // theirs: packages/adapter-utils/src/server-utils.test.ts › selectPaperclipTaskMarkdown › falls back to the full markdown when no compact variant exists
            t.expectEqual(text(false, compact: nil), "E\n\nThe whole\ntask")
            t.expectEqual(text(false, compact: "  "), "E\n\nThe whole\ntask")
            // theirs: packages/adapter-utils/src/server-utils.test.ts › selectPaperclipTaskMarkdown › reads history only at a fresh provider attempt, including resume fallback
            t.expect(!text(false).contains("H\n") && !text(false, assigned: true).contains("What is left"), "it remembers")
            t.expectEqual(text(true, history: " "), "B\n\nE\n\nThe whole\ntask", "none is no heading")
            // theirs: packages/adapter-utils/src/prompt-sections.test.ts › task and event section ownership › preserves user repetition and distinct same-body comments under their source owners
            t.expect(text(false, events: "a: yes\na: yes\nb: yes").hasPrefix("a: yes\na: yes\nb: yes"), "nothing a person wrote twice is once")
            // theirs: packages/adapter-utils/src/prompt-sections.test.ts › task and event section ownership › reselects full bootstrap and history when the attempt becomes fresh
            t.expectEqual(RunPrompt.text(fresh: true, note: "N", history: "H", task: "T"), "N\n\nWhat is left of the conversation before:\n\nH\n\nT")
            t.expectEqual(RunPrompt.text(fresh: false, task: "T"), "T")
        },
    ])
}
