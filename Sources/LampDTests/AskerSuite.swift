import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// Who speaks for the person (D307), read as `Caller` reads it: verifier three walked round the
/// variables with `env -u`, `env -i`, `setsid` and `unshare` (those are `Caller`'s cases, in
/// CallerSuite), and the door is `Caller.door`'s (CallerSuite too). Here: what RoutineAsker makes
/// of them, and the three verbs of the person's each way round.
enum AskerSuite {

    static let user = "0::/user.slice/session-1.scope"
    static let door = Caller.Door.login(from: "192.0.2.7")
    static func asker(_ caller: Caller, _ door: Caller.Door, cgroup: String = user) -> RoutineAsker {
        RoutineAsker.of(caller: caller, door: door, cgroup: cgroup, team: { _ in nil })
    }
    /// The ways round, each as `Caller` and `Caller.door` read them.
    static let ways: [(String, Caller, Caller.Door)] = [
        ("env -u CLAUDECODE, under claude", .agent("run by claude"), door),
        ("env -i, under claude", .agent("run by claude"), door),
        ("setsid -f, no login above", .person, .none("no login of the system's ssh server is above it")),
        ("unshare -U -C", .agent("run in a user namespace of its own"), door),
        ("a tmux pane of the person's", .person, .none("no login of the system's ssh server is above it")),
        ("a login from this machine", .person, .none("it logged in from this machine")),
    ]

    static let suite = TestSuite("lampd: who speaks for the person", [

        TestCase("the person: Caller's person, come in by a door") { t in
            t.expectEqual(asker(.person, door), .person)
            t.expectEqual(asker(.person, .none("its login does not say where it came from")), .agent, "no door, no person")
            t.expectEqual(asker(.agent("CLAUDECODE is set"), door), .agent, "an agent through a door is an agent")
        },
        TestCase("verifier three's ways round, as Caller reads them: each an agent's") { t in
            for (way, caller, door) in ways { t.expectEqual(asker(caller, door), .agent, way) }
            // Caller's own reading of the first four (CallerSuite has the rest).
            t.expect(Caller.of(environment: [:], cgroup: user, ancestors: ["env", "bash", "claude"]) != .person, "env -i under claude")
            t.expect(Caller.of(environment: ["CLAUDECODE": "1"], cgroup: user, ancestors: ["bash"]) != .person, "a variable")
            t.expect(Caller.of(environment: [:], cgroup: "0::/", ancestors: [], apart: true) != .person, "a namespace of its own")
            t.expect(!Caller.door(me: Caller.Hop(name: "LampD"), above: [Caller.Hop(name: "bash"), Caller.Hop(name: "tmux: server")]).isOpen, "a pane is no door")
        },
        TestCase("a role's run is that role's, whoever it says it is; a unit nobody knows is an agent's") { t in
            let unit = "0::/user.slice/lampboard-task-abc.service"
            t.expectEqual(RoutineAsker.of(caller: .person, door: door, cgroup: unit, team: { $0 == "abc" ? .init(project: "shop", role: "qa") : nil }), .role(project: "shop", role: "qa"))
            t.expectEqual(RoutineAsker.of(caller: .person, door: door, cgroup: unit, team: { _ in nil }), .agent)
        },
        TestCase("the three verbs of the person's, each way round: the clock stays off, no skill is kept, no team is written") { t in
            let p = TeamSuite.home(), folder = p.home + "/shop"
            for (way, caller, door) in ways {
                let who = asker(caller, door)
                t.expectNotNil(who.refusal(["routine", "clock", "on"]), way)
                t.expectNotNil(who.refusal(["skill", "add", "a/b/c"]), way)
                let out = TeamFolderCommand.run(["team", "install", "front-desk", "--folder", folder], paths: p, input: { Data() }, asker: who) ?? .init(text: "", code: 0)
                t.expectEqual(out.code, 1, "\(way): \(out.text)")
                t.expect(!FileManager.default.fileExists(atPath: folder), way)
            }
            t.expectNil(asker(.person, door).refusal(["routine", "clock", "on"]), "the person")
        },
        TestCase("the binary itself, under a program called claude, by env -u, env -i and setsid: refused, and the clock stays off") { t in
            let home = RoutineMoreSuite.binaryHome()
            let bin = home.p.home + "/bin"
            try? FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
            _ = FileManager.default.createFile(atPath: bin + "/claude", contents: Data("#!/bin/sh\nexec \"$@\"\n".utf8), attributes: [.posixPermissions: 0o755])
            let here = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("LampD").path
            let lampd = ProcessInfo.processInfo.environment["LAMPD_BIN"] ?? here
            for way in [["/usr/bin/env", "-u", "CLAUDECODE"], ["/usr/bin/env", "-i", "LAMPBOARD_HOME=\(home.p.home)", "HOME=\(home.p.home)"], ["/usr/bin/setsid", "-w"]] {
                let process = Process(), out = Pipe()
                process.executableURL = URL(fileURLWithPath: bin + "/claude")
                process.arguments = way + [lampd, "routine", "clock", "on"]
                process.environment = home.environment.merging(["CLAUDECODE": "1"]) { $1 }
                (process.standardOutput, process.standardError, process.standardInput) = (out, out, FileHandle.nullDevice)
                guard (try? process.run()) != nil else { return t.fail("\(way) did not run") }
                let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                process.waitUntilExit()
                t.expectEqual(process.terminationStatus, 1, "\(way): \(text)")
                t.expect(text.contains("only the person does this: routine clock"), "\(way): \(text)")
            }
            t.expectEqual((try? RoutineDesk(paths: home.p).switchState())?.isOn, false)
        },
    ])
}
