import Foundation
@testable import LampBoardCore
import TestKit

/// E-H6: Hermes Agent on its API server, its pure part. Paperclip's cases at dadbc495,
/// packages/adapters/hermes/src/gateway/server/execute.test.ts, named in each.
enum NousGatewaySuite {

    static let at = Date(timeIntervalSince1970: 1_800_000_000)
    static let spec = TaskSpec(id: "t", adapter: .nous, folder: "/w", instructions: "do it",
                               settings: ["gateway": .string("https://h.example.com"), "gatewayKeyFile": .string("/k")])

    static func object(_ json: String) -> [String: Engine.JSON] { NousFailure.object(NousGateway.json(json)) ?? [:] }

    static func ended(_ status: String, _ payload: String, chunks: [String] = []) -> TaskResult {
        NousGateway.result(spec: spec, terminal: .init(run: "run-1", status: status, event: nil, payload: object(payload), output: nil), chunks: chunks,
                           startedAt: at, endedAt: at.addingTimeInterval(3))
    }

    static let suite = TestSuite("Hermes Agent: its API server's run", [
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › resolveSessionKey › derives issue-scoped session keys by default
        TestCase("execute.test.ts:52 the session key is the piece of work's by default") { t in
            t.expectEqual(NousGateway.sessionKey(nil, project: "shop", role: "qa", run: "r#1", item: "i-9"), "lampboard:project:shop:role:qa:item:i-9")
            t.expectEqual(NousGateway.sessionKey("item", project: "shop", role: "qa", run: "r#1", item: nil), "lampboard:project:shop:role:qa:run:r#1")
            t.expectEqual(NousGateway.sessionKey("role", project: "shop", role: "qa", run: "r#1", item: "i-9"), "lampboard:project:shop:role:qa")
            t.expectEqual(NousGateway.sessionKey("run", project: "shop", role: "qa", run: "r#1", item: "i-9"), "lampboard:run:r#1")
        },
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › resolveSessionKey › omits the session key for none strategy
        TestCase("execute.test.ts:64 omits the session key for none strategy") { t in
            t.expectNil(NousGateway.sessionKey("none", project: "shop", role: "qa", run: "r#1", item: "i-9"))
        },
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › parseSseFramesForTest › parses event and data lines while preserving partial frames
        TestCase("execute.test.ts:78 parses event and data lines while preserving partial frames") { t in
            let parsed = NousGateway.frames("event: message.delta\ndata: {\"delta\":\"hi\"}\n\n:data\ndata: later")
            t.expectEqual(parsed.frames, [.init(event: "message.delta", data: "{\"delta\":\"hi\"}")])
            t.expectEqual(parsed.rest, ":data\ndata: later")
        },
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › execute › keeps consecutive streamed events parseable in the persisted stdout
        TestCase("execute.test.ts:86 deltas kept whole, spaces and lines and all, and its last word ends the reading") { t in
            let deltas = ["Hello", " there\n", "world", "x"]
            var reading = NousGateway.Reading(run: "run-1")
            let lines = deltas.flatMap { ["event: message.delta", "data: " + String(decoding: try! JSONEncoder().encode(["delta": $0]), as: UTF8.self), ""] }
                + ["event: run.completed", "data: {\"status\":\"completed\",\"output\":\"Hello there\\nworldx\"}", ""]
            for line in lines { reading.feed(line) }
            t.expectEqual(reading.chunks, deltas)
            t.expectEqual(reading.terminal?.status, "completed")
            t.expectEqual(reading.terminal?.output, "Hello there\nworldx")
            reading.feed("event: message.delta")
            reading.feed("data: {\"delta\":\"after\"}")
            reading.feed("")
            t.expectEqual(reading.chunks, deltas, "nothing is read after its last word")
        },
        TestCase("E-H6 a frame the stream left without its blank line is read when it ends") { t in
            var reading = NousGateway.Reading(run: "run-1")
            reading.feed("event: run.failed")
            reading.feed("data: {\"error\":\"boom\"}")
            t.expectNil(reading.terminal)
            reading.close()
            t.expectEqual(reading.terminal?.status, "failed")
        },
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › execute › routes a bare Hermes dashboard URL on port 9119 through the API prefix
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › execute › routes the default Hermes dashboard chat URL on port 9119 through the API prefix
        TestCase("execute.test.ts:366, :450 its dashboard's address on 9119 is its API's under /api") { t in
            t.expectEqual(NousGateway.base("http://127.0.0.1:9119"), "http://127.0.0.1:9119/api")
            t.expectEqual(NousGateway.base("http://127.0.0.1:9119/chat/"), "http://127.0.0.1:9119/api")
            t.expectEqual(NousGateway.base("http://127.0.0.1:8642/"), "http://127.0.0.1:8642")
        },
        TestCase("E-H6 what is sent: its input, its instructions, the session key") { t in
            let body = String(decoding: NousGateway.body(input: "do it", instructions: "be brief", sessionKey: "k"), as: UTF8.self)
            t.expectEqual(body, #"{"input":"do it","instructions":"be brief","session_id":"k"}"#)
            t.expect(String(decoding: NousGateway.body(input: "x", instructions: " ", sessionKey: nil), as: UTF8.self).contains("Do not expose secrets"))
            t.expectEqual(NousGateway.runId(#"{"run_id":"run-7","status":"started"}"#), "run-7")
            t.expectEqual(NousGateway.status(#"{"status":"running"}"#, run: "r"), nil)
            t.expectEqual(NousGateway.status(#"{"status":"completed","output":"done"}"#, run: "r")?.output, "done")
        },
    ])

    static let ends = TestSuite("Hermes Agent: its API server's last word", [
        TestCase("E-H6 completed: its words, its tokens, its cost") { t in
            let r = ended("completed", #"{"status":"completed","output":"done","usage":{"input_tokens":12,"output_tokens":4},"cost_usd":0.5}"#)
            t.expectEqual(r.outcome, .pass)
            t.expectEqual(r.text, "done")
            t.expectEqual([r.tokens.input, r.tokens.output], [12, 4])
            t.expectEqual(r.costUsd, 0.5)
            t.expectEqual(ended("completed", #"{"status":"completed"}"#, chunks: ["a", "b"]).text, "ab")
        },
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › mapFinalResultForTest › maps failed statuses into adapter errors
        TestCase("execute.test.ts:1129 maps failed statuses into adapter errors") { t in
            let r = ended("failed", #"{"status":"failed","error":"boom"}"#)
            t.expectEqual(r.outcome, .fail)
            t.expectEqual(r.failure?.detail, "boom")
            t.expectEqual(r.failure?.code, .unclassified)
            t.expectEqual(r.failure?.cause, "hermes_gateway_run_failed")
        },
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › mapFinalResultForTest › classifies terminal provider failure %j as %s
        TestCase("execute.test.ts:1146 its busy provider's words are a wait, until when it said") { t in
            for error in ["HTTP 429: This request would exceed your account's rate limit. Please try again later.", "HTTP 429: Rate limit exceeded: new-account-rpm/requests",
                          "API Error: 529 overloaded_error", "HTTP 503 Service Unavailable", "HTTP/1.1 502", "502 Bad Gateway", "504 Gateway Timeout"] {
                let payload = Engine.JSON.object(["status": .string("failed"), "error": .string(error), "retry_not_before": .string("2099-01-01T00:05:00.000Z")])
                let r = NousGateway.result(spec: spec, terminal: .init(run: "run-429", status: "failed", event: nil, payload: NousFailure.object(payload)!, output: nil),
                                           chunks: [], startedAt: at, endedAt: at)
                t.expectEqual(r.failure?.code, .busy, error)
                t.expectEqual(r.failure?.resetsAt, ISO8601DateFormatter().date(from: "2099-01-01T00:05:00Z"), error)
            }
        },
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › mapFinalResultForTest › classifies structured quota errors as provider_quota over rate_limit_error and 401
        TestCase("execute.test.ts:1171 a spent quota wins over a limit and a 401") { t in
            let r = ended("failed", #"{"status":"failed","error":{"type":"rate_limit_error","code":"insufficient_quota","status_code":401,"message":"You exceeded your current quota."},"retry_after":120}"#)
            t.expectEqual(r.failure?.code, .quota)
            t.expectEqual(r.failure?.detail, "You exceeded your current quota.")
            t.expectEqual(r.failure?.resetsAt, at.addingTimeInterval(3 + 120))
        },
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › mapFinalResultForTest › maps gateway shutdown interruptions to retryable failed outcomes while keeping deliberate cancels unchanged
        TestCase("execute.test.ts:1198 its server's shutdown is a wait; a deliberate stop is a stop") { t in
            let shutdown = ended("cancelled", #"{"status":"cancelled","error":"Gateway shutdown interrupted the run."}"#)
            t.expectEqual(shutdown.outcome, .fail)
            t.expectEqual(shutdown.failure?.code, .busy)
            t.expectEqual(shutdown.failure?.cause, "hermes_gateway_shutdown")
            let deliberate = ended("cancelled", #"{"status":"cancelled","error":"Stopped by operator."}"#)
            t.expectEqual(deliberate.outcome, .cantTell)
            t.expectEqual(deliberate.failure?.code, .killed)
            t.expectEqual(deliberate.failure?.cause, "hermes_gateway_cancelled")
        },
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › mapFinalResultForTest › ignores out-of-range retry_after %j without discarding terminal result
        TestCase("execute.test.ts:1231 an out of range retry_after is left out, the rest kept") { t in
            for retry in ["1e20", "\"1e20\"", "\"99999999999999999999\""] {
                let r = ended("failed", #"{"status":"failed","error":"HTTP 429: Rate limit exceeded","retry_after":\#(retry),"usage":{"input_tokens":12,"output_tokens":4}}"#)
                t.expectEqual(r.failure?.code, .busy, retry)
                t.expectNil(r.failure?.resetsAt, retry)
                t.expectEqual([r.tokens.input, r.tokens.output], [12, 4], retry)
            }
        },
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › mapFinalResultForTest › classifies camelCase statusCode 429 in nested error payloads as transient_upstream
        TestCase("execute.test.ts:1253 classifies camelCase statusCode 429 in nested error payloads as a wait") { t in
            let r = ended("failed", #"{"status":"failed","error":{"statusCode":429,"message":"slow down"}}"#)
            t.expectEqual(r.failure?.code, .busy)
            t.expectEqual(r.failure?.detail, "slow down")
        },
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › mapFinalResultForTest › keeps non-transient terminal error %j unclassified
        TestCase("execute.test.ts:1269 keeps non-transient terminal errors unclassified") { t in
            for payload in [#"{"status":"failed","error":"HTTP 400: invalid request body"}"#, #"{"status":"failed","error":"HTTP 400: rate_limit_error header invalid"}"#,
                            #"{"status":"failed","error":"HTTP 403: API key limit denied"}"#, #"{"status":"failed","error":"HTTP 403: overloaded project key"}"#,
                            #"{"status":"failed","error":"HTTP/1.1 403: overloaded project key"}"#, #"{"status":"failed","error":"Validation error: maximum 500 tokens exceeded"}"#,
                            #"{"status":"failed","error":{"status_code":403,"message":"Forbidden"}}"#] {
                t.expectEqual(ended("failed", payload).failure?.code, .unclassified, payload)
            }
        },
        // theirs: packages/adapters/hermes/src/gateway/server/execute.test.ts › execute › maps HTTP auth failures
        TestCase("execute.test.ts:616 its create request refused: a key, an address, a limit, a server down") { t in
            t.expectEqual(NousGateway.refused(status: 401, body: "", retry: nil, now: at).code, .loginRequired)
            t.expectEqual(NousGateway.refused(status: 404, body: "", retry: nil, now: at).code, .configuration)
            let limited = NousGateway.refused(status: 429, body: "", retry: "30", now: at)
            t.expectEqual(limited.code, .busy)
            t.expectEqual(limited.resetsAt, at.addingTimeInterval(30))
            t.expectEqual(NousGateway.refused(status: 503, body: #"{"retry_after":5}"#, retry: nil, now: at).resetsAt, at.addingTimeInterval(5))
            t.expectEqual(NousGateway.refused(status: 422, body: "", retry: nil, now: at).code, .invalidRequest)
            t.expectEqual(NousFailure.retryNotBefore(["retry_after": .string("Wed, 21 Oct 2099 07:28:00 GMT")], now: at),
                          ISO8601DateFormatter().date(from: "2099-10-21T07:28:00Z"))
        },
    ])
}
