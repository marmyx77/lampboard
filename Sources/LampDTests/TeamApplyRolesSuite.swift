import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// J7, item 4: `lampd team apply` leaves a team's roles as the person left them — on stays
/// on, off stays off — and says which, with the real lampd.
enum TeamApplyRolesSuite {

    typealias Bench = RoleKeeperSuite.Bench
    static func bench(_ name: String, _ body: @escaping (Assertions, Bench, TeamDesk) throws -> Void) -> TestCase { TeamDeskSuite.bench(name, body) }

    static let on = "every role starts by itself"

    static func change(_ b: Bench, _ line: String) -> String {
        let text = TeamDeskSuite.words(b, line)
        let data = (try? JSONEncoder().encode(TeamApplyWire(files: [TeamDeskSuite.entry: text]))) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    static let suite = TestSuite("lampd: team apply keeps the roles' word", [
        bench("J7: roles on, an apply as it is and an apply with a change keep them on, and say so; config.json keeps the project") { t, b, _ in
            let p = b.project
            let said = TeamDeskSuite.lampd(b, ["team", "roles", "--project", p, "on"])
            t.expectEqual(said.code, 0, said.out + said.err)
            t.expect(said.out.contains(on), said.out)
            let plain = TeamDeskSuite.lampd(b, ["team", "apply", "--folder", b.folder])
            t.expectEqual(plain.code, 0, plain.out + plain.err)
            t.expect(plain.out.contains(on), "apply says the roles stay on: \(plain.out)")
            let changed = TeamDeskSuite.lampd(b, ["team", "apply", "--folder", b.folder, "--files", "-"], input: change(b, "One more line."))
            t.expectEqual(changed.code, 0, changed.out + changed.err)
            t.expect(changed.out.contains(on), "apply with a change says the roles stay on: \(changed.out)")
            let after = TeamDeskSuite.lampd(b, ["team", "roles", "--project", p])
            t.expect(after.out.contains(on), "still on: \(after.out)")
            t.expect(LampDConfig.load(b.paths.configFile).config.teams.contains(p), "config.json keeps the project")
        },
        bench("J7: roles off, apply leaves them off, turns nothing on, and says how to") { t, b, _ in
            let p = b.project
            let before = FileManager.default.contents(atPath: b.paths.configFile)
            let plain = TeamDeskSuite.lampd(b, ["team", "apply", "--folder", b.folder])
            t.expectEqual(plain.code, 0, plain.out + plain.err)
            t.expect(plain.out.contains("«Roles start by themselves» on its team's page"), "apply says how to turn them on: \(plain.out)")
            // Item 64: the New project form shows this reply; product text names no command.
            t.expect(!plain.out.contains("lampd team roles"), "no command for the person to type: \(plain.out)")
            t.expect(!plain.out.contains(on), plain.out)
            t.expectEqual(FileManager.default.contents(atPath: b.paths.configFile), before, "config.json untouched")
            t.expect(!TeamDeskSuite.lampd(b, ["team", "roles", "--project", p]).out.contains(on), "still off")
        },
        bench("J7: Add a team over one that is there (the Mac's wire says nothing was there) writes nothing") { t, b, _ in
            let was = TeamDeskSuite.text(b, "TEAM.md")
            // A team that checks: what it would write over is the only reason not to.
            let wire = TeamApplyWire.adding(["TEAM.md": (was ?? "") + "\nAnother team's words.\n"])
            let input = String(decoding: (try? JSONEncoder().encode(wire)) ?? Data(), as: UTF8.self)
            let said = TeamDeskSuite.lampd(b, ["team", "apply", "--folder", b.folder, "--files", "-"], input: input)
            t.expect(said.code != 0, said.out + said.err)
            t.expectEqual(TeamDeskSuite.text(b, "TEAM.md"), was, "TEAM.md as it was")
        },
        bench("J7: Attach's scripts with the real lampd: a team already there is registered as it is; switched to tasks, the old sidecar is kept and the new one registered") { t, b, _ in
            guard let binary = ProcessInfo.processInfo.environment["LAMPD_BIN"] else { return t.fail("no LAMPD_BIN") }
            let bin = b.paths.home + "/.local/bin"
            try? FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
            try? FileManager.default.createSymbolicLink(atPath: bin + "/lampd", withDestinationPath: binary)
            let folder = b.probe.root + "/tennis-team"
            try? FileManager.default.copyItem(atPath: TeamSuite.fixtures + "/core-exec-team", toPath: folder)
            // The catalog's teams run every role as a task (J3): this one was kept by hand with its cto in tmux.
            let yaml = folder + "/.lampboard.yaml"
            try? ((try? String(contentsOfFile: yaml, encoding: .utf8)) ?? "").replacingOccurrences(of: "  cto:\n", with: "  cto:\n    runs: tmux\n    permissions: skip\n")
                .write(toFile: yaml, atomically: true, encoding: .utf8)
            let entry = folder + "/TEAM.md"
            try? ((try? String(contentsOfFile: entry, encoding: .utf8)) ?? "").replacingOccurrences(of: "slug: core-exec-team", with: "slug: tennis-team")
                .write(toFile: entry, atomically: true, encoding: .utf8)
            func sh(_ script: String, input: String = "") -> (passed: Bool, text: String) {
                let process = Process(), out = Pipe(), stdin = Pipe()
                process.executableURL = URL(fileURLWithPath: "/bin/sh")
                process.arguments = ["-c", script]
                process.environment = ["HOME": b.paths.home, "PATH": "/usr/bin:/bin", ClaudeEngine.machineVariable: "cli", "LAMPBOARD_HOME": b.paths.home].merging(b.environment) { $1 }
                process.standardOutput = out; process.standardInput = stdin
                do { try process.run() } catch { return (false, "\(error)") }
                try? stdin.fileHandleForWriting.write(contentsOf: Data(input.utf8))
                try? stdin.fileHandleForWriting.close()
                let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                return TeamFolder.applied(said)
            }
            func registered() -> TeamsConfig.Team? { TeamsConfig.load(b.paths.teamsFile).projects["tennis-team"] }
            t.expectEqual(registered(), nil, "not registered before Attach")
            let plain = sh(TeamBringIn.registerScript(folder: folder))
            t.expect(plain.passed, plain.text)
            t.expectEqual(registered()?.roles?.sorted(), ["ceo", "cto", "qa"], "registered with its roles")
            t.expectEqual(registered()?.folder, folder)
            // The person's click: cto from tmux to a task, the old file kept.
            let sidecar = (try? String(contentsOfFile: folder + "/.lampboard.yaml", encoding: .utf8)) ?? ""
            guard let edit = TeamBringIn.edit(files: TeamFolder.read(folder: folder).files, tasks: true, account: nil) else { return t.fail("no tmux role in the fixture") }
            t.expectEqual(edit.base, [".lampboard.yaml": sidecar], "what it was read as")
            let wire = TeamApplyWire(files: edit.files, base: edit.base)
            let kept = TeamBringIn.keptName(b.now)
            let changed = sh(TeamBringIn.changeScript(folder: folder, kept: kept),
                             input: String(decoding: (try? JSONEncoder().encode(wire)) ?? Data(), as: UTF8.self))
            t.expect(changed.passed, changed.text)
            t.expectEqual(try? String(contentsOfFile: folder + "/" + kept, encoding: .utf8), sidecar, "the old file kept beside it")
            t.expectEqual(try? String(contentsOfFile: folder + "/.lampboard.yaml", encoding: .utf8), edit.text)
            t.expectEqual(TeamFolder.check(folder: folder).team?.roles.filter { $0.settings.runs == .tmux }.count, 0)
            // Changed since it was read: nothing written, nothing kept over.
            let stale = TeamApplyWire(files: [".lampboard.yaml": sidecar], base: [".lampboard.yaml": "another reading\n"])
            let refused = sh(TeamBringIn.changeScript(folder: folder, kept: kept + "-2"),
                             input: String(decoding: (try? JSONEncoder().encode(stale)) ?? Data(), as: UTF8.self))
            t.expect(!refused.passed, refused.text)
            t.expectEqual(try? String(contentsOfFile: folder + "/.lampboard.yaml", encoding: .utf8), edit.text, "not written over")
        },
    ])
}
