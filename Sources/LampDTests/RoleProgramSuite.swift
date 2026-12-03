import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// A role's program: the person's own wrapper of Claude Code, started by its runs in place of the
/// `claude` lampd finds, so that a run has the environment the person's own sessions of it have.
enum RoleProgramSuite {

    typealias H = RunHealSuite

    /// A wrapper as the person writes one: it says it ran, sets a variable, takes one away, and
    /// starts the Claude Code it was given.
    static func wrapper(_ p: LampDPaths, starts claude: String) -> String {
        try? FileManager.default.createDirectory(atPath: p.home + "/own", withIntermediateDirectories: true)
        return TaskRunnerSuite.script(in: p.home + "/own", "claude-qa",
                                      "echo wrapped >> '\(p.home)/wrapped'\nexport TEAM_ONLY=1\nunset ANTHROPIC_API_KEY\nexec '\(claude)' \"$@\"")
    }

    static func wrapped(_ p: LampDPaths) -> Int {
        ((try? String(contentsOfFile: p.home + "/wrapped", encoding: .utf8)) ?? "").split(separator: "\n").count
    }

    static func team(_ p: LampDPaths) {
        _ = FileManager.default.createFile(atPath: p.teamsFile, contents: Data(#"{"shop":{"mode":"org","director":"qa","roles":["qa","builder"],"folder":"\#(ExecutorSuite.folder(p))"}}"#.utf8))
    }

    static let suite = TestSuite("lampd: a role's program, the person's wrapper of Claude Code", [

        TestCase("the person's program is what a run of the role starts, with the words lampd gives Claude Code; another role starts the claude found") { t in
            let p = H.home()
            let ex = H.executor(p)
            // The Claude Code lampd found: it writes its words, and whether the wrapper's variable reached it.
            let found = FakeClaude.write(in: p.home, "printf '%s' \"${TEAM_ONLY:-none}\" > '\(p.home)/team-only'\n"
                + FakeClaude.say(FakeClaude.opening()) + "\n" + FakeClaude.say(FakeClaude.result("Done.")))
            let own = wrapper(p, starts: found)
            try? Store.open(p).write { try $0.save(RoleSwitches(id: "shop/qa", name: RolePrograms.name, value: own, by: "person", at: $0.at)) }
            var spec = TaskSpec(id: "w1", adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "Tidy.")
            spec.model = "claude-sonnet-4-6"
            _ = ex.start(spec, origin: .auto, team: TaskRecord.TeamRef(project: "shop", role: "qa"), now: Date())
            let first = ex.exec(id: "w1", run: 1, process: LiveTaskProcess(), claude: found, home: p.home)
            t.expectEqual(first?.outcome, .pass)
            t.expectEqual(wrapped(p), 1, "the role's run went through the person's program")
            t.expectEqual((try? String(contentsOfFile: p.home + "/team-only", encoding: .utf8)) ?? "", "1", "what the program set is what Claude Code has")
            let words = FakeClaude.calls(p.home).last ?? ""
            t.expect(words.contains("-p") && words.contains("stream-json") && words.contains("--model claude-sonnet-4-6"), "Claude Code is given lampd's words through it: \(words)")
            // Another role of the same team: the claude found, not the program.
            var other = TaskSpec(id: "w2", adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "Tidy.")
            other.model = "claude-sonnet-4-6"
            _ = ex.start(other, origin: .auto, team: TaskRecord.TeamRef(project: "shop", role: "builder"), now: Date())
            t.expectEqual(ex.exec(id: "w2", run: 1, process: LiveTaskProcess(), claude: found, home: p.home)?.outcome, .pass)
            t.expectEqual(wrapped(p), 1, "another role's run does not go through it")
            t.expectEqual((try? String(contentsOfFile: p.home + "/team-only", encoding: .utf8)) ?? "", "none")
        },

        TestCase("a program that is not there fails the run, said: never the bare claude in its place") { t in
            let p = H.home()
            let ex = H.executor(p)
            let found = FakeClaude.write(in: p.home, FakeClaude.say(FakeClaude.opening()) + "\n" + FakeClaude.say(FakeClaude.result("Done.")))
            try? Store.open(p).write { try $0.save(RoleSwitches(id: "shop/qa", name: RolePrograms.name, value: p.home + "/gone/claude-qa", by: "person", at: $0.at)) }
            _ = ex.start(TaskSpec(id: "g1", adapter: .claude, folder: ExecutorSuite.folder(p), instructions: "Tidy."), origin: .auto,
                         team: TaskRecord.TeamRef(project: "shop", role: "qa"), now: Date())
            let result = ex.exec(id: "g1", run: 1, process: LiveTaskProcess(), claude: found, home: p.home)
            t.expect(result?.outcome != .pass, "a run whose program is gone does not pass")
            t.expect(FakeClaude.calls(p.home).isEmpty, "the claude found was not started in its place")
        },

        TestCase("lampd role program: the person's alone, an absolute executable file, default says nothing again") { t in
            let p = H.home()
            team(p)
            let own = wrapper(p, starts: "/bin/true")
            func set(_ value: String?, _ caller: Caller = .person) -> TeamCommand.Output {
                RolePrograms.run(paths: p, project: "shop", role: "qa", program: value, json: false, caller: caller)
            }
            t.expectEqual(set(nil).code, 0)
            t.expect(set(nil).text.contains("the claude on lampd's PATH"), set(nil).text)
            t.expectEqual(set(own, .agent("a run")).code, 2, "an agent cannot say it")
            t.expectNil(RolePrograms.said(paths: p, project: "shop", role: "qa"))
            t.expectEqual(set("claude-qa").code, 2, "a relative path is refused")
            t.expectEqual(set(p.home + "/nothing-here").code, 2, "a file that is not there is refused")
            t.expectEqual(set(p.home + "/own").code, 2, "a folder is no program")
            let plain = p.home + "/own/plain"
            _ = FileManager.default.createFile(atPath: plain, contents: Data("#!/bin/sh\n".utf8), attributes: [.posixPermissions: 0o644])
            t.expectEqual(set(plain).code, 2, "a file that cannot be run is refused")
            t.expectEqual(RolePrograms.run(paths: p, project: "shop", role: "nobody", program: own, json: false, caller: .person).code, 2, "a role of no team is refused")
            t.expectEqual(set(own).code, 0)
            t.expectEqual(RolePrograms.said(paths: p, project: "shop", role: "qa"), own)
            t.expect(set(nil).text.contains(own), set(nil).text)
            t.expectEqual(RolePrograms.run(paths: p, project: "shop", role: "qa", program: nil, json: true, caller: .agent("a run")).text, #"{"program":"\#(own)"}"#, "read by anybody")
            t.expectEqual(set("default").code, 0)
            t.expectNil(RolePrograms.said(paths: p, project: "shop", role: "qa"))
            t.expectEqual(RolePrograms.run(paths: p, project: "shop", role: "qa", program: nil, json: true, caller: .person).text, #"{"program":null}"#)
        },

        TestCase("the command line knows role program, and the person's word goes through it") { t in
            t.expect(LampDArguments.verbs.contains { $0.path == ["role", "program"] }, "role program is a verb")
            let p = H.home()
            team(p)
            let own = wrapper(p, starts: "/bin/true")
            // A person's shell: none of an agent's variables.
            let (said, _) = RoleVerb.run(["role", "program", "--project", "shop", "--role", "qa", "--program", own], paths: p, environment: [:])
            // Who the caller is is read from this process too: in the suite's container it may be an agent's.
            if said.code == 0 { t.expectEqual(RolePrograms.said(paths: p, project: "shop", role: "qa"), own) } else { t.expect(said.text.contains("the person's to say"), said.text) }
            let (read, _) = RoleVerb.run(["role", "program", "--project", "shop", "--role", "qa", "--json"], paths: p, environment: [:])
            t.expectEqual(read.code, 0, read.text)
        },
    ])
}
