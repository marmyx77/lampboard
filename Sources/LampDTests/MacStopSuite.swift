import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The person's Stop of a run, from the Mac, over its link (D334): the real `lampd
/// mac-link`, a real run, through a login and without one.
enum MacStopSuite {
    typealias S = StopSuite

    /// `lampd mac-link` given one line, through `door` (a program named as a login,
    /// the system's own shell under that name) or straight; what it said back, read whole.
    static func link(_ systemd: S.Systemd, _ line: MacToNode, door: Bool, environment extra: [String: String] = [:]) -> [NodeToMac] {
        guard let binary = ProcessInfo.processInfo.environment["LAMPD_BIN"], let text = MacNodeLink.encode(line) else { return [] }
        let process = Process()
        var environment = systemd.environment.merging(extra) { $1 }
        if door {
            // The name is the door's, the program root's: what the kernel and /proc show of a login.
            let sshd = systemd.home + "/door/sshd"
            try? FileManager.default.createDirectory(atPath: systemd.home + "/door", withIntermediateDirectories: true)
            try? FileManager.default.createSymbolicLink(atPath: sshd, withDestinationPath: "/bin/bash")
            environment["SSH_CONNECTION"] = "192.0.2.7 50000 192.0.2.10 22"
            process.executableURL = URL(fileURLWithPath: sshd)
            process.arguments = ["-c", "'\(binary)' mac-link; true"]
        } else {
            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = ["mac-link"]
        }
        process.environment = environment
        let input = Pipe(), path = systemd.home + "/link-\(UUID().uuidString)"
        _ = FileManager.default.createFile(atPath: path, contents: nil)
        process.standardInput = input
        process.standardOutput = FileHandle(forWritingAtPath: path)
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        input.fileHandleForWriting.write(Data((text + "\n").utf8))
        // The answer comes before the Mac's side is closed.
        _ = S.wait(20) { ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").contains("\"stopped\"") }
        try? input.fileHandleForWriting.close()
        process.waitUntilExit()
        return ((try? String(contentsOfFile: path, encoding: .utf8)) ?? "").split(separator: "\n").compactMap { MacNodeLink.decode(NodeToMac.self, String($0)) }
    }

    static let suite = TestSuite("lampd: the Mac's Stop", [

        TestCase("D334: the real mac-link stops a live run for the person, said back; an agent's hands are refused and nothing moves") { t in
            WorkF.with(t) { p in
                let systemd = S.Systemd(p)
                let q = LampDPaths.current(environment: systemd.environment)
                let (file, pidFile) = S.task(p, systemd, "t1")
                guard let started = systemd.lampd("task", "start", "--spec", file) else { return t.fail("LAMPD_BIN is not set: nothing was tried") }
                t.expectEqual(started.code, 0, started.out)
                t.expect(S.wait { FileManager.default.fileExists(atPath: pidFile) }, "the agent works")
                let agent = (try? String(contentsOfFile: pidFile, encoding: .utf8)) ?? ""
                // An agent's: its variable, through the same door.
                let refused = link(systemd, MacToNode(stop: MacRunStop(task: "t1", reason: "enough"), at: Date()), door: true, environment: ["CLAUDECODE": "1"])
                t.expectEqual(refused, [], "the link itself is refused to an agent: not a word back, not a beat")
                t.expect(S.alive(agent), "nothing moved")
                t.expectEqual(RunSuite.get(q, "t1#1")?.stopRequestedAt, nil)
                // The person's, through a login from another machine.
                let said = link(systemd, MacToNode(stop: MacRunStop(task: "t1", reason: "enough"), at: Date()), door: true)
                t.expectEqual(said.compactMap(\.stopped), [MacRunStopped(task: "t1", outcome: "stopped", words: "t1#1 is stopped: nothing of it is alive")])
                t.expect(!S.alive(agent), "nothing of it is left")
                let run = RunSuite.get(q, "t1#1")
                t.expectEqual(run?.state, .cancelled); t.expectEqual(run?.stopBy, "the Mac"); t.expectEqual(run?.stopSource, "operator"); t.expectEqual(run?.stopReason, "enough")
                // Again: it had ended; one with no run, and a line that names no task.
                t.expectEqual(link(systemd, MacToNode(stop: MacRunStop(task: "t1"), at: Date()), door: true).compactMap(\.stopped).map(\.outcome), ["nothing"])
                t.expectEqual(link(systemd, MacToNode(stop: MacRunStop(task: "../t1"), at: Date()), door: true).compactMap(\.stopped), [], "refused as a line")
                t.expectEqual(systemd.lines("started").count, 1, "nothing started again")
            }
        },

        TestCase("D334: a Stop line is one thing, and names a task by its id") { t in
            t.expectNil(MacToNode(stop: MacRunStop(task: "t1"), at: Date()).problem)
            t.expectEqual(MacToNode(stop: MacRunStop(task: "t 1"), at: Date()).problem, "a stop names a task by its id")
            t.expectEqual(MacToNode(stop: MacRunStop(task: ""), at: Date()).problem, "a stop names a task by its id")
            t.expectEqual(MacToNode(stop: MacRunStop(task: "t1", reason: String(repeating: "a", count: 501)), at: Date()).problem, "a stop's reason is at most 500 bytes")
            t.expectEqual(MacToNode(team: TeamAction(verb: .stop, project: "shop"), stop: MacRunStop(task: "t1"), at: Date()).problem, "a line from the Mac carries exactly one thing")
        },
    ])
}
