import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// Signing Claude Code in from the app (E-N3): `claude /login` on a terminal of its own, here a
/// stand-in that asks and answers as Claude Code 2.1.333 does (its words read off the real one).
enum LoginSuite {
    static let page = "https://claude.ai/oauth/authorize?z-abcdefghijklmnopqrstuvwxyz012345"

    /// A `claude` that asks for a theme and a method, shows the page, and takes one good code.
    static func standIn(_ root: String) -> String {
        let bin = root + "/bin"
        try? FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
        let script = """
        #!/bin/sh
        echo "$@" > "\(root)/args"
        echo "Choose the text style that looks best with your terminal"; read a
        echo "Select login method:"; read b
        printf '\\033]8;id=x;\(page)\\007\(page)\\033]8;;\\007\\n'
        echo "Paste code here if prompted"; read code
        if [ "$code" = "good-code-123" ]; then mkdir -p "$CLAUDE_CONFIG_DIR"; echo '{}' > "$CLAUDE_CONFIG_DIR/.credentials.json"; echo "Login successful"; else echo "OAuth error: invalid_grant"; fi
        sleep 60
        """
        _ = FileManager.default.createFile(atPath: bin + "/claude", contents: Data(script.utf8), attributes: [.posixPermissions: 0o755])
        return bin + "/claude"
    }

    static func rig() -> (root: String, sessions: LoginSessions) {
        let root = NSTemporaryDirectory() + "login-\(UUID().uuidString)"
        let claude = standIn(root)
        return (root, LoginSessions(environment: ["HOME": root, "PATH": "/usr/bin:/bin", "CLAUDE_CONFIG_DIR": root + "/cfg", "CLAUDECODE": "1"], claude: { claude }))
    }

    static func alive(_ root: String) -> Bool { AcpRunSuite.alive(root + "/bin/claude") }

    static let suite = TestSuite("lampd: Claude Code signed in from the app (E-N3)", [
        TestCase("the page is the provider's own, read from the hyperlink or the text; anything else is no page") { t in
            // theirs: packages/adapters/claude-local/src/server/setup-token-parse.ts#parseSetupTokenUrl at dadbc495
            t.expectEqual(ClaudeLogin.url(in: "\u{1B}]8;id=1;\(page)\u{07}\u{1B}[38;5;246mhttps://claude.ai/oauth/auth\u{1B}]8;;\u{07}"), page)
            t.expectEqual(ClaudeLogin.url(in: "Use the URL below to sign in\n\u{1B}[2G\(page)\n"), page)
            let long = "https://claude.ai/oauth/authorize?code=true&client_id=abc&response_type=code&redirect_uri=https%3A%2F%2Fplatform.claude.com%2Foauth%2Fcode%2Fcallback&scope=user%3Ainference&code_challenge=x&code_challenge_method=S256&state=y"
            t.expectEqual(ClaudeLogin.url(in: long), long)
            for bad in ["https://evil.example.com/oauth/authorize?z-abcdefghijklmnopqrstuvwxyz",
                        "http://claude.ai/oauth/authorize?z-abcdefghijklmnopqrstuvwxyz",
                        "https://user@claude.ai/oauth/authorize?z-abcdefghijklmnopqrstuvwxyz",
                        "https://claude.ai/other?z-abcdefghijklmnopqrstuvwxyz",
                        "https://claude.ai/oauth/authorize?client_id=a&next=https://evil.example.com",
                        "https://claude.ai/oauth/authorize?redirect_uri=https%3A%2F%2Fevil.example.com",
                        "https://claude.ai/oauth/authorize"] {
                t.expectNil(ClaudeLogin.url(in: bad), bad)
                t.expectNil(ClaudeLogin.safe(bad), bad)
            }
            t.expect(ClaudeLogin.isCode("abc-DEF_123#state"))
            t.expect(!ClaudeLogin.isCode("sk-ant-oat01-abcdefgh"), "a key is not a code")
            t.expect(!ClaudeLogin.isCode("two words here"))
        },
        TestCase("started, its questions answered with their default, the page sent; a wrong code refused; a good one, and Claude Code writes its own file; nothing is left") { t in
            let (root, sessions) = rig()
            defer { sessions.close(); try? FileManager.default.removeItem(atPath: root) }
            let first = sessions.answer(LoginAsk(.start))
            t.expectEqual(first.state, .open, first.words)
            t.expectEqual(first.url, page)
            t.expectEqual(FakeCodex.read(root, "args"), "/login\n")
            t.expectEqual(sessions.answer(LoginAsk(.code, session: first.session, code: "sk-ant-oat01-secret")).state, .open, "a key is never typed in")
            let wrong = sessions.answer(LoginAsk(.code, session: first.session, code: "bad-code-456"))
            t.expectEqual(wrong.state, .failed)
            t.expect(RunMailSuite.until(5) { !alive(root) }, "the refused session is reaped")
            let again = sessions.answer(LoginAsk(.start))
            let done = sessions.answer(LoginAsk(.code, session: again.session, code: "good-code-123"))
            t.expectEqual(done.state, .signedIn, done.words)
            t.expect(FileManager.default.fileExists(atPath: root + "/cfg/.credentials.json"), "Claude Code's own file, written by it")
            t.expect(!done.words.contains("good-code-123") && done.url == nil, "nothing secret comes back")
            t.expect(RunMailSuite.until(5) { !alive(root) }, "nothing is left")
        },
        TestCase("cancelled, or its link closed: the terminal is ended; a code for a session that is over is refused") { t in
            let (root, sessions) = rig()
            defer { try? FileManager.default.removeItem(atPath: root) }
            let open = sessions.answer(LoginAsk(.start))
            t.expectEqual(sessions.answer(LoginAsk(.cancel, session: open.session)).state, .cancelled)
            t.expect(RunMailSuite.until(5) { !alive(root) })
            t.expectEqual(sessions.answer(LoginAsk(.code, session: open.session, code: "good-code-123")).state, .failed)
            _ = sessions.answer(LoginAsk(.start))
            t.expect(alive(root))
            sessions.close()
            t.expect(RunMailSuite.until(5) { !alive(root) }, "the link's end ends it")
            t.expect(!FileManager.default.fileExists(atPath: root + "/cfg/.credentials.json"))
        },
        CrewSuite.with("through the binary: the Mac's link starts it and gets the page; an agent's shell gets nothing") { t, c in
            let claude = standIn(c.home + "/login")
            let env = ["PATH": (claude as NSString).deletingLastPathComponent + ":/usr/bin:/bin", "CLAUDE_CONFIG_DIR": c.home + "/login/cfg"]
            guard let line = MacNodeLink.encode(MacToNode(crew: CrewAsk(.login, project: "shop", text: "start"), at: Date())) else { return t.fail("no line") }
            let answers = CrewSuite.lines(c, line, environment: env, until: { $0.contains { $0.crew != nil } }).compactMap(\.crew)
            t.expectEqual(answers.first?.login?.url, page, "\(answers)")
            t.expectEqual(answers.first?.ok, true)
            t.expect(RunMailSuite.until(5) { !alive(c.home + "/login") }, "the link closed, the terminal ended")
            let agent = CrewSuite.lines(c, line, environment: env.merging(CrewSuite.agent) { $1 }, until: { $0.contains { $0.crew != nil } }, within: 4).compactMap(\.crew)
            t.expect(agent.allSatisfy { $0.login == nil && $0.ok == false }, "an agent's shell starts no sign-in: \(agent)")
            t.expect(!alive(c.home + "/login"))
        },
    ])
}
