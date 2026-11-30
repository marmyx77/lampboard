import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Each verb that is the person's asks `Caller`, by the real binary: told it is an agent's,
/// it refuses and nothing it would have changed is changed. How an agent is told apart
/// (env -u, env -i, setsid, unshare) is `CallerSuite`'s; this is that every verb asks.
enum PersonVerbsSuite {

    typealias Bench = RoleKeeperSuite.Bench
    typealias D = TeamDeskSuite

    /// What a verb would have changed, read before and after.
    static func state(_ b: Bench) -> String {
        let store = (try? Store.open(b.paths).read { tx in
            try ["roles", "roleSwitches", "roleMays", "roleDrafts", "roleHires", "teamSaves", "budgetPolicies"].map { "\($0):\(try tx.query("SELECT * FROM \($0)").count)" }.joined(separator: " ")
        }) ?? "-"
        let files = (try? TeamDesk(paths: b.paths, folder: b.folder).token()) ?? "-"
        let registro = (try? String(contentsOfFile: b.paths.registroFile, encoding: .utf8)) ?? ""
        let teams = (try? String(contentsOfFile: b.paths.teamsFile, encoding: .utf8)) ?? ""
        return [store, files, "\(registro.count)", teams].joined(separator: "\n")
    }

    static let suite = TestSuite("lampd: every verb of the person's asks who speaks", [
        TestCase("role resume --all by the real binary, and roles_resume by the Mac's link: every role the person paused goes on, one held by its cap stays, said; an agent's word does nothing") { t in
            let b = Bench()
            defer { b.remove() }
            guard ProcessInfo.processInfo.environment["LAMPD_BIN"] != nil else { return t.fail("no LAMPD_BIN") }
            t.expectEqual(D.lampd(b, ["team", "apply", "--folder", b.folder]).code, 0)
            for role in ["ceo", "cto", "qa"] { t.expectEqual(D.lampd(b, ["role", "pause", "--project", b.project, "--role", role]).code, 0, role) }
            _ = try? Store.open(b.paths).write { try RoleGate.budget(true, project: b.project, role: "qa", in: $0) }
            let all = ["role", "resume", "--project", b.project, "--all"]
            let before = state(b)
            let agent = D.lampd(b, all, agent: true)
            t.expect(agent.code == 2 && agent.err.contains("the person's"), agent.err)
            t.expectEqual(state(b), before)
            t.expectEqual(TeamCommand.act(paths: b.paths, TeamAction(verb: .rolesResume, project: b.project, role: "qa"), now: b.now).code, 2, "it names no role")
            t.expectEqual(D.lampd(b, ["role", "resume", "--project", b.project, "--role", "qa", "--all"]).code, 2)
            let out = D.lampd(b, all)
            t.expectEqual(out.code, 0, out.err)
            t.expectEqual([b.role("ceo")?.state, b.role("cto")?.state], [.ready, .ready])
            t.expectEqual(b.role("qa")?.state, .paused, "its cap holds it")
            t.expect(b.role("qa")?.holds == [.budget], "\(String(describing: b.role("qa")?.holds))")
            t.expectEqual(D.lampd(b, all).code, 3, "nothing paused by the person is left")
            // The Mac's gesture: the same, as the person's.
            for role in ["ceo", "cto"] { _ = D.lampd(b, ["role", "pause", "--project", b.project, "--role", role]) }
            setenv("LAMPD_SYSTEMCTL", b.probe.bin + "/systemctl", 1)
            defer { unsetenv("LAMPD_SYSTEMCTL") }
            let mac = TeamCommand.act(paths: b.paths, TeamAction(verb: .rolesResume, project: b.project), now: b.now)
            t.expectEqual(mac.code, 0, mac.text)
            t.expectEqual([b.role("ceo")?.state, b.role("cto")?.state], [.ready, .ready])
            t.expectEqual(TeamCommand.act(paths: b.paths, TeamAction(verb: .rolesResume, project: "nowhere"), now: b.now).code, 2)
        },
        TestCase("pause, resume, terminate, retry, approve, reject, revise, may, purge, duplicate, draft, test of a draft, files, restore, account, goal, apply: an agent's word changes nothing") { t in
            let b = Bench()
            defer { b.remove() }
            guard ProcessInfo.processInfo.environment["LAMPD_BIN"] != nil else { return t.fail("no LAMPD_BIN") }
            t.expectEqual(D.lampd(b, ["team", "apply", "--folder", b.folder]).code, 0)
            t.expectEqual(D.lampd(b, ["role", "write", "--project", b.project, "--role", "qa", "--path", "a.md"], input: "one").code, 0)
            _ = D.lampd(b, ["role", "draft", "new", "--project", b.project, "--name", "Growth", "--id", "d"])
            _ = RoleHireSuite.propose(b, RoleSetupSuite.other("Design"))
            let p = ["--project", b.project, "--role", "qa"], proposal = ["--project", b.project, "--role", "design"]
            let change = #"{"files":{"agents/qa/AGENTS.md":"x"}}"#
            let verbs: [(String, [String], String?)] = [
                ("pause", ["role", "pause"] + p, nil), ("resume", ["role", "resume"] + p, nil), ("terminate", ["role", "terminate", "--yes"] + p, nil),
                ("retry", ["role", "retry"] + p, nil), ("approve", ["role", "approve"] + proposal, nil), ("reject", ["role", "reject"] + proposal, nil),
                ("revise", ["role", "revise", "--note", "x"] + proposal, nil), ("may deny", ["role", "may", "--deny", "canEditOtherTasks"] + p, nil),
                ("may propose", ["role", "may", "--propose", "off"] + p, nil), ("may assign", ["role", "may", "--assign", "project"] + p, nil),
                ("purge", ["role", "purge", "--yes"] + p, nil), ("duplicate", ["role", "duplicate"] + p, nil),
                ("draft new", ["role", "draft", "new", "--project", b.project, "--name", "X"], nil), ("draft set", ["role", "draft", "set", "--id", "d"], #"{"tokens":1}"#),
                ("draft finish", ["role", "draft", "finish", "--id", "d"], nil), ("draft drop", ["role", "draft", "drop", "--id", "d"], nil),
                ("test a draft", ["role", "test", "--draft", "-"] + p, "{}"), ("write", ["role", "write", "--path", "b.md"] + p, "x"),
                ("remove", ["role", "remove", "--path", "a.md", "--expect", "none", "--yes"] + p, nil),
                ("restore", ["team", "restore", "--project", b.project, "--to", "1", "--yes"], nil), ("account", ["team", "account", "--name", "work", "--folder", "/tmp"], nil),
                ("goal", ["goal", "set", "--project", b.project, "--text", "Grow."], nil), ("apply files", ["team", "apply", "--folder", b.folder, "--files", "-"], change),
                ("resume all", ["resume"], nil), ("resume every role", ["role", "resume", "--project", b.project, "--all"], nil), ("resume project", ["resume", "--project", b.project], nil),
            ]
            for (name, words, input) in verbs {
                let before = state(b)
                let out = D.lampd(b, words, input: input, agent: true)
                t.expect(out.code != 0, "\(name): exit \(out.code) \(out.out)")
                t.expectEqual(state(b), before, name)
                // The person's own word goes where it has something to do: the refusal was the agent's.
                if name == "pause" { t.expectEqual(D.lampd(b, words).code, 0, "the person pauses") }
            }
        },
        TestCase("folder set and folder remove are the person's (E-K4, A-D07): an agent is refused before FolderCommand, and folder list stays anybody's") { t in
            let b = Bench()
            defer { b.remove() }
            guard ProcessInfo.processInfo.environment["LAMPD_BIN"] != nil else { return t.fail("no LAMPD_BIN") }
            t.expectEqual(PersonVerbs.name(["folder", "set", "--project", "shop"]), "folder set")
            t.expectEqual(PersonVerbs.name(["folder", "remove", "--id", "x"]), "folder remove")
            t.expectNil(PersonVerbs.name(["folder", "list"]))
            for words in [["folder", "set", "--project", b.project, "--work", "worktree"], ["folder", "remove", "--id", "x"]] {
                let said = D.lampd(b, words, agent: true)
                t.expect(said.code == 1 && said.err.contains("is the person's"), "\(words): \(said.code) \(said.err)")
            }
            t.expect(!D.lampd(b, ["folder", "list"], agent: true).err.contains("is the person's"), "a list is read by anybody")
        },
    ])
}
