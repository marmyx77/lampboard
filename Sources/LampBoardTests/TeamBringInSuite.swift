@testable import LampBoardCore
import Foundation
import TestKit

/// J7: a folder that has a team already is brought in as it is — registered, what lampd
/// will not run of it said, its file changed only on the person's click, never written over.
enum TeamBringInSuite {

    static let fixture = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Tests/teams/core-exec-team").path

    /// The catalog's teams run every role as a task (J3): the team here was kept by hand with its cto in tmux.
    static func files() -> [String: String] {
        var files = TeamFolder.read(folder: fixture).files
        files[TeamFormat.sidecar] = files[TeamFormat.sidecar]?.replacingOccurrences(of: "  cto:\n", with: "  cto:\n    runs: tmux\n    permissions: skip\n")
        return files
    }

    static let sidecar = """
    schema: lampboard/v1
    mode: org
    director: ceo
    account: default
    # the person's own note
    roles:
      ceo:
        agent: claude
        runs: task
      cto:
        runs: tmux   # kept by hand
        permissions: skip
      qa:
        runs: tmux
    """

    static let suite = TestSuite("A team already in a folder, brought in", [

        TestCase("J7: Attach says what it will do with the team, not that the column shows it by itself") { t in
            let found = AttachFindings.parse("folder=1\ngit=0\nteam=1\n", conversations: 0)
            t.expect(found.contains { $0.text == "A team: TEAM.md is there; Attach registers it as its files say, and nothing starts" }, "\(found.map(\.text))")
            t.expect(!found.contains { $0.text.contains("its column shows it once attached") }, "the old promise")
        },

        TestCase("J7: roles kept in tmux are said, by name, with what to do about them") { t in
            guard let reading = TeamBringIn.read(files: files(), folder: "core-exec-team", accounts: [:]) else { return t.fail("the fixture's team is not read") }
            t.expectEqual(reading.roles, ["ceo", "cto", "qa"])
            t.expectEqual(reading.tmux, ["cto"])
            let words = TeamBringIn.findings(reading).map(\.text)
            t.expect(words.contains { $0.contains("cto") && $0.contains("runs: tmux") && $0.contains("lampd tasks") }, "\(words)")
            t.expectEqual(TeamBringIn.findings(reading).first { $0.text.contains("runs: tmux") }?.mark, .warn)
        },

        TestCase("J7: switching tmux roles to lampd tasks changes those lines only, the person's notes kept, and says the diff") { t in
            guard let edit = TeamBringIn.edit(sidecar: sidecar, tasks: true, account: nil) else { return t.fail("nothing changed") }
            t.expectEqual(edit.diff, ["cto: − runs: tmux   + runs: task", "qa: − runs: tmux   + runs: task"])
            t.expect(edit.text.contains("runs: task   # kept by hand") && edit.text.contains("# the person's own note"), edit.text)
            t.expect(!edit.text.contains("runs: tmux"), edit.text)
            t.expectEqual(edit.text.components(separatedBy: "\n").count, sidecar.components(separatedBy: "\n").count)
            // What it writes still checks as the same team, with no role in tmux.
            var written = files()
            written[TeamFormat.sidecar] = TeamBringIn.edit(sidecar: written[TeamFormat.sidecar] ?? "", tasks: true, account: nil)?.text
            let team = TeamFormat.check(files: written, folder: "core-exec-team").team
            t.expectEqual(team?.roles.filter { $0.settings.runs == .tmux }.count, 0)
            t.expectEqual(team?.roles.count, 3)
            t.expectEqual(TeamBringIn.edit(sidecar: sidecar, tasks: false, account: nil), nil, "nothing asked, nothing changed")
            // From the files as read: the Core says what is written and what it was.
            let fromFiles = TeamBringIn.edit(files: [TeamFormat.sidecar: sidecar, TeamFormat.entry: "x"], tasks: true, account: nil)
            t.expectEqual(fromFiles?.files, [TeamFormat.sidecar: edit.text])
            t.expectEqual(fromFiles?.base, [TeamFormat.sidecar: sidecar])
            t.expectEqual(TeamBringIn.edit(files: [:], tasks: false, account: "home")?.base, [:], "none read, none was there")
            t.expect(TeamBringIn.keptName(Date(timeIntervalSince1970: 1_800_000_000)).hasPrefix(".lampboard.yaml.before-"), "kept beside it")
        },

        TestCase("J7: an account the machine does not know is said, and so is default; a known one is not a warning") { t in
            var odd = files()
            odd[TeamFormat.sidecar] = odd[TeamFormat.sidecar]?.replacingOccurrences(of: "account: default", with: "account: work")
            let unknown = TeamBringIn.read(files: odd, folder: "core-exec-team", accounts: ["home": "/home/me/.claude-home"])
            t.expectEqual(unknown?.account, .unknown("work"))
            t.expectEqual(unknown?.accounts, ["home"])
            let said = unknown.map(TeamBringIn.findings)?.first { $0.text.contains("work") }
            t.expectEqual(said?.mark, .warn)
            t.expect(said?.text.contains("not registered") == true && said?.text.contains("default") == true, said?.text ?? "nothing said")
            let plain = TeamBringIn.read(files: files(), folder: "core-exec-team", accounts: ["home": "/home/me/.claude-home"])
            t.expectEqual(plain?.account, .machineDefault)
            let fallback = plain.map(TeamBringIn.findings)?.first { $0.text.contains("default") }
            t.expectEqual(fallback?.mark, .warn)
            t.expect(fallback?.text.contains("sign-in") == true, fallback?.text ?? "nothing said")
            let known = TeamBringIn.read(files: odd, folder: "core-exec-team", accounts: ["work": "/home/me/.claude-work"])
            t.expectEqual(known?.account, .known(name: "work", folder: "/home/me/.claude-work"))
            t.expectEqual(known.map(TeamBringIn.findings)?.first { $0.text.contains("work") }?.mark, .ok)
            // This Mac keeps no accounts: nothing said of it.
            t.expectEqual(TeamBringIn.read(files: files(), folder: "core-exec-team", accounts: nil)?.account, nil)
            // Picked: the sidecar's line, and only it.
            let picked = TeamBringIn.edit(sidecar: sidecar, tasks: false, account: "home")
            t.expectEqual(picked?.diff, ["account: − default   + home"])
            t.expect(picked?.text.contains("account: home\n") == true && picked?.text.contains("runs: tmux") == true, picked?.text ?? "")
            // What lampd's `team account` prints, read back.
            t.expectEqual(TeamBringIn.accounts("home  /home/me/.claude-home\nwork  /home/me/.claude-work\n"),
                          ["home": "/home/me/.claude-home", "work": "/home/me/.claude-work"])
            t.expectEqual(TeamBringIn.accounts("no account has a folder here: the default one alone\n"), [:])
        },

        TestCase("J7: Add a team over a folder that has one is refused before anything is written; the wire says nothing was there") { t in
            let draft = TeamDraft.blank(name: "core-exec-team").files(slug: "core-exec-team")
            let why = TeamBringIn.overwriting(found: files(), files: draft)
            t.expect(why?.contains("already has a team") == true, why ?? "not refused")
            t.expectEqual(TeamBringIn.overwriting(found: nil, files: draft), nil)
            t.expectEqual(TeamBringIn.overwriting(found: [:], files: draft), nil)
            let wire = String(decoding: (try? JSONEncoder().encode(TeamApplyWire.adding(draft))) ?? Data(), as: UTF8.self)
            t.expect(wire.contains("\"base\":{}"), wire)
        },
    ])
}
