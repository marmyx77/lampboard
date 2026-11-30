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
                ("resume all", ["resume"], nil), ("resume project", ["resume", "--project", b.project], nil),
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
    ])
}
