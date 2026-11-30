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
            t.expectNil(does(b, ["note", "--item", "w", "--text", "x"]))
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
