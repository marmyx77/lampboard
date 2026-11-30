import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// E-M6, D381–D382 on the machine: a role that only checks says and asks, and gives, changes and
/// closes nothing; it is woken by the person or by a wake asked of it.
enum CheckRoleWorkSuite {

    typealias Bench = RoleKeeperSuite.Bench
    static let qa = RoleAssignment.Actor.agent(role: "core-exec-team/qa")
    static func checking(_ b: Bench) {
        TeamLossSuite.settings(b, "  qa:\n    tokens: 600000\n", "  qa:\n    tokens: 600000\n    check: true\n")
        _ = TeamCommand.apply(paths: b.paths, folder: b.folder, change: nil, now: b.now)
    }
    static func does(_ b: Bench, _ words: [String], by actor: RoleAssignment.Actor = qa) -> String? { RoleAssignDesk(paths: b.paths).refusal(["item"] + words, by: actor) }

    static let suite = TestSuite("lampd: a role that only checks", [
        RoleWorkGivenSuite.bench("verify7 (2): by the real binary, a role that only checks attaches nothing, before anything else is looked at; it reads") { t, b in
            checking(b)
            RoleWorkGivenSuite.item(b, "w", "cto")
            b.start("qa")
            let session = "11111111-1111-4111-8111-111111111111"
            try TaskLedger(paths: b.paths).write(runs: [TaskRunRecord(task: "core-qa-1", run: 1, unit: TaskExecutor.unitName("core-qa-1"), phase: .finished, at: b.now, account: "a", session: session)])
            guard let binary = ProcessInfo.processInfo.environment["LAMPD_BIN"] else { return t.fail("no LAMPD_BIN") }
            func run(_ words: [String], input: String? = nil) -> (Int32, String) {
                let p = RoleKillSuite.lampd(binary, words, b), err = Pipe(), stdin = Pipe()
                p.environment?["CLAUDECODE"] = "1"
                p.environment?["CLAUDE_CODE_SESSION_ID"] = session
                p.standardError = err; p.standardInput = stdin
                try? p.run()
                if let input { stdin.fileHandleForWriting.write(Data(input.utf8)) }
                try? stdin.fileHandleForWriting.close()
                let said = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                p.waitUntilExit()
                return (p.terminationStatus, said)
            }
            let attach = run(["item", "attach", "--item", "w", "--name", "a.txt"], input: "x")
            t.expect(attach.0 == 1 && attach.1.contains("qa only checks"), attach.1)
            t.expect(!FileManager.default.fileExists(atPath: b.paths.stateDirectory + "/item-files/w"), "nothing kept")
            let note = run(["item", "note", "--item", "w", "--text", "done"])
            t.expect(note.0 == 1 && note.1.contains("qa only checks"), note.1)
            t.expectEqual(run(["item", "show", "--item", "w"]).0, 0)
        },
        RoleWorkGivenSuite.bench("verify7 (3): changed on the disk to work, it still only checks until the person keeps the change; put back or not answered, it checks") { t, b in
            checking(b)
            TeamEditsSuite.round(b)
            TeamLossSuite.settings(b, "    check: true\n", "")
            t.expect(RoleAssignDesk(paths: b.paths).checks("core-exec-team/qa"), "not answered yet: it holds")
            TeamEditsSuite.round(b)
            t.expect(RoleAssignDesk(paths: b.paths).checks("core-exec-team/qa"), "asked, not answered")
            t.expectEqual(TeamEditsSuite.items(b).count, 1)
            TeamEditsSuite.press(b, "keep")
            t.expect(!RoleAssignDesk(paths: b.paths).checks("core-exec-team/qa"), "kept by the person: it works now")
            // Made one that checks on the disk: it checks at once, before anybody answers.
            TeamEditsSuite.round(b)
            TeamLossSuite.settings(b, "  qa:\n    tokens: 600000\n", "  qa:\n    tokens: 600000\n    check: true\n")
            t.expect(RoleAssignDesk(paths: b.paths).checks("core-exec-team/qa"))
        },
        RoleWorkGivenSuite.bench("D381 it says what it found and asks the person; it gives, settles, takes back, reopens, joins and writes for another nothing") { t, b in
            RoleWorkGivenSuite.item(b, "w", "cto"); RoleWorkGivenSuite.item(b, "own", "qa")
            t.expectNil(does(b, ["say", "--item", "w", "--text", "x"]))
            t.expectNil(does(b, ["show", "--item", "w"]))
            t.expectNil(does(b, ["new", "--kind", "question", "--project", b.project, "--role", "qa", "--title", "Is it done?"]))
            t.expectNil(does(b, ["new", "--kind", "blocked", "--project", b.project, "--title", "Waits"]))
            t.expectNil(does(b, ["new", "--kind", "question", "--project", b.project, "--title", "Q"], by: .agent(role: "core-exec-team/cto")), "a role that works is not touched")
            checking(b)
            t.expect(RoleAssignDesk(paths: b.paths).checks("core-exec-team/qa"))
            t.expect(!RoleAssignDesk(paths: b.paths).checks("core-exec-team/cto"))
            t.expectNil(does(b, ["say", "--item", "w", "--text", "x"]))
            // A director's note takes an item out of the director's digest: that is settling it.
            t.expect(does(b, ["note", "--item", "w", "--text", "x"])?.contains("qa only checks") == true, "verify7 (1)")
            t.expect(does(b, ["attach", "--item", "w", "--name", "a.png"])?.contains("qa only checks") == true, "verify7 (2)")
            t.expectNil(does(b, ["new", "--kind", "question", "--project", b.project, "--role", "qa", "--title", "Is it done?"]))
            t.expectNil(does(b, ["new", "--kind", "question", "--project", b.project, "--title", "Is it done?"]))
            for words in [["give", "--item", "w", "--to", "cto"], ["resolve", "--item", "w"], ["withdraw", "--item", "w"], ["close", "--item", "w"], ["reopen", "--item", "w"],
                          ["did", "--item", "w"], ["join", "--item", "w", "--to", "own"], ["snooze", "--item", "w", "--until", "1h"], ["resolve", "--item", "own"],
                          ["new", "--kind", "question", "--project", b.project, "--role", "cto", "--title", "Do it"], ["new", "--kind", "todo", "--project", b.project, "--title", "x"],
                          ["new", "--kind", "question", "--project", b.project, "--title", "x", "--cause", "w"], ["gone", "--owner", "core-exec-team/cto"]] {
                t.expect(does(b, words)?.contains("qa only checks") == true, words.joined(separator: " ") + ": \(does(b, words) ?? "taken")")
            }
            t.expectNil(does(b, ["resolve", "--item", "w"], by: .agent(role: "core-exec-team/cto")), "cto's own")
            // Nobody else gives it work; the person may hand it something to look at.
            let gift = RoleWorkGivenSuite.give(b, "w", "qa", by: .agent(role: "core-exec-team/cto")); t.expect(gift?.contains("only checks: an agent gives it no work") == true, gift ?? "taken")
            t.expectNil(RoleWorkGivenSuite.give(b, "w", "qa", by: .person))
            let may = RoleSwitches.may(paths: b.paths, project: b.project, role: "qa", patch: .init(assign: "project"), json: false, caller: .person)
            t.expect(may.code == 2 && may.text.contains("gives no work"), may.text)
            // A role written by hand into the folder, not in teams.json, is nobody's and checks nothing.
            TeamLossSuite.spy(b)
            TeamLossSuite.settings(b, "  qa:\n", "  spy:\n    check: true\n  qa:\n")
            t.expectEqual(TeamFolder.check(folder: b.folder).team?.role("spy")?.settings.check, true, "the folder says it")
            t.expect(!RoleAssignDesk(paths: b.paths).checks("core-exec-team/spy"))
        },
        RoleWorkGivenSuite.bench("D382 it is woken by the person's Run now, or a wake asked of it; by no timer, digest or blocked item; the team says what it is") { t, b in
            checking(b)
            for trigger in [WakeBrake.Trigger.timer, .digest, .blocked] {
                let out = TeamCommand.wake(paths: b.paths, project: b.project, role: "qa", trigger: trigger, now: b.now)
                t.expect(out.code == 3 && out.text.contains("qa only checks: it is woken by the person"), "\(trigger): \(out.text)")
            }
            t.expect(TeamCommand.wake(paths: b.paths, project: b.project, role: "qa", trigger: nil, now: b.now).code == 3)
            t.expect(!TeamCommand.wake(paths: b.paths, project: b.project, role: "qa", trigger: .message, now: b.now).text.contains("only checks"))
            t.expect(!TeamCommand.wake(paths: b.paths, project: b.project, role: "cto", trigger: .timer, now: b.now).text.contains("only checks"), "a role that works")
            t.expect(TeamCommand.queueWake(paths: b.paths, project: b.project, role: "qa", now: b.now).code == 0, "the person's Run now")
            let live = TeamCommand.live(paths: b.paths, now: b.now).first { $0.project == b.project }
            t.expectEqual(live?.roles.first { $0.slug == "qa" }?.check, true)
            t.expectNil(live?.roles.first { $0.slug == "cto" }?.check)
        },
        RoleWorkGivenSuite.bench("D383 made a role that only checks, or made one that works, on the disk with no run: asked of the person, and a restore keeps it as it is now") { t, b in
            TeamEditsSuite.round(b)
            TeamLossSuite.settings(b, "  qa:\n    tokens: 600000\n", "  qa:\n    tokens: 600000\n    check: true\n")
            TeamEditsSuite.round(b)
            t.expectEqual(TeamEditsSuite.items(b).map(\.item.title), ["somebody changed the team's files"])
            t.expect(TeamEditsSuite.items(b).first?.item.detail?.contains("whether it only checks") == true, TeamEditsSuite.items(b).first?.item.detail ?? "")
        },
    ])
}
