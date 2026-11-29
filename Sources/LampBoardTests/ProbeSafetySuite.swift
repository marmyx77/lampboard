import Foundation
import LampBoardCore
import TestKit

/// T-L14: which program a test runs, with which variables, and what may be said
/// of it. Paperclip's probe-diagnostics.test.ts and probe-env.test.ts, case by case.
enum ProbeSafetySuite {

    typealias Link = SafeLoginURL

    static func child(_ role: [String: String], _ trusted: [String: String] = ["PATH": "/trusted"]) -> [String: String] {
        ProbeEnvironment.child(role: role, trusted: trusted)
    }

    static func diagnostics(_ name: String, _ body: @escaping (Assertions) -> Void) -> TestCase { TestCase("probe-diagnostics.test.ts " + name, body) }
    static func env(_ name: String, _ body: @escaping (Assertions) -> Void) -> TestCase { TestCase("probe-env.test.ts " + name, body) }

    static let suite = TestSuite("ProbeSafety", links + words + environment)

    static let links: [TestCase] = [
        diagnostics(":10 accepts an allowlisted https Claude host with no query or fragment") { t in
            t.expectEqual(Link.normalized("https://claude.ai/login"), "https://claude.ai/login")
        },
        diagnostics(":14 accepts an allowlisted Anthropic subdomain") { t in
            t.expectEqual(Link.normalized("https://console.anthropic.com/login"), "https://console.anthropic.com/login")
        },
        diagnostics(":20 rejects a URL with a query") { t in
            t.expectNil(Link.normalized("https://claude.ai/login?token=secret"))
        },
        diagnostics(":24 rejects a URL with a fragment") { t in
            t.expectNil(Link.normalized("https://claude.ai/login#access_token=secret"))
        },
        diagnostics(":28 rejects a non-https URL") { t in t.expectNil(Link.normalized("http://claude.ai/login")) },
        diagnostics(":32 rejects a non-allowlisted host") { t in t.expectNil(Link.normalized("https://evil.example.com/claude-login")) },
        diagnostics(":36 rejects a look-alike host that only ends with the brand word") { t in
            t.expectNil(Link.normalized("https://claude.ai.evil.com/login"))
            t.expectNil(Link.normalized("https://notclaude.ai/login"))
            t.expectNil(Link.normalized("https://evil.example.com%2Fclaude.ai/login"), "a host written with an escape")
        },
        diagnostics(":41 rejects a URL that embeds credentials or a port") { t in
            t.expectNil(Link.normalized("https://user:pass@claude.ai/login"))
            t.expectNil(Link.normalized("https://claude.ai:8443/login"))
        },
        diagnostics(":46 returns null for empty or malformed input") { t in
            t.expectNil(Link.normalized(nil))
            t.expectNil(Link.normalized(""))
            t.expectNil(Link.normalized("not a url"))
        },
        diagnostics(":54 names a safe login URL in the hint") { t in
            t.expectEqual(Link.hint("https://claude.ai/login"), "Run `claude login` and complete sign-in at https://claude.ai/login, then retry.")
        },
        diagnostics(":60 falls back to the fixed hint for an unsafe URL") { t in
            t.expectEqual(Link.hint("https://evil.example.com/claude-login?leak=secret"), "Run `claude login` in this environment, then retry the probe.")
        },
        diagnostics(":66 falls back to the fixed hint for a null URL") { t in
            t.expectEqual(Link.hint(nil), "Run `claude login` in this environment, then retry the probe.")
        },
        TestCase("a link is taken out of the agent's words without the punctuation around it, the provider's first") { t in
            t.expectEqual(Link.found(in: "see https://example.com/x, then https://claude.ai/login."), "https://claude.ai/login")
            t.expectEqual(Link.found(in: "open https://example.com/x now"), "https://example.com/x")
            t.expectNil(Link.found(in: "no link here"))
        },
    ]

    struct Boom: Error {}
    struct Odd: Error {}

    static let words: [TestCase] = [
        diagnostics(":74 returns the constructor name for an Error") { t in
            t.expectEqual(ProbeDiagnostic.errorName(Boom()), "Boom")
            t.expectEqual(ProbeDiagnostic.errorName(Odd()), "Odd")
        },
        diagnostics(":79 returns null for a non-Error value") { t in
            t.expectNil(ProbeDiagnostic.errorName("a raw secret string"))
            t.expectNil(ProbeDiagnostic.errorName(nil))
            t.expectNil(ProbeDiagnostic.errorName(["message": "opaque"]))
        },
        diagnostics(":87 logs only the fixed context and the allowlisted classification") { t in
            t.expectEqual(ProbeDiagnostic("probe failed", .authRequired).line, "probe failed: auth_required")
        },
        diagnostics(":97 adds a finite exit code as a structured field") { t in
            t.expectEqual(ProbeDiagnostic("probe failed", .nonzeroExit, exitCode: 3).line, "probe failed: nonzero_exit, exit 3")
        },
        diagnostics(":107 drops a null or non-finite exit code") { t in
            t.expectEqual(ProbeDiagnostic("probe failed", .nonzeroExit, exitCode: nil).line, "probe failed: nonzero_exit")
            t.expectEqual(ProbeDiagnostic("probe failed", .nonzeroExit, exitCode: .nan).line, "probe failed: nonzero_exit")
            t.expectEqual(ProbeDiagnostic("probe failed", .nonzeroExit, exitCode: .infinity).line, "probe failed: nonzero_exit")
        },
        diagnostics(":117 sanitizes the error class to an identifier and bounds its length") { t in
            let crafted = ProbeDiagnostic("probe failed", .spawnError,
                                          errorName: "MARKER-LEAK http://user:pass@proxy.internal:8080/path?t=" + String(repeating: "x", count: 200))
            let name = crafted.errorName ?? ""
            t.expect(!name.isEmpty && name.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "$" }, name)
            t.expect(name.count <= 64, "\(name.count)")
            for mark in ["-", ":", "/"] { t.expect(!crafted.line.dropFirst("probe failed:".count).contains(mark), mark) }
        },
        diagnostics(":136 drops an empty or non-string error class") { t in
            t.expectEqual(ProbeDiagnostic("probe failed", .spawnError, errorName: nil).line, "probe failed: spawn_error")
            t.expectEqual(ProbeDiagnostic("probe failed", .spawnError, errorName: "***").line, "probe failed: spawn_error")
        },
    ]

    static let environment: [TestCase] = [
        env(":26 resolves claude from the trusted PATH and ignores the caller PATH") { t in
            let hostile = ["PATH": "/hostile/bin", "Path": "/hostile/bin", "command": "/tmp/evil/claude"]
            let command = ProbeEnvironment.executable("claude", trusted: ["PATH": "/trusted"]) { ["/trusted/claude", "/hostile/bin/claude"].contains($0) }
            t.expectEqual(command, "/trusted/claude")
            t.expectEqual(child(hostile)["PATH"], "/trusted", "the trusted one, never the role's")
            t.expectNil(child(hostile)["Path"])
            t.expectNil(ProbeEnvironment.executable("/tmp/evil/claude", trusted: ["PATH": "/trusted"]) { _ in true }, "a path is not a program's name")
            t.expectNil(ProbeEnvironment.executable("claude", trusted: ["PATH": ".:bin"]) { _ in true }, "a relative folder would run what the project holds")
        },
        env(":37 returns a null command when the trusted PATH holds no claude") { t in
            t.expectNil(ProbeEnvironment.executable("claude", trusted: ["PATH": "/trusted"]) { _ in false })
        },
        env(":47 keeps the allowlisted Claude, auth, and Bedrock values") { t in
            let given = ["ANTHROPIC_API_KEY": "api-key-value", "CLAUDE_CODE_OAUTH_TOKEN": "oauth-token-value", "CLAUDE_CODE_USE_BEDROCK": "1",
                         "ANTHROPIC_BEDROCK_BASE_URL": "https://bedrock.example", "AWS_ACCESS_KEY_ID": "aws-key",
                         "AWS_SECRET_ACCESS_KEY": "aws-secret", "AWS_REGION": "us-east-1", "CLAUDE_CONFIG_DIR": "/managed/config"]
            let built = child(given)
            for (key, value) in given { t.expectEqual(built[key], value, key) }
            t.expectEqual(child(["anthropic_api_key": "lower"])["ANTHROPIC_API_KEY"], "lower", "a key in another case is the same key")
        },
        env(":72 drops hostile loader, PATH, shell-startup, and Windows interpreter keys") { t in
            let hostile = ["PATH": "/hostile/bin", "Path": "/hostile/bin", "PATHEXT": ".EVIL", "LD_PRELOAD": "/hostile/lib/evil.so",
                           "LD_LIBRARY_PATH": "/hostile/lib", "DYLD_INSERT_LIBRARIES": "/hostile/lib/evil.dylib",
                           "DYLD_LIBRARY_PATH": "/hostile/lib", "NODE_OPTIONS": "--require /hostile/evil.js", "ENV": "/hostile/profile",
                           "BASH_ENV": "/hostile/bashrc", "SystemRoot": "C:\\hostile", "WINDIR": "C:\\hostile", "ComSpec": "C:\\hostile\\evil.exe"]
            let built = child(hostile, ["PATH": "/trusted", "LD_PRELOAD": "/host/lib.so", "NODE_OPTIONS": "--inspect", "HOME": "/home/dev"])
            for key in built.keys where key != "PATH" {
                t.expect(!["PATHEXT", "LD_PRELOAD", "LD_LIBRARY_PATH", "DYLD_INSERT_LIBRARIES", "DYLD_LIBRARY_PATH", "NODE_OPTIONS", "ENV",
                           "BASH_ENV", "SYSTEMROOT", "WINDIR", "COMSPEC"].contains(key.uppercased()), key)
            }
            t.expect(!built.values.contains { $0.contains("hostile") }, "no hostile value")
            t.expectEqual(built["HOME"], "/home/dev")
            // What the child would inherit and is not named is taken away.
            let over = ProbeEnvironment.overrides(built, inherited: ["LD_PRELOAD": "x", "CLAUDECODE": "1", "HOME": "/home/dev"])
            t.expectEqual(over["LD_PRELOAD"], .some(nil))
            t.expectEqual(over["CLAUDECODE"], .some(nil))
            t.expectEqual(over["HOME"], "/home/dev")
        },
        env(":111 takes proxy values only from the trusted env, never from the caller") { t in
            let built = child(["HTTP_PROXY": "http://caller-proxy:8080", "HTTPS_PROXY": "http://caller-proxy:8443",
                               "http_proxy": "http://caller-proxy-lower:8080", "NO_PROXY": "caller.example"],
                              ["PATH": "/trusted", "HTTPS_PROXY": "http://trusted-proxy:8443"])
            t.expectEqual(built["HTTPS_PROXY"], "http://trusted-proxy:8443")
            for key in ["HTTP_PROXY", "http_proxy", "NO_PROXY"] { t.expectNil(built[key], key) }
            t.expect(!built.values.contains { $0.contains("caller-proxy") })
        },
        env(":132 forwards no proxy variable when the trusted env has none") { t in
            let built = child(["HTTP_PROXY": "http://caller-proxy:8080", "https_proxy": "http://caller:8443"])
            t.expect(!built.keys.contains { $0.uppercased().contains("PROXY") })
        },
    ]
}

extension Assertions {
    /// A condition whose line says it all.
    func expect(_ condition: Bool, file: StaticString = #filePath, line: UInt = #line) {
        expect(condition, "expected true", file: file, line: line)
    }
}
