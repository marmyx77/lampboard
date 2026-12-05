import LampBoardCore
import Foundation
import TestKit

/// The executor's contract (§13 step 7): a spec read and refused, and a Claude
/// Code headless run read into the result every adapter answers.
enum TaskContractSuite {

    static let iso = ISO8601DateFormatter()
    static let started = iso.date(from: "2027-01-15T19:58:00Z")!
    static let ended = iso.date(from: "2027-01-15T20:00:00Z")!
    static let spec = TaskSpec(id: "t1", adapter: .claude, folder: "/work/report", instructions: "Write the summary.")

    static func initRecord(_ session: String = "s-1") -> String {
        #"{"type":"system","subtype":"init","session_id":"\#(session)","model":"claude-opus-4-5"}"#
    }

    static func assistant(_ id: String, out: Int, read: Int = 1000, content: String = "[]") -> String {
        #"{"type":"assistant","session_id":"s-1","message":{"id":"\#(id)","content":\#(content),"usage":{"input_tokens":10,"cache_creation_input_tokens":100,"cache_read_input_tokens":\#(read),"output_tokens":\#(out)}}}"#
    }

    static func result(_ text: String, error: Bool = false, subtype: String = "success") -> String {
        let body = (try? JSONSerialization.data(withJSONObject: ["type": "result", "subtype": subtype, "is_error": error,
                                                                 "result": text, "session_id": "s-1"], options: [.sortedKeys]))
        return String(decoding: body ?? Data(), as: UTF8.self)
    }

    static func run(_ lines: [String], stderr: String = "", exit: Int32 = 0, spec: TaskSpec = spec,
                    interruption: ClaudeTaskRun.Interruption? = nil) -> TaskResult {
        ClaudeTaskRun.result(spec: spec, stdout: lines.joined(separator: "\n") + "\n", stderr: stderr, exitCode: exit,
                             startedAt: started, endedAt: ended, interruption: interruption)
    }

    static func object(_ result: TaskResult) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(TaskContract.json(result).utf8))) as? [String: Any] ?? [:]
    }

    static let suite = TestSuite("TaskContract", [

        TestCase("A spec: every field read, nulls and missing ones alike; written back with every key") { t in
            let json = #"{"id":"t1","adapter":"claude","folder":"/work/x","instructions":"Do it.","session":null,"maxTurns":5,"tokenBudget":null,"configDir":"/home/dev/.claude-work"}"#
            guard case .success(let spec) = TaskContract.spec(Data(json.utf8)) else { return t.fail("refused") }
            t.expectEqual(spec.maxTurns, 5)
            t.expectNil(spec.session)
            t.expectEqual(spec.configDir, "/home/dev/.claude-work")
            guard case .success(let short) = TaskContract.spec(Data(#"{"id":"t2","adapter":"command","command":"/opt/x/run-task","folder":"/w","instructions":"x"}"#.utf8)) else {
                return t.fail("the optional fields are optional")
            }
            t.expectEqual(short.adapter, .command)
            t.expectEqual(short.command, "/opt/x/run-task")
            let written = (try? JSONSerialization.jsonObject(with: TaskContract.encoder.encode(short))) as? [String: Any] ?? [:]
            t.expectEqual(Set(written.keys), ["id", "adapter", "folder", "instructions", "session", "maxTurns", "tokenBudget", "configDir", "command", "timeoutSeconds", "inactivitySeconds", "model", "effort", "appendSystemPrompt", "settings", "wake", "steer", "planFile"])
            t.expect(written["session"] is NSNull, "a missing value is written as null")
        },

        TestCase("A spec is refused: a relative folder, no instructions, an unknown adapter, a command where it does not belong, a field missing, zero turns") { t in
            func refused(_ json: String) -> String? {
                if case .failure(let error) = TaskContract.spec(Data(json.utf8)) { return error.message }
                return nil
            }
            t.expectEqual(refused(#"{"id":"t","adapter":"claude","folder":"work","instructions":"x"}"#), "folder must be an absolute path")
            t.expectEqual(refused(#"{"id":"t","adapter":"claude","folder":"/w","instructions":"  "}"#), "a task needs instructions")
            t.expectEqual(refused(#"{"id":"t","adapter":"claude","folder":"/w","instructions":"x","maxTurns":0}"#), "maxTurns must be at least 1")
            t.expectEqual(refused(#"{"id":"t","adapter":"claude","folder":"/w","instructions":"x","timeoutSeconds":5}"#), "timeoutSeconds is 0 for none, or from 10 s to 7 days")
            t.expectNil(refused(#"{"id":"t","adapter":"claude","folder":"/w","instructions":"x","timeoutSeconds":0}"#))
            t.expectEqual(refused(#"{"id":"t","adapter":"claude","folder":"/w","instructions":"x","inactivitySeconds":5}"#), "inactivitySeconds is 0 for never, or from a minute to a day")
            t.expectNil(refused(#"{"id":"t","adapter":"claude","folder":"/w","instructions":"x","inactivitySeconds":0}"#))
            func appended(_ text: String) -> String? { TaskSpec(id: "t", adapter: .claude, folder: "/w", instructions: "x", appendSystemPrompt: text).problem }
            t.expectNil(appended("You are the director of shop."))
            t.expectNil(appended("--looks like an option"), "it is an option's value")
            t.expectNil(appended(String(repeating: "a", count: SystemPrompt.maxBytes)))
            t.expectEqual(appended(String(repeating: "a", count: SystemPrompt.maxBytes + 1)), "appendSystemPrompt is at most 32768 bytes")
            t.expectEqual(appended(String(repeating: "é", count: SystemPrompt.maxBytes / 2 + 1)), "appendSystemPrompt is at most 32768 bytes", "bytes, not characters")
            t.expectEqual(appended(" \n "), "appendSystemPrompt is words, or null")
            t.expectEqual(appended("a\u{0}b"), "appendSystemPrompt holds a NUL, which no argument can")
            func plan(_ path: String) -> String? { TaskSpec(id: "t", adapter: .claude, folder: "/w", instructions: "x", planFile: path).problem }
            for good in ["PLAN.md", "docs/plans/one.md", ".plan"] { t.expectNil(plan(good), good) }
            for bad in ["", "/etc/passwd", "../PLAN.md", "a/../../b", "a//b", "./a", "a/", "a\nb", "a\u{0}b", String(repeating: "a", count: 513)] { t.expect(plan(bad) != nil, bad) }
            for bad in ["--dangerously-skip-permissions", "a b", "", "-x"] {
                t.expectEqual(refused(#"{"id":"t","adapter":"claude","folder":"/w","instructions":"x","model":"\#(bad)"}"#), "model is a model's name", bad)
            }
            t.expectNil(refused(#"{"id":"t","adapter":"claude","folder":"/w","instructions":"x","model":"us.anthropic.claude-sonnet-4-5-20250929-v2:0"}"#))
            t.expectNil(refused(#"{"id":"t","adapter":"claude","folder":"/w","instructions":"x","model":"claude-sonnet-5[1m]","effort":"xhigh"}"#))
            t.expectEqual(refused(#"{"id":"t","adapter":"claude","folder":"/w","instructions":"x","effort":"a lot"}"#), "effort is one of low, medium, high, xhigh, max")
            t.expectEqual(refused(#"{"id":"t","adapter":"claude","folder":"/w","instructions":"x","configDir":"rel"}"#), "configDir must be an absolute path")
            t.expectNil(refused(#"{"id":"t","adapter":"gemini","folder":"/w","instructions":"x"}"#), "whether there is an agent by that name is the machine's to say")
            t.expectEqual(refused(#"{"id":"t","adapter":"Gemini!","folder":"/w","instructions":"x"}"#), "adapter is an agent's name")
            t.expectEqual(refused(#"{"id":"t","adapter":"command","folder":"/w","instructions":"x"}"#), "the command adapter needs command, an absolute path")
            t.expectEqual(refused(#"{"id":"t","adapter":"command","command":"run-task","folder":"/w","instructions":"x"}"#), "the command adapter needs command, an absolute path")
            t.expectEqual(refused(#"{"id":"t","adapter":"claude","command":"/opt/x/run-task","folder":"/w","instructions":"x"}"#), "command is for the command adapter only")
            t.expectEqual(refused(#"{"adapter":"claude","folder":"/w","instructions":"x"}"#), "the spec is not a task: id is missing")
            t.expectEqual(refused("not json"), "the spec is not a task: not JSON")
        },

        TestCase("Pass: a clean exit with a text and no failure; the session, the files written, the JSON's keys") { t in
            let write = #"[{"type":"text","text":"Writing it."},{"type":"tool_use","id":"tu1","name":"Write","input":{"file_path":"/work/report/summary.md","content":"x"}},{"type":"tool_use","id":"tu2","name":"Edit","input":{"file_path":"notes.md"}},{"type":"tool_use","id":"tu3","name":"Write","input":{"file_path":"/etc/hosts"}},{"type":"tool_use","id":"tu4","name":"Read","input":{"file_path":"/work/report/in.md"}}]"#
            let refusal = #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"tu3","is_error":true,"content":"denied"},{"type":"tool_result","tool_use_id":"tu1","content":"ok"}]}}"#
            let r = run([initRecord(), assistant("m1", out: 40, content: write), refusal, result("Summary written to summary.md.")])
            t.expectEqual(r.outcome, .pass)
            t.expectEqual(r.outcome.exitCode, 0)
            t.expectEqual(r.text, "Summary written to summary.md.")
            t.expectEqual(r.session, "s-1")
            t.expectNil(r.failure)
            t.expectEqual(r.products, ["/work/report/summary.md", "/work/report/notes.md"], "a refused write and a read are no products")
            t.expectEqual(r.items, [])
            let json = object(r)
            t.expectEqual(Set(json.keys), ["id", "adapter", "outcome", "text", "session", "tokens", "failure", "costUsd", "items", "products", "startedAt", "endedAt", "run"])
            t.expect(json["failure"] is NSNull, "no failure is null, not absent")
            t.expect(json["costUsd"] is NSNull, "no cost said is null")
            t.expectEqual(json["startedAt"] as? String, "2027-01-15T19:58:00Z")
            t.expectEqual(Set((json["tokens"] as? [String: Any] ?? [:]).keys), ["input", "cacheWrite", "cacheRead", "output", "calls"])
        },

        TestCase("A command's answer: pass as Claude Code's is; an empty text a fail; not JSON, a field missing or another task's can't tell") { t in
            let spec = TaskSpec(id: "t1", adapter: .command, folder: "/work/report", instructions: "x", command: "/opt/x/run-task")
            func read(_ stdout: String, exit: Int32 = 0) -> TaskResult {
                CommandTaskRun.result(spec: spec, stdout: stdout, stderr: "", exitCode: exit, startedAt: started, endedAt: ended)
            }
            let tokens = #""tokens":{"input":1,"cacheWrite":2,"cacheRead":3,"output":4,"calls":1}"#
            let ok = read(#"{"id":"t1","outcome":"pass","text":"Done.\nQUESTION FOR YOU: ship it?",\#(tokens),"products":["a.md","/work/report/a.md"],"costUsd":0.5}"#)
            t.expectEqual(ok.outcome, .pass)
            t.expectNil(ok.failure)
            t.expectEqual(ok.products, ["/work/report/a.md"], "relative to the folder, each once")
            t.expectEqual(ok.tokens.total, 7, "the cache read apart (D423)")
            t.expectEqual(ok.costUsd, 0.5)
            t.expectEqual(ok.items.map(\.title), ["ship it?"], "the blocks of its text, as the net makes them")
            t.expectEqual((ok.startedAt, ok.endedAt) == (started, ended), true, "lampd's clock, not the command's")
            let empty = read(#"{"id":"t1","outcome":"pass","text":"",\#(tokens),"products":[]}"#)
            t.expectEqual(empty.outcome, .fail)
            t.expectEqual(empty.failure?.detail, "empty result")
            t.expectEqual(read("Done!").outcome, .cantTell)
            t.expectEqual(read("").failure?.detail, "the command's answer is not a result: not JSON")
            t.expectEqual(read(#"{"id":"t1","outcome":"pass",\#(tokens),"products":[]}"#).failure?.detail,
                          "the command's answer is not a result: text is missing")
            t.expectEqual(read(#"{"id":"t2","outcome":"pass","text":"x",\#(tokens),"products":[]}"#).outcome, .cantTell)
            t.expectEqual(read(#"{"id":"t1","outcome":"pass","text":"x",\#(tokens),"products":[]}"#, exit: 1).outcome, .fail)
            t.expectEqual(CommandTaskRun.result(spec: spec, stdout: "", stderr: "", exitCode: -1, startedAt: started, endedAt: ended,
                                                interruption: .timedOut(seconds: 5)).outcome, .cantTell)
        },

        TestCase("P5: a clean exit with an empty text is a fail, «empty result»; no result record at all is can't tell") { t in
            let empty = run([initRecord(), assistant("m1", out: 3), result("   ")])
            t.expectEqual(empty.outcome, .fail)
            t.expectEqual(empty.failure?.detail, "empty result")
            t.expectEqual(empty.failure?.code, .emptyResult)
            t.expectEqual(empty.outcome.exitCode, 1)
            let cut = run([initRecord(), assistant("m1", out: 3, content: #"[{"type":"text","text":"Half"}]"#)])
            t.expectEqual(cut.outcome, .cantTell, "the stream ended before its result")
            t.expectEqual(cut.outcome.exitCode, 3)
            t.expectEqual(cut.text, "Half", "the assistant's words when there is no result")
            let timedOut = run([initRecord()], exit: 15, interruption: .timedOut(seconds: 3600))
            t.expectEqual(timedOut.outcome, .cantTell)
            t.expectEqual(timedOut.session, "s-1")
            let unstarted = run([], exit: -1, interruption: .couldNotStart("no claude on this machine"))
            t.expectEqual(unstarted.failure?.detail, "the run could not start: no claude on this machine")
        },

        TestCase("Quota: a fail with its category and the reset the provider said, as ISO in the JSON") { t in
            let r = run([initRecord(), result("Claude usage limit reached · resets 2am (UTC)", error: true)], exit: 1)
            t.expectEqual(r.outcome, .fail)
            t.expectEqual(r.failure?.category, .quotaExhausted)
            t.expectEqual(r.failure?.resetsAt, iso.date(from: "2027-01-16T02:00:00Z"))
            let failure = object(r)["failure"] as? [String: Any]
            t.expectEqual(failure?["resetsAt"] as? String, "2027-01-16T02:00:00Z")
            t.expectEqual(failure?["category"] as? String, "quotaExhausted")
        },

        TestCase("Login: the prompt on stderr with no result record is the person's step, not a can't tell") { t in
            let r = run([], stderr: "Not logged in · Please run /login\n", exit: 1)
            t.expectEqual(r.outcome, .fail)
            t.expectEqual(r.failure?.category, .loginRequired)
            t.expectEqual(r.failure?.detail, "the account is not logged in: Not logged in · Please run /login")
            t.expectNil(r.failure?.resetsAt)
            let turns = run([initRecord(), result("", error: true, subtype: "error_max_turns")], exit: 1)
            t.expectEqual(turns.failure?.category, .maxTurns)
            let crash = run([], stderr: "Segmentation fault\n", exit: 139)
            t.expectEqual(crash.failure?.code, .killed)
            t.expectEqual(crash.failure?.detail, "the run was killed (exit 139): Segmentation fault")
        },

        TestCase("Tokens: a message id repeated across its records counted once, at its largest; the budget after the fact") { t in
            let lines = [initRecord(), assistant("m1", out: 5), assistant("m1", out: 50), assistant("m2", out: 7, read: 2000),
                         assistant("m2", out: 7, read: 2000), result("Done.")]
            let r = run(lines)
            t.expectEqual(r.tokens, TaskTokens(input: 20, cacheWrite: 200, cacheRead: 3000, output: 57, calls: 2))
            var meter = TaskTokenMeter()
            for line in lines { meter.add(line) }
            t.expectEqual(meter.tokens, r.tokens, "the live meter counts as the reading does")
            var tight = spec
            tight.tokenBudget = 100
            let over = run(lines, spec: tight)
            t.expectEqual(over.outcome, .fail)
            t.expectEqual(over.failure?.detail, "token budget of 100 exceeded: 277 spent", "the 3,000 read from the cache not held against it (D423)")
            let stopped = run(Array(lines.prefix(3)), exit: 143, spec: tight, interruption: .overBudget)
            t.expectEqual(stopped.failure?.detail, "token budget of 100 exceeded: 160 spent")
        },

        TestCase("Tokens from the result's per-model ledger when it has one: sub-agents counted, the cache written apart, the cost") { t in
            // Measured on a real run with sub-agents: the top-level usage said
            // output 4,692; the per-model ledger 29,269.
            let final = #"{"type":"result","subtype":"success","is_error":false,"result":"Done.","session_id":"s-1","total_cost_usd":7.4,"usage":{"input_tokens":12,"cache_creation_input_tokens":900,"cache_read_input_tokens":319160,"output_tokens":4692},"modelUsage":{"claude-opus-4-5":{"inputTokens":40,"outputTokens":21000,"cacheReadInputTokens":1500000,"cacheCreationInputTokens":60000,"costUSD":6.9},"claude-haiku-4-5":{"inputTokens":2,"outputTokens":8269,"cacheReadInputTokens":223913,"cacheCreationInputTokens":5000,"costUSD":0.5}}}"#
            let r = run([initRecord(), assistant("m1", out: 4692), final])
            t.expectEqual(r.tokens, TaskTokens(input: 42, cacheWrite: 65000, cacheRead: 1_723_913, output: 29_269, calls: 1))
            t.expectEqual(r.costUsd, 7.4)
            t.expectEqual(object(r)["costUsd"] as? Double, 7.4)
            let none = run([initRecord(), assistant("m1", out: 9), result("Done.")])
            t.expectEqual(none.tokens.output, 9, "no per-model ledger: the per-message one")
        },

        TestCase("Items: the blocks in the final text become the items TurnCapture makes, owned by the folder and the session") { t in
            let text = "Done the draft.\n\nQUESTION FOR YOU: Publish it today?\nPROPOSAL: Publish at 18:00\nDEADLINE: 2027-01-16 18:00"
            let r = run([initRecord("s-9"), result(text)])
            t.expectEqual(r.outcome, .pass)
            t.expectEqual(r.items.map(\.kind), [.question])
            t.expectEqual(r.items.first?.title, "Publish it today?")
            t.expectEqual(r.items.first?.owner.project, "report")
            t.expectEqual(r.session, "s-1", "the result's session id is the latest word")
            t.expectEqual(r.items.first?.source.session, "s-1")
            t.expectEqual(r.items.first?.options.first?.recommended, true)
        },
    ])
}
