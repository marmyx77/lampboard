import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The manual against the real parser, and its delivery into a run: the real `lampd`,
/// a fake `claude` that has only the skill (D236).
enum AgentSkillSuite {

    /// A command of the manual the parser takes, or the sentence of why not. A mention
    /// with no options (`lampd item say`) is a verb's name, and must be one.
    static func problem(_ command: String) -> String? {
        let words = Array(ManualText.words(command).dropFirst()).map { $0 == "…" ? "x" : $0 }.filter { $0 != "--" && $0 != "--help" }
        guard let (verb, rest) = LampDArguments.find(words) else {
            let family = LampDArguments.verbs.contains { $0.path[0] == words.first }
            return family && words.count == 1 ? nil : "no such verb: \(command)"
        }
        if rest.isEmpty { return nil }
        switch LampDArguments.check(words) {
        case .run: return nil
        case .refused(let why, _): return "\(command) — \(verb.path): \(why.prefix(90))"
        }
    }

    static func paths(_ home: String) -> LampDPaths { LampDPaths.current(environment: ["HOME": home, "LAMPBOARD_HOME": home]) }

    static func home() -> String {
        let home = NSTemporaryDirectory() + "skill-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: home, withIntermediateDirectories: true)
        return home
    }

    final class Inner: TaskProcess {
        var seen: [TaskInvocation] = []
        var lines: [String] = []
        func run(_ invocation: TaskInvocation, deadline: TimeInterval, line: @escaping (String) -> Bool) throws -> TaskProcessOutput {
            seen.append(invocation)
            for text in lines { _ = line(text) }
            return TaskProcessOutput(status: 0, stdout: lines.joined(separator: "\n"), stderr: "")
        }
    }

    static func invocation(resume: String? = nil) -> TaskInvocation {
        TaskInvocation(tool: "/usr/bin/claude", arguments: ["-p", "--output-format", "stream-json", "--allowedTools", "Read,Edit"]
                        + (resume.map { ["--resume", $0] } ?? []), directory: "/tmp", environment: ["PATH": "/usr/bin"], input: Data("Do it.".utf8))
    }

    static let session = "0f9a1b2c-3d4e-4f50-8a61-72839405a6b7"

    static let suite = TestSuite("lampd: the agents' skill", [

        TestCase("every lampd command in the manual is one the binary takes; a verb that is not there is seen") { t in
            let commands = ManualText.commands(AgentManual.text) + ManualText.commands("```\n" + ItemFormat.examples + "\n```")
            t.expect(commands.count > 40, "only \(commands.count) found: the reader has gone blind")
            for command in commands { if let why = problem(command) { t.fail(why) } }
            for bad in ["lampd item frobnicate --item x", "lampd item show --item <id> --loud", "lampd watch"] {
                t.expect(problem(bad) != nil, bad)
            }
        },

        TestCase("the commands it teaches an agent are the table's, without the person's own") { t in
            let verbs = Set(LampDArguments.verbs.map { $0.path.joined(separator: " ") })
            t.expectEqual(AgentCommands.notTheirs.subtracting(verbs).sorted(), [], "each names a verb there is")
            for mine in ["item new", "item show", "item withdraw", "item stats", "skill", "task list"] { t.expect(AgentCommands.text.contains("lampd \(mine)"), mine) }
            for yours in ["item answer", "item settle", "lampd stop", "lampd resume", "lampd away", "item close"] {
                t.expect(!AgentCommands.text.contains(yours), yours)
            }
            for tool in AgentCommands.allowed where tool.hasPrefix("Bash(lampd item ") {
                let verb = "item " + tool.dropFirst("Bash(lampd item ".count).dropLast(3)
                t.expect((verbs.contains(verb) || verbs.contains { $0.hasPrefix(verb + " ") }) && !AgentCommands.notTheirs.contains(verb), tool)
            }
        },

        TestCase("written once a version, read-only, put back when it was changed; two at once are one") { t in
            let home = home()
            defer { try? FileManager.default.removeItem(atPath: home) }
            let skill = AgentSkill(paths: paths(home))
            guard let folder = try? skill.materialise() else { return t.fail("not written") }
            let file = AgentSkill.inside(folder) + "/SKILL.md"
            let made = (try? FileManager.default.attributesOfItem(atPath: file)) ?? [:]
            t.expectEqual((made[.posixPermissions] as? NSNumber)?.intValue, 0o444)
            t.expectEqual(try? skill.materialise(), folder)
            let again = (try? FileManager.default.attributesOfItem(atPath: file)) ?? [:]
            t.expectEqual(made[.systemFileNumber] as? NSNumber, again[.systemFileNumber] as? NSNumber, "not written twice")
            try? FileManager.default.removeItem(atPath: file)
            try? Data("other words".utf8).write(to: URL(fileURLWithPath: file))
            _ = try? skill.materialise()
            t.expectEqual(FileManager.default.contents(atPath: file), skill.files.first.map { Data($0.text.utf8) })
            DispatchQueue.concurrentPerform(iterations: 8) { n in
                _ = try? AgentSkill(paths: paths(home), files: [.init(path: "SKILL.md", text: "two at once")]).materialise()
            }
            let left = (try? FileManager.default.contentsOfDirectory(atPath: home + "/.local/share/lampboard/skill")) ?? []
            t.expectEqual(left.count, 2, "\(left): no draft is left")
        },

        TestCase("heartbeat-runtime-skills :151: a new run takes changed words, one taken up again keeps its version") { t in
            let home = home()
            defer { try? FileManager.default.removeItem(atPath: home) }
            let one = AgentSkill(paths: paths(home), files: [.init(path: "SKILL.md", text: "one")])
            let two = AgentSkill(paths: paths(home), files: [.init(path: "SKILL.md", text: "two")])
            let inner = Inner()
            inner.lines = [#"{"type":"system","subtype":"init","session_id":"\#(session)"}"#]
            _ = try? SkilledProcess(inner, skill: one, selfPath: nil) { _ in }.run(invocation(), deadline: 1) { _ in false }
            _ = try? SkilledProcess(inner, skill: two, selfPath: nil) { _ in }.run(invocation(resume: session), deadline: 1) { _ in false }
            _ = try? SkilledProcess(inner, skill: two, selfPath: nil) { _ in }.run(invocation(), deadline: 1) { _ in false }
            let given = inner.seen.map { ($0.arguments.last.map { ($0 as NSString).lastPathComponent }) ?? "" }
            t.expectEqual(given, [one.version, one.version, two.version])
        },

        TestCase("heartbeat-runtime-skills :196: two conversations on two versions, each its own") { t in
            let home = home()
            defer { try? FileManager.default.removeItem(atPath: home) }
            let skills = ["one", "two"].map { AgentSkill(paths: paths(home), files: [.init(path: "SKILL.md", text: $0)]) }
            let ids = [session, "1f9a1b2c-3d4e-4f50-8a61-72839405a6b7"]
            for (skill, id) in zip(skills, ids) {
                let inner = Inner()
                inner.lines = [#"{"type":"system","session_id":"\#(id)"}"#]
                _ = try? SkilledProcess(inner, skill: skill, selfPath: nil) { _ in }.run(invocation(), deadline: 1) { _ in false }
            }
            for (skill, id) in zip(skills, ids) {
                t.expectEqual(try? skills[1].folder(resuming: id), skill.folder(skill.version))
                let text = FileManager.default.contents(atPath: AgentSkill.inside(skill.folder(skill.version)) + "/SKILL.md")
                t.expectEqual(text.map { String(decoding: $0, as: UTF8.self) }, skill.files[0].text)
            }
            try? FileManager.default.removeItem(atPath: skills[0].folder(skills[0].version))
            t.expectEqual(try? skills[1].folder(resuming: ids[0]), skills[1].folder(skills[1].version), "a version no longer here is not mounted")
        },

        TestCase("a manual that cannot be written is said, and the run goes on as it was") { t in
            let home = home()
            defer { try? FileManager.default.removeItem(atPath: home) }
            try? FileManager.default.createDirectory(atPath: home + "/.local/share", withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: home + "/.local/share/lampboard", contents: Data())
            let inner = Inner()
            var said: [String] = []
            let out = try? SkilledProcess(inner, skill: AgentSkill(paths: paths(home)), selfPath: nil) { said.append($0) }.run(invocation(), deadline: 1) { _ in false }
            t.expectEqual(out?.status, 0)
            t.expectEqual(inner.seen, [invocation()])
            t.expect(said.first?.contains("manual is not in this run") == true, "\(said)")
        },

        TestCase("what changes in a run: the folder, the tools, the search path; the contract on a fresh one only") { t in
            let process = SkilledProcess(Inner(), skill: AgentSkill(paths: paths("/h")), selfPath: "/opt/l/lampd") { _ in }
            let fresh = process.equipped(invocation(), folder: "/h/skill/v1")
            t.expectEqual(Array(fresh.arguments.suffix(2)), ["--add-dir", "/h/skill/v1"])
            t.expect(fresh.arguments.contains { $0.hasPrefix("Read,Edit,Bash(lampd item new:*),") }, "\(fresh.arguments)")
            t.expectEqual(fresh.environment["PATH"] ?? nil, "/opt/l:/usr/bin")
            let text = String(decoding: fresh.input, as: UTF8.self)
            t.expect(text.hasPrefix("Do it.") && text.contains("## The contract"), "the work first")
            t.expectEqual(process.equipped(invocation(resume: session), folder: "/h/skill/v1").input, Data("Do it.".utf8))
            let other = TaskInvocation(tool: "/bin/agent", arguments: [], directory: "/tmp", environment: [:], input: Data("{}".utf8))
            let told = process.equipped(other, folder: "/h/skill/v1")
            t.expectEqual(told.arguments, [])
            t.expectEqual(told.input, Data("{}".utf8), "another agent's input is the spec")
            t.expectEqual(told.environment["LAMPBOARD_SKILL"] ?? nil, "/h/skill/v1/.claude/skills/lampboard")
        },

        TestCase("claude-local-skill-sync :46: listing the skills touches nothing of the person's own") { t in
            guard let lampd = RealLampD(t) else { return }
            let own = lampd.home + "/.claude/skills/mine"
            try? FileManager.default.createDirectory(atPath: own, withIntermediateDirectories: true)
            try? Data("---\nname: mine\n---\n".utf8).write(to: URL(fileURLWithPath: own + "/SKILL.md"))
            try? FileManager.default.createDirectory(atPath: lampd.home + "/.claude/skills/not-one", withIntermediateDirectories: true)
            let before = try? FileManager.default.subpathsOfDirectory(atPath: lampd.home + "/.claude")
            let entries = try? JSONDecoder().decode([SkillSelection.Entry].self, from: Data(lampd.run(["skill", "list"]).out.utf8))
            t.expectEqual(entries?.map { "\($0.key) \($0.state.rawValue) \($0.readOnly == true)" }, ["lampboard configured false", "mine external true"])
            t.expectEqual(try? FileManager.default.subpathsOfDirectory(atPath: lampd.home + "/.claude"), before)
        },

        TestCase("skill-utils :240, :573 and :591: the run's skill folder holds the operational skill and nothing else") { t in
            guard let lampd = RealLampD(t) else { return }
            let path = lampd.run(["skill", "path"]).out.trimmed
            t.expect(path.hasSuffix("/.claude/skills/lampboard"), path)
            let around = (path as NSString).deletingLastPathComponent
            t.expectEqual(try? FileManager.default.contentsOfDirectory(atPath: around), ["lampboard"])
            t.expectEqual((try? FileManager.default.subpathsOfDirectory(atPath: path))?.sorted(),
                          ["SKILL.md", "references", "references/commands.md", "references/examples.md", "references/tasks.md", "references/teams.md"])
            let printed = lampd.run(["skill"]).out
            let written = FileManager.default.contents(atPath: path + "/SKILL.md").map { String(decoding: $0, as: UTF8.self) } ?? ""
            t.expect(printed == written + "\n", "printed \(printed.count), written \(written.count)")
            t.expectEqual(lampd.run(["skill", "--reference", "nope"]).code, 1)
            let hook = lampd.run(["skill", "hook"]).out
            t.expect(hook.contains("SessionStart") && hook.contains(path), hook)
        },

        TestCase("the circuit: lampd task run in an empty folder, and an agent with the skill alone files an item") { t in
            guard let lampd = RealLampD(t) else { return }
            let bin = lampd.home + "/bin", project = lampd.home + "/shop"
            for folder in [bin, project] { try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
            try? FileManager.default.createSymbolicLink(atPath: bin + "/lampd", withDestinationPath: lampd.binary)
            // An agent that was told nothing: it reads the skill it was mounted, takes the first
            // example of a question from it, and runs it as it is written.
            let script = """
            #!/bin/bash
            printf '%s\\n' "$@" > "$HOME/argv"; cat > "$HOME/prompt"
            while [ $# -gt 0 ]; do case $1 in --add-dir) dir=$2;; --resume) resume=$2;; esac; shift; done
            echo '{"type":"system","subtype":"init","session_id":"\(session)"}'
            command=$(sed -n '/lampd item new --kind question/,/[^\\\\]$/p' "$dir/.claude/skills/lampboard/references/examples.md" | sed '/Do (--kind/,$d')
            [ -n "$resume" ] || CLAUDE_CODE_SESSION_ID=\(session) bash -c "$command" > "$HOME/id" 2> "$HOME/err"
            echo '{"type":"result","subtype":"success","is_error":false,"result":"asked","session_id":"\(session)","usage":{"input_tokens":1,"output_tokens":1}}'
            """
            _ = FileManager.default.createFile(atPath: bin + "/claude", contents: Data(script.utf8), attributes: [.posixPermissions: 0o755])
            func task(_ session: String?) -> RealLampD.Out {
                let spec = #"{"id":"t1","adapter":"claude","folder":"\#(project)","instructions":"Pay for the feed."\#(session.map { #","session":"\#($0)""# } ?? "")}"#
                try? Data(spec.utf8).write(to: URL(fileURLWithPath: lampd.home + "/spec.json"))
                return RealLampD.run(bin + "/lampd", ["task", "run", "--spec", lampd.home + "/spec.json"], home: lampd.home, path: bin + ":/usr/bin:/bin")
            }
            let out = task(nil)
            t.expectEqual(out.code, 0, out.out + out.err)
            func text(_ name: String) -> String { FileManager.default.contents(atPath: lampd.home + "/" + name).map { String(decoding: $0, as: UTF8.self) } ?? "" }
            let id = text("id").trimmed
            t.expect(!id.isEmpty, "the agent filed nothing: \(text("err"))")
            let shown = lampd.run(["item", "show", "--item", id]).out
            t.expect(shown.contains("Pay for the live feed?"), shown)
            t.expect(text("prompt").hasPrefix("Pay for the feed.") && text("prompt").contains("## The contract"), text("prompt"))
            t.expect(text("argv").contains("Bash(lampd item new:*)"), text("argv"))
            let mounted = text("argv").components(separatedBy: "\n").drop { $0 != "--add-dir" }.dropFirst().first
            t.expectEqual(task(session).code, 0)
            t.expectEqual(text("prompt"), "Pay for the feed.", "taken up again: the contract is not said twice")
            t.expectEqual(text("argv").components(separatedBy: "\n").drop { $0 != "--add-dir" }.dropFirst().first, mounted)
        },
    ])
}
