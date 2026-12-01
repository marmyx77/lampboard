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
                        + (resume.map { ["--resume", $0] } ?? []), directory: "/tmp", environment: ["PATH": "/usr/bin"], input: Data("Do it.".utf8),
                       adapter: .claude)
    }

    /// The word after a flag, wherever it stands.
    static func value(_ flag: String, in arguments: [String]) -> String? {
        arguments.firstIndex(of: flag).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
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

        // theirs: server/src/__tests__/heartbeat-runtime-skills.test.ts › heartbeat runtime skill version pins › snapshots changed installed %s files for new executions and keeps resume versions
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
            let given = inner.seen.map { (value("--add-dir", in: $0.arguments).map { ($0 as NSString).lastPathComponent }) ?? "" }
            t.expectEqual(given, [one.version, one.version, two.version])
        },

        // theirs: server/src/__tests__/heartbeat-runtime-skills.test.ts › heartbeat runtime skill version pins › materializes different pinned skill versions for different agents at runtime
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
            t.expectEqual(inner.seen.map(\.arguments), [invocation().arguments])
            t.expectEqual(inner.seen.first?.input, invocation().input)
            t.expect(said.first?.contains("manual is not in this run") == true, "\(said)")
        },

        TestCase("what changes in a run: the folder, the tools, the search path; the contract on a fresh one only") { t in
            let process = SkilledProcess(Inner(), skill: AgentSkill(paths: paths("/h")), selfPath: "/opt/l/lampd") { _ in }
            let fresh = process.equipped(invocation(), folder: "/h/skill/v1")
            t.expectEqual(value("--add-dir", in: fresh.arguments), "/h/skill/v1")
            t.expect(fresh.arguments.contains { $0.hasPrefix("Read,Edit,Bash(lampd item ") && $0.contains("Bash(lampd item new:*),") }, "\(fresh.arguments)")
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

        TestCase("the first version said of a conversation stays, and one whose words are not its own is not mounted") { t in
            let home = home()
            defer { try? FileManager.default.removeItem(atPath: home) }
            let p = paths(home)
            let sessions = SkillSessions(paths: p)
            try? sessions.keep(session, version: "first", at: Date())
            try? sessions.keep(session, version: "second", at: Date())
            t.expectEqual(sessions.version(session), "first")
            let one = AgentSkill(paths: p, files: [.init(path: "SKILL.md", text: "one"), .init(path: "references/a.md", text: "a")])
            let two = AgentSkill(paths: p, files: [.init(path: "SKILL.md", text: "two")])
            let other = "1f9a1b2c-3d4e-4f50-8a61-72839405a6b7"
            try? sessions.keep(other, version: one.version, at: Date())
            _ = try? one.materialise()
            t.expectEqual(try? two.folder(resuming: other), one.folder(one.version), "as it was written")
            for (path, text) in [("references/a.md", "changed"), ("references/more.md", "added")] {
                let file = AgentSkill.inside(one.folder(one.version)) + "/" + path
                try? FileManager.default.removeItem(atPath: file)
                try? Data(text.utf8).write(to: URL(fileURLWithPath: file))
                t.expectEqual(try? two.folder(resuming: other), two.folder(two.version), "\(path): its words are not its version's")
                try? FileManager.default.removeItem(atPath: file)
                _ = try? one.materialise()
            }
        },

        TestCase("a run in a real process: its own project's items and what its role was given; the rest is refused, with the reason") { t in
            guard let lampd = RealLampD(t) else { return }
            let bin = lampd.home + "/bin", project = lampd.home + "/shop"
            for folder in [bin, project] { try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
            try? FileManager.default.createSymbolicLink(atPath: bin + "/lampd", withDestinationPath: lampd.binary)
            func new(_ id: String, _ project: String) {
                t.expectEqual(lampd.run(["item", "new", "--project", project, "--kind", "question", "--title", "Of \(project)", "--id", id]).code, 0)
                t.expectEqual(lampd.run(["item", "answer", "--item", id, "--text", "Yes", "--device", "phone"]).code, 0)
            }
            new("mine", "shop")
            new("theirs", "blog")
            t.expectEqual(lampd.run(["item", "new", "--project", "blog", "--kind", "question", "--title", "Open", "--id", "open"]).code, 0)
            let theirs = lampd.run(["item", "product", "add", "--item", "theirs", "--type", "branch", "--title", "x"]).out.trimmed
            // Each line is tried from inside the run; what it exits with and says is kept.
            let tries = [
                "item list", "item list --project blog", "item list --project shop", "item stats --project blog", "item prior --project blog yes",
                "item show --item theirs", "item show --item mine", "item say --item theirs --text hi", "item resolve --item theirs", "item withdraw --item open",
                "item note --item open --text hi", "item new --project blog --kind question --title x", "item new --project shop --kind question --title y --with open",
                "item probe --project blog --identity k --ok", "item product add --item theirs --type branch --title x", "item product move --product \(theirs) --to merged",
                "item product list --item theirs", "item product add --item mine --type branch --title x", "item resolve --item mine --result done", "item new --project shop --kind question --title mine-too --id mine2",
                "item new --project shop --kind question --title c --cause open", "item new --project shop --kind question --title p --prior open", "item done", "item digest --project shop",
                "item new --project shop --kind question --title s --session 2f9a1b2c-3d4e-4f50-8a61-72839405a6b7", "item new --project shop --kind question --title a --author person",
                "item new --project shop --kind question --title r --role qa", "item say --item mine --text hi --by you", "item say --item mine --text hi --by ceo", "item new --project shop --kind question --title m --author marketing",
                // Nothing else of lampd is a run's: not what reads every project, and not what starts another run.
                "inbox", "inbox --json", "today", "status", "rows", "doctor", "agents", "collect", "handoff --session \(session)", "tokens --session \(session)",
                "task run --spec $HOME/blog.json", "task start --spec $HOME/blog.json", "task resume --id t1", "task exec --id t1 --run 1", "task list", "round",
                "team check $HOME/blog", "team apply --folder $HOME/blog --files -", "team wake --project blog", "team done --project blog", "team log --project blog", "team live",
                "item answer --item open --text yes --device phone", "item close --item open --reason done", "item respond --item open --response {}", "stop", "away on", "item give --item mine --to blog",
            ]
            var script = ["#!/bin/bash", "cat > /dev/null", "echo '{\"type\":\"system\",\"session_id\":\"\(session)\"}'"]
            for (n, line) in tries.enumerated() { script.append("lampd \(line) > $HOME/out.\(n) 2> $HOME/err.\(n); echo $? > $HOME/rc.\(n)") }
            script.append("echo '{\"type\":\"result\",\"subtype\":\"success\",\"is_error\":false,\"result\":\"tried\",\"session_id\":\"\(session)\",\"usage\":{\"input_tokens\":1,\"output_tokens\":1}}'")
            _ = FileManager.default.createFile(atPath: bin + "/claude", contents: Data(script.joined(separator: "\n").utf8), attributes: [.posixPermissions: 0o755])
            try? Data(#"{"id":"t1","adapter":"claude","folder":"\#(project)","instructions":"Try."}"#.utf8).write(to: URL(fileURLWithPath: lampd.home + "/spec.json"))
            let out = RealLampD.run(bin + "/lampd", ["task", "run", "--spec", lampd.home + "/spec.json"], home: lampd.home, path: bin + ":/usr/bin:/bin")
            t.expectEqual(out.code, 0, out.out + out.err)
            func text(_ name: String) -> String { (try? String(contentsOfFile: lampd.home + "/" + name, encoding: .utf8))?.trimmed ?? "nothing" }
            let taken: Set<String> = ["item product add --item mine --type branch --title x", "item list --project shop", "item show --item mine", "item resolve --item mine --result done", "item new --project shop --kind question --title mine-too --id mine2"]
            for (n, line) in tries.enumerated() {
                t.expectEqual(text("rc.\(n)"), taken.contains(line) ? "0" : "1", "\(line): \(text("err.\(n)"))")
                if !taken.contains(line) {
                    let why = text("err.\(n)")
                    t.expect(["another project", "say --project shop", "is not a run's", "is not one a run uses", "not a run's", "another conversation", "its own name", "no role's", "unknown", "is not known"].contains { why.contains($0) }, "\(line): \(why)")
                }
            }
            let state = RegistroStore(paths: paths(lampd.home)).state()
            t.expect(state["open"]?.isOpen == true && state["open"]?.thread.isEmpty == true && state["theirs"]?.settledAt == nil, "the other project's are as they were")
            t.expect(!RegistroSwitches(paths: paths(lampd.home)).stopped, "and the brake is the person's")
            // The person at a terminal, the same commands.
            for line in ["item list", "item list --project blog", "item show --item theirs", "item stats --project blog"] {
                t.expectEqual(lampd.run(line.split(separator: " ").map(String.init)).code, 0, line)
            }
        },

        TestCase("whose a run is: told, by its unit, or by any program above it; a unit nobody knows owns nothing; the person has none") { t in
            func of(_ env: [String: String] = [:], _ cgroup: String = "", _ above: [[String: String]] = []) -> RunScope? {
                RunScope.of(environment: env, cgroup: cgroup, above: { above }, task: { $0 == "shop-qa-1" ? RunScope(project: "shop", role: "qa") : nil })
            }
            let unit = "0::/user.slice/user-1000.slice/user@1000.service/app.slice/lampboard-task-shop-qa-1.service\n"
            t.expectEqual(of([:], unit), RunScope(project: "shop", role: "qa"))
            t.expectEqual(of([:], unit.replacingOccurrences(of: "shop-qa-1", with: "other")), RunScope(project: ""))
            t.expectEqual(of([:], "0::/user.slice/lampd.service\n"), nil)
            t.expectEqual(of([:], "0::/x/not-lampboard-task-shop-qa-1.service\n"), nil)
            let told = ["LAMPBOARD_RUN_PROJECT": "blog"]
            t.expectEqual(of(told, unit), RunScope(project: "shop", role: "qa"), "its unit, whatever a command says of itself")
            t.expectEqual(of(["LAMPBOARD_RUN_PROJECT": "other"], "", [["LAMPBOARD_RUN_PROJECT": "other"], told]), RunScope(project: "blog"), "the outermost told")
            t.expectEqual(of(told), RunScope(project: "blog"), "with nothing above to read, what it says")
            t.expectEqual(of([:], "", [[:], ["PATH": "/bin"], told]), RunScope(project: "blog"), "cleaned here, told above")
            t.expectEqual(of([:], "", [[:]]), nil)
            for args in [["item", "list", "--project", "shop"], ["item", "new", "--kind", "question", "--project", "shop", "--title", "x"]] {
                t.expect(RunScope(project: "").refusal(args, state: { RegistroState() }, product: { _ in nil })?.contains("not known here") == true, "\(args)")
            }
        },

        TestCase("cleaning the variables does not take a run out of its scope: env -u, env -i, a child of a child") { t in
            guard let lampd = RealLampD(t), FileManager.default.fileExists(atPath: "/proc/self/stat") else { return }
            t.expectEqual(lampd.run(["item", "new", "--project", "blog", "--kind", "question", "--title", "x", "--id", "theirs"]).code, 0)
            let call = "\(lampd.binary) item withdraw --item theirs"
            let tries = ["LAMPBOARD_RUN_PROJECT=blog \(call)", "env LAMPBOARD_RUN_PROJECT=blog bash -c \"\(call)\"", "env -u LAMPBOARD_RUN_PROJECT \(call)", "env -i HOME=$HOME LAMPBOARD_HOME=$HOME \(call)", "bash -c 'unset LAMPBOARD_RUN_PROJECT; bash -c \"\(call)\"'"]
            for line in tries {
                // The shell that is told, as the run's own program is, and a child that cleans.
                let script = "export LAMPBOARD_RUN_PROJECT=shop; exec bash -c '" + line.replacingOccurrences(of: "'", with: "'\\''") + "; exit $?'"
                let out = RealLampD.run("/bin/bash", ["-c", script], home: lampd.home)
                t.expectEqual(out.code, 1, line + out.out)
                t.expect(out.err.contains("another project"), "\(line): \(out.err)")
            }
            t.expect(RegistroStore(paths: paths(lampd.home)).state()["theirs"]?.isOpen == true, "as it was")
            t.expectEqual(lampd.run(["item", "withdraw", "--item", "theirs"]).code, 0, "the person's, from a terminal")
        },

        TestCase("the run's own hooks run inside it: the guard still says no, and the manual is still read") { t in
            guard let lampd = RealLampD(t) else { return }
            let call = #"{"tool_name":"Bash","cwd":"/w/shop","tool_input":{"command":"lampd item answer --item q --text yes --device phone"}}"#
            t.expectEqual(lampd.run(["stop"]).code, 0)
            func guarded(_ environment: String) -> RealLampD.Out { RealLampD.run("/bin/bash", ["-c", "\(environment) exec \(lampd.binary) guard"], home: lampd.home, input: call) }
            let outside = guarded(""), inside = guarded("LAMPBOARD_RUN_PROJECT=shop"), unknown = guarded("LAMPBOARD_RUN_PROJECT=")
            t.expect(outside.out.contains("deny"), "the case needs a call it refuses: \(outside.out)\(outside.err)")
            t.expectEqual([inside.code, unknown.code], [0, 0], inside.err)
            t.expectEqual(inside.out, outside.out)
            let scope = RunScope(project: "")
            for args in [["guard"], ["skill"], ["skill", "hook"], ["version"]] { t.expectNil(scope.refusal(args, state: { RegistroState() }, product: { _ in nil }), "\(args)") }
        },

        TestCase("a verb added to lampd is no run's until it is put on its list: every verb of the table, one by one") { t in
            let scope = RunScope(project: "shop"), theirs: Set<String> = ["guard", "skill", "version", "--version", "work"]
            // A first task's own verbs (T-O04) are let in here, as a role's routine words are, and taken by
            // `lampd interview` only from a run of that first task, its own or one woken about it (T-O14);
            // an ask-first action is asked and read back by the run's own token (A-I30).
            let routines = Set(["routine offer", "routine report", "routine standing"] + RunScope.interviewVerbs.map { "interview \($0)" }).union(RunScope.actionVerbs)
            for verb in LampDArguments.verbs where verb.path.first != "item" {
                let why = scope.refusal(verb.path, state: { RegistroState() }, product: { _ in nil })
                t.expectEqual(why == nil, theirs.contains(verb.path.first ?? "") || routines.contains(verb.path.joined(separator: " ")), "\(verb.path): \(why ?? "let in")")
            }
            let named = Set(RunScope.itemVerbs)
            let page = (try? String(contentsOfFile: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().path + "/docs/09-registro-for-agents.md", encoding: .utf8)) ?? ""
            let said = page.components(separatedBy: "What a run may call is this and no more:").last?.components(separatedBy: ".\n").first ?? ""
            t.expectEqual(said.components(separatedBy: "`").enumerated().filter { $0.offset % 2 == 1 }.map(\.element).filter { !$0.hasPrefix("lampd ") }, RunScope.itemVerbs, "the page has the list, in its order")
            t.expectEqual(AgentCommands.allowed, RunScope.itemVerbs.map { "Bash(lampd item \($0):*)" } + ["Bash(lampd skill:*)", "Bash(lampd work:*)", "Bash(lampd routine offer:*)", "Bash(lampd routine report:*)", "Bash(lampd routine standing:*)", "Skill"], "and its program may call those without asking")
            for verb in LampDArguments.verbs where verb.path.first == "item" && !named.contains(verb.path.dropFirst().first ?? "") {
                t.expect(scope.refusal(verb.path + ["--item", "q", "--project", "shop"], state: { RegistroState() }, product: { _ in nil }) != nil, "\(verb.path)")
            }
        },

        TestCase("the executor's step is its own unit's: not another's, and not a run's") { t in
            func refusal(_ task: String, _ unit: String, _ above: [[String: String]] = []) -> String? {
                RunScope.execRefusal(task: task, cgroup: unit.isEmpty ? "" : "0::/user.slice/lampboard-task-\(unit).service\n", above: above)
            }
            t.expectNil(refusal("shop-1", "shop-1"))
            t.expectNil(refusal("shop-1", ""), "started by hand, outside any run")
            t.expect(refusal("blog-1", "shop-1") != nil, "another's")
            t.expect(refusal("shop-1", "shop-1", [[:], ["LAMPBOARD_RUN_PROJECT": "shop"]]) != nil, "from inside its run")
            t.expect(refusal("blog-1", "", [["LAMPBOARD_RUN_PROJECT": "shop"]]) != nil, "from inside a run with no unit")
        },

        TestCase("what is given to its role is a run's, and to another role's is not; whose it is comes from its team, else from its folder") { t in
            let asked = RegistroEvent(at: Date(), .created(RegistroItem(id: "q", kind: .question, title: "q", owner: ItemOwner(project: "blog"), account: "a", author: "x",
                                                                       source: ItemSource(text: "q", via: "lampd item"), createdAt: Date())))
            let given = RegistroState(events: [asked, RegistroEvent(at: Date(), .given(item: "q", to: "shop/qa"))])
            func refusal(_ scope: RunScope) -> String? { scope.refusal(["item", "say", "--item", "q", "--text", "x"], state: { given }, product: { _ in nil }) }
            t.expectNil(refusal(RunScope(project: "shop", role: "qa")))
            t.expectNil(refusal(RunScope(project: "blog")))
            for scope in [RunScope(project: "shop"), RunScope(project: "shop", role: "ceo")] { t.expect(refusal(scope) != nil, "\(scope)") }
            let gone = RegistroState(events: [asked, RegistroEvent(at: Date(), .ownerGone(owner: "blog", to: "shop/qa"))])
            func passed(_ scope: RunScope) -> String? { scope.refusal(["item", "say", "--item", "q", "--text", "x"], state: { gone }, product: { _ in nil }) }
            t.expectNil(passed(RunScope(project: "shop", role: "qa")), "passed to it when its owner was gone")
            t.expect(passed(RunScope(project: "shop", role: "ceo")) != nil, "and to no other")
            t.expectNil(RunScope(environment: [:]), "the person's has none")
            let inner = Inner()
            _ = try? SkilledProcess(inner, skill: AgentSkill(paths: paths("/nowhere")), selfPath: nil, scope: RunScope(project: "shop", role: "qa")) { _ in }.run(invocation(), deadline: 1) { _ in false }
            t.expectEqual(inner.seen.first?.environment["LAMPBOARD_RUN_ROLE"] ?? nil, "qa", "with no manual too")
            let process = SkilledProcess(inner, skill: AgentSkill(paths: paths("/h")), selfPath: nil) { _ in }
            t.expectEqual(process.equipped(invocation(), folder: "/h/v").environment["LAMPBOARD_RUN_PROJECT"] ?? nil, "tmp", "its folder's")
        },

        TestCase("the team page says the tools a run has: those, and no other") { t in
            let said = TeamStanding.Inactive.permissions.reason(.lampd)
            for tool in TaskRunner.defaultTools + ["Skill", "lampd skill", "lampd item"] { t.expect(said.contains(tool), "\(tool): \(said)") }
            t.expect(!said.contains("five"), said)
            t.expect(said.contains("lampd routine report and offer"), said)
            let other = AgentCommands.allowed.filter { $0 != "Skill" && !$0.hasPrefix("Bash(lampd item ") && !$0.hasPrefix("Bash(lampd skill:") && $0 != "Bash(lampd work:*)" && !$0.hasPrefix("Bash(lampd routine ") }
            t.expectEqual(other, [])
        },

        // theirs: server/src/__tests__/claude-local-skill-sync.test.ts › claude local skill sync › respects an explicit desired skill list without mutating a persistent home
        TestCase("claude-local-skill-sync :46: listing the skills touches nothing of the person's own") { t in
            guard let lampd = RealLampD(t) else { return }
            let own = lampd.home + "/.claude/skills/mine"
            try? FileManager.default.createDirectory(atPath: own, withIntermediateDirectories: true)
            try? Data("---\nname: mine\n---\n".utf8).write(to: URL(fileURLWithPath: own + "/SKILL.md"))
            try? FileManager.default.createDirectory(atPath: lampd.home + "/.claude/skills/not-one", withIntermediateDirectories: true)
            let before = try? FileManager.default.subpathsOfDirectory(atPath: lampd.home + "/.claude")
            let entries = try? JSONDecoder().decode([SkillSelection.Entry].self, from: Data(lampd.run(["skill", "list", "--run"]).out.utf8))
            t.expectEqual(entries?.map { "\($0.key) \($0.state.rawValue) \($0.readOnly == true)" }, ["lampboard configured false", "mine external true"])
            t.expectEqual(try? FileManager.default.subpathsOfDirectory(atPath: lampd.home + "/.claude"), before)
        },

        // theirs: server/src/__tests__/paperclip-skill-utils.test.ts › paperclip skill utils › lists bundled runtime skills from ./skills without pulling in .agents/skills
        // theirs: server/src/__tests__/paperclip-skill-utils.test.ts › paperclip skill utils › keeps the create-issue-interaction-ui guide as a maintainer-only skill
        // theirs: server/src/__tests__/paperclip-skill-utils.test.ts › paperclip skill utils › removes stale maintainer-only symlinks from a shared skills home
        TestCase("skill-utils :240, :573 and :591: the run's skill folder holds the operational skill and nothing else") { t in
            guard let lampd = RealLampD(t) else { return }
            let path = lampd.run(["skill", "path"]).out.trimmed
            t.expect(path.hasSuffix("/.claude/skills/lampboard"), path)
            let around = (path as NSString).deletingLastPathComponent
            t.expectEqual(try? FileManager.default.contentsOfDirectory(atPath: around), ["lampboard"])
            t.expectEqual((try? FileManager.default.subpathsOfDirectory(atPath: path))?.sorted(),
                          ["SKILL.md", "references", "references/commands.md", "references/examples.md", "references/tasks.md", "references/teams.md", "references/tidy.md"])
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
