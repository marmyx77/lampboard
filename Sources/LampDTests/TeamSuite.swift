import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// `lampd team`: a folder checked from the disk, and the brake on a director's
/// wakes kept in its ledger; `lampd item` refusing a role proposal with a default.
enum TeamSuite {

    static let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Tests/teams").path

    static func home() -> LampDPaths {
        let path = NSTemporaryDirectory() + "team-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: path + "/config", withIntermediateDirectories: true)
        return LampDPaths(home: path, stateDirectory: path + "/state", configDirectory: path + "/config", runtimeDirectory: path + "/run")
    }

    static func teams(_ p: LampDPaths, _ json: String) {
        _ = FileManager.default.createFile(atPath: p.teamsFile, contents: Data(json.utf8))
    }

    static func write(_ p: LampDPaths, _ args: [String], at: Date) {
        if case .wrote(let events, _) = RegistroCommand.voce(args, now: at, teams: TeamsConfig.load(p.teamsFile)) {
            try? RegistroStore(paths: p).append(events)
        }
    }

    static let suite = TestSuite("lampd: teams", [

        TestCase("team check: the five example folders pass, said in one line each with their roles") { t in
            for name in ["content-machine", "core-exec-team", "front-desk", "product-design", "product-engineering"] {
                let out = TeamCommand.check(folder: fixtures + "/" + name)
                t.expectEqual(out.code, 0, "\(name): \(out.text)")
            }
            let exec = TeamCommand.check(folder: fixtures + "/core-exec-team/")
            t.expectEqual(exec.text.split(separator: "\n").first.map(String.init),
                          "✓ Core Exec Team (core-exec-team): 3 roles, org chart, director ceo, account default")
            t.expect(exec.text.contains("  qa → cto: claude, wakes by task, runs as task, permissions deny, 600000 tokens a week"), exec.text)
        },

        TestCase("team check: a link, a missing sidecar and a bad role are each said, and the exit is 1") { t in
            let p = home()
            let team = p.home + "/my-team"
            try? FileManager.default.createDirectory(atPath: team + "/agents/lead", withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: team + "/TEAM.md", contents: Data(
                "---\nname: Mine\ndescription: d\nschema: agentcompanies/v1\nmanager: agents/lead/AGENTS.md\n---\n".utf8))
            _ = FileManager.default.createFile(atPath: team + "/agents/lead/AGENTS.md", contents: Data("---\nname: Lead\n---\n".utf8))
            try? FileManager.default.createSymbolicLink(atPath: team + "/notes.md", withDestinationPath: "/etc/hostname")
            let out = TeamCommand.check(folder: team)
            t.expectEqual(out.code, 1)
            t.expectEqual(out.text.split(separator: "\n").map(String.init), [
                "✗ notes.md: is a link: copy the file into the team folder",
                "✗ agents/lead/AGENTS.md: has no instructions: the text under the header is what the role reads",
                "✗ .lampboard.yaml: is missing: it says the mode (flat or org), the director, and the account",
                "3 problems in \(team)",
            ])
            t.expectEqual(TeamCommand.check(folder: p.home + "/nowhere").code, 1)
        },

        TestCase("team wake: nothing to do is skipped; a blocked item is gathered, then runs with its digest; a run holds the rest") { t in
            let p = home()
            teams(p, #"{"shop":{"mode":"org","director":"ceo","account":"default"}}"#)
            let first = TeamCommand.wake(paths: p, project: "shop", role: nil, trigger: .timer, now: t0)
            t.expectEqual(first, .init(text: "skip no_work", code: 3))
            write(p, ["new", "--kind", "question", "--project", "shop", "--role", "qa", "--title", "Which staging?", "--id", "b1"], at: t0 + 10)
            let gathered = TeamCommand.wake(paths: p, project: "shop", role: nil, trigger: .blocked, now: t0 + 20)
            t.expectEqual(gathered.code, 3)
            t.expect(gathered.text.hasPrefix("hold gathering until"), gathered.text)
            let run = TeamCommand.wake(paths: p, project: "shop", role: nil, trigger: nil, now: t0 + 90)
            t.expectEqual(run.code, 0)
            let lines = run.text.split(separator: "\n").map(String.init)
            t.expectEqual(lines.first, "run digest")
            t.expect(lines.contains("- b1 qa: Which staging? [question]"), run.text)
            t.expect(TeamCommand.wake(paths: p, project: "shop", role: nil, trigger: .digest, now: t0 + 100).text.hasPrefix("hold running"),
                     "a run is going")
        },

        TestCase("team done: the run's end; the same digest after it is no wake; every skip is in the log") { t in
            let p = home()
            teams(p, #"{"shop":{"mode":"org","director":"ceo","account":"default"}}"#)
            write(p, ["new", "--kind", "question", "--project", "shop", "--role", "qa", "--title", "Which staging?", "--id", "b1"], at: t0)
            _ = TeamCommand.wake(paths: p, project: "shop", role: nil, trigger: .message, now: t0 + 5)
            t.expectEqual(TeamCommand.done(paths: p, project: "shop", role: nil, failed: false, progress: nil, now: t0 + 60),
                          .init(text: "ended, it moved nothing", code: 0))
            t.expectEqual(TeamCommand.done(paths: p, project: "shop", role: nil, failed: false, progress: nil, now: t0 + 61).code, 1,
                          "no run is going")
            t.expectEqual(TeamCommand.wake(paths: p, project: "shop", role: nil, trigger: .timer, now: t0 + 600).text, "skip same_digest")
            let log = TeamCommand.log(paths: p, project: "shop", role: nil).text
            t.expect(log.contains("skip same_digest  (1 wake)"), log)
            t.expect(Self.ledgerFileIsPrivate(p), "the ledger is the owner's alone")
        },

        TestCase("team wake: a flat team has no director to wake, unless a role is named") { t in
            let p = home()
            teams(p, #"{"blog":{"mode":"flat","account":"default"}}"#)
            let out = TeamCommand.wake(paths: p, project: "blog", role: nil, trigger: .timer, now: t0)
            t.expectEqual(out, .init(text: "blog is a flat team: it has no director to wake (say --role)", code: 2))
            t.expectEqual(TeamCommand.wake(paths: p, project: "blog", role: "content-lead", trigger: .timer, now: t0).code, 3)
        },

        TestCase("item new: a role proposal never has a default; its payload is checked and kept (P13)") { t in
            let defaulted = RegistroCommand.voce(["new", "--kind", "role_proposal", "--project", "shop", "--title", "Add growth",
                                                  "--option", "add=Add", "--recommended", "add"], now: t0)
            t.expectEqual(defaulted, .failed("a role proposal has no default: nothing is recommended"))
            let json = #"{"role":"growth","name":"Growth","why":"Nobody follows up.","instructions":"Follow up.","tokens":300000}"#
            guard case .wrote(let events, _) = RegistroCommand.voce(["new", "--kind", "role_proposal", "--project", "shop",
                                                                     "--title", "Add growth", "--proposal", json], now: t0),
                  case .created(let item)? = events.first?.change else { return t.fail("not written") }
            t.expectEqual(item.proposal?.role, "growth")
            t.expectEqual(item.options.map(\.id), ["add", "not_now"])
            t.expect(item.recommended == nil, "no default")
            let bad = RegistroCommand.voce(["new", "--kind", "role_proposal", "--project", "shop", "--title", "Add",
                                            "--proposal", #"{"role":"Growth Team","name":"G","why":"w","instructions":"i","tokens":0}"#], now: t0)
            t.expectEqual(bad, .failed("--proposal: role \"Growth Team\" is not a lowercase slug (words joined by -); the budget is a number of tokens a week, above zero"))
        },
    ])

    static func ledgerFileIsPrivate(_ p: LampDPaths) -> Bool {
        let path = p.stateDirectory + "/team-wakes.json"
        guard let mode = (try? FileManager.default.attributesOfItem(atPath: path))?[.posixPermissions] as? NSNumber else { return false }
        return mode.intValue & 0o077 == 0
    }
}
