import Foundation
import LampBoardCore
import TestKit

/// What a role's runs may do (E-E5, E-E31): Paperclip's cases,
/// packages/adapters/claude-local/src/server/permissions.test.ts and
/// packages/adapter-utils/src/local-process-sandbox.test.ts at dadbc495.
enum RunGrantSuite {
    static let base = ["-p", "--output-format", "stream-json", "--verbose", "--permission-mode", "acceptEdits", "--allowedTools", "Read,Write", "--resume", "s-1"]
    static func problem(_ grant: RunGrant) -> String? { grant.problem(home: "/home/dev") }

    static let suite = TestSuite("Run grants", [

        TestCase("E-E5: bypassing is asked as it is, and never made a list of tools on the way") { t in
            // theirs: packages/adapters/claude-local/src/server/permissions.test.ts › Claude full-auto permission args › ${name} requests full bypass for %j
            let skip = RunGrant(permissions: .skip).applied(to: base)
            t.expectEqual(skip, ["-p", "--output-format", "stream-json", "--verbose", "--resume", "s-1", "--dangerously-skip-permissions"])
            t.expect(!RunGrant().applied(to: base + ["--dangerously-skip-permissions"]).contains("--dangerously-skip-permissions"), "and with none of it, nothing brings it")
            t.expectEqual(RunGrant().applied(to: base), ["-p", "--output-format", "stream-json", "--verbose", "--resume", "s-1", "--permission-mode", "acceptEdits", "--allowedTools", "Read,Write"], "what it always was")
            t.expectEqual(RunGrant(tools: ["Bash(git log:*)", "Read"]).applied(to: base).last, "Read,Write,Bash(git log:*)", "beside them, each once")
            t.expectEqual(RunGrant(permissions: .plan).applied(to: base).suffix(2), ["--permission-mode", "plan"])
            t.expectEqual(RunGrant(permissions: .auto).applied(to: base).suffix(2), ["--permission-mode", "auto"])
            t.expectEqual(RunGrant(permissions: .list, tools: ["Read", "Bash(ls:*)"]).applied(to: base).suffix(4), ["--permission-mode", "dontAsk", "--allowedTools", "Read,Bash(ls:*)"])
            t.expectEqual(RunGrant(folders: ["/srv/data/../shared"]).applied(to: base).suffix(2), ["--add-dir", "/srv/shared"])
            t.expectEqual(RunGrant(permissions: .skip).applied(to: RunGrant(permissions: .skip).applied(to: base)), skip, "twice is once")
        },

        TestCase("Row 37: a lean run's sub-agents are taken away unless its grant names them; with everything granted, nothing is") { t in
            let lean = base + ClaudeSetup.arguments
            func refused(_ out: [String]) -> String? { out.firstIndex(of: "--disallowedTools").map { out[$0 + 1] } }
            t.expectEqual(refused(RunGrant().applied(to: lean)), "Task,Agent,Workflow")
            t.expectEqual(refused(RunGrant(tools: ["Task"]).applied(to: lean)), "Agent,Workflow")
            t.expectEqual(refused(RunGrant(permissions: .list, tools: ["Read", "Task", "Agent", "Workflow"]).applied(to: lean)), nil)
            t.expectEqual(refused(RunGrant(permissions: .skip).applied(to: lean)), nil, "skip is everything")
            t.expectEqual(RunGrant().applied(to: RunGrant().applied(to: lean)), RunGrant().applied(to: lean), "twice is once")
            t.expect(RunGrant().applied(to: lean).contains("--setting-sources"), "the sources stay")
        },

        TestCase("E-E5, E-E8: what cannot be given is refused before it reaches a command line") { t in
            t.expectNil(problem(RunGrant()))
            t.expectNil(problem(RunGrant(permissions: .list, tools: ["Bash(npm run test:*)", "mcp__notes__read"], folders: ["/srv/shared", "/home/dev/work/shop"], mcp: ["notes", "Git Hub.1"], confine: .folder)))
            for tool in ["--dangerously-skip-permissions", "Read,Write", "Re\nad", " ", "*", "*(x)"] { t.expect(problem(RunGrant(permissions: .list, tools: [tool])) != nil, tool) }
            t.expectEqual(problem(RunGrant(permissions: .list)), "a list of no tools is nothing: name them")
            for mode in [RunGrant.Permissions.skip, .plan, .auto] { t.expect(problem(RunGrant(permissions: mode, tools: ["Read"])) != nil, mode.rawValue) }
            for folder in ["shared", "/", "/home", "/home/dev", "/home/dev/", "/home/dev/work/../../dev", "/home/dev/.claude", "/home/dev/.claude/projects", "/home/dev/.ssh", "/home/dev/.local/state/lampd/skills", "/srv/a\u{7}b", ""] {
                t.expect(problem(RunGrant(folders: [folder])) != nil, folder)
            }
            for name in ["", "-x", "a/b", "a\"b", "a\nb", String(repeating: "a", count: 65)] { t.expect(problem(RunGrant(mcp: [name])) != nil, name) }
            t.expectNil(problem(RunGrant(mcp: [])), "none is a choice")
            t.expectEqual(RunGrant(permissions: .list, tools: ["Read"], folders: ["/srv/a"], mcp: [], confine: .folder).line, "list (Read); also in /srv/a; no MCP server; writes only there")
            t.expectEqual(RunGrant().line, "edits")
        },

        TestCase("E-E31: a fresh root, its folder to write in, the rest to read or not there") { t in
            let there: Set<String> = ["/bin", "/lib", "/usr", "/etc/hosts", "/etc/ssl", "/opt/agent/bin", "/opt/agent/lib", "/work/shop", "/work/shop/vendor", "/srv/shared", "/home/dev/.claude"]
            func args(_ c: RunConfinement, tool: String = "/opt/agent/bin/claude", at: String = "/work/shop") throws -> [String] {
                try c.arguments(tool: tool, directory: at, exists: { there.contains($0) }, link: { $0 == "/bin" || $0 == "/lib" ? "/usr" + $0 : $0 == "/opt/agent/bin/claude" ? "/opt/agent/lib/cli" : nil })
            }
            // theirs: packages/adapter-utils/src/local-process-sandbox.test.ts › local process sandbox › builds a fresh-root bubblewrap command with workspace access
            let c = RunConfinement(folder: "/work/shop", paths: [.init("/srv/shared", writable: true), .init("/home/dev/.claude", writable: true), .init("/work/shop/vendor", writable: false), .init("/not/there", writable: true)])
            let made = (try? args(c)) ?? []
            // theirs: packages/adapter-utils/src/local-process-sandbox.ts#buildLocalProcessSandboxSpawnTarget at dadbc495 (its first five words)
            t.expectEqual(made.prefix(5), ["--die-with-parent", "--new-session", "--unshare-pid", "--unshare-ipc", "--unshare-uts"], "processes, IPC, name and session of its own")
            t.expectEqual(made.dropFirst(5).prefix(8), ["--tmpfs", "/", "--proc", "/proc", "--dev", "/dev", "--tmpfs", "/tmp"])
            t.expectEqual(made.suffix(4), ["--chdir", "/work/shop", "--", "/opt/agent/bin/claude"])
            func has(_ words: [String]) -> Bool { (0...(made.count - words.count)).contains { Array(made[$0..<($0 + words.count)]) == words } }
            for words in [["--symlink", "usr/bin", "/bin"], ["--symlink", "usr/lib", "/lib"], ["--ro-bind", "/usr", "/usr"], ["--ro-bind", "/etc/ssl", "/etc/ssl"], ["--ro-bind", "/opt/agent/bin", "/opt/agent/bin"],
                          ["--ro-bind", "/opt/agent/lib", "/opt/agent/lib"], ["--bind", "/work/shop", "/work/shop"], ["--bind", "/srv/shared", "/srv/shared"], ["--bind", "/home/dev/.claude", "/home/dev/.claude"],
                          ["--dir", "/home"], ["--dir", "/home/dev"], ["--dir", "/work"]] { t.expect(has(words), words.joined(separator: " ")) }
            for word in ["/not/there", "/lib64", "/home/dev/.ssh", "--share-net"] { t.expect(!made.contains(word), word) }
            t.expect(!has(["--bind", "/usr", "/usr"]) && !has(["--bind", "/", "/"]) && !has(["--ro-bind", "/", "/"]), "nothing of the system to write, nor all of it to read")
            t.expectEqual(made.filter { $0 == "/work/shop" }.count, 3, "once, and where it starts")
            let shop = made.firstIndex(of: "/work/shop") ?? -1, vendor = made.firstIndex(of: "/work/shop/vendor") ?? -1
            t.expect(shop < vendor && made[vendor - 1] == "--ro-bind", "what is inside it comes after it, or it would be covered")
            // theirs: packages/adapter-utils/src/local-process-sandbox.test.ts › local process sandbox › binds a confined absolute alias to the synchronized workspace
            do { _ = try args(c, at: "/work/other"); t.fail("outside") } catch { t.expectEqual("\(error)", "/work/other is not inside /work/shop") }
            do { _ = try args(c, at: "/work/shop/../other"); t.fail("outside") } catch { t.expectEqual("\(error)", "/work/other is not inside /work/shop") }
            do { _ = try args(c, at: "/work/shopping"); t.fail("a name that begins the same") } catch { t.expect("\(error)".contains("is not inside"), "\(error)") }
            do { _ = try args(RunConfinement(folder: "shop")); t.fail("relative") } catch { t.expectEqual("\(error)", "«shop» is not an absolute path") }
        },
    ])
}
