import Foundation
import LampBoardCore
import TestKit

/// Every row of the tables a run is judged by, one by one: a word taken out of a
/// pattern, a kind moved, a family changed is seen here (D215).
enum RunErrorTablesSuite {

    static func cls(_ words: String) -> RunErrorClass? { RunErrorSuite.cls(["is_error": true, "subtype": "success", "result": words]) }
    static func bare(_ words: String) -> RunErrorClass? { RunErrorSuite.cls(nil, stderr: words) }

    static let suite = TestSuite("Run error tables", [

        TestCase("Every class has its family, its category, and whether it drops the session or a fresh one heals it") { t in
            let rows: [(RunErrorClass, RunErrorFamily, TaskFailure.Category, Bool, Bool)] = [
                (.loginRequired, .authentication, .loginRequired, false, false), (.accountAction, .account, .other, false, false),
                (.quota, .providerQuota, .quotaExhausted, false, false), (.quotaAction, .providerQuota, .quotaExhausted, false, false),
                (.modelQuota, .providerQuota, .quotaExhausted, false, false), (.busy, .transientUpstream, .transient, false, false),
                (.connection, .transientUpstream, .transient, false, false), (.networkAction, .configuration, .other, false, false),
                (.modelNotFound, .configuration, .modelNotFound, false, false), (.maxTurns, .limit, .maxTurns, true, false),
                (.maxBudget, .limit, .other, false, false), (.refusal, .modelRefusal, .refusal, false, false), (.denied, .request, .other, false, false),
                (.unknownSession, .session, .unknownSession, true, true), (.poisonedSession, .session, .unknownSession, true, true),
                (.imageProcessing, .session, .imageProcessing, true, true), (.invalidRequest, .request, .other, false, false),
                (.modelOutput, .output, .other, false, false), (.configuration, .configuration, .other, false, false),
                (.couldNotStart, .configuration, .other, false, false), (.timeout, .limit, .other, false, false),
                (.inactivity, .limit, .other, false, false), (.overBudget, .limit, .other, false, false), (.emptyResult, .output, .other, false, false),
                (.noResult, .output, .other, false, false), (.killed, .process, .other, false, false), (.harnessCrash, .transientUpstream, .transient, false, false), (.unclassified, .unclassified, .other, false, false),
            ]
            t.expectEqual(Set(rows.map(\.0)), Set(RunErrorClass.allCases), "every class is here")
            for (cls, family, category, drops, heals) in rows {
                t.expectEqual(cls.family, family, cls.rawValue)
                t.expectEqual(cls.category, category, cls.rawValue)
                t.expectEqual(cls.dropsSession, drops, cls.rawValue)
                t.expectEqual(cls.healsWithFreshSession, heals, cls.rawValue)
                let words = RunWords.sentence(cls, exitCode: 3, signal: nil)
                t.expect(words.count > 8 && !words.contains("_"), "\(cls.rawValue) is said in words: \(words)")
            }
            t.expectEqual(Set(RunErrorClass.allCases.map { RunWords.sentence($0, exitCode: 3, signal: nil) }).count, RunErrorClass.allCases.count, "no two said alike")
            t.expectEqual(RunWords.sentence(.unclassified, exitCode: 3, signal: nil), "Claude run failed (exit 3)")
            t.expectEqual(RunWords.sentence(.unclassified, exitCode: 0, signal: nil), "Claude run failed")
            t.expectEqual(RunWords.sentence(.unclassified, exitCode: 137, signal: 9), "Claude run failed (SIGKILL)")
            t.expectEqual(RunWords.sentence(.killed, exitCode: 139, signal: nil), "the run was killed (exit 139)")
            t.expectEqual(RunWords.sentence(.killed, exitCode: 139, signal: 11), "the run was killed (SIGSEGV)")
        },

        TestCase("Every typed kind of Claude Code 2.1.332 has its class, whatever the code beside it") { t in
            let rows: [String: RunErrorClass] = [
                "max_output_tokens": .modelOutput, "dlp_request_denied": .denied, "claude_code_version_too_old": .configuration,
                "safety_monitor_blocked": .refusal, "hook_denied": .denied, "effort_requires_thinking": .configuration, "advisor_incompatible": .configuration,
                "tool_history_mismatch": .poisonedSession, "autocompact_thrashing": .invalidRequest, "pdf_too_large": .invalidRequest,
                "pdf_password_protected": .invalidRequest, "stored_login_refused": .loginRequired, "oauth_refresh_store_refused": .loginRequired,
                "media_removed": .invalidRequest, "no_response": .connection, "tls_untrusted_ca": .networkAction, "tls_cert_signature_failure": .networkAction,
                "gateway_content_type": .networkAction, "connection_failed": .connection, "stream_idle_timeout": .connection, "computer_slept": .connection,
                "provider_credentials": .accountAction, "gateway_signin_required": .loginRequired, "gateway_session_expired": .loginRequired,
                "api_key_auth_disabled": .accountAction, "org_disabled_credential": .accountAction, "invalid_credential_header": .accountAction,
                "model_requires_usage_credits": .quotaAction, "long_context_credits_required": .quotaAction, "consent_unanswered": .quotaAction,
                "no_allowed_fallback": .configuration, "model_substitution_disabled": .configuration, "field_not_granted": .accountAction,
                "usage_limit_reached": .quotaAction, "empty_completion": .modelOutput, "malformed_tool_use_exhausted": .modelOutput,
                "unattended_start_limit": .denied, "unattended_start_unconfirmed": .denied, "message_over_context_limit": .invalidRequest,
                "network_edge_blocked": .networkAction, "named_profile_unusable": .accountAction,
            ]
            t.expectEqual(rows.count, 41, "the schema's list")
            for (kind, must) in rows {
                t.expectEqual(ClaudeErrorEvidence(kind: kind).structured?.cls, must, kind)
                t.expectEqual(ClaudeErrorEvidence(code: .serverError, kind: kind, status: 500).structured?.cls, must, "\(kind) beside another code")
            }
            for (status, must) in [(401, RunErrorClass.loginRequired), (402, .quotaAction), (500, .busy), (502, .busy), (503, .busy), (529, .busy), (599, .busy)] {
                t.expectEqual(ClaudeErrorEvidence(status: status).structured?.cls, must, "\(status)")
            }
            for status in [400, 403, 404, 413, 429] { t.expectEqual(ClaudeErrorEvidence(status: status).structured?.cls, nil, "\(status) says nothing alone") }
            t.expectEqual(ClaudeErrorEvidence(serverCode: "credits_required").structured?.cls, .quotaAction)
            t.expectEqual(ClaudeErrorEvidence(code: .unknown, status: 503).structured?.cls, .busy)
            t.expectEqual(ClaudeErrorEvidence(code: .invalidRequest, status: 400).structured?.cls, nil)
            t.expectEqual(ClaudeErrorEvidence(code: .serverError, status: 529).structured?.cls, .busy)
            t.expectEqual(ClaudeErrorEvidence(code: .modelNotFound, status: 404).structured?.cls, .modelNotFound)
        },

        TestCase("Evidence is read from each spelling, the result's fields over the record's, and from nothing that is no error") { t in
            t.expectNil(ClaudeErrorEvidence.read(["type": "assistant", "message": ["content": [["type": "text", "text": "hello"]]] as [String: Any]]))
            t.expectNil(ClaudeErrorEvidence.read(["is_api_error_message": false]))
            t.expectEqual(ClaudeErrorEvidence.read(["is_api_error_message": true, "message": ["content": "as one text"] as [String: Any]])?.text, "as one text")
            t.expectEqual(ClaudeErrorEvidence.read(["isApiErrorMessage": true, "message": ["content": [["type": "text", "text": "a"], ["type": "text", "text": "b"]]] as [String: Any]])?.text, "a\nb")
            t.expectEqual(ClaudeErrorEvidence.read(["apiErrorStatus": 503])?.status, 503)
            t.expectEqual(ClaudeErrorEvidence.read(["error_status": 401])?.status, 401)
            t.expectNil(ClaudeErrorEvidence.read(["api_error_status": 200]), "not an error's status")
            t.expectNil(ClaudeErrorEvidence.read(["api_error_status": 600]))
            t.expectEqual(ClaudeErrorEvidence.read(["api_error_params": ["rate_limit_info": ["status": "rejected", "resets_at": 1_795_032_600, "rate_limit_type": "five_hour"]]])?.limit,
                          ClaudeRateLimit(status: "rejected", resetsAt: Date(timeIntervalSince1970: 1_795_032_600), type: "five_hour"))
            t.expectEqual(ClaudeErrorEvidence.read(["error": "a_code_of_next_year", "api_error_status": 503])?.code, nil)
            t.expectEqual(ClaudeErrorEvidence.read(["result": "words", "error": "server_error"])?.text, "words")
            let later = ClaudeErrorEvidence(status: 429, text: "late").over(ClaudeErrorEvidence(code: .rateLimit, kind: "x", status: 500, serverCode: "c", serverType: "t", text: "early"))
            t.expectEqual(later, ClaudeErrorEvidence(code: .rateLimit, kind: "x", status: 429, serverCode: "c", serverType: "t", text: "late"))
            t.expectEqual(ClaudeErrorEvidence().over(ClaudeErrorEvidence(text: "early")).text, "early")
            // The result repeats the kind the turn ended on, with no record beside it.
            t.expectEqual(RunErrorSuite.cls(["is_error": true, "subtype": "success", "api_error": "connection_failed", "result": "x"]), .connection)
            t.expectEqual(RunErrorSuite.cls(["is_error": true, "subtype": "error_during_execution", "errors": ["x"], "api_error_status": 401]), .loginRequired)
        },

        TestCase("The result's own stops: the fields, one by one") { t in
            func r(_ more: [String: Any]) -> RunErrorClass? { RunErrorSuite.cls(more.merging(["is_error": true]) { a, _ in a }) }
            for key in ["stop_reason", "stopReason", "error_code", "errorCode", "terminal_reason"] {
                t.expectEqual(r([key: "max_turns", "subtype": "error_during_execution"]), .maxTurns, key)
            }
            for value in ["max_turns", "max_turns_exhausted", "turn_limit", "turn_limit_exhausted", " Max_Turns "] { t.expectEqual(r(["stop_reason": value]), .maxTurns, value) }
            for key in ["stop_reason", "stopReason", "error_code", "errorCode"] { t.expectEqual(r([key: "refusal"]), .refusal, key) }
            t.expectEqual(r(["subtype": "refusal"]), .refusal)
            t.expectEqual(r(["subtype": "error_during_execution", "terminal_reason": "budget_exhausted"]), .maxBudget)
            t.expectEqual(r(["subtype": "error_during_execution", "startup_failure_reason": "gateway_signin_required"]), .loginRequired)
            t.expectEqual(r(["subtype": "error_during_execution", "startup_failure_reason": "cli_version_too_old"]), .configuration)
            t.expectEqual(RunErrorSuite.diagnose(["is_error": true, "subtype": "error_during_execution", "startup_failure_reason": "cwd_unavailable"])?.kind, "cwd_unavailable")
            // What makes a result a failure, each alone, on a clean exit.
            for more in [["is_error": true], ["subtype": "error_during_execution"], ["api_error_status": 401], ["api_error_status": 403], ["error": "x"], ["errors": ["x"]]] as [[String: Any]] {
                t.expect(RunErrorSuite.cls(more.merging(["result": "boom"]) { a, _ in a }, exit: 0) != nil, "\(more)")
            }
            t.expectNil(RunErrorSuite.cls(["subtype": "", "result": "boom"], exit: 0))
            t.expectNil(RunErrorSuite.cls(["errors": ["  "], "result": "boom"], exit: 0), "an empty error is none")
            t.expectEqual(RunErrorSuite.cls(["errors": [["code": "overloaded_error"]]], exit: 0), .busy, "a code alone")
            t.expectEqual(RunErrorSuite.cls(["errors": [["error": "Unknown model x"]]], exit: 0), .modelNotFound)
        },

        TestCase("The words, every one of each pattern") { t in
            for words in ["Not logged in", "please log in", "please run `claude login`", "please run claude login", "Please run /login", "login required", "requires login",
                          "Unauthorized", "authentication required", "Invalid API key · fix it: claude login", "invalid api key, please log in"] {
                t.expectEqual(cls(words), .loginRequired, words)
                t.expectEqual(bare(words), .loginRequired, "on stderr: \(words)")
            }
            for words in ["authentication_failed", "authentication error", "failed to authenticate", "invalid bearer token", "expired OAuth token", "revoked access token",
                          "bearer token is invalid", "the access token expired", "OAuth token has been revoked"] {
                t.expectEqual(cls(words), .loginRequired, words)
            }
            t.expectEqual(bare("the access token expired"), .unclassified, "a tool's words on stderr")
            t.expectEqual(bare("Error: failed to authenticate"), .loginRequired, "Claude Code's own line")
            t.expectEqual(bare("mcp: failed to authenticate"), .unclassified)
            for words in ["Your organization has disabled Claude", "organization has been disabled", "this is a disabled organization", "Your account is on hold",
                          "OAuth authentication is currently not allowed for this organization", "OAuth authentication is not allowed"] {
                t.expectEqual(cls(words), .accountAction, words)
            }
            for words in ["Fable 5.2 requires usage credits", "Usage credits are required for this model", "Your credit balance is too low"] { t.expectEqual(cls(words), .quotaAction, words) }
            for words in ["You've reached your Fable limit", "You’ve reached your Opus 5 limit."] { t.expectEqual(cls(words), .modelQuota, words) }
            t.expectEqual(cls("You've reached your Fable limit · resets 4pm (UTC)"), .quota, "one that is dated is waited for")
            for words in ["You've hit your limit", "You've hit your session limit", "You've hit your 5-hour limit", "You've reached your weekly limit", "You've reached your usage limit",
                          "You've reached your session limit", "session limit reached", "session limit exceeded", "out of extra usage", "no extra usage left", "Claude usage limit reached",
                          "5-hour limit reached", "5 hour limit reached", "5hour limit reached", "weekly limit reached", "usage limit reached", "usage cap reached", "ServiceQuotaExceededException"] {
                t.expectEqual(cls(words), .quotaAction, words)
                t.expectEqual(cls(words + " · resets 4pm (UTC)"), .quota, words)
            }
            for words in ["Can't reach the API server", "Can’t reach the API server", "ENOTFOUND", "ECONNREFUSED", "ECONNRESET", "ECONNABORTED", "ETIMEDOUT", "EAI_AGAIN", "ENETUNREACH", "ENETDOWN",
                          "EHOSTUNREACH", "EPIPE", "Connection lost mid-response", "Connection error.", "connection closed", "connection reset", "connection refused",
                          "The response stopped arriving", "No response from API", "Unable to connect to API", "socket hang up", "Request timed out"] {
                t.expectEqual(cls(words), .connection, words)
            }
            t.expectEqual(cls("XECONNRESETX"), .unclassified, "a whole word")
            for words in ["rate limit", "rate-limited", "ratelimit", "rate_limit_error", "Too many requests", "API Error: 429", "overloaded", "overloaded_error", "server overloaded",
                          "service unavailable", "API Error: 503", "API Error: 529", "high demand", "try again later", "temporarily unavailable", "throttled", "throttling"] {
                t.expectEqual(cls(words), .busy, words)
            }
            t.expectEqual(cls("wrote 4290 lines"), .unclassified, "a number that holds one")
            for words in ["404 model not found", "model_not_found", "model does not exist", "model unknown", "model invalid", "unknown model x", "unknown_model"] { t.expectEqual(cls(words), .modelNotFound, words) }
            for words in ["No conversation found with session ID x", "unknown session", "session 12 not found", "x is not a valid UUID", "--resume requires a valid session", "x is not a UUID",
                          "does not match any session title"] {
                t.expectEqual(cls(words), .unknownSession, words)
            }
            t.expectEqual(bare("--resume requires a valid session ID"), .unknownSession)
            t.expectEqual(bare("session 12 not found"), .unclassified)
            // One over another, when a sentence says both.
            t.expectEqual(cls("Your organization has disabled access. Please run /login"), .accountAction)
            t.expectEqual(cls("usage limit reached: try again later"), .quotaAction, "quota before busy")
            t.expectEqual(cls("requires usage credits: usage limit reached · resets 4pm (UTC)"), .quotaAction, "credits before a date")
            t.expectEqual(cls("503 ECONNRESET"), .connection, "no answer before busy")
            t.expectEqual(cls("429 for an unknown model"), .busy, "busy before a model")
            t.expectEqual(cls("Please run /login: usage limit reached"), .loginRequired, "login before quota")
        },

        TestCase("A limit by its fields and its words together") { t in
            func limited(_ words: String, kind: String? = "usage_limit_reached", event: String? = nil) -> RunDiagnosis? {
                var record: [String: Any] = ["type": "assistant", "error": "rate_limit", "api_error_status": 429,
                                             "message": ["content": [["type": "text", "text": words]]] as [String: Any]]
                if let kind { record["api_error"] = kind }
                return RunErrorSuite.diagnose(["is_error": true, "subtype": "success", "result": words], stdout: (event.map { [$0] } ?? []) + [RunErrorCorpus.json(record)], now: "2026-11-18T15:00:00Z")
            }
            t.expectEqual(limited("You've reached your Fable limit.")?.cls, .modelQuota)
            t.expectEqual(limited("You've reached your Fable limit.")?.source, .structured)
            t.expectEqual(limited("You've hit your weekly limit · resets 4pm (UTC)")?.cls, .quota)
            t.expectEqual(limited("You've hit your weekly limit · resets 4pm (UTC)")?.resetsAt, RunErrorSuite.at("2026-11-18T16:00:00Z"))
            t.expectEqual(limited("You've hit your weekly limit")?.cls, .quotaAction)
            t.expectEqual(limited("Opus requires usage credits · resets 4pm (UTC)", kind: "model_requires_usage_credits")?.cls, .quotaAction, "no date makes credits come back")
            t.expectEqual(limited("Too many requests", kind: nil)?.cls, .busy, "a throttle")
            let warning = #"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed_warning","resetsAt":1795032600}}"#
            t.expectEqual(limited("Too many requests", kind: nil, event: warning)?.cls, .busy, "a window that only warned")
            let rejected = #"{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":1795032600}}"#
            t.expectEqual(limited("no", event: rejected)?.resetsAt, RunErrorSuite.at("2026-11-18T20:10:00Z"))
            t.expectEqual(limited("no words", event: warning)?.cls, .quotaAction, "a refusal, and a window that only warned: its date is not the refusal's")
            t.expectEqual(limited("no words", event: warning)?.resetsAt, nil)
            t.expectEqual(limited("You've hit your limit", kind: nil, event: warning)?.resetsAt, nil, "a warning's date is not the limit's")
        },

        TestCase("Signals have their names, causes their order") { t in
            let names: [Int32: String] = [1: "SIGHUP", 2: "SIGINT", 3: "SIGQUIT", 4: "SIGILL", 5: "SIGTRAP", 6: "SIGABRT", 8: "SIGFPE", 9: "SIGKILL", 11: "SIGSEGV", 13: "SIGPIPE", 14: "SIGALRM", 15: "SIGTERM"]
            for (number, name) in names { t.expectEqual(RunFailureCause.signalName(number), name) }
            t.expectEqual(RunFailureCause.signalName(64), "64")
            t.expectEqual(RunFailureCause.of(status: 429, kind: "rate_limit", family: .providerQuota, signal: 9, exitCode: 1), "provider_http_429")
            t.expectEqual(RunFailureCause.of(kind: "connection_failed", family: .transientUpstream), "provider_connection_failed")
            t.expectEqual(RunFailureCause.of(family: .session, signal: 9), "session")
            t.expectEqual(RunFailureCause.of(family: .process, signal: 9, exitCode: 137), "signal_SIGKILL")
            t.expectEqual(RunFailureCause.of(family: .unclassified, exitCode: 2, said: true), "exit_code_2")
            t.expectEqual(RunFailureCause.of(status: 200, exitCode: 2), "exit_code_2", "no error's status")
            t.expectNil(RunFailureCause.normalize(""))
            t.expectEqual(RunFailureCause.normalize(String(repeating: "a", count: 80)), String(repeating: "a", count: 80))
            for (code, name) in [(POSIXErrorCode.ENOENT, "ENOENT"), (.EACCES, "EACCES"), (.ENOEXEC, "ENOEXEC"), (.ENOMEM, "ENOMEM"), (.ENOSPC, "ENOSPC"), (.EMFILE, "EMFILE"), (.ECONNREFUSED, "ECONNREFUSED")] {
                t.expectEqual(RunFailureCause.of(NSError(domain: NSPOSIXErrorDomain, code: Int(code.rawValue))), name)
            }
            t.expect(RunFailureCause.of(NSError(domain: "another", code: 2)) != "ENOENT", "another domain's 2 is not ENOENT")
        },

        TestCase("Which session goes on: the newest word, a run that said none passed over, a drop ends the line") { t in
            typealias R = SessionContinuity.Run
            t.expectNil(SessionContinuity.next([]))
            t.expectNil(SessionContinuity.next([R(session: nil), R(session: nil, code: .couldNotStart)]))
            t.expectEqual(SessionContinuity.next([R(session: "b"), R(session: "a")])?.resume, "b")
            t.expectEqual(SessionContinuity.next([R(session: nil, code: .couldNotStart), R(session: "a")])?.resume, "a")
            t.expectEqual(SessionContinuity.next([R(session: "b", code: .connection), R(session: "a")])?.resume, "b")
            t.expectEqual(SessionContinuity.next([R(session: "b", code: .maxTurns), R(session: "a")]), .init(dropped: "b"), "not the one before it either")
            t.expectEqual(SessionContinuity.next([R(session: nil, code: .poisonedSession, dropped: "x"), R(session: "a")]), .init(dropped: "x"))
            t.expectEqual(SessionContinuity.next([R(session: "c"), R(session: "b", code: .maxTurns)])?.resume, "c", "a fresh one after it goes on")
            // Given another system prompt, it is left behind; the same, or none then and now, goes on.
            t.expectEqual(SessionContinuity.next([R(session: "b", prompt: "p1")], prompt: "p1")?.resume, "b")
            t.expectEqual(SessionContinuity.next([R(session: "b", prompt: "p1")], prompt: "p2"), .init(dropped: "b"))
            t.expectEqual(SessionContinuity.next([R(session: "b", prompt: "p1")], prompt: nil), .init(dropped: "b"), "taken away is another")
            t.expectEqual(SessionContinuity.next([R(session: "b")], prompt: "p1"), .init(dropped: "b"), "begun before there was one")
            t.expectEqual(SessionContinuity.next([R(session: "b")], prompt: nil)?.resume, "b")
            t.expectEqual(SessionContinuity.next([R(session: nil, prompt: "p2"), R(session: "b", prompt: "p1")], prompt: "p1")?.resume, "b", "the run the session is of")
            t.expectEqual(SessionContinuity.next([R(session: "b", code: .maxTurns, prompt: "p1")], prompt: "p1"), .init(dropped: "b"), "a drop is a drop")
            t.expectNil(SessionContinuity.next([], prompt: "p1"))
            t.expectEqual(SystemPrompt.fingerprint("a"), SystemPrompt.fingerprint("a"))
            t.expect(SystemPrompt.fingerprint("a") != SystemPrompt.fingerprint("a ") && SystemPrompt.fingerprint("a")?.count == 32, "each text its own")
            t.expectNil(SystemPrompt.fingerprint(nil))
            for code in RunErrorClass.allCases where !code.dropsSession { t.expectEqual(SessionContinuity.next([R(session: "b", code: code)])?.resume, "b", code.rawValue) }
        },

        TestCase("A run's evidence and a billing word of a later version read without losing the row") { t in
            var evidence = RunEvidence(model: "m", usageComplete: false, signal: "SIGKILL", replacedSession: "a", droppedSession: "b")
            evidence.cleanup = RunCleanup(afterResult: true, stopped: ["node"], killed: true)
            evidence.receipts = [RunReceipt(model: "m", tokens: TaskTokens(input: 1), costUsd: 0.5)]
            evidence.billing = RunBilling(provider: "anthropic", biller: "anthropic", kind: .subscription)
            evidence.note("one")
            evidence.note("two")
            let json = (try? TaskContract.encoder.encode(evidence)) ?? Data()
            t.expectEqual(try? TaskContract.decoder.decode(RunEvidence.self, from: json), evidence)
            t.expectEqual(evidence.notes, ["one", "two"])
            let later = String(decoding: json, as: UTF8.self).replacingOccurrences(of: #""kind":"subscription""#, with: #""kind":"barter""#)
            t.expectEqual((try? TaskContract.decoder.decode(RunEvidence.self, from: Data(later.utf8)))?.billing?.kind, .unknown)
            t.expectEqual(try? TaskContract.decoder.decode(RunEvidence.self, from: Data("{}".utf8)), RunEvidence())
            t.expect(RunEvidence().isEmpty && !evidence.isEmpty, "empty is nothing said")
            t.expectNil(RunReceipt.read(["m": ["inputTokens": -1, "costUSD": 1.0]]), "a negative counter")
        },

        TestCase("The shapes of a credential, each alone, and just too short") { t in
            let whole = ["sk-" + String(repeating: "a", count: 12), "sk_" + "live_" + String(repeating: "A", count: 16), "rk_" + "test_" + String(repeating: "b", count: 16),
                         "ghp_" + String(repeating: "c", count: 16), "gho_" + String(repeating: "c", count: 16), "ghu_" + String(repeating: "c", count: 16), "ghs_" + String(repeating: "c", count: 16),
                         "ghr_" + String(repeating: "c", count: 16), "github_" + "pat_" + String(repeating: "d", count: 16), "xoxb-" + String(repeating: "1", count: 10),
                         "xoxa-" + String(repeating: "1", count: 10), "xoxp-" + String(repeating: "1", count: 10), "xoxr-" + String(repeating: "1", count: 10), "xoxs-" + String(repeating: "1", count: 10),
                         "AKIA" + String(repeating: "B", count: 16), "ASIA" + String(repeating: "B", count: 16), "AIza" + String(repeating: "e", count: 20), "glpat-" + String(repeating: "f", count: 16)]
            for secret in whole {
                t.expectEqual(SecretRedaction.text("it was \(secret).", known: []), "it was \(SecretRedaction.redacted).", secret)
                let short = String(secret.dropLast())
                t.expectEqual(SecretRedaction.text("it was \(short).", known: []), "it was \(short).", short)
            }
            for name in ["api_key", "api-key", "apikey", "token", "access_token", "auth-token", "authorization", "authorization_code", "bearer", "secret", "secrets", "passwd", "password", "passwords",
                         "credential", "credentials", "jwt", "private_key", "private-key", "cookie", "connectionstring", "MY_TOKEN", "token_value", "secret-prod", "password_primary", "token_header",
                         "api_key_development", "api_key_test", "api_key_staging", "api_key_secondary", "api_key_production", "api_key_dev"] {
                t.expectEqual(SecretRedaction.command("\(name)=abc next"), "\(name)=\(SecretRedaction.redacted) next", name)
                t.expectEqual(SecretRedaction.command("x --\(name) abc next"), "x --\(name) \(SecretRedaction.redacted) next", "--\(name)")
                t.expectEqual(SecretRedaction.diagnostic("{\"\(name)\": \"abc\", \"n\": 1}"), "{\"\(name)\": \"\(SecretRedaction.redacted)\", \"n\": 1}", "json \(name)")
            }
            for name in ["tokens_used", "tokenize", "secretary", "passive", "keyboard", "author"] {
                t.expectEqual(SecretRedaction.command("\(name)=abc"), "\(name)=abc", name)
            }
            t.expectEqual(SecretRedaction.command("Authorization: Basic dXNlcjpwYXNz x"), "Authorization: \(SecretRedaction.redacted) x".replacingOccurrences(of: "Authorization: \(SecretRedaction.redacted)", with: "Authorization: Basic \(SecretRedaction.redacted)"))
            t.expectEqual(SecretRedaction.command("password='a b' token=\"c d\" secret=`x`"), "password='\(SecretRedaction.redacted)' token=\"\(SecretRedaction.redacted)\" secret=`x`")
            t.expectEqual(SecretRedaction.text("value opaque1 here", known: ["opaque1", "opa"]), "value \(SecretRedaction.redacted) here")
        },
    ])
}
