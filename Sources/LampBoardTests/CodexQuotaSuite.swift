import Foundation
#if canImport(Glibc)
import Glibc
#endif
@testable import LampBoardCore
import TestKit

/// Codex's windows (E-C8) and the order of Claude's models (E-N6). The cases are Paperclip's at
/// dadbc495 (server/src/__tests__/quota-windows.test.ts, packages/adapters/codex-local/src/server/
/// quota-spawn-error.test.ts, packages/adapters/claude-local/src/server/model-order.test.ts), named
/// in each. Those that read the sign-in's file (:386, :437, :487) and the web address it opens
/// (:669 to :735) have no counterpart: here no file of a sign-in is opened.
enum CodexQuotaSuite {

    static func quota(_ json: String, account: String = "{}") -> CodexQuota {
        func object(_ text: String) -> [String: Engine.JSON] {
            if case .object(let o)? = try? JSONDecoder().decode(Engine.JSON.self, from: Data(text.utf8)) { return o }
            return [:]
        }
        return CodexQuota(object(json), account: object(account))
    }
    static func primary(_ used: String) -> Double? { quota(#"{"rateLimits":{"primary":{"usedPercent":\#(used)}}}"#).windows.first?.usedPercent }

    static let suite = TestSuite("Codex: what its account has left", [
        // theirs: server/src/__tests__/quota-windows.test.ts › mapCodexRpcQuota › maps account and model-specific Codex limits into quota windows
        TestCase("quota-windows.test.ts:745 the account's limits first, then each model's; the plan; the address of the person is not read") { t in
            let q = quota(#"{"rateLimits":{"limitId":"codex","primary":{"usedPercent":1,"windowDurationMins":300,"resetsAt":1763500000},"secondary":{"usedPercent":27,"windowDurationMins":10080},"planType":"pro"},"rateLimitsByLimitId":{"codex_bengalfox":{"limitId":"codex_bengalfox","limitName":"GPT-5.3-Codex-Spark","primary":{"usedPercent":8},"secondary":{"usedPercent":20}}}}"#,
                          account: #"{"account":{"email":"codex@example.com","planType":"plus"}}"#)
            t.expectEqual(q.windows, [.init(label: "5h limit", usedPercent: 1, resetsAt: Date(timeIntervalSince1970: 1_763_500_000)), .init(label: "Weekly limit", usedPercent: 27),
                                      .init(label: "GPT-5.3-Codex-Spark · 5h limit", usedPercent: 8), .init(label: "GPT-5.3-Codex-Spark · Weekly limit", usedPercent: 20)])
            t.expectEqual(q.plan, "plus", "the account's word over the limit's")
            t.expectEqual(quota(#"{"rateLimits":{"planType":" pro "}}"#).plan, "pro")
            t.expect(!"\(q)".contains("example.com"))
            t.expectEqual(quota(#"{"rateLimitsByLimitId":{"b":{"primary":{"usedPercent":2}},"codex":{"primary":{"usedPercent":3}}}}"#).windows.map(\.label), ["5h limit", "b · 5h limit"])
            t.expectEqual(quota(#"{"rateLimits":{"limitId":"other","primary":{"usedPercent":3}}}"#).windows.map(\.label), ["5h limit"], "the first one is the account's, whatever its name")
        },
        // theirs: server/src/__tests__/quota-windows.test.ts › WHAM used_percent normalization via fetchCodexQuota › handles percentage boundary %s consistently in RPC and WHAM
        // theirs: server/src/__tests__/quota-windows.test.ts › WHAM used_percent normalization via fetchCodexQuota › treats values >= 1 as already-percentage (50 → 50%)
        // theirs: server/src/__tests__/quota-windows.test.ts › WHAM used_percent normalization via fetchCodexQuota › preserves fractional percentage points (0.5 → 0.5%)
        // theirs: server/src/__tests__/quota-windows.test.ts › WHAM used_percent normalization via fetchCodexQuota › treats value exactly 1.0 as 1%
        // theirs: server/src/__tests__/quota-windows.test.ts › WHAM used_percent normalization via fetchCodexQuota › treats value 0 as 0%
        // theirs: server/src/__tests__/quota-windows.test.ts › WHAM used_percent normalization via fetchCodexQuota › clamps 100% to 100 (no overshoot)
        // theirs: server/src/__tests__/quota-windows.test.ts › WHAM used_percent normalization via fetchCodexQuota › sets usedPercent to null when used_percent is absent
        TestCase("quota-windows.test.ts:126, :140, :154, :168, :178, :192, :206 percentage points, a fraction of one too; at the edges; what is no number is none") { t in
            for (used, want) in [("0", 0.0), ("0.5", 0.5), ("1", 1), ("50", 50), ("99.5", 99.5), ("100", 100), ("100.1", 100), ("-1", 0)] { t.expectEqual(primary(used), want, used) }
            for used in ["null", "\"5\"", "true"] { t.expectNil(primary(used), used) }
            t.expectEqual(quota(#"{"rateLimits":{"primary":{}}}"#).windows, [.init(label: "5h limit")])
        },
        // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › formats extra usage credits from cents to dollars
        // theirs: server/src/__tests__/quota-windows.test.ts › mapCodexRpcQuota › includes a credits row when the root Codex limit reports finite credits
        // theirs: server/src/__tests__/quota-windows.test.ts › fetchCodexQuota › normalizes numeric reset timestamps from WHAM
        // theirs: server/src/__tests__/quota-windows.test.ts › fetchCodexQuota › includes Credits window when credits present and not unlimited
        // theirs: server/src/__tests__/quota-windows.test.ts › fetchCodexQuota › omits Credits window when unlimited is true
        // theirs: server/src/__tests__/quota-windows.test.ts › fetchCodexQuota › shows 'N/A' valueLabel when credits balance is null
        TestCase("quota-windows.test.ts:627, :694, :718, :727, :735, :805 credits in dollars, as they were said when they are no number; none when there is no end to them") { t in
            func credits(_ json: String) -> String? { quota(#"{"rateLimits":{"limitId":"codex","credits":\#(json)}}"#).windows.first?.value }
            t.expectEqual(credits(#"{"unlimited":false,"balance":"12.34"}"#), "$12.34 remaining")
            t.expectEqual(credits(#"{"balance":5}"#), "$5.00 remaining")
            t.expectEqual(credits(#"{"balance":"a lot"}"#), "a lot")
            t.expectEqual(credits(#"{"balance":null}"#), "N/A")
            t.expectEqual(credits(#"{"balance":" "}"#), "N/A")
            t.expectNil(credits(#"{"unlimited":true,"balance":"1"}"#))
        },
        // theirs: server/src/__tests__/quota-windows.test.ts › secondsToWindowLabel › returns fallback for null seconds
        // theirs: server/src/__tests__/quota-windows.test.ts › secondsToWindowLabel › returns fallback for undefined seconds
        // theirs: server/src/__tests__/quota-windows.test.ts › secondsToWindowLabel › labels windows under 6 hours as '5h'
        // theirs: server/src/__tests__/quota-windows.test.ts › secondsToWindowLabel › labels windows up to 24 hours as '24h'
        // theirs: server/src/__tests__/quota-windows.test.ts › secondsToWindowLabel › labels windows up to 7 days as '7d'
        // theirs: server/src/__tests__/quota-windows.test.ts › secondsToWindowLabel › labels windows beyond 7 days with actual day count
        // theirs: server/src/__tests__/quota-windows.test.ts › fetchCodexQuota › returns empty array when response body is empty
        // theirs: server/src/__tests__/quota-windows.test.ts › fetchCodexQuota › parses secondary_window alongside primary_window
        TestCase("quota-windows.test.ts:77, :81, :85, :90, :95, :100, :688, :705 a window by how long it is, by its place when it does not say; an empty answer has none") { t in
            func label(_ seconds: Double?) -> String { CodexQuota.label(seconds: seconds, else: "fallback") }
            t.expectEqual(label(nil), "fallback")
            for (hours, want) in [(0.5, "5h"), (5.0, "5h"), (5.99, "5h"), (6, "24h"), (24, "24h"), (24.1, "7d"), (168, "7d"), (169, "7d"), (192, "8d"), (720, "30d")] { t.expectEqual(label(hours * 3600), want, "\(hours)") }
            func labels(_ primary: String, _ secondary: String = "null") -> [String] { quota(#"{"rateLimits":{"primary":\#(primary),"secondary":\#(secondary)}}"#).windows.map(\.label) }
            t.expectEqual(labels(#"{"usedPercent":1,"windowDurationMins":300}"#, #"{"usedPercent":2,"windowDurationMins":10080}"#), ["5h limit", "Weekly limit"])
            t.expectEqual(labels(#"{"usedPercent":1,"windowDurationMins":10080}"#), ["Weekly limit"], "a plan with a week alone")
            t.expectEqual(labels(#"{"usedPercent":1,"windowDurationMins":1440}"#), ["24h limit"])
            t.expectEqual(labels(#"{"usedPercent":1,"windowDurationMins":0}"#), ["5h limit"])
            t.expectEqual(quota(#"{"rateLimits":{"primary":{"usedPercent":70,"windowDurationMins":10080}}}"#).caps, .read(session: nil, week: .init(percent: 70, resetsAt: nil)))
            t.expectEqual(quota(#"{"rateLimits":{"primary":{"usedPercent":60,"windowDurationMins":1440}}}"#).caps, .read(session: .init(percent: 60, resetsAt: nil), week: nil))
            t.expectEqual(labels("null"), [])
            t.expectEqual(quota("{}").windows, [])
        },
        TestCase("the executor's two windows are the account's own, never a model's") { t in
            let q = quota(#"{"rateLimits":{"limitId":"codex","primary":{"usedPercent":99.9,"resetsAt":100}},"rateLimitsByLimitId":{"m":{"primary":{"usedPercent":1},"secondary":{"usedPercent":2}}}}"#)
            t.expectEqual(q.caps, .read(session: .init(percent: 99, resetsAt: Date(timeIntervalSince1970: 100)), week: nil))
            t.expectEqual(quota(#"{"rateLimitsByLimitId":{"m":{"primary":{"usedPercent":1}}}}"#).caps, .unknown)
            t.expectEqual(quota("{}").caps, .unknown)
        },
        // theirs: packages/adapters/codex-local/src/server/quota-spawn-error.test.ts › CodexRpcClient spawn failures › rejects RPC error envelopes and preserves their authentication classification
        // theirs: packages/adapters/codex-local/src/server/quota-spawn-error.test.ts › CodexRpcClient spawn failures › rejects an invalid result envelope (%s)
        // theirs: packages/adapters/codex-local/src/server/quota-spawn-error.test.ts › CodexRpcClient spawn failures › tolerates non-object lines and parses fragmented, out-of-order replies
        TestCase("quota-spawn-error.test.ts:119, :131, :137 a reply, an error with its words, an answer that is none, a line that is no reply") { t in
            t.expectEqual(CodexQuota.reply(#"{"id":2,"result":{"a":1}}"#), .result(id: 2, ["a": .number(1)]))
            t.expectEqual(CodexQuota.reply(#"{"id":2,"error":{"code":-32000,"message":"OAuth failed: refresh token has expired"}}"#), .error(id: 2, "OAuth failed: refresh token has expired"))
            t.expectEqual(CodexQuota.reply(#"{"id":2,"error":null,"result":{}}"#), .result(id: 2, [:]))
            t.expectEqual(CodexQuota.reply(#"{"id":2,"error":"x"}"#), .error(id: 2, "codex app-server rejected the quota request"))
            t.expectEqual(CodexQuota.reply(#"{"id":2,"error":{"message":"\#(String(repeating: "x", count: 5000))"}}"#).map { if case .error(_, let w) = $0 { return w.count } else { return 0 } }, 4000)
            for result in ["null", "[]", #""invalid""#, "17"] { t.expectEqual(CodexQuota.reply(#"{"id":1,"result":\#(result)}"#), .error(id: 1, "codex app-server returned an invalid quota response")) }
            t.expectEqual(CodexQuota.reply(#"{"id":1}"#), .error(id: 1, "codex app-server returned an invalid quota response"))
            for line in ["null", "[]", "not-json", "", #"{"method":"x"}"#, #"{"id":"1","result":{}}"#, #"{"id":1.5,"result":{}}"#] { t.expectNil(CodexQuota.reply(line), line) }
        },
    ])

    static let models = TestSuite("Claude's models, in their order", [
        // theirs: packages/adapters/claude-local/src/server/model-order.test.ts › sortClaudeModels › keeps the advertised list in the order it is declared
        TestCase("model-order.test.ts:8 the list is in the order it is declared") { t in
            t.expectEqual(ClaudeModels.sorted(ClaudeModels.known), ClaudeModels.known)
            t.expectEqual(ClaudeModels.sorted(ClaudeModels.known.reversed()), ClaudeModels.known)
        },
        // theirs: packages/adapters/claude-local/src/server/model-order.test.ts › sortClaudeModels › puts the newest release of each family first, then older releases grouped by family
        TestCase("model-order.test.ts:13 the newest of each family first, then the older ones by family") { t in
            t.expectEqual(ClaudeModels.sorted(["claude-opus-4-8-20260529", "claude-sonnet-4-20250514", "claude-3-7-sonnet-20250219", "claude-haiku-4-5-20251001", "claude-3-5-haiku-20241022",
                                               "claude-opus-5-5", "claude-opus-4-8", "claude-fable-5-1"]),
                          ["claude-fable-5-1", "claude-opus-5-5", "claude-sonnet-4-20250514", "claude-haiku-4-5-20251001", "claude-opus-4-8", "claude-opus-4-8-20260529",
                           "claude-3-7-sonnet-20250219", "claude-3-5-haiku-20241022"])
        },
        // theirs: packages/adapters/claude-local/src/server/model-order.test.ts › sortClaudeModels › orders dated snapshots of one release newest first, after the bare alias
        // theirs: packages/adapters/claude-local/src/server/model-order.test.ts › sortClaudeModels › reads Bedrock region prefixes and revision suffixes
        // theirs: packages/adapters/claude-local/src/server/model-order.test.ts › sortClaudeModels › keeps ids it cannot read at the end, in their incoming order
        TestCase("model-order.test.ts:40, :54, :70 a release's snapshots newest first after its bare name; Bedrock's names; what is no Claude model last, as it came") { t in
            t.expectEqual(ClaudeModels.sorted(["claude-sonnet-4-5-20250929", "claude-sonnet-4-5-20251115", "claude-sonnet-4-5"]),
                          ["claude-sonnet-4-5", "claude-sonnet-4-5-20251115", "claude-sonnet-4-5-20250929"])
            t.expectEqual(ClaudeModels.sorted(["us.anthropic.claude-sonnet-4-5-20250929-v2:0", "us.anthropic.claude-opus-4-6-v1", "us.anthropic.claude-fable-5-1"]),
                          ["us.anthropic.claude-fable-5-1", "us.anthropic.claude-opus-4-6-v1", "us.anthropic.claude-sonnet-4-5-20250929-v2:0"])
            t.expectEqual(ClaudeModels.sorted(["proxy/custom-model", "claude-opus-5", "another-custom"]), ["claude-opus-5", "proxy/custom-model", "another-custom"])
        },
        // theirs: packages/adapters/claude-local/src/server/model-order.test.ts › parseClaudeModelId › returns null for ids that are not Claude models
        // theirs: packages/adapters/claude-local/src/server/model-order.test.ts › parseClaudeModelId › returns null for ids that are not Claude models
        // theirs: packages/adapters/claude-local/src/server/model-order.test.ts › parseClaudeModelId › reads the current and the legacy id schemes
        TestCase("model-order.test.ts:79, :92 an id read by its old scheme and its new; what is none") { t in
            func key(_ id: String) -> [Int]? { ClaudeModels.key(id).map { [$0.family, $0.major, $0.minor, $0.pinned ? 1 : 0, $0.snapshot] } }
            t.expectEqual(key("claude-opus-4-8"), [2, 4, 8, 0, 0])
            t.expectEqual(key("claude-opus-5"), [2, 5, 0, 0, 0])
            t.expectEqual(key("claude-3-7-sonnet-20250219"), [3, 3, 7, 1, 20_250_219])
            t.expectEqual(key("claude-3-5-sonnet-latest"), [3, 3, 5, 0, 0])
            t.expectEqual(key("claude-sonnet-5[1m]"), [3, 5, 0, 0, 0])
            t.expectEqual(key("us.anthropic.claude-opus-4-6-v1"), [2, 4, 6, 1, 0])
            t.expectEqual(key(" CLAUDE-MYTHOS-5 "), [1, 5, 0, 0, 0])
            for id in ["gpt-6-astra", "claude-instant-1.2", "arn:aws:bedrock:us-east-1:123:inference-profile/x", "xclaude-opus-5", "claude-opus-5x"] { t.expectNil(key(id), id) }
            t.expectEqual(AgentRegistry.claude.models, ClaudeModels.known, "and they are what a sheet is told")
        },
    ])

    /// An account's own sign-in file, read by the node's script with a `curl` that only says it
    /// was asked. Every token here is made up.
    /// - Parameter keychain: what a fake `security` says the login keychain holds; nil, no fake. On a
    ///   Mac the script falls back to the keychain item of `$USER` and reads the hosted accounts from
    ///   `ps`: an account that cannot exist and a `ps` that lists nothing, so nothing of the machine
    ///   running the suite is read (a test Mac has a live sign-in and a running Claude Code).
    static func asked(_ credentials: String?, keychain: String? = nil) -> (error: String?, calls: Int) {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("lampboard-expiry-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        for sub in [".claude", "bin"] { try? FileManager.default.createDirectory(at: home.appendingPathComponent(sub), withIntermediateDirectories: true) }
        if let credentials { try? Data(credentials.utf8).write(to: home.appendingPathComponent(".claude/.credentials.json")) }
        let curl = home.appendingPathComponent("bin/curl").path
        _ = FileManager.default.createFile(atPath: curl, contents: Data("#!/bin/sh\ncat > /dev/null\necho x >> '\(home.path)/calls'\nprintf '{}\\n200'\n".utf8), attributes: [.posixPermissions: 0o755])
        // The Claude application's own accounts are read from the processes of the machine (`ps` on a Mac):
        // a fake that lists none, so a test Mac's running Claude Code is never asked with.
        _ = FileManager.default.createFile(atPath: home.appendingPathComponent("bin/ps").path, contents: Data("#!/bin/sh\nexit 0\n".utf8),
                                           attributes: [.posixPermissions: 0o755])
        if let keychain {
            _ = FileManager.default.createFile(atPath: home.appendingPathComponent("bin/security").path,
                                               contents: Data("#!/bin/sh\ncat <<'KEY'\n\(keychain)\nKEY\n".utf8), attributes: [.posixPermissions: 0o755])
        }
        let path = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin", user = ProcessInfo.processInfo.environment["USER"]
        setenv("PATH", home.path + "/bin:" + path, 1)
        setenv("USER", "lampboard-test-nobody", 1)
        defer { setenv("PATH", path, 1); if let user { setenv("USER", user, 1) } else { unsetenv("USER") } }
        let answer = PythonRunner.object(RemoteAllowanceScript.script(skipping: []), home: home)
        let calls = ((try? String(contentsOf: home.appendingPathComponent("calls"), encoding: .utf8)) ?? "").split(separator: "\n").count
        return (answer?["error"] as? String, calls)
    }

    static let credentials = TestSuite("A sign-in's file, as it is read (E-N4, E-N5)", [
        // theirs: packages/adapters/claude-local/src/server/quota-keychain.test.ts › explicit Claude Keychain import › skips an expired credentials file and falls through to Keychain
        // theirs: packages/adapters/claude-local/src/server/quota-keychain.test.ts › explicit Claude Keychain import › returns null for an expired credentials file without Keychain access
        // theirs: packages/adapters/claude-local/src/server/quota-keychain.test.ts › explicit Claude Keychain import › still accepts a credentials file that records no expiry
        // theirs: server/src/__tests__/quota-windows.test.ts › readClaudeToken › returns the token when credentials file is well-formed
        // theirs: server/src/__tests__/quota-windows.test.ts › readClaudeToken › reads the token from .credentials.json when that is the available Claude auth file
        TestCase("quota-keychain.test.ts:56, :64, :69, quota-windows.test.ts:283, :297, the broken run of E-N4: one that has expired is not asked with, and says so; one that says no day is") { t in
            let now = Date(timeIntervalSince1970: 1_800_000_000)
            func token(_ expires: String) -> String? { ClaudeCredentials.accessToken(in: Data(#"{"claudeAiOauth":{"accessToken":"fake"\#(expires)}}"#.utf8), now: now) }
            t.expectNil(token(#","expiresAt":1799999999000"#))
            t.expectNil(token(#","expiresAt":1800000000000"#), "at its last millisecond it is past")
            t.expectEqual(token(#","expiresAt":1800000000001"#), "fake")
            t.expectEqual(token(""), "fake")
            t.expectEqual(token(#","expiresAt":"soon""#), "fake", "a day nobody can read is none")
            let past = asked(#"{"claudeAiOauth":{"accessToken":"fake","expiresAt":1700000000000}}"#)
            t.expectEqual([past.error, "\(past.calls)"], ["the sign-in has expired", "0"])
            let good = asked(#"{"claudeAiOauth":{"accessToken":"fake","expiresAt":32503680000000}}"#)
            t.expect(good.error == nil && good.calls > 0, "\(good)")
            t.expect(asked(#"{"claudeAiOauth":{"accessToken":"fake"}}"#).calls > 0)
        },
        // theirs: server/src/__tests__/quota-windows.test.ts › readClaudeToken › returns null when credentials.json does not exist
        // theirs: server/src/__tests__/quota-windows.test.ts › readClaudeToken › returns null for malformed JSON
        // theirs: server/src/__tests__/quota-windows.test.ts › readClaudeToken › returns null when claudeAiOauth key is missing
        // theirs: server/src/__tests__/quota-windows.test.ts › readClaudeToken › returns null when accessToken is an empty string
        // theirs: server/src/__tests__/quota-windows.test.ts › readCodexAuthInfo › returns null when accessToken is absent
        TestCase("quota-windows.test.ts:236, :243, :256, :269, :405 no file, no JSON, no sign-in, an empty token: not signed in, and nobody is asked") { t in
            for credentials in [nil, "not json", "{}", #"{"claudeAiOauth":{"accessToken":""}}"#, #"{"claudeAiOauth":{}}"#] {
                let got = asked(credentials)
                t.expectEqual([got.error, "\(got.calls)"], ["not signed in", "0"], credentials ?? "no file")
            }
        },
        TestCase("on a Mac with no file, the login keychain's item is read, and only there; the suite's own machine's never is") { t in
            let fake = #"{"claudeAiOauth":{"accessToken":"fake","expiresAt":32503680000000}}"#
            let got = asked(nil, keychain: fake)
            #if os(macOS)
            t.expect(got.error == nil && got.calls > 0, "the keychain branch is reached: \(got)")
            #else
            t.expectEqual([got.error, "\(got.calls)"], ["not signed in", "0"], "a keychain is a Mac's")
            #endif
        },
        // theirs: server/src/__tests__/quota-windows.test.ts › toPercent › returns null for null input
        // theirs: server/src/__tests__/quota-windows.test.ts › toPercent › converts 0 to 0
        // theirs: server/src/__tests__/quota-windows.test.ts › toPercent › treats values < 1 as fraction and multiplies by 100 (0.5 → 50%)
        // theirs: server/src/__tests__/quota-windows.test.ts › toPercent › treats values >= 1 as already-percentage (34 → 34%)
        // theirs: server/src/__tests__/quota-windows.test.ts › toPercent › treats value exactly 1.0 as 1% (not 100%) — the < 1 heuristic boundary
        // theirs: server/src/__tests__/quota-windows.test.ts › toPercent › clamps overshoot to 100
        // theirs: server/src/__tests__/quota-windows.test.ts › toPercent › rounds to nearest integer for fractions
        // theirs: server/src/__tests__/quota-windows.test.ts › toPercent › rounds to nearest integer for percentages
        // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › throws when the API returns a non-200 status
        // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › returns an empty array when all window fields are absent
        // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › sets usedPercent to null when utilization is absent
        // theirs: server/src/__tests__/quota-windows.test.ts › toPercent › returns null for undefined input
        TestCase("quota-windows.test.ts:30, :34, :38, :42, :46, :51, :56, :61, :66, :528, :533, :583 a window's percentage at its edges") { t in
            func percent(_ value: String) -> Int? {
                AccountLimits.decode(Data(#"{"limits":[{"kind":"session","percent":\#(value),"resets_at":null}]}"#.utf8))?.limits.first?.percent
            }
            for (value, want) in [("0", 0), ("34", 34), ("99", 99), ("100", 100), ("100.4", 100), ("250", 100), ("-1", 0), ("33.4", 33), ("33.5", 34), ("1", 1), ("1.0", 1)] { t.expectEqual(percent(value), want, value) }
            // Theirs reads what is under one as a fraction (0.5 is 50 %): here the figures are points of
            // a percentage already, and half a point is not half the window.
            t.expectEqual([percent("0.4"), percent("0.5")], [0, 1])
            for value in ["null", #""12""#, "{}"] { t.expectNil(percent(value), value) }
            t.expectEqual(AccountLimits.decode(Data(#"{"limits":[]}"#.utf8))?.limits.count ?? 0, 0)
        },
        // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › parses five_hour window with percentage-range utilization
        // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › parses seven_day window with percentage-range utilization
        // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › still handles legacy 0-1 fraction utilization
        // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › parses seven_day_sonnet and seven_day_opus windows
        // theirs: server/src/__tests__/quota-windows.test.ts › fetchClaudeQuota › includes all four windows when all are present
        TestCase("quota-windows.test.ts:539, :550, :561, :570, :589 the same windows in the answer Claude Code reads: five hours, a week, a week of each model, all at once") { t in
            func read(_ rows: String...) -> [String] {
                (AccountLimits.decode(Data(#"{"limits":[\#(rows.joined(separator: ","))]}"#.utf8))?.limits ?? []).map { "\($0.label) \($0.percent) \($0.resetsAt.map { "\(Int($0.timeIntervalSince1970))" } ?? "-")" }
            }
            let session = #"{"kind":"session","percent":40,"resets_at":"2026-01-01T00:00:00Z"}"#, week = #"{"kind":"weekly_all","percent":60,"resets_at":null}"#
            func model(_ name: String, _ percent: Int) -> String { #"{"kind":"weekly_scoped","percent":\#(percent),"resets_at":null,"scope":{"model":{"display_name":"\#(name)"}}}"# }
            t.expectEqual(read(session), ["session 40 1767225600"])
            t.expectEqual(read(week), ["week 60 -"])
            t.expectEqual(read(model("Sonnet", 15), model("Opus", 70)), ["Sonnet 15 -", "Opus 70 -"])
            t.expectEqual(read(session, week, model("Sonnet", 1), model("Opus", 2)).count, 4)
            // Theirs still reads an old fraction: here a fraction is under one point of a hundred.
            t.expectEqual(read(#"{"kind":"session","percent":0.2,"resets_at":null}"#), ["session 0 -"])
        },
    ])
}
