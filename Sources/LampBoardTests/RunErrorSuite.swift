import Foundation
import LampBoardCore
import TestKit

/// Why a run failed, judged truthfully (D215): the corpus of real errors, and
/// Paperclip's own cases (packages/adapters/claude-local/src/server/parse.test.ts
/// at dadbc495, named by line and title).
enum RunErrorSuite {

    static let iso = ISO8601DateFormatter()
    static func at(_ text: String) -> Date { iso.date(from: text) ?? .distantPast }
    static let spec = TaskSpec(id: "t1", adapter: .claude, folder: "/work/report", instructions: "Write the summary.")

    static func run(_ lines: [String], stderr: String = "", exit: Int32 = 1, signal: Int32? = nil, now: String = "2026-11-27T10:00:00Z") -> TaskResult {
        ClaudeTaskRun.result(spec: spec, stdout: lines.joined(separator: "\n") + "\n", stderr: stderr, exitCode: exit, signal: signal,
                             startedAt: at(now), endedAt: at(now))
    }

    static func diagnose(_ result: [String: Any]?, stdout: [String] = [], stderr: String = "", exit: Int32 = 1,
                         now: String = "2026-04-22T15:15:00Z") -> RunDiagnosis? {
        var reader = ClaudeStreamReader(folder: "/w")
        stdout.forEach { reader.feed($0) }
        if let result { reader.feed(RunErrorCorpus.json(result.merging(["type": "result"]) { $1 })) }
        return RunFailure.diagnose(reader.trace(stderr: stderr, exitCode: exit, signal: nil), now: at(now))
    }

    static func cls(_ result: [String: Any]?, stdout: [String] = [], stderr: String = "", exit: Int32 = 1) -> RunErrorClass? {
        diagnose(result, stdout: stdout, stderr: stderr, exit: exit)?.cls
    }

    static let suite = TestSuite("Run errors", [

        TestCase("E-F6: every one of the 78 real errors has its class and its reset, read from the stream") { t in
            t.expectEqual(RunErrorCorpus.rows.reduce(0) { $0 + $1.count }, 78)
            var right = 0
            for row in RunErrorCorpus.rows {
                let failure = run(RunErrorCorpus.stream(row), now: row.at).failure
                t.expectEqual(failure?.code, row.must, "\(row.count) × \(row.text.prefix(50)) \(row.fields.keys.sorted())")
                t.expectEqual(failure?.resetsAt, row.resets.map(at), row.text)
                if !row.wordsOnly { t.expectEqual(failure?.source, .structured, row.text) }
                if failure?.code == row.must { right += row.count }
            }
            t.expectEqual(right, 78, "of 78")
        },

        TestCase("E-F6: the structured fields alone decide 77 of the 78, and are never wrong on the last") { t in
            var decided = 0
            for row in RunErrorCorpus.rows {
                let failure = run(RunErrorCorpus.stream(row, words: false), now: row.at).failure
                if row.wordsOnly {
                    t.expectEqual(failure?.code, .unclassified, "a bare 429 says neither a throttle nor a limit")
                } else {
                    t.expectEqual(failure?.code, row.must, row.text)
                    t.expectEqual(failure?.resetsAt, row.resets.map(at), row.text)
                    decided += row.count
                }
                // The transcript's own record, camel case, says the same.
                var record = row.fields
                record["isApiErrorMessage"] = true
                let read = ClaudeErrorEvidence.read(record)?.structured
                t.expectEqual(read?.cls, row.wordsOnly ? nil : row.must, "as the transcript has it: \(row.text.prefix(40))")
            }
            t.expectEqual(decided, 77)
        },

        TestCase("E-F2, E-F7: the words alone name all 78, with the resets the words state") { t in
            var right = 0
            for row in RunErrorCorpus.rows {
                let failure = run(RunErrorCorpus.stream(row, fields: false), now: row.at).failure
                t.expectEqual(failure?.code, row.must, row.text)
                t.expectEqual(failure?.resetsAt, row.resets.map(at), row.text)
                if failure?.code == row.must { right += row.count }
                // On standard error alone, before any record, too.
                t.expectEqual(run([], stderr: row.text + "\n", now: row.at).failure?.code, row.must,
                              "on stderr: \(row.text)")
            }
            t.expectEqual(right, 78)
        },

        TestCase("E-F6: a typed kind of every sort has a class, a code of every sort has one or leaves it to the words") { t in
            for code in ClaudeErrorCode.allCases {
                let read = ClaudeErrorEvidence(code: code, status: code == .serverError ? 500 : nil).structured?.cls
                switch code {
                case .authenticationFailed: t.expectEqual(read, .loginRequired)
                case .oauthOrgNotAllowed, .accountOnHold, .verificationRequired, .cloudCredentialError: t.expectEqual(read, .accountAction, code.rawValue)
                case .billingError: t.expectEqual(read, .quotaAction)
                case .overloaded, .serverError: t.expectEqual(read, .busy, code.rawValue)
                case .modelNotFound: t.expectEqual(read, .modelNotFound)
                case .maxOutputTokens: t.expectEqual(read, .modelOutput)
                case .rateLimit, .invalidRequest, .unknown: t.expectNil(read, code.rawValue)
                }
            }
            // The kind is finer than the code and the status, and wins over both.
            for (kind, must) in [("connection_failed", RunErrorClass.connection), ("stream_idle_timeout", .connection), ("computer_slept", .connection),
                                 ("network_edge_blocked", .networkAction), ("tool_history_mismatch", .poisonedSession), ("provider_credentials", .accountAction),
                                 ("gateway_signin_required", .loginRequired), ("model_requires_usage_credits", .quotaAction),
                                 ("claude_code_version_too_old", .configuration), ("safety_monitor_blocked", .refusal), ("hook_denied", .denied),
                                 ("message_over_context_limit", .invalidRequest), ("empty_completion", .modelOutput)] {
                t.expectEqual(ClaudeErrorEvidence(code: .serverError, kind: kind, status: 503).structured?.cls, must, kind)
            }
            t.expectEqual(ClaudeErrorEvidence(code: .rateLimit, kind: "usage_limit_reached", status: 429).structured?.cls, .quotaAction, "a limit with no reset is a person's")
            t.expectEqual(ClaudeErrorEvidence(kind: "a_kind_of_next_year", status: 529).structured?.cls, .busy, "an unknown kind is read as absent")
            t.expectEqual(ClaudeErrorEvidence(code: .rateLimit, limit: ClaudeRateLimit(status: "allowed_warning", resetsAt: at("2026-11-27T12:00:00Z"))).structured?.cls, nil,
                          "a warning is no refusal")
            t.expectEqual(ClaudeErrorEvidence(status: 403).structured?.cls, nil, "a 403 may be an organization, a login or a filter")
            t.expectEqual(ClaudeRateLimit.read(["status": "rejected", "resetsAt": 12])?.resetsAt, nil, "a number of another size is no date")
        },

        TestCase("E-F6: a rejected window is the reason of a refusal by a limit and of nothing else; a sub-agent's error is not the run's") { t in
            let rejected = #"{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":1795032600,"rateLimitType":"five_hour"}}"#
            let overage = run([RunErrorCorpus.opening, rejected, RunErrorCorpus.json(["type": "result", "subtype": "success", "is_error": true, "result": "boom"])])
            t.expectEqual(overage.failure?.code, .unclassified, "the run went on past the window and broke on something else")
            let only = run([RunErrorCorpus.opening, rejected, RunErrorCorpus.json(["type": "result", "subtype": "success", "is_error": true, "api_error_status": 429, "result": "no"])])
            t.expectEqual(only.failure?.code, .quota, "a 429 and the window that refused")
            t.expectEqual(only.failure?.resetsAt, at("2026-11-18T20:10:00Z"))
            let error: [String: Any] = ["type": "assistant", "parent_tool_use_id": "tu1", "error": "authentication_failed",
                                        "message": ["id": "s1", "content": [["type": "text", "text": "Not logged in · Please run /login"]]] as [String: Any]]
            let side = run([RunErrorCorpus.opening, RunErrorCorpus.json(error),
                            RunErrorCorpus.json(["type": "result", "subtype": "error_during_execution", "is_error": true, "errors": ["boom"]])])
            t.expectEqual(side.failure?.code, .unclassified)
            // An error the run recovered from is not the one it ended on.
            var main = error
            main["parent_tool_use_id"] = NSNull()
            let recovered = run([RunErrorCorpus.opening, RunErrorCorpus.json(main),
                                 #"{"type":"assistant","message":{"id":"m2","content":[{"type":"text","text":"Going on."}]}}"#,
                                 RunErrorCorpus.json(["type": "result", "subtype": "error_during_execution", "is_error": true, "errors": ["boom"]])])
            t.expectEqual(recovered.failure?.code, .unclassified, "not the login it came back from")
        },

        TestCase("E-E27: a result that says success is a success whatever the exit, and its words are nobody's login") { t in
            // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › treats subtype=success results as successful even when the process exits nonzero
            // claude-local-execute.test.ts:1679 — treats subtype=success results as successful even when the process exits nonzero
            let done = RunErrorCorpus.json(["type": "result", "subtype": "success", "is_error": false, "session_id": "s-1",
                                            "result": "Implemented the requested change."])
            let r = run([RunErrorCorpus.opening, done], exit: 1)
            t.expectEqual(r.outcome, .pass)
            t.expectNil(r.failure)
            t.expectEqual(r.text, "Implemented the requested change.")
            let fixed = RunErrorCorpus.json(["type": "result", "subtype": "success", "is_error": false, "session_id": "s-1",
                                             "result": "Fixed the 401 Unauthorized page. Please run /login to see it; the 5-hour limit reached banner is gone."])
            t.expectEqual(run([RunErrorCorpus.opening, fixed], exit: 1).outcome, .pass, "a good run never signs the account out")
            t.expectEqual(run([RunErrorCorpus.opening, fixed], stderr: "hook: Not logged in · Please run /login", exit: 143, signal: 15).outcome, .pass,
                          "killed after its last word")
            // A signal with nothing said is a failure, whatever number is beside it.
            t.expectEqual(run([], exit: 0, signal: 9).failure?.code, .killed)
            t.expectEqual(run([], exit: 0, signal: 9).outcome, .fail)
            // The budget is the person's: a success past it is over budget, and says so.
            var tight = spec
            tight.tokenBudget = 1
            let over = ClaudeTaskRun.result(spec: tight, stdout: RunErrorCorpus.json(["type": "result", "subtype": "success", "is_error": false, "result": "Done.", "usage": ["input_tokens": 5]]) + "\n",
                                            stderr: "", exitCode: 0, startedAt: at("2026-11-27T10:00:00Z"), endedAt: at("2026-11-27T10:00:00Z"))
            t.expectEqual(over.failure?.code, .overBudget)
            // The success rule needs the result's word, not the exit's.
            t.expectEqual(run([RunErrorCorpus.opening], exit: 0).outcome, .cantTell)
            t.expectEqual(run([RunErrorCorpus.opening, RunErrorCorpus.json(["type": "result", "subtype": "success", "is_error": true, "result": "boom"])], exit: 0).outcome, .fail)
        },

        TestCase("E-E28: the order of the classes") { t in
            // theirs: packages/adapters/claude-local/src/server/execute.max-turns-classification.test.ts › claude_local failure classification precedence › keeps max_turns_exhausted when stdout mentions model_not_found
            // theirs: packages/adapters/claude-local/src/server/execute.max-turns-classification.test.ts › claude_local failure classification precedence › still reports model_not_found when the provider returns it
            // execute.max-turns-classification.test.ts:86 — keeps max_turns_exhausted when stdout mentions model_not_found
            let poisonedOutput = #"execute.ts:1199: : failed && isClaudeModelNotFoundError({ ... ? "model_not_found""#
            let spoken = RunErrorCorpus.json(["type": "assistant", "session_id": "s-1",
                                              "message": ["id": "m1", "content": [["type": "text", "text": poisonedOutput]]] as [String: Any]])
            t.expectEqual(cls(["subtype": "error_max_turns", "is_error": true], stdout: [RunErrorCorpus.opening, spoken]), .maxTurns)
            // execute.max-turns-classification.test.ts:96 — still reports model_not_found when the provider returns it
            t.expectEqual(cls(["subtype": "error", "is_error": true, "result": "API Error: 404 model not found"]), .modelNotFound)
            // A refusal is independent of failed, and last when the run failed for a reason of its own.
            t.expectEqual(cls(["subtype": "success", "is_error": false, "stop_reason": "refusal", "result": "No."], exit: 0), .refusal)
            t.expectEqual(cls(["subtype": "error_during_execution", "is_error": true, "stop_reason": "refusal", "result": "API Error: 503 service unavailable"]), .busy)
            t.expectEqual(cls(["subtype": "error_during_execution", "is_error": true, "stop_reason": "refusal"]), .refusal)
            t.expectEqual(cls(["subtype": "error_max_budget_usd", "is_error": true]), .maxBudget)
            t.expectEqual(cls(["subtype": "error_max_structured_output_retries", "is_error": true]), .modelOutput)
            t.expectEqual(cls(["subtype": "error_during_execution", "is_error": true, "startup_failure_reason": "cwd_unavailable", "errors": ["No such folder"]]), .configuration)
            t.expectEqual(cls(["subtype": "error_during_execution", "is_error": true, "errors": [["type": "overloaded_error"]]]), .busy,
                          "an error object without words is read as its JSON")
            // A tool's words are nobody's: the bench's noise, on a failed run.
            let noise = [RunErrorCorpus.opening, #"{"type":"user","message":{"content":[{"type":"tool_result","content":"401 Unauthorized 429 model not found"}]}}"#]
            t.expectEqual(cls(["subtype": "error_during_execution", "is_error": true, "errors": ["boom"]], stdout: noise, stderr: "mcp: 401 Unauthorized"), .unclassified)
        },

        TestCase("E-F1: login required (parse.test.ts, detectClaudeLoginRequired)") { t in
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › detectClaudeLoginRequired › classifies Claude's invalid API key login prompt as auth required
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › detectClaudeLoginRequired › does not classify a bare invalid API key as the Claude login flow
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › detectClaudeLoginRequired › classifies an invalid or expired OAuth bearer token as login required
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › detectClaudeLoginRequired › does not route an invalid token to the transient or quota classifiers
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › detectClaudeLoginRequired › classifies an expired or revoked token in the parsed result as login required
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › detectClaudeLoginRequired › does not classify a successful probe whose assistant text repeats a token phrase
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › detectClaudeLoginRequired › does not classify a success whose result text repeats a token phrase
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › detectClaudeLoginRequired › keeps a transient failure with an assistant token phrase on the transient lane
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › detectClaudeLoginRequired › does not treat a bare token phrase in raw stdout with no parsed result as login required
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeTransientUpstreamError › does not classify login/auth failures as transient
            // :17 — classifies Claude's invalid API key login prompt as auth required
            let prompt = diagnose(nil, stderr: "Invalid API key · Please run /login")
            t.expectEqual(prompt?.cls, .loginRequired, ":17")
            t.expectNil(prompt?.link, ":17")
            // :27 — does not classify a bare invalid API key as the Claude login flow
            t.expectEqual(cls(nil, stderr: "Invalid API key"), .unclassified, ":27")
            // :37 — classifies an invalid or expired OAuth bearer token as login required
            let token = "Failed to authenticate. API Error: 401 Invalid bearer token"
            let spoken = RunErrorCorpus.json(["type": "assistant", "error": "authentication_failed",
                                              "message": ["content": [["type": "text", "text": token]]] as [String: Any]])
            t.expectEqual(cls(["is_error": true, "subtype": "success", "api_error_status": 401, "error": "authentication_failed", "result": token],
                              stdout: [spoken]), .loginRequired, ":37")
            // :59 — does not route an invalid token to the transient or quota classifiers
            t.expectEqual(cls(["is_error": true, "result": token]), .loginRequired, ":59")
            // :74 — classifies an expired or revoked token in the parsed result as login required
            t.expectEqual(cls(["is_error": true, "subtype": "success", "result": "Failed to authenticate. Your OAuth access token is expired."]), .loginRequired, ":74")
            // :87 — does not classify a successful probe whose assistant text repeats a token phrase
            let phrase = #"{"type":"assistant","message":{"content":[{"type":"text","text":"The phrase authentication_failed means an invalid bearer token."}]}}"#
            t.expectNil(cls(["is_error": false, "subtype": "success", "result": "hello"], stdout: [phrase], exit: 0), ":87")
            // :106 — does not classify a success whose result text repeats a token phrase
            t.expectNil(cls(["is_error": false, "subtype": "success", "result": "Sure. An invalid bearer token means authentication_failed."], exit: 0), ":106")
            // :119 — keeps a transient failure with an assistant token phrase on the transient lane
            t.expectEqual(cls(["is_error": true, "subtype": "error_during_execution", "result": "API Error: 503 service unavailable"],
                              stdout: [#"{"type":"assistant","message":{"content":[{"type":"text","text":"authentication_failed: the bearer token is invalid"}]}}"#]), .busy, ":119")
            // :137 — does not treat a bare token phrase in raw stdout with no parsed result as login required
            t.expectEqual(cls(nil, stdout: ["authentication_failed while the assistant called a tool"]), .unclassified, ":137")
            // :256 — does not classify login/auth failures as transient
            t.expectEqual(cls(nil, stderr: "Please log in. Run `claude login` first."), .loginRequired, ":256")
        },

        TestCase("E-E29: a login carries where to sign in, on the provider's own site, punctuation left out, and nobody else's") { t in
            let said = "Not logged in · Please run /login"
            t.expectEqual(diagnose(nil, stderr: said + "\nOpen https://claude.ai/oauth/authorize?code=1&x=2).")?.link, "https://claude.ai/oauth/authorize?code=1&x=2")
            t.expectEqual(diagnose(nil, stderr: said + "\nsee https://status.example.com then https://console.anthropic.com/login!")?.link, "https://console.anthropic.com/login")
            t.expectNil(diagnose(nil, stderr: said + "\nOpen https://auth.claude.ai.example.com/login")?.link, "an address that only looks like it")
            t.expectNil(diagnose(nil, stderr: said + "\nOpen http://claude.ai/login")?.link, "not in clear")
            // Nobody else's site in front of the person, however it is dressed.
            for address in ["https://evilclaude.ai/login", "https://claude.ai.evil.example/login", "https://notanthropic.com/x", "https://claude.ai@evil.example/login",
                            "https://claude.ai:443@evil.example/", "https://user@claude.ai/login", "https://user:pass@claude.ai/login", "https://claude.ai:8443/login",
                            "https://evil.example/https://claude.ai/login", "https://evil.example/?next=https://claude.ai/", "https://evil.example#claude.ai",
                            "https://claude.ai\\@evil.example/login", "https://claude.ai%2eevil.example/", "https://xn--claud-fsa.ai/login", "https://cl\u{0430}ude.ai/login",
                            "https://claude.ai\u{2024}evil.example/", "https://claudeXai/login", "https://ai/claude.ai", "ftp://claude.ai/login", "javascript://claude.ai/%0aalert(1)",
                            "https:claude.ai/login", "https:///claude.ai"] {
                t.expectNil(diagnose(nil, stderr: said + "\nOpen \(address)")?.link, address)
                let kept = try? TaskContract.decoder.decode(TaskFailure.self, from: Data(RunErrorCorpus.json(["category": "loginRequired", "detail": "x", "link": address]).utf8))
                t.expectEqual(kept?.detail, "x", "read")
                t.expectNil(kept?.link, "kept on a row: \(address)")
            }
            // A row's link is checked whole: nothing hides after a good beginning.
            for address in ["https://claude.ai/\nhttps://evil.example", "https://claude.ai/ x", "https://claude.ai/\u{202E}x", "https://claude.ai/a\\b", " https://claude.ai/", "https://claude.ai/x\n"] {
                let kept = try? TaskContract.decoder.decode(TaskFailure.self, from: Data(RunErrorCorpus.json(["category": "loginRequired", "detail": "x", "link": address]).utf8))
                t.expectNil(kept?.link, "kept: \(address.debugDescription)")
            }
            for address in ["https://claude.ai", "https://claude.ai?x=1", "https://claude.ai/login", "https://CLAUDE.AI/login", "https://platform.claude.com/oauth/code?x=1#y", "https://console.anthropic.com/", "https://a.b.anthropic.com/z"] {
                t.expectEqual(diagnose(nil, stderr: said + "\nOpen \(address)")?.link, address, address)
            }
            // The first of the provider's, past the others.
            t.expectEqual(diagnose(nil, stderr: said + "\nhttps://evilclaude.ai/a https://claude.ai/b https://claude.com/c")?.link, "https://claude.ai/b")
            t.expectNil(diagnose(["is_error": true, "result": "API Error: 503, see https://claude.ai/status"])?.link, "only a login has one")
        },

        TestCase("E-F2: provider quota (parse.test.ts, isClaudeProviderQuotaError; claude-local-execute.test.ts:1612)") { t in
            // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › classifies Claude 'out of extra usage' failures as provider quota errors
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeTransientUpstreamError › classifies the 'out of extra usage' subscription window failure as provider quota
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeTransientUpstreamError › classifies Claude session-limit windows as provider quota and extracts the retry time
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeTransientUpstreamError › classifies the qualifier-less limit wording as provider quota and extracts the retry time
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeTransientUpstreamError › classifies the subscription 5-hour / weekly limit wording as provider quota
            // :170 — classifies the 'out of extra usage' subscription window failure as provider quota
            let extra = diagnose(["is_error": true, "result": "You're out of extra usage. Resets at 4pm (America/Chicago)."])
            t.expectEqual(extra?.cls, .quota, ":170")
            t.expectEqual(extra?.resetsAt, at("2026-04-22T21:00:00Z"), ":170")
            t.expectEqual(cls(nil, stderr: "You're out of extra usage · resets 4pm (America/Chicago)"), .quota, ":170")
            // :191 — classifies Claude session-limit windows as provider quota and extracts the retry time
            let session = diagnose(nil, stderr: "You've hit your session limit - resets at 4pm (America/Chicago).")
            t.expectEqual(session?.cls, .quota, ":191")
            t.expectEqual(session?.resetsAt, at("2026-04-22T21:00:00Z"), ":191")
            // :202 — classifies the qualifier-less limit wording as provider quota and extracts the retry time
            let bare = diagnose(nil, stderr: "You've hit your limit · resets 2:30am (UTC)", now: "2026-08-28T22:30:00Z")
            t.expectEqual(bare?.cls, .quota, ":202")
            t.expectEqual(bare?.resetsAt, at("2026-08-29T02:30:00Z"), ":202")
            // :243 — classifies the subscription 5-hour / weekly limit wording as provider quota. Theirs is
            // provider_quota; with no reset stated it is the part of it a person looks at (E-F8).
            t.expectEqual(cls(nil, stderr: "Claude usage limit reached — weekly limit reached. Try again in 2 days."), .quotaAction, ":243")
            t.expectEqual(cls(nil, stderr: "5-hour limit reached."), .quotaAction, ":243")
            t.expectEqual(RunErrorClass.quotaAction.family, .providerQuota, ":243")
            // claude-local-execute.test.ts:1612 — classifies Claude 'out of extra usage' failures as provider quota errors
            let whole = diagnose(["subtype": "error", "session_id": "cccccccc-cccc-4ccc-8ccc-cccccccccccc", "is_error": true,
                                  "result": "You're out of extra usage · resets 4pm (America/Chicago)",
                                  "errors": [["type": "rate_limit_error", "message": "You're out of extra usage"]]])
            t.expectEqual(whole?.cls, .quota, ":1612")
            t.expectEqual(whole?.resetsAt, at("2026-04-22T21:00:00Z"), ":1612")
            t.expectEqual(whole?.cls.family, .providerQuota, ":1612")
            // Each phrasing of the pattern, one by one.
            for words in ["You've hit your 5-hour limit", "You’ve hit your limit", "You've reached your weekly limit", "session limit exceeded",
                          "out of extra usage", "claude usage limit reached", "5 hour limit reached", "weekly limit reached", "usage cap reached",
                          "ServiceQuotaExceededException"] {
                t.expectEqual(cls(["is_error": true, "result": words + " · resets 4pm (UTC)"]), .quota, words)
            }
        },

        TestCase("E-F2: the provider's own reset wins over the words'; a limit the words date is a wait") { t in
            let event = #"{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":1795032600,"rateLimitType":"five_hour"}}"#
            let error: [String: Any] = ["type": "assistant", "error": "rate_limit", "api_error_status": 429,
                                        "message": ["content": [["type": "text", "text": "You've hit your session limit · resets 11pm (UTC)"]]] as [String: Any]]
            let said: [String: Any] = ["is_error": true, "subtype": "success", "result": "You've hit your session limit · resets 11pm (UTC)"]
            t.expectEqual(diagnose(said, stdout: [event, RunErrorCorpus.json(error)], now: "2026-11-18T15:00:00Z")?.resetsAt, at("2026-11-18T20:10:00Z"))
            var typed = error
            typed["api_error"] = "usage_limit_reached"
            t.expectEqual(diagnose(said, stdout: [RunErrorCorpus.json(typed)], now: "2026-11-18T15:00:00Z")?.resetsAt, at("2026-11-18T23:00:00Z"), "no limit in the fields: the words date it")
            t.expectEqual(diagnose(said, stdout: [RunErrorCorpus.json(typed)])?.source, .structured)
        },

        TestCase("E-F3, E-F4: transient and model (parse.test.ts, isClaudeTransientUpstreamError and isClaudeModelNotFoundError)") { t in
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeTransientUpstreamError › classifies Anthropic API rate_limit_error and overloaded_error as transient
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeTransientUpstreamError › does not classify max-turns or unknown-session as transient
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeTransientUpstreamError › does not classify deterministic validation errors as transient
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeModelNotFoundError › detects model resolution failures from structured and fallback output
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeModelNotFoundError › does not classify unrelated provider failures as model resolution errors
            // :215 — classifies Anthropic API rate_limit_error and overloaded_error as transient
            t.expectEqual(cls(["is_error": true, "errors": [["type": "rate_limit_error", "message": "Rate limit reached for requests."]]]), .busy)
            t.expectEqual(cls(["is_error": true, "errors": [["type": "overloaded_error", "message": "Overloaded"]]]), .busy)
            t.expectEqual(cls(nil, stderr: "HTTP 429: Too Many Requests"), .busy)
            t.expectEqual(cls(nil, stderr: "Bedrock ThrottlingException: slow down"), .busy)
            // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › classifies rate-limit / overloaded failures without reset metadata as transient
            let overloaded = diagnose(["subtype": "error", "is_error": true, "result": "Overloaded", "errors": [["type": "overloaded_error", "message": "Overloaded"]]])
            t.expectEqual(overloaded?.cls, .busy)
            t.expectNil(overloaded?.resetsAt)
            t.expectEqual(overloaded?.cls.family, .transientUpstream)
            // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › does not reclassify deterministic Claude failures (auth, max turns) as transient
            t.expectEqual(cls(["subtype": "error_max_turns", "is_error": true, "result": "Maximum turns reached. 429 Too Many Requests"]), .maxTurns)
            t.expectEqual(cls(["subtype": "error", "is_error": true, "result": "Please run `claude login` (503)"]), .loginRequired)
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeTransientUpstreamError › does not classify poisoned previous_message_id errors as transient
            for status in [400, 429, 529] {
                t.expectEqual(cls(["is_error": true, "api_error_status": status, "result": "API Error: \(status) diagnostics.previous_message_id: must be the `id` from a prior /v1/messages response (starts with `msg_`) rate_limit_error"]), .poisonedSession, "\(status)")
            }
            // does not classify max-turns or unknown-session as transient
            t.expectEqual(cls(["subtype": "error_max_turns", "result": "Maximum turns reached."]), .maxTurns)
            t.expectEqual(cls(["result": "No conversation found with session id abc-123", "errors": [["message": "No conversation found with session id abc-123"]]]), .unknownSession)
            // does not classify deterministic validation errors as transient
            t.expectEqual(cls(nil, stderr: "Invalid request_error: Unknown parameter 'foo'."), .unclassified)
            // detects model resolution failures from structured and fallback output
            t.expectEqual(cls(["result": "API Error: 404 model not found: claude-haiku-4-6"]), .modelNotFound)
            t.expectEqual(cls(nil, stderr: "Unknown model claude-haiku-4-6"), .modelNotFound)
            // does not classify unrelated provider failures as model resolution errors
            t.expectEqual(cls(nil, stderr: "API Error: 503 service unavailable"), .busy)
        },

        TestCase("E-F5: max turns from structured fields (claude-local-adapter.test.ts)") { t in
            // theirs: server/src/__tests__/claude-local-adapter.test.ts › claude_local max-turn detection › detects max-turn exhaustion by subtype
            // theirs: server/src/__tests__/claude-local-adapter.test.ts › claude_local max-turn detection › detects max-turn exhaustion by stop_reason
            // theirs: server/src/__tests__/claude-local-adapter.test.ts › claude_local max-turn detection › returns false for non-max-turn results
            t.expectEqual(cls(["subtype": "error_max_turns", "result": "Reached max turns"]), .maxTurns, ":7 — detects max-turn exhaustion by subtype")
            t.expectEqual(cls(["stop_reason": "max_turns"], exit: 0), .maxTurns, ":16 — detects max-turn exhaustion by stop_reason")
            t.expectEqual(cls(["stop_reason": "end_turn", "stopReason": "max_turns_exhausted"], exit: 0), .maxTurns,
                          ":24 — checks every structured stop field for max-turn exhaustion")
            t.expectNil(cls(["subtype": "success", "stop_reason": "end_turn"], exit: 0), ":33 — returns false for non-max-turn results")
            t.expectEqual(cls(["subtype": "error", "result": "Tool output said: Maximum turns reached."]), .unclassified,
                          ":42 — does not detect max-turn exhaustion from unstructured result text")
        },

        TestCase("E-F5: a poisoned previous_message_id, an unknown session, an image (parse.test.ts:302-464)") { t in
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudePoisonedPreviousMessageIdError › detects the previous_message_id 400 error in the result field
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudePoisonedPreviousMessageIdError › detects the error in the errors array
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudePoisonedPreviousMessageIdError › returns false for unrelated errors
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudePoisonedPreviousMessageIdError › returns false for empty parsed result
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeUnknownSessionError › detects the legacy 'no conversation found' message
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeUnknownSessionError › detects 'session ... not found' style errors
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeUnknownSessionError › detects '--resume requires a valid session' validation error from non-UUID input
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeUnknownSessionError › returns false for unrelated error text
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeImageProcessingError › detects the 'Could not process image' 400 error in the result field
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeImageProcessingError › detects the error in the errors array
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeImageProcessingError › is case-insensitive
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeImageProcessingError › returns false for unrelated errors
            let poison = "400 diagnostics.previous_message_id: must be the `id` from a prior /v1/messages response (starts with `msg_`)"
            t.expectEqual(cls(["subtype": "success", "is_error": true, "result": "API Error: " + poison]), .poisonedSession, ":302")
            t.expectEqual(cls(["is_error": true, "result": "", "errors": [["message": poison]]]), .poisonedSession, ":312")
            t.expectEqual(cls(["is_error": true, "result": "No conversation found with session id abc-123"]), .unknownSession, ":322 — returns false for unrelated errors")
            t.expectNil(cls([:], exit: 0), ":331, :464 — returns false for empty parsed result")
            t.expectEqual(cls(["result": "Error: No conversation found with session id 1234"]), .unknownSession, ":386")
            t.expectEqual(cls(["errors": [["message": "Session abc123 not found"]]]), .unknownSession, ":394")
            t.expectEqual(cls(["errors": [["message": #"Error: --resume requires a valid session ID or session title when used with --print. Usage: claude -p --resume <session-id|title>. Provided value "ses_268c2d0a5ffemYbEaeG7c86Uvo" is not a UUID and does not match any session title."#]]]),
                          .unknownSession, ":402")
            t.expectEqual(cls(["result": "Some other failure", "errors": [["message": "Network timeout"]]]), .unclassified, ":415")
            t.expectEqual(cls(["subtype": "success", "is_error": true, "result": "API Error: 400 Could not process image: image source URL has expired"]), .imageProcessing, ":426")
            t.expectEqual(cls(["is_error": true, "result": "", "errors": [["message": "400 Could not process image"]]]), .imageProcessing, ":436")
            t.expectEqual(cls(["is_error": true, "result": "could not process image attached to message"]), .imageProcessing, ":446")
            t.expectEqual(cls(["is_error": true, "result": "No conversation found with session id abc-123"]), .unknownSession, ":455")
            // The typed fields say invalid_request of all three: the words name it.
            let typed = RunErrorCorpus.json(["type": "assistant", "error": "invalid_request", "api_error_status": 400, "message": ["content": []] as [String: Any]])
            t.expectEqual(cls(["is_error": true, "result": "API Error: " + poison], stdout: [typed]), .poisonedSession)
            t.expectEqual(cls(["is_error": true, "result": "API Error: 400 tools.0: bad"], stdout: [typed]), .invalidRequest)
            t.expectEqual(cls(nil, stderr: "No conversation found with session ID: 1"), .unknownSession, "before any record")
            t.expectEqual(cls(nil, stderr: "tool: session 7 not found"), .unclassified, "a tool's words on stderr are not")
            t.expectEqual(cls(["is_error": false, "subtype": "success", "result": "The session 7 was not found, so I made one."], exit: 1), nil)
        },

        TestCase("E-E30: a refusal is a failure with its family even at exit 0 (parse.test.ts:337-379)") { t in
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeRefusalResult › detects stop_reason: refusal even on a clean (is_error=false) result
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeRefusalResult › detects the camelCase stopReason variant
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeRefusalResult › detects subtype: model_refusal
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeRefusalResult › is case-insensitive and tolerant of surrounding whitespace
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeRefusalResult › returns false for ordinary successful turns
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeRefusalResult › returns false for max-turns and other stop reasons
            // theirs: packages/adapters/claude-local/src/server/parse.test.ts › isClaudeRefusalResult › returns false for null/empty parsed result
            t.expectEqual(cls(["subtype": "success", "is_error": false, "stop_reason": "refusal", "result": ""], exit: 0), .refusal, ":337")
            t.expectEqual(cls(["stopReason": "refusal"], exit: 0), .refusal, ":349")
            t.expectEqual(cls(["subtype": "model_refusal", "is_error": false], exit: 0), .refusal, ":353")
            t.expectEqual(cls(["stop_reason": "  Refusal "], exit: 0), .refusal, ":359")
            t.expectNil(cls(["subtype": "success", "is_error": false, "stop_reason": "end_turn", "result": "Here is your answer."], exit: 0), ":363")
            t.expectEqual(cls(["stop_reason": "max_turns"], exit: 0), .maxTurns, ":374")
            t.expectEqual(cls(["subtype": "error_max_turns"], exit: 0), .maxTurns, ":374")
            t.expectNil(cls(nil, exit: 0), ":379")
            let r = run([RunErrorCorpus.opening, RunErrorCorpus.json(["type": "result", "subtype": "success", "is_error": false, "stop_reason": "refusal", "result": "I can't."])], exit: 0)
            t.expectEqual(r.outcome, .fail)
            t.expectEqual(r.failure?.family, .modelRefusal)
        },

        TestCase("E-F9: a closed cause (run-failure-cause.test.ts)") { t in
            // theirs: server/src/services/heartbeat/run-failure-cause.test.ts › run failure cause › reads the first safe code from the error and at most three nested causes
            // theirs: server/src/services/heartbeat/run-failure-cause.test.ts › run failure cause › prefers the provider's HTTP status, then its category
            // theirs: server/src/services/heartbeat/run-failure-cause.test.ts › run failure cause › never returns message text and falls back for non-errors
            // theirs: server/src/services/heartbeat/run-failure-cause.test.ts › run failure cause › names adapter results by family, signal, cancellation, exit code, or reported error
            func wrap(_ code: POSIXErrorCode, _ depth: Int) -> NSError {
                depth == 0 ? NSError(domain: NSPOSIXErrorDomain, code: Int(code.rawValue))
                    : NSError(domain: "wrapper", code: depth, userInfo: [NSUnderlyingErrorKey: wrap(code, depth - 1)])
            }
            // :6 — reads the first safe code from the error and at most three nested causes
            t.expectEqual(RunFailureCause.of(wrap(.ECONNRESET, 3)), "ECONNRESET", ":6")
            t.expect(RunFailureCause.of(wrap(.ECONNRESET, 4)) != "ECONNRESET", ":6 — a fourth is outside the bound")
            // :14 — prefers the provider's HTTP status, then its category
            t.expectEqual(RunFailureCause.of(wrap(.EIO, 0), status: 429, kind: "rate_limit"), "provider_http_429", ":14")
            t.expectEqual(RunFailureCause.of(wrap(.EIO, 0), kind: "authentication"), "provider_authentication", ":14")
            struct Odd: Error {}
            t.expectEqual(RunFailureCause.of(Odd(), kind: "unknown"), "Odd", ":14")
            // :20 — never returns message text and falls back for non-errors
            let text = NSError(domain: "x", code: 1, userInfo: [NSLocalizedDescriptionKey: #"relation "users" does not exist"#])
            t.expect(!RunFailureCause.of(text).contains("users"), ":20")
            t.expectEqual(RunFailureCause.of(kind: "bad name with spaces"), "unknown_error", ":20")
            t.expectNil(RunFailureCause.normalize("ECONNRESET\n"), ":20")
            t.expectNil(RunFailureCause.normalize(String(repeating: "a", count: 81)), ":20")
            // :29 — names adapter results by family, signal, cancellation, exit code, or reported error
            t.expectEqual(RunFailureCause.of(family: .transientUpstream, exitCode: 1), "transient_upstream", ":29")
            t.expectEqual(RunFailureCause.of(signal: 9, exitCode: 137), "signal_SIGKILL", ":29")
            t.expectEqual(RunFailureCause.of(stopFailed: true), "process_cancellation_failed", ":29")
            t.expectEqual(RunFailureCause.of(exitCode: 2), "exit_code_2", ":29")
            t.expectEqual(RunFailureCause.of(said: true), "adapter_reported_error", ":29")
            t.expectEqual(RunFailureCause.of(), "unknown_error", ":29")
            // On a run.
            t.expectEqual(run([RunErrorCorpus.opening], exit: 137).failure?.cause, "exit_code_137", "a shell's 137 is an exit")
            t.expectEqual(run([RunErrorCorpus.opening], exit: 137, signal: 9).failure?.cause, "signal_SIGKILL")
            t.expectEqual(run([RunErrorCorpus.opening], exit: 137, signal: 9).failure?.code, .killed)
            t.expectEqual(run(RunErrorCorpus.stream(RunErrorCorpus.rows[3])).failure?.cause, "provider_http_429")
            t.expectEqual(run(RunErrorCorpus.stream(RunErrorCorpus.rows[0])).failure?.cause, "provider_connection_failed")
        },

        TestCase("E-F11: the family is kept apart from the class, on disk too; a value of next year reads as unclassified") { t in
            for cls in RunErrorClass.allCases {
                let failure = TaskFailure(code: cls, detail: "x")
                let json = (try? TaskContract.encoder.encode(failure)) ?? Data()
                let object = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any]
                t.expectEqual(object?["family"] as? String, cls.family.rawValue, cls.rawValue)
                t.expectEqual(try? TaskContract.decoder.decode(TaskFailure.self, from: json), failure, cls.rawValue)
            }
            t.expectEqual(RunErrorClass.refusal.family.rawValue, "model_refusal")
            t.expectEqual(RunErrorClass.connection.family.rawValue, "transient_upstream")
            t.expectEqual(RunErrorClass.modelQuota.family.rawValue, "provider_quota")
            let later = #"{"category":"other","detail":"x","code":"solar_flare","source":"oracle","link":"https://example.com/login"}"#
            let read = try? TaskContract.decoder.decode(TaskFailure.self, from: Data(later.utf8))
            t.expectEqual(read?.code, .unclassified)
            t.expectNil(read?.source)
            t.expectNil(read?.link, "a link of another site is not kept")
            let old = try? TaskContract.decoder.decode(TaskFailure.self, from: Data(#"{"category":"transient","detail":"x","resetsAt":null}"#.utf8))
            t.expectEqual(old?.family, .transientUpstream, "a row of 2.6 has its family by its category")
        },

        TestCase("E-E26: the session a run must not be gone on from is dropped, and a poisoned id is never the run's session") { t in
            // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › drops sessionId and forces clearSession when a fresh run reports a poisoned previous_message_id
            // claude-local-execute.test.ts:1898 — drops sessionId and forces clearSession when a fresh run reports a poisoned previous_message_id
            let poison = RunErrorCorpus.json(["type": "result", "subtype": "success", "is_error": true, "session_id": "fffff111-0000-4000-8000-000000000003",
                                              "result": "API Error: 400 diagnostics.previous_message_id: must be the `id` from a prior /v1/messages response (starts with `msg_`)"])
            let poisoned = run([RunErrorCorpus.opening, poison])
            t.expectNil(poisoned.session, ":1898")
            t.expectEqual(poisoned.failure?.code, .poisonedSession, ":1898")
            t.expectEqual(poisoned.failure?.code?.dropsSession, true, ":1898")
            t.expect(poisoned.failure?.detail.contains("previous_message_id") == true, ":1898")
            t.expectEqual(poisoned.run?.droppedSession, "fffff111-0000-4000-8000-000000000003")
            let turns = run([RunErrorCorpus.opening, RunErrorCorpus.json(["type": "result", "subtype": "error_max_turns", "is_error": true, "session_id": "s-1"])])
            t.expectEqual(turns.session, "s-1", "what it did stays readable")
            t.expectEqual(turns.run?.droppedSession, "s-1")
            t.expectNil(run(RunErrorCorpus.stream(RunErrorCorpus.rows[0])).run?.droppedSession, "a lost connection goes on from its session")
        },

        TestCase("E-E28, E-F5: what is not the provider's is not read: a tool's words in the errors, the model's repeated, standard error after work") { t in
            let words = ["HTTP 401 Unauthorized", "OAuth token has expired", "429 Too Many Requests", "model invalid", "connection reset", "Session s-9 not found",
                         "You've hit your session limit · resets 9pm (UTC)", "Not logged in · Please run /login", "credit balance is too low", "404 model not found"]
            let turn = RunErrorCorpus.json(["type": "assistant", "session_id": "s", "message": ["id": "m", "model": "claude-x", "content": [["type": "text", "text": "Looking."]]] as [String: Any]])
            for said in words {
                let logged = ["[ede_diagnostic] result_type=user last_content_type=n/a stop_reason=null", "Error: MCP server notes: \(said)"]
                let tool: [String: Any] = ["is_error": true, "subtype": "error_during_execution", "errors": logged]
                t.expectEqual(cls(tool, stdout: [turn]), .unclassified, "a tool's, after work: \(said)")
                t.expectEqual(cls(tool), .unclassified, "a server's, before any: \(said)")
                let repeated = RunErrorCorpus.json(["type": "assistant", "message": ["id": "m", "model": "claude-x", "content": [["type": "text", "text": said]]] as [String: Any]])
                t.expectEqual(cls(["is_error": true, "subtype": "error_during_execution", "result": said], stdout: [repeated]), .unclassified, "the model's own: \(said)")
                t.expectEqual(cls(["is_error": true, "subtype": "success", "result": said], stdout: [repeated]), .unclassified, "the model's own, either way: \(said)")
                t.expectEqual(cls(nil, stdout: [turn], stderr: said), .unclassified, "on standard error after work: \(said)")
                t.expectEqual(RunFailure.diagnose(RunTrace(result: nil, stderr: said, exitCode: -1, signal: 9, worked: true), now: at("2026-04-22T15:15:00Z"))?.cls, .killed, said)
                t.expectEqual(RunFailure.diagnose(RunTrace(result: nil, stderr: said, exitCode: -1, signal: 9), now: at("2026-04-22T15:15:00Z"))?.cls, .killed, "killed before any: \(said)")
            }
            let lost = "No conversation found with session ID: x"
            t.expectEqual(cls(["is_error": true, "subtype": "error_during_execution", "errors": [lost]], stdout: [turn]), .unclassified, "a session that answered exists")
            t.expectEqual(cls(nil, stdout: [turn], stderr: lost), .unclassified, "on standard error too")
            // Claude Code's own sentences, in the same place, are read.
            for (said, expected) in [("API Error: 401 authentication_error", RunErrorClass.loginRequired), ("Not logged in · Please run /login", .loginRequired),
                                     ("You've hit your session limit · resets 9pm (UTC)", .quota), ("No conversation found with session ID: x", .unknownSession),
                                     ("Credit balance is too low", .quotaAction), ("API Error: 529 overloaded_error", .busy)] {
                t.expectEqual(cls(["is_error": true, "subtype": "error_during_execution", "errors": ["[ede_diagnostic] x", said]]), expected, said)
            }
            t.expectEqual(cls(["is_error": true, "subtype": "error_during_execution", "errors": [["code": "unknown session"]]]), .unknownSession, "an entry's code")
            let coded = run([RunErrorCorpus.json(["type": "result", "is_error": true, "subtype": "error_during_execution", "errors": [["code": "solar_flare"]]])]).failure?.detail ?? ""
            t.expect(coded.contains("solar_flare") && !coded.contains("{"), coded)
            // Words of its own, unflagged, are Claude Code's when no model said them.
            let own = RunErrorCorpus.json(["type": "assistant", "message": ["id": "m", "model": "<synthetic>", "content": [["type": "text", "text": "Not logged in · Please run /login"]]] as [String: Any]])
            t.expectEqual(cls(["is_error": true, "subtype": "success", "result": "Not logged in · Please run /login"], stdout: [own]), .loginRequired)
            // What the person reads is not Claude Code's diagnostic.
            let read = run([turn, RunErrorCorpus.json(["type": "result", "is_error": true, "subtype": "error_during_execution",
                                                       "errors": ["[ede_diagnostic] result_type=user", "Error: MCP server notes: HTTP 401"]])]).failure
            t.expect(read?.detail.contains("ede_diagnostic") == false && read?.detail.contains("MCP server notes") == true, read?.detail ?? "")
            t.expectEqual(cls(["is_error": true, "subtype": "error_max_turns", "errors": ["No conversation found with session ID: x"]]), .maxTurns, "its own field first")
            t.expectEqual(cls(["is_error": true, "subtype": "success", "result": "unknown model; you've hit your session limit · resets 9pm (UTC)"]), .quota, "a limit before a model")
            t.expectEqual(cls(["is_error": true, "subtype": "error_during_execution", "errors": []], stderr: "Not logged in · Please run /login"), .loginRequired, "a result that says nothing: standard error speaks")
        },

        TestCase("E-F6, E-E22: a window that only warns takes back no refusal; an empty result is the assistant's words; what is empty replaces nothing") { t in
            func window(_ status: String, _ type: String, _ at: Int) -> String {
                RunErrorCorpus.json(["type": "rate_limit_event", "rate_limit_info": ["status": status, "rateLimitType": type, "resetsAt": at] as [String: Any]])
            }
            let reset = Int(at("2026-11-27T14:00:00Z").timeIntervalSince1970)
            let refused = [window("rejected", "five_hour", reset), window("allowed_warning", "seven_day", reset + 86_400),
                           RunErrorCorpus.json(["type": "assistant", "error": "rate_limit", "api_error": "usage_limit_reached", "api_error_status": 429,
                                                "message": ["id": "e", "content": [["type": "text", "text": "You've hit your 5-hour limit"]]] as [String: Any]]),
                           RunErrorCorpus.json(["type": "result", "subtype": "success", "is_error": true, "result": "You've hit your 5-hour limit"])]
            t.expectEqual(run(refused).failure?.code, .quota)
            t.expectEqual(run(refused).failure?.resetsAt, at("2026-11-27T14:00:00Z"))
            t.expectEqual(run([window("allowed", "five_hour", reset)] + refused).failure?.resetsAt, at("2026-11-27T14:00:00Z"))
            var taken = ClaudeStreamReader(folder: "/w")
            [window("rejected", "five_hour", reset), window("allowed", "five_hour", reset)].forEach { taken.feed($0) }
            t.expectEqual(taken.limit?.rejected, false, "the same window, later, is the word on it")
            let said = run([RunErrorCorpus.json(["type": "assistant", "message": ["id": "m1", "content": [["type": "text", "text": "Here is the summary."]]] as [String: Any]]),
                            RunErrorCorpus.json(["type": "result", "subtype": "success", "is_error": false, "result": ""])], exit: 0)
            t.expectEqual(said.outcome, .pass)
            t.expectEqual(said.text, "Here is the summary.")
            var reader = ClaudeStreamReader(folder: "/w")
            for (id, model) in [("s-1", "claude-a"), ("", "")] { reader.feed(RunErrorCorpus.json(["type": "system", "subtype": "init", "session_id": id, "model": model])) }
            for id in ["m1", ""] { reader.feed(RunErrorCorpus.json(["type": "assistant", "session_id": "", "message": ["id": id, "content": []] as [String: Any]])) }
            t.expectEqual([reader.session, reader.model, reader.lastMessageId], ["s-1", "claude-a", "m1"])
        },

        TestCase("E-F1, E-F2, E-E29: more of what Claude Code says: a sign-in, a limit of each kind, and the second address when the first is nobody's") { t in
            func own(_ words: String) -> RunErrorClass? { cls(["is_error": true, "subtype": "success", "result": words]) }
            for words in ["OAuth refresh failed (400 invalid_grant)", "Invalid API key · Fix external API key", "Your session has expired. Run /login.", "Missing API key · Run /login",
                          "Something first.\nNot logged in · Please run /login", "OAuth token has expired"] { t.expectEqual(own(words), words.contains("Fix external") ? .accountAction : .loginRequired, words) }
            t.expectEqual(own("Your session has expired."), .loginRequired, "with no command beside it")
            t.expectEqual(cls(nil, stderr: "Failed to authenticate. API Error: 401"), .loginRequired)
            for words in ["You have hit your session limit", "You have reached your weekly limit", "You've hit your org's monthly usage limit", "You've hit your usage (5-hour) limit", "You’ve reached your usage limit"] {
                t.expectEqual(own(words + " · resets 9pm (UTC)"), .quota, words)
                t.expectEqual(own(words), .quotaAction, words)
            }
            t.expectEqual(own("You've hit your Sonnet weekly limit · resets 9pm (UTC)"), .quota, "dated, it comes back")
            for words in ["You've reached your Fable limit", "You've reached your Fable (1M) limit", "You've hit your Opus 4.5 limit", "You've hit your Sonnet weekly limit"] { t.expectEqual(own(words), .modelQuota, words) }
            for words in ["You've hit your monthly spend limit", "402 Payment Required"] { t.expectEqual(own(words), .quotaAction, words) }
            let dated = diagnose(["is_error": true, "subtype": "success", "api_error": "usage_limit_reached", "api_error_status": 429, "result": "Credit balance is too low · resets 9pm (UTC)"])
            t.expectEqual(dated?.cls, .quotaAction, "credits come back by no clock")
            t.expectEqual(diagnose(nil, stderr: "Not logged in · Please run /login: https://claude.example.com/x or https://claude.ai/login")?.link, "https://claude.ai/login")
        },

        TestCase("E-E27: a success said before the runner's stop stands, whatever stopped it; with no such word each stop says itself") { t in
            func judged(_ interruption: ClaudeTaskRun.Interruption, _ result: String?) -> TaskResult {
                ClaudeTaskRun.result(spec: spec, stdout: ([RunErrorCorpus.opening] + (result.map { [$0] } ?? [])).joined(separator: "\n") + "\n", stderr: "", exitCode: -1, signal: 15,
                                     startedAt: at("2026-11-27T10:00:00Z"), endedAt: at("2026-11-27T10:00:00Z"), interruption: interruption)
            }
            let success = RunErrorCorpus.json(["type": "result", "subtype": "success", "is_error": false, "result": "Done."])
            let empty = RunErrorCorpus.json(["type": "result", "subtype": "success", "is_error": false, "result": ""])
            for (stop, code) in [(ClaudeTaskRun.Interruption.timedOut(seconds: 9), RunErrorClass.timeout), (.inactive(seconds: 9), .inactivity), (.asked(signal: 15), .killed)] {
                t.expectEqual(judged(stop, success).outcome, .pass, "\(code): said before it")
                t.expectNil(judged(stop, success).failure, "\(code)")
                t.expectEqual(judged(stop, nil).failure?.code, code)
                t.expectEqual(judged(stop, nil).outcome, .cantTell, "\(code): its work unknown")
                t.expectEqual(judged(stop, empty).failure?.code, code, "\(code): a success with no word is none")
            }
            t.expectEqual(judged(.overBudget, success).failure?.code, .overBudget, "the budget is the person's, and no exit")
        },

        TestCase("E-F13: a tool the provider does not take is a setup, and nothing like it is") { t in
            func own(_ words: String) -> RunErrorClass? { cls(["is_error": true, "subtype": "success", "result": words]) }
            // theirs: packages/adapter-utils/src/acpx-engine/terminal-session-failure.test.ts › terminal session failure diagnostics › rejects unchanged tool definitions: %s
            for words in ["API Error: 400 tools.17.custom.name: String should have at most 128 characters", "tools[0].input_schema: invalid schema",
                          "Invalid schema for function 'read-file': unsupported type", "unsupported tool definition"] {
                t.expectEqual(own(words), .configuration, words)
                t.expectEqual(diagnose(["is_error": true, "subtype": "success", "result": words, "api_error_status": 400])?.kind, "provider_tool_definition_invalid", words)
            }
            // theirs: packages/adapter-utils/src/acpx-engine/terminal-session-failure.test.ts › terminal session failure diagnostics › keeps unrelated errors on their existing recovery path: %s
            for words in ["HTTP 503 service unavailable", "tool call arguments are invalid: name must be a string", "prompt is too long",
                          "tools.0.arguments.name: String should have at most 128 characters"] { t.expect(own(words) != .configuration, words) }
            t.expectEqual(cls(nil, stderr: "tools[0].input_schema: invalid schema"), .unclassified, "on standard error it is a server's, or anybody's")
        },

        TestCase("E-E28, E-F5: a tool's sentence that begins like Claude Code's is a tool's, before work and after; the model's words are the model's, in part and cut") { t in
            let turn = RunErrorCorpus.json(["type": "assistant", "session_id": "s", "message": ["id": "m", "model": "claude-x", "content": [["type": "text", "text": "Working."]]] as [String: Any]])
            for said in ["API Error: 401 from the tracker", "Not logged in to GitHub: run gh auth login", "Error: API Error from Jira 429 Too Many Requests", "Your session has expired (Notion MCP)",
                         "Invalid API key for Linear, please log in", "OAuth token expired for mcp server slack", "You've hit your limit of 60 requests (GitHub MCP)", "Connection error: ECONNREFUSED 127.0.0.1:5432 postgres",
                         "Credit balance is too low (OpenAI)", "Unable to connect to API at localhost:3000", "OAuth token has expired for mcp server slack", "Please run /login on the tracker", "API Error: 429 (GitHub)",
                         "You've reached your Jira limit (5 requests)", "Invalid API key · Linear"] {
                let logged: [String: Any] = ["is_error": true, "subtype": "error_during_execution", "errors": ["[ede_diagnostic] x", said]]
                t.expectEqual(cls(logged, stdout: [turn]), .unclassified, "after work: \(said)")
                t.expectEqual(cls(logged), .unclassified, "before any: \(said)")
            }
            // After work not even its own: what it ended on is on the last record.
            t.expectEqual(cls(["is_error": true, "subtype": "error_during_execution", "errors": ["Not logged in · Please run /login"]], stdout: [turn]), .unclassified)
            let ended = RunErrorCorpus.json(["type": "assistant", "error": "authentication_failed", "api_error_status": 401, "message": ["id": "e", "content": [["type": "text", "text": "Not logged in · Please run /login"]]] as [String: Any]])
            t.expectEqual(cls(["is_error": true, "subtype": "error_during_execution", "errors": ["x"]], stdout: [turn, ended]), .loginRequired)
            for said in ["API Error: 529 overloaded_error", "API Error: 401 {\"type\":\"error\",\"error\":{\"type\":\"authentication_error\"}}", "Not logged in · Please run /login", "Invalid API key · Please run /login", "Invalid API key · Fix external API key",
                         "You've hit your session limit · resets 9pm (UTC)", "You've reached your Fable 5 limit", "Credit balance is too low", "OAuth token has expired", "API Error: Connection error.",
                         "No conversation found with session ID: 11111111-1111-4111-8111-111111111111", "Your session has expired. Run /login."] {
                t.expect(cls(["is_error": true, "subtype": "error_during_execution", "errors": [said]]) != .unclassified, "its own, whole, before any: \(said)")
            }
            let p = "Please run /login. API Error: 401 Unauthorized"
            func model(_ blocks: [String]) -> String { RunErrorCorpus.json(["type": "assistant", "message": ["id": "m1", "model": "claude-x", "content": blocks.map { ["type": "text", "text": $0] }] as [String: Any]]) }
            for (why, lines, result) in [("two blocks joined", [model(["I see.", p])], "I see.\n\(p)"), ("the last block", [model(["I see.", p])], p), ("other spaces", [model(["  \(p) \n"])], p),
                                         ("an earlier message", [model([p]), model(["And then."])], p), ("cut", [model(["\(p) and more words here"])], p), ("cut and said so", [model(["\(p) and more"])], "\(p) and…")] {
                t.expectEqual(cls(["is_error": true, "subtype": "success", "result": result], stdout: lines), .unclassified, why)
            }
        },
    ])
}
