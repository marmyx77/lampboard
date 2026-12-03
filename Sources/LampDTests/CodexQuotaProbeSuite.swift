import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Codex's windows asked of its app-server (E-C8): a script that speaks its frames. The cases are
/// Paperclip's at dadbc495 (packages/adapters/codex-local/src/server/quota-spawn-error.test.ts).
enum CodexQuotaProbeSuite {

    static let limits = #"{"rateLimits":{"primary":{"usedPercent":37,"windowDurationMins":300,"resetsAt":4102444800}}}"#

    /// An app-server: each request's line is kept; `account` and `limits` are its answers.
    static func server(_ f: String, limits: String = "'{\"id\":2,\"result\":\(CodexQuotaProbeSuite.limits)}'", before: String = ":", end: String = ":") -> String {
        try? FileManager.default.createDirectory(atPath: f + "/bin", withIntermediateDirectories: true)
        return TaskRunnerSuite.script(in: f + "/bin", "codex", """
            echo "$@" > '\(f)/args'
            echo $$ > '\(f)/pid'
            \(before)
            while read -r line; do
              printf '%s\\n' "$line" >> '\(f)/asked'
              case "$line" in
                *'"initialize"'*) echo null; echo '[]'; echo not-json; echo '{"id":1,"result":{}}';;
                *rateLimits*) sleep 0.05;;
                *account/read*) echo '{"id":3,"result":{"account":{"email":"a@example.com","planType":"pro"}}}'; printf '{"id":2,' ; sleep 0.05; l=\(limits); printf '%s\\n' "${l#\\{\\"id\\":2,}";;
              esac
            done
            \(end)
            """)
    }

    static func probe(_ codex: String, timeout: TimeInterval = 6) -> CodexQuotaProbe {
        CodexQuotaProbe(codex: codex, environment: ["PATH": "/usr/bin:/bin"], timeout: timeout)
    }

    static func failure(_ probe: CodexQuotaProbe) -> CodexQuotaProbe.Failure? {
        do { _ = try probe.read() } catch let f as CodexQuotaProbe.Failure { return f } catch {}
        return nil
    }

    static func temp() -> String {
        let f = NSTemporaryDirectory() + "codex-quota-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: f, withIntermediateDirectories: true)
        return f
    }

    static let suite = TestSuite("lampd: Codex's windows", [
        // theirs: packages/adapters/codex-local/src/server/quota-spawn-error.test.ts › CodexRpcClient spawn failures › reads account quota with a supported approval policy and never starts a model turn
        // theirs: packages/adapters/codex-local/src/server/quota-spawn-error.test.ts › CodexRpcClient spawn failures › tolerates non-object lines and parses fragmented, out-of-order replies
        TestCase("quota-spawn-error.test.ts:96, :137 the account is read, no turn is started; lines that are no reply, replies out of order and in pieces; nothing is left behind") { t in
            let f = temp()
            defer { try? FileManager.default.removeItem(atPath: f) }
            let q = try? probe(server(f)).read()
            t.expectEqual(q?.windows, [.init(label: "5h limit", usedPercent: 37, resetsAt: Date(timeIntervalSince1970: 4_102_444_800))])
            t.expectEqual(q?.plan, "pro")
            t.expectEqual(try? String(contentsOfFile: f + "/args", encoding: .utf8), "-s read-only -a on-request app-server\n")
            let asked = ((try? String(contentsOfFile: f + "/asked", encoding: .utf8)) ?? "").split(separator: "\n").compactMap {
                ((try? JSONSerialization.jsonObject(with: Data($0.utf8))) as? [String: Any])?["method"] as? String
            }
            t.expectEqual(asked, ["initialize", "initialized", "account/rateLimits/read", "account/read"])
            t.expect(FakeClaude.pid(f + "/pid").map { FakeClaude.gone($0, within: 2) } == true)
        },
        // theirs: packages/adapters/codex-local/src/server/quota-spawn-error.test.ts › CodexRpcClient spawn failures › rejects RPC error envelopes and preserves their authentication classification
        // theirs: packages/adapters/codex-local/src/server/quota-spawn-error.test.ts › CodexRpcClient spawn failures › rejects an invalid result envelope (%s)
        // theirs: packages/adapters/codex-local/src/server/quota-spawn-error.test.ts › CodexRpcClient spawn failures › classifies app-server refresh-token failures as quota probe auth errors
        // theirs: packages/adapters/codex-local/src/server/quota-spawn-error.test.ts › CodexRpcClient spawn failures › does not crash the process when codex is missing; getQuotaWindows returns ok: false
        TestCase("quota-spawn-error.test.ts:119, :131, :249, :387 an error keeps its class; an answer that is none; the sign-in said on its standard error") { t in
            let f = temp()
            defer { try? FileManager.default.removeItem(atPath: f) }
            t.expectEqual(failure(probe(server(f, limits: #"'{"id":2,"error":{"message":"OAuth failed: refresh token has expired"}}'"#)))?.refresh, .expired)
            t.expectEqual(failure(probe(server(f, limits: #"'{"id":2,"result":[]}'"#)))?.description, "codex app-server returned an invalid quota response")
            let said = failure(probe(server(f, before: "echo 'OAuth failed: invalid_grant' >&2; exit 1")))
            t.expectEqual([said?.description, said?.refresh?.rawValue], ["OAuth failed: invalid_grant", "refresh_token_invalidated"])
            t.expectEqual(failure(probe(server(f, before: "exit 0")))?.description, "codex app-server closed unexpectedly")
            t.expectEqual(failure(probe(f + "/none"))?.description, "codex could not be started", "a codex that is not there is no crash")
        },
        // theirs: packages/adapters/codex-local/src/server/quota-spawn-error.test.ts › CodexRpcClient spawn failures › bounds stdout buffering with and without a completed frame (newline: %s)
        // theirs: packages/adapters/codex-local/src/server/quota-spawn-error.test.ts › CodexRpcClient spawn failures › bounds stderr diagnostics when the process exits
        TestCase("quota-spawn-error.test.ts:156, :166 what it says is bounded, with a newline and without; so is what it says wrong, its end kept") { t in
            let f = temp()
            defer { try? FileManager.default.removeItem(atPath: f) }
            for tail in ["", "echo"] {
                let body = "read -r x; head -c 65537 /dev/zero | tr '\\0' x; \(tail)\nsleep 5"
                t.expectEqual(failure(probe(server(f, before: body)))?.description, "codex app-server response exceeded the quota probe limit", tail)
            }
            let long = failure(probe(server(f, before: "head -c 131072 /dev/zero | tr '\\0' x >&2; printf ' end of diagnostic' >&2; exit 1")))?.description ?? ""
            t.expect(long.utf8.count <= 4000 && long.hasSuffix("end of diagnostic"), "\(long.count)")
        },
        // theirs: packages/adapters/codex-local/src/server/quota-spawn-error.test.ts › CodexRpcClient spawn failures › handles a broken stdin without an uncaught stream error
        // theirs: packages/adapters/codex-local/src/server/quota-spawn-error.test.ts › CodexRpcClient spawn failures › clears other pending requests when a probe times out and kills a child that ignores SIGTERM
        // theirs: packages/adapters/codex-local/src/server/quota-spawn-error.test.ts › CodexRpcClient spawn failures › bounds shutdown even if a killed child never emits close
        // theirs: packages/adapters/codex-local/src/server/quota-spawn-error.test.ts › CodexRpcClient spawn failures › reaps a real subprocess that ignores SIGTERM
        // theirs: server/src/__tests__/quota-windows.test.ts › fetchWithTimeout › resolves normally when fetch completes before timeout
        // theirs: server/src/__tests__/quota-windows.test.ts › fetchWithTimeout › rejects with abort error when fetch takes too long
        TestCase("quota-spawn-error.test.ts:178, :187, :209, :222, quota-windows.test.ts:861, :869 its input closed, no answer, a server that ignores SIGTERM: in its time, and gone") { t in
            let f = temp()
            defer { try? FileManager.default.removeItem(atPath: f) }
            t.expect(failure(probe(server(f, before: "exec <&-; sleep 0.2; exit 3"))) != nil)
            let began = Date()
            t.expectEqual(failure(probe(server(f, before: "trap '' TERM; exec sleep 60"), timeout: 0.5))?.description, "codex app-server timed out on initialize")
            t.expect(Date().timeIntervalSince(began) < 4)
            t.expect(FakeClaude.pid(f + "/pid").map { FakeClaude.gone($0, within: 2) } == true, "killed")
            t.expectEqual(failure(probe(server(f, limits: "''", before: "while read -r l; do case \"$l\" in *'\"initialize\"'*) echo '{\"id\":1,\"result\":{}}';; esac; done"), timeout: 0.5))?.description,
                          "codex app-server timed out on account/rateLimits/read")
            // npm's codex is a wrapper: what it started goes with it, and does not hold its pipes (verify2, V/c58.sh).
            let wrapped = try? probe(server(f, before: "(trap '' TERM HUP; echo $$ > /dev/null; sh -c 'echo $PPID' > '\(f)/child'; while :; do sleep 0.2; done) &")).read()
            t.expectEqual(wrapped?.windows.first?.usedPercent, 37)
            t.expect(FakeClaude.pid(f + "/child").map { FakeClaude.gone($0, within: 2) } == true, "its child too")
            let slow = Date()
            t.expect(failure(probe(server(f, limits: "''", before: "read -r l; sleep 0.6; echo '{\"id\":1,\"result\":{}}'; sleep 60"), timeout: 2)) != nil)
            t.expect(Date().timeIntervalSince(slow) < 3.8, "one time for all it asks")
            let kept = try? probe(server(f, end: "trap '' TERM; exec sleep 60")).read()
            t.expectEqual(kept?.windows.first?.usedPercent, 37, "its answer is kept, and it is not waited for")
            t.expect(FakeClaude.pid(f + "/pid").map { FakeClaude.gone($0, within: 2) } == true)
        },
        TestCase("an app-server that floods, or hangs, holds nothing past five seconds, and is gone (verify2, V/gc58.sh: 14.1 s and 6.5 s)") { t in
            let f = temp()
            defer { try? FileManager.default.removeItem(atPath: f) }
            for (body, why) in [("trap '' TERM PIPE; exec yes aaaaaaaaaaaaaaaaaaaa", "codex app-server said more than the quota probe reads"),
                                ("read -r x; trap '' TERM PIPE; while :; do echo '{\"method\":\"x\"}'; done", "codex app-server said more than the quota probe reads"),
                                ("trap '' TERM; exec sleep 60", "codex app-server timed out on initialize")] {
                let began = Date()
                t.expectEqual(failure(CodexQuotaProbe(codex: server(f, before: body), environment: ["PATH": "/usr/bin:/bin"]))?.description, why, body)
                t.expect(Date().timeIntervalSince(began) < 5, "\(body): \(Date().timeIntervalSince(began)) s")
                t.expect(FakeClaude.pid(f + "/pid").map { FakeClaude.gone($0, within: 2) } == true, "killed: \(body)")
            }
        },
        TestCase("what the app-server starts in a session of its own with no environment, and leaves, is gone with it (verify3)") { t in
            let f = temp()
            defer { try? FileManager.default.removeItem(atPath: f) }
            let below = "(setsid env -i /bin/sh -c 'trap \"\" TERM HUP; echo $$ > \(f)/orphan; while :; do sleep 0.2; done' &) ; setsid env -i /bin/sh -c 'trap \"\" TERM HUP; echo $$ > \(f)/kept; while :; do sleep 0.2; done' &"
            let read = try? probe(server(f, before: below)).read()
            t.expectEqual(read?.windows.first?.usedPercent, 37)
            // Watched for up to fifteen seconds: a loaded machine reaps late, one that leaves it alive never does (alpha34).
            for name in ["orphan", "kept"] { t.expect(FakeClaude.pid(f + "/" + name).map { FakeClaude.gone($0, within: 15) } == true, "\(name): left behind") }
        },
        TestCase("the executor's windows of Codex: an account's own, kept ten minutes in a file of its own; a key of the person's has none; what cannot be read is unknown") { t in
            let p = ExecutorSuite.home(), f = temp()
            defer { for x in [p.home, f] { try? FileManager.default.removeItem(atPath: x) } }
            _ = server(f)
            let environment = ["PATH": f + "/bin:/usr/bin:/bin", "HOME": f]
            let spec = { (home: String?) in TaskSpec(id: "t", adapter: .codex, folder: "/w", instructions: "x", configDir: home) }
            let now = Date()
            let want = ExecutorCaps.Windows.read(session: .init(percent: 37, resetsAt: Date(timeIntervalSince1970: 4_102_444_800)), week: nil)
            t.expectEqual(ExecutorWindows.codex(spec(nil), paths: p, environment: environment, now: now), want)
            _ = server(f, limits: #"'{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":90}}}}'"#)
            t.expectEqual(ExecutorWindows.codex(spec(nil), paths: p, environment: environment, now: now.addingTimeInterval(599)), want, "kept")
            t.expectEqual(ExecutorWindows.codex(spec("/other"), paths: p, environment: environment, now: now), .read(session: .init(percent: 90, resetsAt: nil), week: nil), "another account's")
            t.expectEqual(ExecutorWindows.codex(spec(nil), paths: p, environment: environment, now: now.addingTimeInterval(600)), .read(session: .init(percent: 90, resetsAt: nil), week: nil))
            t.expectEqual(ExecutorWindows.codex(spec("/third"), paths: p, environment: environment.merging(["OPENAI_API_KEY": "fake"]) { $1 }, now: now), .none)
            _ = server(f, before: "exit 1")
            t.expectEqual(ExecutorWindows.codex(spec("/fourth"), paths: p, environment: environment, now: now), .unknown)
            t.expectEqual(ExecutorWindows.codex(spec("/fourth"), paths: p, environment: ["PATH": "/nowhere"], now: now), .unknown)
        },
    ])
}
