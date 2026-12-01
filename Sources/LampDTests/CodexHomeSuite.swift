import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// A role's own CODEX_HOME (E-C7) and its skills in it (T-S10), through the executor with a
/// `codex` that is a script; the sign-in written back as Paperclip's copy-back writes it.
enum CodexHomeSuite {

    static func auth(account: String, refreshed: String, token: String = "t") -> String {
        #"{"tokens":{"account_id":"\#(account)","refresh_token":"\#(token)"},"last_refresh":"\#(refreshed)"}"#
    }

    struct Rig {
        let p: LampDPaths
        let f: String
        let shared: String
        var ex: TaskExecutor
    }

    static func rig(_ body: String = "") -> Rig {
        let p = ExecutorSuite.home()
        let f = FakeCodex.folder("printf '%s' \"$CODEX_HOME\" > \"$(dirname \"$0\")/../codexhome\"\n" + body + "\n" + FakeCodex.passes("Done."))
        let shared = p.home + "/codex-shared"
        try? FileManager.default.createDirectory(atPath: shared, withIntermediateDirectories: true)
        _ = FileManager.default.createFile(atPath: shared + "/auth.json", contents: Data(auth(account: "acct-1", refreshed: "2026-12-01T08:00:00Z").utf8), attributes: [.posixPermissions: 0o600])
        _ = FileManager.default.createFile(atPath: shared + "/config.toml", contents: Data("model = \"gpt-5.4\"\n".utf8))
        var ex = ExecutorSuite.executor(p, ExecutorSuite.FakeLauncher(paths: p))
        ex.circuit()
        return Rig(p: p, f: f, shared: shared, ex: ex)
    }

    static func run(_ r: Rig, _ id: String, role: String = "qa") -> TaskResult? {
        let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
        setenv("PATH", r.f + "/bin:" + path, 1)
        defer { setenv("PATH", path, 1) }
        let spec = TaskSpec(id: id, adapter: .codex, folder: ExecutorSuite.folder(r.p), instructions: "Tidy.", configDir: r.shared)
        // The person let this role be run by Codex on this account (D262).
        let grants = AgentGrants(paths: r.p)
        if let grant = grants.grant(spec) { try? grants.keep(AgentGrants.subject(project: "shop", role: role), fingerprint: grant.fingerprint, words: grant.words, by: "person", now: Date()) }
        _ = r.ex.start(spec, origin: .auto, team: TaskRecord.TeamRef(project: "shop", role: role), now: Date())
        return r.ex.exec(id: id, run: 1, process: LiveTaskProcess(), claude: nil, home: r.p.home)
    }

    static let suite = TestSuite("lampd: a role's own CODEX_HOME (E-C7)", [
        TestCase("a role's Codex runs in its own home: the person's sign-in linked, their settings copied, its skills in it and no other role's") { t in
            // theirs: packages/adapters/codex-local/src/server/codex-home.ts#ensureSymlink at dadbc495 (auth.json linked to the shared home, config copied, skills/ injected)
            let r = rig()
            _ = SkillVerbSuite.new(r.p, "Audit", "audit", "Audit it.")
            t.expectEqual(SkillVerbSuite.run(r.p, ["skill", "assign", "--role", "shop/qa", "--mode", "add", "audit"]).code, 0)
            let result = run(r, "c1")
            t.expectEqual(result?.outcome, .pass, result?.failure?.detail ?? "")
            let home = CodexHomes(paths: r.p).home(project: "shop", role: "qa")
            t.expectEqual(FakeCodex.read(r.f, "codexhome"), home)
            t.expectEqual(try? FileManager.default.destinationOfSymbolicLink(atPath: home + "/auth.json"), r.shared + "/auth.json")
            t.expectEqual(FakeCodex.read(home, "config.toml"), "model = \"gpt-5.4\"\n")
            t.expect(FileManager.default.fileExists(atPath: home + "/skills/audit/SKILL.md"), "its skill, where Codex reads skills")
            t.expectEqual(result?.run?.skills, ["audit"])
            t.expectNil(result?.run?.skillsMissing)
            _ = run(r, "c2", role: "builder")
            let other = CodexHomes(paths: r.p).home(project: "shop", role: "builder")
            t.expectEqual(FakeCodex.read(r.f, "codexhome"), other)
            t.expectEqual((try? FileManager.default.contentsOfDirectory(atPath: other + "/skills")) ?? ["none"], [], "another role's skills are not its own")
        },
        TestCase("a newer sign-in of the same account that Codex wrote over the link is the person's when the run ends, 0600, and linked again") { t in
            // theirs: packages/adapters/codex-local/src/server/codex-auth-copyback.test.ts › copyBackCodexAuth › installs a strictly-newer same-account sandbox auth onto the host at 0600
            let newer = auth(account: "acct-1", refreshed: "2026-12-01T09:00:00Z", token: "n")
            let r = rig("rm -f \"$CODEX_HOME/auth.json\"; printf '%s' '\(newer)' > \"$CODEX_HOME/auth.json\"")
            t.expectEqual(run(r, "c1")?.outcome, .pass)
            t.expectEqual(FakeCodex.read(r.shared, "auth.json"), newer)
            let mode = (try? FileManager.default.attributesOfItem(atPath: r.shared + "/auth.json")[.posixPermissions] as? Int) ?? 0
            t.expectEqual(mode & 0o777, 0o600)
            let home = CodexHomes(paths: r.p).home(project: "shop", role: "qa")
            t.expectEqual(try? FileManager.default.destinationOfSymbolicLink(atPath: home + "/auth.json"), r.shared + "/auth.json")
        },
        TestCase("an older sign-in, another account's, an API key or one from the future does not take the person's place") { t in
            // theirs: packages/adapters/codex-local/src/server/codex-auth-copyback.test.ts › copyBackCodexAuth › keeps the host auth when the sandbox copy is not strictly newer
            // theirs: packages/adapters/codex-local/src/server/codex-auth-copyback.test.ts › copyBackCodexAuth › keeps the host auth on identity mismatch, kind mismatch, apikey, and unusable sandbox auth
            let host = Data(auth(account: "acct-1", refreshed: "2026-12-01T08:00:00Z").utf8)
            let now = ISO8601DateFormatter().date(from: "2026-12-01T10:00:00Z")!
            let table: [(String, CodexAuth.Decision)] = [
                (auth(account: "acct-1", refreshed: "2026-12-01T09:00:00Z"), .useSource),
                (auth(account: "acct-1", refreshed: "2026-12-01T08:00:00Z"), .keepDestination),
                (auth(account: "acct-1", refreshed: "2026-12-01T07:00:00Z"), .keepDestination),
                (auth(account: "acct-2", refreshed: "2026-12-01T09:00:00Z"), .keepDestination),
                (#"{"OPENAI_API_KEY":"k"}"#, .keepDestination),
                ("not json", .keepDestination),
                (auth(account: "acct-1", refreshed: "2026-12-01T10:30:00Z"), .implausible),
            ]
            for (source, expected) in table { t.expectEqual(CodexAuth.decide(source: Data(source.utf8), destination: host, now: now), expected, source) }
            t.expectEqual(CodexAuth.decide(source: host, destination: Data(#"{"OPENAI_API_KEY":"k"}"#.utf8), now: now), .keepDestination, "an API key is never replaced")
            let older = auth(account: "acct-0", refreshed: "2026-12-01T09:00:00Z")
            let r = rig("rm -f \"$CODEX_HOME/auth.json\"; printf '%s' '\(older)' > \"$CODEX_HOME/auth.json\"")
            _ = run(r, "c1")
            t.expectEqual(FakeCodex.read(r.shared, "auth.json"), String(decoding: host, as: UTF8.self), "another account's is not taken")
            t.expectEqual(try? FileManager.default.destinationOfSymbolicLink(atPath: CodexHomes(paths: r.p).home(project: "shop", role: "qa") + "/auth.json"), r.shared + "/auth.json")
        },
    ])
}
