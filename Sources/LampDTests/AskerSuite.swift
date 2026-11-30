import Foundation
import LampBoardCore
import LampDKit
import TestKit

/// Who speaks for the person (D307): the processes above, closed. Verifier three
/// walked round the variables with `env -u`, `env -i`, `setsid` and `unshare`.
enum AskerSuite {

    typealias Link = RoutineAsker.Link
    static func link(_ name: String, pid: Int32 = 10, ns: String? = "user:[1]", cgroup: String = "0::/user.slice/session-1.scope", system: Bool = true, uid: UInt32? = 0,
                     from: (client: String, server: String)? = nil) -> Link {
        Link(pid: pid, name: name, namespace: ns, cgroup: cgroup, systemProgram: system, uid: uid, from: from)
    }
    static let me = link("LampD", pid: 100, system: false)
    /// The person, logged in from another machine.
    static let login = [link("zsh", pid: 90, system: true, from: ("192.0.2.7", "192.0.2.10")), link("sshd-session", pid: 80), link("sshd", pid: 70, ns: nil), link("systemd", pid: 1, ns: nil)]
    /// An agent's tool shell, under the person's own login.
    static let agent = [link("bash", pid: 95), link("claude", pid: 94, system: false)] + login

    /// The four ways round, each as the processes above it are then.
    static let ways: [(String, [String: String], Link, [Link])] = [
        ("env -u CLAUDECODE", ["PATH": "/usr/bin"], me, [link("env", pid: 99)] + agent),
        ("env -i", [:], me, [link("env", pid: 99)] + agent),
        ("setsid -f", ["PATH": "/usr/bin"], me, [link("systemd", pid: 1, ns: nil)]),
        ("setsid", [:], me, [link("setsid", pid: 99)] + agent),
        ("unshare -U -C", [:], link("LampD", pid: 100, ns: "user:[2]", cgroup: "0::/", system: false), [link("unshare", pid: 99, ns: "user:[1]")] + agent),
        ("setsid -f unshare -U -C", [:], link("LampD", pid: 100, ns: "user:[2]", cgroup: "0::/", system: false), [link("systemd", pid: 1, ns: nil)]),
    ]

    static func asker(_ environment: [String: String], _ me: Link, _ above: [Link]) -> RoutineAsker { RoutineAsker.of(environment: environment, me: me, above: above, team: { _ in nil }) }

    static let suite = TestSuite("lampd: who speaks for the person", [

        TestCase("the person: a terminal or a login of theirs, from elsewhere, nothing of an agent's above, one namespace") { t in
            t.expectEqual(asker([:], me, login), .person)
            t.expectEqual(asker([:], me, [link("bash", pid: 91), link("login", pid: 60), link("systemd", pid: 1, ns: nil)]), .person, "at the console")
            t.expectEqual(asker([:], me, [link("zsh", pid: 90, from: ("198.51.100.7", "198.51.100.10")), link("tailscaled", pid: 50), link("systemd", pid: 1, ns: nil)]), .person, "over tailscale")
            t.expectNil(RoutineAsker.why(environment: ["CLAUDECODE": ""], me: me, above: login), "an empty variable says nothing")
        },
        TestCase("verifier three: env -u, env -i, setsid and unshare are an agent's, each said why") { t in
            for (way, environment, me, above) in ways {
                t.expectEqual(asker(environment, me, above), .agent, way)
                t.expectNotNil(RoutineAsker.why(environment: environment, me: me, above: above), way)
            }
            t.expectEqual(RoutineAsker.why(environment: [:], me: me, above: ways[2].3), "no login of the person's is above it")
            t.expectEqual(RoutineAsker.why(environment: [:], me: ways[4].2, above: login), "it is in a user namespace of its own")
            t.expectEqual(RoutineAsker.why(environment: [:], me: link("LampD", pid: 100, cgroup: "0::/", system: false), above: login), "it is in a cgroup namespace of its own")
        },
        TestCase("what looks like the person and is not: a variable, a door of its own making, a login from this machine, a namespace it cannot show") { t in
            t.expectEqual(RoutineAsker.why(environment: ["CLAUDECODE": "1"], me: me, above: login), "CLAUDECODE is set")
            t.expectEqual(RoutineAsker.why(environment: [:], me: me, above: [link("sshd", pid: 50, system: false), link("systemd", pid: 1, ns: nil)]), "no login of the person's is above it")
            for from in [("127.0.0.1", "127.0.0.1"), ("192.0.2.10", "192.0.2.10"), ("::1", "::1")] {
                t.expectEqual(RoutineAsker.why(environment: [:], me: me, above: [link("zsh", pid: 90, from: from)] + login.dropFirst()), "it logged in from this machine", from.0)
            }
            t.expectEqual(RoutineAsker.why(environment: [:], me: me, above: [link("zsh", pid: 90)] + login.dropFirst()), "its login does not say where it came from")
            // Verifier three: a door it started itself, as the account, or a login from another of this machine's addresses.
            t.expectEqual(RoutineAsker.why(environment: [:], me: me, above: [login[0], link("sshd-session", pid: 80, uid: 1000), link("systemd", pid: 1, ns: nil)]), "no login of the person's is above it")
            t.expectEqual(RoutineAsker.why(environment: [:], me: me, above: login, own: ["192.0.2.7"]), "it logged in from this machine")
            t.expectNil(RoutineAsker.why(environment: [:], me: me, above: [login[0], link("sshd-session", pid: 81, uid: 1000)] + login.dropFirst()), "the person's own login: its root monitor is the door")
            t.expectEqual(RoutineAsker.why(environment: [:], me: link("LampD", pid: 100, ns: nil, system: false), above: login), "it is in a user namespace of its own")
            t.expectEqual(RoutineAsker.why(environment: [:], me: me, above: [link("tmux: server", pid: 40), link("systemd", pid: 1, ns: nil)]), "no login of the person's is above it")
            // A window an agent can open, and run in at once, is no door (lane agents, one door).
            for window in ["gnome-terminal-", "kitty", "konsole", "xterm", "code"] {
                t.expectEqual(RoutineAsker.why(environment: [:], me: me, above: [link("bash", pid: 91), link(window, pid: 60), link("systemd", pid: 1, ns: nil)]), "no login of the person's is above it", window)
            }
            t.expectEqual(RoutineAsker.of(environment: [:], me: link("LampD", cgroup: "0::/user.slice/lampboard-task-abc.service"), above: login, team: { $0 == "abc" ? .init(project: "shop", role: "qa") : nil }),
                          .role(project: "shop", role: "qa"))
        },
        TestCase("the three verbs of the person's, each way round: the clock stays off, no skill is kept, no team is written") { t in
            let p = TeamSuite.home(), folder = p.home + "/shop"
            for (way, environment, me, above) in ways {
                let who = asker(environment, me, above)
                t.expectNotNil(who.refusal(["routine", "clock", "on"]), way)
                t.expectNotNil(who.refusal(["skill", "add", "a/b/c"]), way)
                let out = TeamFolderCommand.run(["team", "install", "front-desk", "--folder", folder], paths: p, input: { Data() }, asker: who) ?? .init(text: "", code: 0)
                t.expectEqual(out.code, 1, "\(way): \(out.text)")
                t.expect(!FileManager.default.fileExists(atPath: folder), way)
            }
            t.expectNil(asker([:], me, login).refusal(["routine", "clock", "on"]), "the person")
        },
        TestCase("the processes above, read from /proc: nearest first, a program of the system's told from a copy, a login's address, what cannot be read is nil") { t in
            let files: [String: String] = ["/proc/100/stat": "100 (LampD) S 90 1", "/proc/90/stat": "90 (zsh) S 80 1", "/proc/80/stat": "80 (sshd-session) S 1 1", "/proc/1/stat": "1 (systemd) S 0 0",
                                           "/proc/90/environ": "HOME=/h\0SSH_CONNECTION=192.0.2.7 50000 192.0.2.10 22\0", "/proc/100/cgroup": "0::/user.slice\n",
                                           "/proc/80/status": "Name:\tsshd-session\nUid:\t0\t0\t0\t0\n", "/proc/90/status": "Uid:\t1000\t1000\t1000\t1000\n"]
            let links: [String: String] = ["/proc/100/exe": "/opt/example/LampD", "/proc/90/exe": "/usr/bin/zsh", "/proc/80/exe": "/usr/lib/openssh/sshd-session", "/proc/1/exe": "/usr/lib/systemd/systemd",
                                           "/proc/100/ns/user": "user:[1]", "/proc/90/ns/user": "user:[1]", "/proc/80/ns/user": "user:[1]"]
            let owners: [String: (UInt32, UInt16)] = ["/opt/example/LampD": (1000, 0o755), "/usr/bin/zsh": (0, 0o755), "/usr/lib/openssh/sshd-session": (0, 0o755), "/usr/lib/systemd/systemd": (0, 0o777)]
            func made(_ files: [String: String]) -> ProcessTree {
                ProcessTree(read: { files[$0].map { Data($0.utf8) } }, readLink: { links[$0] }, owner: { owners[$0].map { (uid: $0.0, mode: $0.1) } })
            }
            var tree = made(files)
            let above = tree.above(100)
            t.expectEqual(above.map(\.name), ["zsh", "sshd-session", "systemd"])
            t.expectEqual(above.map(\.systemProgram), [true, true, false], "one anybody may write is not the system's")
            t.expectEqual(above.first?.from?.client, "192.0.2.7")
            t.expectEqual(above.first?.from?.server, "192.0.2.10")
            t.expectNil(above.last?.namespace)
            t.expectEqual(above.map(\.uid), [1000, 0, nil])
            t.expectEqual(tree.link(100).map { RoutineAsker.of(environment: [:], me: $0, above: above, team: { _ in nil }) }, .person)
            // Verifier three: a link named sshd-session to another program of root's is no door.
            var forged = links
            forged["/proc/80/exe"] = "/usr/bin/python3"
            let lied = ProcessTree(read: { files[$0].map { Data($0.utf8) } }, readLink: { forged[$0] }, owner: { _ in (uid: 0, mode: 0o755) })
            t.expectEqual(lied.above(100).map(\.systemProgram), [true, false, true], "zsh is zsh; sshd-session is python3")
            t.expectEqual(lied.link(100).map { RoutineAsker.of(environment: [:], me: $0, above: lied.above(100), team: { _ in nil }) }, .agent)
            t.expect(!ProcessTree.addresses().isEmpty, "this machine has addresses")
            tree = made(files.filter { $0.key != "/proc/80/stat" })
            t.expectEqual(tree.above(100).map(\.name), ["zsh"], "it stops where it cannot read")
            t.expectEqual(tree.link(100).map { RoutineAsker.of(environment: [:], me: $0, above: tree.above(100), team: { _ in nil }) }, .agent)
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
