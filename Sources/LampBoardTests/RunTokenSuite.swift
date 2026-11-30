import Foundation
@testable import LampBoardCore
import TestKit

/// A run's own token (E-P5). The cases are Paperclip's at dadbc495
/// (server/src/__tests__/agent-auth-jwt.test.ts), named in each. Those of the signing key
/// (:88's secret, :95, :153, :252, :296, :305), of Muse's authorizer (:70) and of the skill tests
/// (:76) have no counterpart: here a token is random and the store has its digest, because a key
/// on this machine is one the agent could read.
enum RunTokenSuite {

    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static func issue(_ instance: String = "/a/engine.db", role: String? = "qa", run: String = "t#1", random: UInt8 = 7) -> (token: String, record: RunToken.Record) {
        RunToken.issue(run: run, execution: "t", project: "shop", role: role, instance: instance, now: now, random: [UInt8](repeating: random, count: 32))
    }
    static func verify(_ token: String, _ records: [RunToken.Record], instance: String = "/a/engine.db", at: Date = now, live: Bool = true) -> String {
        switch RunToken.verify(token, instance: instance, now: at, find: { d in records.first { $0.digest == d } }, live: { _ in live }) {
        case .success(let r): return "\(r.run) \(r.project)/\(r.role ?? "-")"
        case .failure(let why): return "\(why)"
        }
    }

    static let suite = TestSuite("A run's token", [
        // theirs: server/src/__tests__/agent-auth-jwt.test.ts › agent local JWT › creates and verifies a token
        // theirs: server/src/__tests__/agent-auth-jwt.test.ts › agent local JWT › keeps live-plane heartbeat tokens authenticating across mint/verify
        TestCase("agent-auth-jwt.test.ts:53 made and verified: the run, its project, its role; :220 again and again while the run goes on") { t in
            let (token, record) = issue()
            t.expect(token.hasPrefix("lbrt_") && token.count == 48, token)
            for _ in 0..<3 { t.expectEqual(verify(token, [record]), "t#1 shop/qa") }
            t.expect(!"\(record)".contains(token), "the record has its digest, never the token")
            t.expectEqual(record.digest.count, 64)
            t.expect(Set((0..<50).map { _ in RunToken.issue(run: "t#1", execution: "t", project: "p", role: nil, instance: "i", now: now).token }).count == 50, "no two are the same")
            t.expectEqual(issue(random: 255).token, "lbrt_" + String(repeating: "_", count: 42) + "8", "in an alphabet a command line and an address take")
        },
        // theirs: server/src/__tests__/agent-auth-jwt.test.ts › agent local JWT › returns null when secret is missing
        // theirs: server/src/__tests__/agent-auth-jwt.test.ts › agent local JWT › rejects issuer/audience mismatch
        TestCase("agent-auth-jwt.test.ts:88 one that no run here has is nobody's; :120 what is no token of a run is not looked for") { t in
            let (token, record) = issue()
            t.expectEqual(verify(token, []), "unknown")
            var looked = 0
            for bad in ["", "lbrt_", String(token.dropLast()), token + "A", " " + token, token + "\n", "lbrx_" + token.dropFirst(5), String(token.map { $0 == "_" ? "=" : $0 })] {
                let r = RunToken.verify(bad, instance: "/a/engine.db", now: now, find: { _ in looked += 1; return record }, live: { _ in true })
                t.expect(r == .failure(.malformed), bad)
            }
            t.expectEqual(looked, 0)
        },
        // theirs: server/src/__tests__/agent-auth-jwt.test.ts › agent local JWT › rejects expired tokens
        // theirs: server/src/__tests__/agent-auth-jwt.test.ts › agent local JWT › defaults TTL to 48h when …AGENT_JWT_TTL_SECONDS is unset
        TestCase("agent-auth-jwt.test.ts:111, :262 it is good for two days, and not for a second more; not before it was made") { t in
            let (token, record) = issue()
            t.expectEqual(record.expiresAt.timeIntervalSince(record.issuedAt), 48 * 3600)
            t.expectEqual(verify(token, [record], at: now.addingTimeInterval(48 * 3600 - 1)), "t#1 shop/qa")
            t.expectEqual(verify(token, [record], at: now.addingTimeInterval(48 * 3600)), "expired")
            t.expectEqual(verify(token, [record], at: now.addingTimeInterval(-61)), "expired")
            t.expectEqual(verify(token, [record], at: now.addingTimeInterval(-60)), "t#1 shop/qa", "a clock put right by a minute")
        },
        // theirs: server/src/__tests__/agent-auth-jwt.test.ts › agent local JWT › stamps the minting instance id into the token claims
        // theirs: server/src/__tests__/agent-auth-jwt.test.ts › agent local JWT › rejects a fork/worktree-minted token on the live control plane
        // theirs: server/src/__tests__/agent-auth-jwt.test.ts › agent local JWT › rejects a token whose instance_id claim is forged to match the live plane
        TestCase("agent-auth-jwt.test.ts:194, :202, :233 it is of the lampd that made it, and no other takes it, whatever the record says") { t in
            let (token, record) = issue("/fork/engine.db")
            t.expectEqual(record.instance, "/fork/engine.db")
            t.expectEqual(verify(token, [record]), "unknown")
            var forged = issue(random: 9).record
            forged.digest = "0"
            t.expect(RunToken.verify(token, instance: "/a/engine.db", now: now, find: { _ in forged }, live: { _ in true }) == .failure(.unknown), "a record that is not this token's")
        },
        TestCase("its run ended: it is over") { t in
            let (token, record) = issue()
            t.expectEqual(verify(token, [record], live: false), "ended")
            var asked = ""
            _ = RunToken.verify(token, instance: "/a/engine.db", now: now, find: { _ in record }, live: { asked = $0; return true })
            t.expectEqual(asked, "t#1")
        },
        TestCase("what a command says of its writer is held against what its token proves") { t in
            let qa = issue().record, none = issue(role: nil).record
            t.expectNil(RunToken.mismatch(qa, project: nil, role: nil, author: nil))
            t.expectNil(RunToken.mismatch(qa, project: "shop", role: "qa", author: "qa"))
            t.expectEqual(RunToken.mismatch(qa, project: "blog", role: "qa", author: nil), "this run is shop's: it does not write for blog")
            t.expectEqual(RunToken.mismatch(qa, project: "shop", role: "director", author: nil), "this run is qa's: it does not write as director")
            t.expectEqual(RunToken.mismatch(qa, project: "shop", role: nil, author: "director"), "this run is qa's: it does not sign as director")
            t.expectNil(RunToken.mismatch(none, project: "shop", role: nil, author: "anyone"))
            t.expectEqual(RunToken.mismatch(none, project: "shop", role: "qa", author: nil), "this run has no role: it does not write as qa")
        },
        TestCase("a token in a run's words is taken out of them") { t in
            let token = issue(random: 200).token
            t.expectEqual(SecretRedaction.text("export T=x \(token).", known: []), "export T=x ***REDACTED***.")
            t.expectEqual(SecretRedaction.text("lbrt_short", known: []), "lbrt_short")
        },
    ])

    static func monitor(_ timeout: TimeInterval) -> RunInactivity { RunInactivity(timeout: timeout, startedAt: now)! }

    /// packages/adapters/codex-local/src/server/output-inactivity-monitor.test.ts; what it says with
    /// timers is said here by asking at the moment.
    static let inactivity = TestSuite("A run that stands still", [
        // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.test.ts › resolveCodexInactivityTimeout › defaults to 30 minutes
        // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.test.ts › resolveCodexInactivityTimeout › uses default when value is unset
        // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.test.ts › resolveCodexInactivityTimeout › treats explicit null as disabled
        // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.test.ts › resolveCodexInactivityTimeout › returns configured value for positive numbers
        // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.test.ts › resolveCodexInactivityTimeout › falls back to default for non-positive numbers
        // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.test.ts › resolveCodexInactivityTimeout › falls back to default for non-number, non-null values
        TestCase("output-inactivity-monitor.test.ts:54, :58, :65, :72, :79, :92 half an hour when nothing is said; 0 is never; a number is it") { t in
            t.expectEqual(RunInactivity.standard, 1800)
            t.expectEqual(RunInactivity.timeout(nil), 1800)
            t.expectNil(RunInactivity.timeout(0))
            t.expectEqual(RunInactivity.timeout(42), 42)
            let spec = { (n: Int) in TaskSpec(id: "t", adapter: .codex, folder: "/w", instructions: "x", inactivitySeconds: n) }
            t.expectEqual(spec(-1).problem, "inactivitySeconds is 0 for never, or from a minute to a day", "theirs takes the default for it; here it is refused")
        },
        // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.test.ts › createCodexOutputInactivityMonitor (acceptance criteria 3: disabled) › resolveCodexInactivityTimeout returns disabled for null and the adapter creates no monitor
        TestCase("output-inactivity-monitor.test.ts:310 never is no monitor") { t in
            t.expectNil(RunInactivity(timeout: nil, startedAt: now))
            t.expectNil(RunInactivity(timeout: 0, startedAt: now))
            t.expectNil(RunInactivity(timeout: -1, startedAt: now))
        },
        // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.test.ts › formatOutputInactivityMonitorErrorMessage › formats minutes and seconds
        // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.test.ts › CODEX_OUTPUT_INACTIVITY_MONITOR_SIGTERM_GRACE_MS › matches the 5-second grace window required by NEE-81
        TestCase("output-inactivity-monitor.test.ts:101, :326 its words; five seconds between the two signals") { t in
            t.expectEqual(RunInactivity.message("codex", elapsed: 1800), "monitor: no codex activity (output or process) for 30m 0s")
            t.expectEqual(RunInactivity.message("codex", elapsed: 1803), "monitor: no codex activity (output or process) for 30m 3s")
            t.expectEqual(RunInactivity.message("codex", elapsed: 59.6), "monitor: no codex activity (output or process) for 1m 0s")
            t.expectEqual(RunInactivity.message("codex", elapsed: -4), "monitor: no codex activity (output or process) for 0m 0s")
            t.expectEqual(RunInactivity.grace, 5)
        },
        // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.test.ts › createCodexOutputInactivityMonitor (acceptance criteria 1: fires) › fires after timeoutMs when child emits one event then goes silent
        // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.test.ts › createCodexOutputInactivityMonitor (acceptance criteria 1: fires) › only fires once even if more silence elapses after firing
        TestCase("output-inactivity-monitor.test.ts:116, :151 one event and then silence: at the limit and not before, and once") { t in
            var m = monitor(60)
            m.wrote(at: now.addingTimeInterval(10))
            t.expect(!m.isOver(now: now.addingTimeInterval(69.9)))
            t.expect(m.isOver(now: now.addingTimeInterval(70)))
            t.expectEqual(m.firedAt, now.addingTimeInterval(70))
            t.expect(!m.isOver(now: now.addingTimeInterval(500)), "once")
            m.wrote(at: now.addingTimeInterval(501))
            m.worked(at: now.addingTimeInterval(501))
            t.expectEqual([m.lastActivityAt, m.firedAt], [now.addingTimeInterval(10), now.addingTimeInterval(70)], "and nothing after it counts")
        },
        // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.test.ts › createCodexOutputInactivityMonitor (acceptance criteria 1: fires) › resets on non-JSON stdout bytes
        // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.test.ts › createCodexOutputInactivityMonitor (acceptance criteria 1: fires) › resets on process activity without output
        // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.test.ts › createCodexOutputInactivityMonitor (acceptance criteria 2: does not fire) › keeps long verification alive while non-JSON stdout and stderr bytes continue
        // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.test.ts › createCodexOutputInactivityMonitor (acceptance criteria 2: does not fire) › does not fire when events arrive every (threshold - 1s)
        // theirs: packages/adapters/codex-local/src/server/output-inactivity-monitor.test.ts › createCodexOutputInactivityMonitor (acceptance criteria 2: does not fire) › multiple events in one chunk all reset the timer
        TestCase("output-inactivity-monitor.test.ts:170, :196, :221, :251, :281 any byte and any work start it again, at the second before too") { t in
            var m = monitor(60)
            for i in 1...10 {
                let at = now.addingTimeInterval(Double(i) * 59)
                t.expect(!m.isOver(now: at), "\(i)")
                if i % 2 == 0 { m.worked(at: at) } else { m.wrote(at: at) }
            }
            t.expectEqual(m.workCount, 5)
            t.expect(!m.isOver(now: now.addingTimeInterval(649)))
            m.wrote(at: now.addingTimeInterval(1))
            t.expectEqual(m.lastActivityAt, now.addingTimeInterval(590), "an earlier moment takes nothing back")
            t.expect(m.isOver(now: now.addingTimeInterval(650)))
        },
    ])
}
