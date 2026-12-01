import Foundation
@testable import LampBoardCore
import TestKit

/// T-L10: Gemini CLI as an agent, its pure part. Paperclip's cases at dadbc495:
/// packages/adapters/gemini-local/src/server/parse.test.ts and
/// server/src/__tests__/gemini-local-adapter.test.ts, named in each.
enum GeminiRunSuite {

    static func json(_ object: [String: Any]) -> String {
        String(decoding: try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]), as: UTF8.self)
    }

    static func spec(session: String? = nil, model: String? = nil, settings: [String: Engine.JSON]? = nil) -> TaskSpec {
        TaskSpec(id: "t", adapter: .gemini, folder: "/w", instructions: "do it", session: session, model: model, settings: settings)
    }

    static let at = Date(timeIntervalSince1970: 1_800_000_000)

    static func result(_ lines: [String], stderr: String = "", exit: Int32 = 0, spec: TaskSpec = spec()) -> TaskResult {
        let stdout = lines.joined(separator: "\n")
        return GeminiTaskRun.result(spec: spec, stream: GeminiStreamReader.read(stdout), stdout: stdout, stderr: stderr, exitCode: exit,
                                    startedAt: at, endedAt: at.addingTimeInterval(5))
    }

    static let suite = TestSuite("Gemini CLI: its stream read", [
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › parseGeminiJsonl › collects assistant text from message events with string content
        TestCase("parse.test.ts:11 collects assistant text from message events with string content") { t in
            let read = GeminiStreamReader.read([#"{"type":"init","session_id":"session-1"}"#, #"{"type":"message","role":"user","content":"Respond with hello."}"#,
                                                #"{"type":"message","role":"assistant","content":"hello","delta":true}"#, #"{"type":"result","status":"success"}"#].joined(separator: "\n"))
            t.expectEqual(read.session, "session-1")
            t.expectEqual(read.summary, "hello")
            t.expectNil(read.errorMessage)
        },
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › parseGeminiJsonl › collects assistant text from message events with structured object content
        TestCase("parse.test.ts:26 collects assistant text from message events with structured object content") { t in
            let read = GeminiStreamReader.read([#"{"type":"init","session_id":"session-2"}"#,
                                                #"{"type":"message","role":"assistant","content":{"content":[{"type":"text","text":"first part"},{"type":"text","text":"second part"}]}}"#,
                                                #"{"type":"result","status":"success"}"#].joined(separator: "\n"))
            t.expectEqual(read.session, "session-2")
            t.expectEqual(read.summary, "first part\n\nsecond part")
        },
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › parseGeminiJsonl › ignores non-assistant message events
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › parseGeminiJsonl › ignores user messages and only collects assistant content
        TestCase("parse.test.ts:40, :97 ignores what is not the assistant's") { t in
            let read = GeminiStreamReader.read([#"{"type":"message","role":"user","content":"hidden user input"}"#,
                                                #"{"type":"message","role":"system","content":"hidden system note"}"#,
                                                #"{"type":"message","role":"assistant","content":"first"}"#,
                                                #"{"type":"message","role":"assistant","content":"second"}"#].joined(separator: "\n"))
            t.expectEqual(read.summary, "first\n\nsecond")
        },
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › parseGeminiJsonl › captures assistant text from gemini CLI v0.38 stream-json schema
        TestCase("parse.test.ts:53 captures assistant text and the usage of gemini CLI v0.38") { t in
            let read = GeminiStreamReader.read([
                json(["type": "init", "session_id": "session-abc", "model": "auto-gemini-3"]),
                json(["type": "message", "role": "user", "content": "Respond with hello."]),
                json(["type": "message", "role": "assistant", "content": "hello.", "delta": true]),
                json(["type": "result", "status": "success", "stats": ["total_tokens": 9468, "input_tokens": 9095, "output_tokens": 29, "cached": 8132, "duration_ms": 4616]]),
            ].joined(separator: "\n"))
            t.expectEqual(read.summary, "hello.")
            t.expectEqual(read.session, "session-abc")
            t.expectEqual(read.tokens.input, 963)
            t.expectEqual(read.tokens.output, 373)
            t.expectEqual(read.tokens.cacheRead, 8132)
        },
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › parseGeminiJsonl › preserves the legacy claude-style `assistant` event handler
        TestCase("parse.test.ts:108 keeps the older assistant event") { t in
            let read = GeminiStreamReader.read([#"{"type":"system","subtype":"init","session_id":"legacy-session"}"#,
                                                #"{"type":"assistant","message":{"content":[{"type":"output_text","text":"legacy hello"}]}}"#,
                                                #"{"type":"result","subtype":"success","result":"legacy hello"}"#].joined(separator: "\n"))
            t.expectEqual(read.summary, "legacy hello")
            t.expectEqual(read.session, "legacy-session")
        },
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › parseGeminiJsonl › flags result events with status=error
        TestCase("parse.test.ts:127 flags result events with status=error") { t in
            t.expectEqual(GeminiStreamReader.read(#"{"type":"result","status":"error","error":"boom"}"#).errorMessage, "boom")
        },
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › parseGeminiJsonl › classifies non-interactive manual authorization failures as auth required
        TestCase("parse.test.ts:140 a sign-in it cannot ask for is a sign-in wanted") { t in
            t.expect(GeminiFailure.signInWanted(nil, stdout: "", stderr: "Error authenticating: FatalAuthenticationError: Manual authorization is required but the current session is non-interactive."))
            t.expect(!GeminiFailure.signInWanted(nil, stdout: "", stderr: "Some other error"))
            // Gemini CLI 0.71.1 signed out, as it was seen on this machine: its words, and its exit.
            t.expect(GeminiFailure.signInWanted(nil, stdout: "", stderr: "When using Gemini API, you must specify the GEMINI_API_KEY environment variable.\nUpdate your environment and try again (no reload needed if using .env)!"))
            t.expect(GeminiFailure.signInWanted(nil, stdout: "", stderr: "", exitCode: 41))
            t.expect(!GeminiFailure.signInWanted(nil, stdout: "", stderr: "", exitCode: 1))
        },
        // theirs: server/src/__tests__/gemini-local-adapter.test.ts › gemini_local parser › extracts session, summary, usage, cost, and terminal error message from v0.38 stream-json output
        TestCase("gemini-local-adapter.test.ts:11 session, summary, usage, cost and the last error") { t in
            let read = GeminiStreamReader.read([
                json(["type": "system", "subtype": "init", "session_id": "gemini-session-1", "model": "gemini-2.5-pro"]),
                json(["type": "message", "role": "assistant", "content": "hello"]),
                json(["type": "result", "status": "success", "session_id": "gemini-session-1",
                      "stats": ["input_tokens": 12, "cached_input_tokens": 3, "output_tokens": 7], "total_cost_usd": 0.00123]),
                json(["type": "error", "message": "model access denied"]),
            ].joined(separator: "\n"))
            t.expectEqual(read.session, "gemini-session-1")
            t.expectEqual(read.summary, "hello")
            t.expectEqual(read.tokens.input, 9)
            t.expectEqual(read.tokens.cacheRead, 3)
            t.expectEqual(read.tokens.output, 7)
            t.expectEqual(read.costUsd, 0.00123)
            t.expectEqual(read.errorMessage, "model access denied")
        },
        // theirs: server/src/__tests__/gemini-local-adapter.test.ts › gemini_local parser › extracts structured questions
        TestCase("gemini-local-adapter.test.ts:45 extracts structured questions") { t in
            let read = GeminiStreamReader.read(#"{"type":"assistant","message":{"content":[{"type":"output_text","text":"I have a question."},{"type":"question","prompt":"Which model?","choices":[{"key":"pro","label":"Gemini Pro","description":"Better"},{"key":"flash","label":"Gemini Flash"}]}]}}"#)
            t.expectEqual(read.summary, "I have a question.")
            t.expectEqual(read.question?.prompt, "Which model?")
            t.expectEqual(read.question?.choices.map(\.key), ["pro", "flash"])
            t.expectEqual(read.question?.choices.map(\.description), ["Better", nil])
        },
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › Gemini accounting semantics › invalidates an earlier $%s price when a later %s adds unpriced usage
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › Gemini accounting semantics › accepts a final reported total of $%s after earlier unpriced usage
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › Gemini accounting semantics › retains a reported price when later events add no usage
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › Gemini accounting semantics › preserves explicit zero and distinguishes absent prices
        TestCase("parse.test.ts:220-250 a price covers only the usage before it; zero is a price, nothing is none") { t in
            for cost in [0, 1.25] {
                for type in ["result", "step_finish", "usage"] {
                    var read = GeminiStreamReader()
                    read.feed(json(["type": "step_finish", "usage": ["input_tokens": 10, "output_tokens": 2], "cost": cost]))
                    t.expectEqual(read.costUsd, cost)
                    read.feed(json(["type": type, "usage": ["input_tokens": 20, "output_tokens": 3]]))
                    t.expectEqual(read.tokens.input, 30, type)
                    t.expectEqual(read.tokens.output, 5, type)
                    t.expectNil(read.costUsd, "\(type) after \(cost)")
                }
                var late = GeminiStreamReader()
                late.feed(json(["type": "step_finish", "usage": ["input_tokens": 10]]))
                t.expectNil(late.costUsd)
                late.feed(json(["type": "result", "total_cost_usd": cost]))
                t.expectEqual(late.costUsd, cost)
            }
            var kept = GeminiStreamReader()
            kept.feed(json(["type": "step_finish", "usage": ["input_tokens": 10], "cost": 1.25]))
            kept.feed(json(["type": "message", "role": "assistant", "content": "Done"]))
            kept.feed(json(["type": "result", "status": "success"]))
            t.expectEqual(kept.costUsd, 1.25)
            t.expectEqual(GeminiStreamReader.read(json(["type": "result", "total_cost_usd": 0])).costUsd, 0)
            t.expectNil(GeminiStreamReader.read(json(["type": "result"])).costUsd)
        },
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › Gemini accounting semantics › keeps cache reads disjoint and includes thinking tokens in API metadata
        TestCase("parse.test.ts:243 keeps cache reads apart and counts the thoughts") { t in
            let read = GeminiStreamReader.read(json(["type": "result", "usageMetadata": ["promptTokenCount": 100, "cachedContentTokenCount": 80, "candidatesTokenCount": 10,
                                                                                         "thoughtsTokenCount": 5, "totalTokenCount": 115]]))
            t.expectEqual([read.tokens.input, read.tokens.cacheRead, read.tokens.output], [20, 80, 15])
        },
    ])

    static let failures = TestSuite("Gemini CLI: what its failures are", [
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › isGeminiSessionUnrecoverableError › matches 'unknown session'
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › isGeminiSessionUnrecoverableError › matches 'session ... not found'
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › isGeminiSessionUnrecoverableError › matches 'exceeds the maximum number of tokens' (compression overflow)
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › isGeminiSessionUnrecoverableError › matches 'input token count exceeds'
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › isGeminiSessionUnrecoverableError › does not match unrelated stderr
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › isGeminiSessionUnrecoverableError › does not match transient network errors (those go to isGeminiTransientNetworkError)
        // theirs: server/src/__tests__/gemini-local-adapter.test.ts › gemini_local stale session detection › treats missing session messages as an unknown session error
        TestCase("parse.test.ts:152-185 a session that cannot be gone on from, and what is not one") { t in
            for gone in ["Error: unknown session 'abc-123'", "Resumed session abc-123 not found on disk", "input token count exceeds maximum",
                         #"_ApiError: {"error":{"code":400,"message":"The input token count exceeds the maximum number of tokens allowed 1048576","status":"INVALID_ARGUMENT"}} at ChatCompressionService.compress"#,
                         "unknown session id abc", "checkpoint latest not found"] {
                t.expect(GeminiFailure.sessionGone("", gone), gone)
            }
            t.expect(!GeminiFailure.sessionGone("", "Some other error"))
            t.expect(!GeminiFailure.sessionGone("", "_GaxiosError: getaddrinfo ENOTFOUND oauth2.googleapis.com"))
        },
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › isGeminiTransientNetworkError › matches DNS failure on oauth2.googleapis.com
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › isGeminiTransientNetworkError › matches EAI_AGAIN
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › isGeminiTransientNetworkError › matches _UserRefreshClient ENOTFOUND
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › isGeminiTransientNetworkError › does not match unrelated stderr
        // theirs: packages/adapters/gemini-local/src/server/parse.test.ts › isGeminiTransientNetworkError › does not match unknown-session errors (those go to isGeminiSessionUnrecoverableError)
        TestCase("parse.test.ts:187-217 a network down, and what is not one") { t in
            t.expect(GeminiFailure.networkDown("", "_GaxiosError: request to https://oauth2.googleapis.com/token failed, reason: getaddrinfo ENOTFOUND oauth2.googleapis.com"))
            t.expect(GeminiFailure.networkDown("", "Error: getaddrinfo EAI_AGAIN sts.googleapis.com"))
            t.expect(GeminiFailure.networkDown("", "at _UserRefreshClient.refreshTokenNoCache (.../google-auth-library/...)\n  caused by: ENOTFOUND oauth2.googleapis.com"))
            t.expect(!GeminiFailure.networkDown("", "Some other error"))
            t.expect(!GeminiFailure.networkDown("", "Error: unknown session 'abc-123'"))
        },
        // theirs: server/src/__tests__/gemini-local-adapter.test.ts › gemini_local turn-limit detection › detects structured turn-limit signals and exit code 53
        // theirs: server/src/__tests__/gemini-local-adapter.test.ts › gemini_local turn-limit detection › checks every structured stop field for turn-limit exhaustion
        // theirs: server/src/__tests__/gemini-local-adapter.test.ts › gemini_local turn-limit detection › does not detect turn-limit exhaustion from unstructured error text
        TestCase("gemini-local-adapter.test.ts:85-103 a turn limit is said in a field, or by exit 53; never read from words") { t in
            t.expect(GeminiFailure.turnLimit(["status": .string("turn_limit")]))
            t.expect(GeminiFailure.turnLimit(["stopReason": .string("max_turns_exhausted")]))
            t.expect(GeminiFailure.turnLimit(nil, exitCode: 53))
            t.expect(GeminiFailure.turnLimit(["status": .string("success"), "stopReason": .string("turn_limit_exhausted")]))
            t.expect(!GeminiFailure.turnLimit(["error": .string("max_turns reached")]))
        },
        // theirs: server/src/__tests__/gemini-local-execute.test.ts › gemini execute › normalizes Gemini exit code 53 as max-turn exhaustion
        // theirs: server/src/__tests__/gemini-local-execute.test.ts › gemini execute › always passes --approval-mode yolo
        TestCase("gemini-local-execute.test.ts:225, :317 a run's words, and its ends read into the contract") { t in
            let words = GeminiInvocation.arguments(spec(session: "3f0c1c5e-0000-4000-8000-000000000001", model: "gemini-2.5-pro"), prompt: "P", resume: "3f0c1c5e-0000-4000-8000-000000000001")
            t.expectEqual(words, ["--output-format", "stream-json", "--resume", "3f0c1c5e-0000-4000-8000-000000000001", "--model", "gemini-2.5-pro",
                                  "--approval-mode", "auto_edit", "--sandbox=none", "--prompt", "P"], "never yolo by default")
            t.expectEqual(GeminiInvocation.arguments(spec(model: "auto", settings: ["sandbox": .bool(true), "approvalMode": .string("default")]), prompt: "P", resume: nil),
                          ["--output-format", "stream-json", "--approval-mode", "default", "--sandbox", "--prompt", "P"])
            let passed = result([#"{"type":"init","session_id":"s-1"}"#, #"{"type":"message","role":"assistant","content":"done"}"#,
                                 #"{"type":"result","status":"success","stats":{"input_tokens":5,"output_tokens":2}}"#])
            t.expectEqual(passed.outcome, .pass)
            t.expectEqual(passed.session, "s-1")
            t.expectEqual(passed.text, "done")
            t.expectEqual(result([#"{"type":"result","status":"error","error":"boom"}"#], exit: 53).failure?.code, .maxTurns)
            t.expectEqual(result([], stderr: "Please authenticate: not logged in", exit: 1).failure?.code, .loginRequired)
            t.expectEqual(result([], stderr: "429 RESOURCE_EXHAUSTED: You exceeded your current quota", exit: 1).failure?.code, .quota)
            t.expectEqual(result([], stderr: "Error: unknown session 'x'", exit: 1, spec: spec(session: "3f0c1c5e-0000-4000-8000-000000000001")).failure?.code, .unknownSession)
            t.expectEqual(result([#"{"type":"result","status":"success"}"#]).failure?.code, .emptyResult, "nothing said is no answer")
        },
        TestCase("what a run may do is the person's grant: yolo only with skip, edits with edits, Gemini's asking otherwise; confined by bubblewrap, never its own sandbox") { t in
            let words = GeminiInvocation.arguments(spec(settings: ["approvalMode": .string("default")]), prompt: "P", resume: nil)
            func with(_ g: RunGrant) -> [String] { GeminiInvocation.granted(words, g) }
            t.expectEqual(with(RunGrant(permissions: .skip)), ["--output-format", "stream-json", "--approval-mode", "yolo", "--sandbox=none", "--prompt", "P"])
            t.expectEqual(with(RunGrant()), ["--output-format", "stream-json", "--approval-mode", "auto_edit", "--sandbox=none", "--prompt", "P"])
            for p in [RunGrant.Permissions.plan, .auto] { t.expectEqual(with(RunGrant(permissions: p)).dropFirst(3).first, "default", p.rawValue) }
            t.expectEqual(with(RunGrant(permissions: .list, tools: ["Read"])).dropFirst(3).first, "default")
            t.expectEqual(with(RunGrant(permissions: .skip, confine: .folder)), ["--output-format", "stream-json", "--approval-mode", "yolo", "--sandbox=none", "--prompt", "P"])
            t.expect(!with(RunGrant(permissions: .edits)).contains("yolo"), "never yolo without skip")
            t.expect(GeminiInvocation.isRun(tool: "/x/gemini", arguments: []) && !GeminiInvocation.isRun(tool: "/x/claude", arguments: ["-p", "--output-format", "stream-json"]))
        },
        TestCase("an agent of the registry, by its own name and by a role's") { t in
            t.expectEqual(AgentRegistry().find(role: RoleSettings.Agent.gemini)?.type, .gemini)
            t.expectEqual(AgentChoice(RoleSettings.Agent.gemini).program, "gemini")
            t.expectNil(spec(session: "s-1").problem, "a word is a session")
            t.expectEqual(spec(session: "a b").problem, "a Gemini session is its id")
            t.expectEqual(spec(settings: ["approvalMode": .string("everything")]).problem, "settings.approvalMode is one of default, auto_edit")
            t.expectEqual(spec(settings: ["approvalMode": .string("yolo")]).problem, "settings.approvalMode is one of default, auto_edit", "yolo is the grant's alone")
            t.expectEqual(TaskSpec(id: "t", adapter: .gemini, folder: "/w", instructions: "x", effort: "high").problem, "Gemini CLI takes no effort")
        },
    ])

    static let probe = TestSuite("Gemini CLI: its hello read", [
        TestCase("the hello asks with Gemini's own approvals, so it changes nothing; the model only when one is named") { t in
            t.expectEqual(GeminiEnvironmentTest.arguments(model: ""), ["--output-format", "stream-json", "--approval-mode", "default", "--sandbox=none", "--prompt", "Respond with hello."])
            t.expectEqual(GeminiEnvironmentTest.arguments(model: "gemini-2.5-pro"),
                          ["--output-format", "stream-json", "--model", "gemini-2.5-pro", "--approval-mode", "default", "--sandbox=none", "--prompt", "Respond with hello."])
        },
        // theirs: server/src/__tests__/gemini-local-adapter-environment.test.ts › gemini_local environment diagnostics › classifies quota exhaustion as a quota warning instead of a generic failure
        TestCase("gemini-local-adapter-environment.test.ts:108 quota wins over a timeout and a failure; then sign-in; then failed") { t in
            let quota = ProbeOutput(exitCode: 1, stderr: "429 RESOURCE_EXHAUSTED: You exceeded your current quota and billing details.")
            t.expectEqual(GeminiEnvironmentTest.outcome(quota).check.code, "gemini_hello_probe_quota_exhausted")
            t.expectEqual(GeminiEnvironmentTest.outcome(quota).check.level, .warn)
            let retrying = ProbeOutput(exitCode: -1, stderr: "Quota exceeded, retrying", timedOut: true)
            t.expectEqual(GeminiEnvironmentTest.outcome(retrying).check.message, "Gemini CLI is retrying after quota exhaustion.")
            t.expectEqual(GeminiEnvironmentTest.outcome(ProbeOutput(exitCode: -1, timedOut: true)).check.code, "gemini_hello_probe_timed_out")
            t.expectEqual(GeminiEnvironmentTest.outcome(ProbeOutput(exitCode: 41, stderr: "Please set an Auth method: api key missing")).check.code, "gemini_hello_probe_auth_required")
            let failed = GeminiEnvironmentTest.outcome(ProbeOutput(exitCode: 1, stderr: "sk-fake-LEAK boom"))
            t.expectEqual(failed.check.code, "gemini_hello_probe_failed")
            t.expect(!([failed.check.message, failed.check.detail ?? "", failed.check.hint ?? ""].joined().contains("LEAK")), "nothing it printed")
            t.expectEqual(GeminiEnvironmentTest.outcome(ProbeOutput(exitCode: 0, stdout: #"{"type":"message","role":"assistant","content":"Hello!"}"#)).check.code, "gemini_hello_probe_passed")
            t.expectEqual(GeminiEnvironmentTest.outcome(ProbeOutput(exitCode: 0, stdout: #"{"type":"message","role":"assistant","content":"hi"}"#)).check.code, "gemini_hello_probe_unexpected_output")
        },
        TestCase("the sign-in it is given is said by its names: the role's, the machine's, Google's own login; a key the role empties is nobody's") { t in
            t.expectEqual(GeminiEnvironmentTest.authCheck(role: ["GEMINI_API_KEY": "k"], host: ["GEMINI_API_KEY": "k"]).detail, "Detected in the role's settings.")
            t.expectEqual(GeminiEnvironmentTest.authCheck(role: [:], host: ["GOOGLE_API_KEY": "k"]).detail, "Detected in this machine's environment.")
            t.expectEqual(GeminiEnvironmentTest.authCheck(role: [:], host: ["GOOGLE_GENAI_USE_GCA": "true"]).detail, "Detected in Google account login (GCA).")
            t.expectEqual(GeminiEnvironmentTest.authCheck(role: ["GEMINI_API_KEY": ""], host: ["GEMINI_API_KEY": ""]).code, "gemini_api_key_missing")
            t.expectEqual(GeminiEnvironmentTest.authCheck(role: [:], host: [:]).level, .info)
        },
    ])
}
