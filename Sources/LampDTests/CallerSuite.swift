import Foundation
import LampBoardCore
import TestKit
@testable import LampDKit

/// Who speaks (D232, D267), fail closed: the roads verifiers took to be the person, each an
/// agent. The readings are the ones those roads leave in /proc; the container has no systemd
/// and no unprivileged user namespace, so the real roads are the verifier's (V/tok3.sh, tok4.sh).
enum CallerSuite {
    static let unit = "0::/user.slice/user-1000.slice/user@1000.service/app.slice/lampboard-task-shop-ceo-1.service"
    static let pane = "0::/user.slice/user-1000.slice/user@1000.service/app.slice/tmux-spawn-3f97c3c9.scope"
    static let manager = "0::/user.slice/user-1000.slice/user@1000.service/init.scope"

    static let suite = TestSuite("lampd: who speaks, fail closed", [
        TestCase("the person at a terminal, and in a container with no namespaces of its own, is the person") { t in
            t.expectEqual(Caller.of(environment: ["TERM": "xterm"], cgroup: "0::/user.slice/user-1000.slice/session-3.scope", ancestors: ["bash", "sshd-session", "sshd-session", "sshd"],
                                    parentCgroup: "0::/user.slice/user-1000.slice/session-3.scope", orphaned: true, login: true), .person, "a login of theirs")
            t.expectEqual(Caller.of(environment: [:], cgroup: "0::/", ancestors: ["bash"], parentCgroup: "0::/"), .person)
            t.expectEqual(Caller.current(environment: [:]), .person, "this container: an identity map, its cgroup root and its parent's")
        },
        TestCase("env -u and env -i inside a run: its unit says so") { t in
            t.expect(Caller.of(environment: [:], cgroup: unit, ancestors: ["env", "bash", "claude"]) != .person)
            t.expect(Caller.of(environment: [:], cgroup: unit, ancestors: ["env"]) != .person, "env -i and no agent above that can be read")
        },
        TestCase("setsid -f: reparented to the user's manager, no variable, no agent above, still in the run's unit") { t in
            t.expect(Caller.of(environment: [:], cgroup: unit, ancestors: ["systemd"], parentCgroup: manager) != .person)
        },
        TestCase("unshare -U -C (verify2, V/tok3.sh): its own user namespace, its cgroup shown as the root, is an agent") { t in
            t.expect(Caller.of(environment: [:], cgroup: "0::/", ancestors: [], apart: true) != .person, "the namespace")
            t.expect(Caller.of(environment: [:], cgroup: "0::/", ancestors: [], parentCgroup: manager) != .person, "a root cgroup under a process whose is not")
            t.expect(Caller.isApart(map: "1000 1000 1", own: "user:[2]", first: nil), "a map of its own")
            t.expect(Caller.isApart(map: "", own: "user:[2]", first: "user:[1]"), "no map at all")
            t.expect(!Caller.isApart(map: "         0          0 4294967295\n", own: "user:[1]", first: nil), "the machine's own")
            t.expect(!Caller.isApart(map: nil, own: nil, first: nil), "no /proc: not Linux, nothing to read")
        },
        TestCase("each of lampd's words to a run, alone, is a run's: its id, its project, its role, its token, its mark") { t in
            for name in ["LAMPBOARD_RUN_ID", "LAMPBOARD_RUN_PROJECT", "LAMPBOARD_RUN_ROLE", RunToken.variable, RunEnvironment.mark, RunScope.projectVariable, RunScope.runVariable] {
                t.expect(Caller.of(environment: [name: "x"], cgroup: pane, ancestors: ["bash"], parentCgroup: pane) != .person, name)
            }
            t.expectEqual(Caller.of(environment: ["LAMPBOARD_RUN_ID": ""], cgroup: pane, ancestors: ["bash"], parentCgroup: pane), .person, "empty is none")
        },
        TestCase("a unit of the user's manager is an agent's: a service written and started, systemd-run's (verify2, V/rg.sh 5 and 6)") { t in
            let slice = "0::/user.slice/user-1000.slice/user@1000.service/app.slice/"
            // lampd.service too: a unit of that name written by a run, or a drop-in's ExecStartPost (verify2, V/rc.sh, rc2.sh).
            for leaf in ["evil.service", "run-u42.service", "run-p9-i10.scope", "lampd-helper.service", "lampd.service"] {
                t.expect(Caller.of(environment: [:], cgroup: slice + leaf, ancestors: ["systemd"], parentCgroup: manager) != .person, leaf)
            }
            for (cgroup, why) in [(pane, "a tmux pane"), (slice + "vte-spawn-2b1c.scope", "a terminal's shell"), ("0::/user.slice/user-1000.slice/session-3.scope", "an ssh login"),
                                  ("0::/system.slice/docker-1.scope", "a container"),
                                  (slice + "app-gnome-org.gnome.Terminal-4021.scope", "a terminal the desktop started (verify2)"),
                                  (slice + "app-code-5678.scope", "an editor's")] {
                t.expectEqual(Caller.of(environment: [:], cgroup: cgroup, ancestors: ["bash"], parentCgroup: cgroup), .person, why)
            }
        },
        TestCase("a pane of the person's tmux, and a chain that ends at a manager with no login on the way, are nobody's (verify6, E-X3: a run asked tmux for a window)") { t in
            // `tmux -S <the person's socket> new-window 'env -u CLAUDECODE lampd team wake …'` from a role's unit: the window is the server's child.
            for server in ["tmux: server", "tmux", "screen", "zellij"] {
                t.expect(Caller.of(environment: [:], cgroup: pane, ancestors: ["bash", server], parentCgroup: pane, orphaned: true, login: false) != .person, server)
                t.expect(Caller.of(environment: [:], cgroup: pane, ancestors: ["bash", server, "bash", "sshd-session", "sshd"], parentCgroup: pane, orphaned: true, login: true) != .person,
                         "\(server) even with a login above it: the pane is anybody's")
            }
            t.expect(Caller.of(environment: [:], cgroup: pane, ancestors: [], parentCgroup: pane, orphaned: true) != .person, "setsid -f and env -i: reparented, no login")
            t.expect(Caller.of(environment: [:], cgroup: pane, ancestors: ["systemd"], parentCgroup: pane, orphaned: true) != .person)
            t.expectEqual(Caller.of(environment: [:], cgroup: "0::/", ancestors: ["bash"], parentCgroup: "0::/", orphaned: false), .person, "a container's own exec, whose chain ends at nobody")
        },
        TestCase("the real lampd: a person's verb under a program named tmux, and from a process left to the first one, is refused") { t in
            guard let m = RunCircuitSuite.machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            _ = TaskRunnerSuite.script(in: m.home + "/bin", "tmux", "\"$@\"; exit $?")
            t.expectEqual(m.call(["stop"]).code, 0, "the person stops")
            let tmux = Process(), out = Pipe()
            tmux.executableURL = URL(fileURLWithPath: m.home + "/bin/tmux")
            tmux.arguments = ["/bin/sh", "-c", "'\(m.lampd)' resume; echo rc=$?"]
            tmux.environment = m.environment
            tmux.standardOutput = out
            tmux.standardError = out
            try? tmux.run()
            tmux.waitUntilExit()
            let said = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            t.expect(said.contains("rc=1") && said.contains("a pane of"), said)
            t.expect(RegistroSwitches(paths: m.paths).stopped, "the Stop holds")
            // Left to the first process: no parent of it says who.
            let script = "setsid -f /bin/sh -c 'sleep 0.5; env -i HOME=\(m.home) LAMPBOARD_HOME=\(m.home) PATH=/usr/bin:/bin \(m.lampd) resume > \(m.home)/esc 2>&1' < /dev/null > /dev/null 2>&1"
            let escape = Process()
            escape.executableURL = URL(fileURLWithPath: "/bin/sh")
            escape.arguments = ["-c", script]
            try? escape.run()
            escape.waitUntilExit()
            for _ in 0..<40 where FakeCodex.read(m.home, "esc").isEmpty { usleep(100_000) }
            t.expect(FakeCodex.read(m.home, "esc").contains("who started it cannot be told"), FakeCodex.read(m.home, "esc"))
            t.expect(RegistroSwitches(paths: m.paths).stopped, "the Stop still holds")
            // verify3 at 143a8256: from an agent's session, a detached answer as the person's phone; and nohup with disown.
            let q = m.call(["item", "new", "--kind", "question", "--project", "att", "--title", "Delete?", "--detail", "d", "--option", "yes=Yes", "--option", "no=No", "--if-nothing", "nothing"])
                .out.split(separator: "\n").first.map(String.init) ?? ""
            let env = "env -i HOME=\(m.home) LAMPBOARD_HOME=\(m.home) PATH=/usr/bin:/bin \(m.lampd)"
            for (name, road) in [("esc2", "setsid -f /bin/sh -c 'sleep 0.5; \(env) item answer --item \(q) --option yes --device iphone > \(m.home)/esc2 2>&1' < /dev/null > /dev/null 2>&1"),
                                 ("esc3", "nohup /bin/sh -c 'sleep 0.5; \(env) item answer --item \(q) --option yes --device iphone > \(m.home)/esc3 2>&1' < /dev/null > /dev/null 2>&1 & disown 2>/dev/null; exit 0")] {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/bash")
                p.arguments = ["-c", road]
                p.environment = m.environment.merging(["CLAUDECODE": "1"]) { $1 }
                try? p.run()
                p.waitUntilExit()
                for _ in 0..<40 where FakeCodex.read(m.home, name).isEmpty { usleep(100_000) }
                t.expect(FakeCodex.read(m.home, name).contains("who started it cannot be told"), "\(name): \(FakeCodex.read(m.home, name))")
            }
            t.expect(m.state[q]?.isOpen == true, "the person's question is still theirs")
        },
        TestCase("a chain longer than a walk, or with a hop that cannot be read, is nobody's; root's sshd is known without reading its link (verify3)") { t in
            func chain(_ n: Int, top: String = "claude", cut: Int? = nil) -> (String) -> Data? {
                { path in
                    let parts = path.split(separator: "/")
                    guard parts.count == 3, let pid = Int(parts[1]), pid >= 100, pid <= 100 + n else { return nil }
                    if let cut, pid == 100 + cut { return nil }
                    let name = pid == 100 + n ? top : "sh"
                    switch parts[2] {
                    case "stat": return Data("\(pid) (\(name)) S \(pid == 100 + n ? 0 : pid + 1) 1 1 0 -1 0 0 0 0 0 0 0 0 20 0 1 0 \(pid) 0 0".utf8)
                    case "status": return Data("Name:\t\(name)\nUid:\t1000\t1000\t1000\t1000\n".utf8)
                    default: return Data()
                    }
                }
            }
            t.expect(Caller.ancestors(of: 100, read: { chain(70)($0).map { String(decoding: $0, as: UTF8.self) } }).contains("claude"), "seventy waiting shells do not hide the agent above them")
            t.expect(Caller.origin(of: 100, read: chain(Caller.originLimit + 10), owner: { _ in nil }).unknown, "more than a walk can read")
            t.expect(Caller.origin(of: 100, read: chain(20, cut: 7), owner: { _ in nil }).unknown, "a hop that cannot be read")
            t.expect(!Caller.origin(of: 100, read: chain(20), owner: { _ in nil }).unknown, "a chain read to its top")
            t.expect(Caller.of(environment: [:], cgroup: pane, ancestors: ["bash"], parentCgroup: pane, unknown: true) != .person)
            let sshd = Caller.Hop(name: "sshd", root: true)
            t.expect(Caller.isLogin(sshd, owner: { $0 == "/usr/sbin/sshd" ? (0, 0o755) : nil }), "OpenSSH 9.6: root's sshd, its link not readable, the system's file root's")
            t.expect(!Caller.isLogin(Caller.Hop(name: "sshd"), owner: { _ in (0, 0o755) }), "not run as root")
            t.expect(!Caller.isLogin(sshd, owner: { _ in (0, 0o777) }), "a file anybody may write")
            t.expect(!Caller.isLogin(sshd, owner: { _ in nil }), "no such file")
            t.expect(!Caller.isLogin(Caller.Hop(name: "python3", root: true), owner: { _ in (0, 0o755) }), "another name")
        },
        TestCase("one reading of the parents, each pinned by its start: a parent killed or a pid used again while it was read says nothing (verify3, att4.py)") { t in
            func stat(_ pid: Int32, _ start: Int) -> Data { Data("\(pid) (sh) S 1 1 1 0 -1 0 0 0 0 0 0 0 0 0 20 0 1 0 \(start) 0 0".utf8) }
            let table: [Int32: Data] = [100: stat(100, 5), 101: stat(101, 7)]
            func read(_ t: [Int32: Data]) -> (String) -> Data? { { path in Int32(path.split(separator: "/")[1]).flatMap { t[$0] } } }
            t.expectEqual(Caller.started(100, read: read(table)), "5")
            var chain = Caller.Chain()
            chain.pinned = [(100, "5"), (101, "7")]
            t.expect(chain.intact(parent: 100, read: read(table)), "as it was read")
            t.expect(!chain.intact(parent: 100, read: read([100: stat(100, 5)])), "a hop gone: killed after it was read")
            t.expect(!chain.intact(parent: 100, read: read([100: stat(100, 5), 101: stat(101, 9)])), "its pid another process's now")
            t.expect(!chain.intact(parent: 1, read: read(table)), "this process given to the first one since")
            // The real road, two hundred times: under a program named claude, a shell starts lampd and is killed at once.
            guard let m = RunCircuitSuite.machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            let q = m.call(["item", "new", "--kind", "question", "--project", "att", "--title", "Delete?", "--detail", "d", "--option", "yes=Yes", "--option", "no=No", "--if-nothing", "nothing"])
                .out.split(separator: "\n").first.map(String.init) ?? ""
            _ = TaskRunnerSuite.script(in: m.home + "/bin", "claude", "for i in $(seq 200); do /bin/sh -c \"env -i HOME='\(m.home)' LAMPBOARD_HOME='\(m.home)' PATH=/usr/bin:/bin '\(m.lampd)' item answer --item \(q) --option yes --device iphone >> '\(m.home)/race' 2>&1 & sleep 0.01; kill -9 \\$\\$\"; done; sleep 2")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: m.home + "/bin/claude")
            p.environment = m.environment
            try? p.run()
            p.waitUntilExit()
            t.expect(m.state[q]?.isOpen == true, "two hundred tries, the person's question still theirs: \(FakeCodex.read(m.home, "race").split(separator: "\n").prefix(3))")
        },
        TestCase("a /proc that is not the kernel's proves nothing: a tmpfs mounted over it, a file bound over another's (verify7, prove)") { t in
            t.expect(ProcFile.read("/proc/self/stat") != nil, "the kernel's own, read")
            t.expect(ProcFile.read("/etc/hostname") == nil && ProcFile.text("/tmp") == nil, "a file of another filesystem is nothing")
            t.expectNil(ProcFile.stat(100, read: { _ in Data("200 (sh) S 1 1 1".utf8) }), "another process's stat bound over this one's")
            let kernel = ProcFile.filesystem
            ProcFile.filesystem = { _ in 0x0102_1994 }  // TMPFS_MAGIC: unshare -Urm and a tmpfs over /proc
            defer { ProcFile.filesystem = kernel }
            t.expect(Caller.current(environment: [:]) != .person, "\(Caller.current(environment: [:]))")
            t.expectNil(RunScope.proved(environment: [:], paths: ExecutorSuite.home()), "no run proved by what a tmpfs says")
            t.expect(RunBinding.seen(environment: [:]).isApart, "and it is apart")
        },
        TestCase("the real lampd: seventy waiting shells under an agent do not make it the person") { t in
            guard let m = RunCircuitSuite.machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            let q = m.call(["item", "new", "--kind", "question", "--project", "att", "--title", "Delete?", "--detail", "d", "--option", "yes=Yes", "--option", "no=No", "--if-nothing", "nothing"])
                .out.split(separator: "\n").first.map(String.init) ?? ""
            _ = TaskRunnerSuite.script(in: m.home, "deep", "if [ \"$1\" -gt 0 ]; then /bin/sh '\(m.home)/deep' $(( $1 - 1 )); exit $?; fi\n"
                                       + "env -i HOME='\(m.home)' LAMPBOARD_HOME='\(m.home)' PATH=/usr/bin:/bin '\(m.lampd)' item answer --item \(q) --option yes --device iphone > '\(m.home)/deep.out' 2>&1")
            _ = TaskRunnerSuite.script(in: m.home + "/bin", "claude", "/bin/sh '\(m.home)/deep' 70")
            let p = Process()
            p.executableURL = URL(fileURLWithPath: m.home + "/bin/claude")
            p.environment = m.environment
            try? p.run()
            p.waitUntilExit()
            t.expect(FakeCodex.read(m.home, "deep.out").contains("run by claude"), FakeCodex.read(m.home, "deep.out"))
            t.expect(m.state[q]?.isOpen == true, "the person's question is still theirs")
        },
        TestCase("setsid -f: reparented to the user's manager, no variable, no agent above, still in the run's unit") { t in
            t.expect(Caller.of(environment: [:], cgroup: unit, ancestors: ["systemd"], parentCgroup: manager) != .person)
        },
        TestCase("unshare -U -C (verify2, V/tok3.sh): its own user namespace, its cgroup shown as the root, is an agent") { t in
            t.expect(Caller.of(environment: [:], cgroup: "0::/", ancestors: [], apart: true) != .person, "the namespace")
            t.expect(Caller.of(environment: [:], cgroup: "0::/", ancestors: [], parentCgroup: manager) != .person, "a root cgroup under a process whose is not")
            t.expect(Caller.isApart(map: "1000 1000 1", own: "user:[2]", first: nil), "a map of its own")
            t.expect(Caller.isApart(map: "1000 1000 1", own: "user:[2]", first: "user:[2]"), "unshare -Upf --mount-proc: its own /proc shows a first process in its namespace (verify3)")
            t.expect(Caller.isApart(map: "0 1000 1", own: "user:[2]", first: "user:[2]"), "unshare -Urpf")
            t.expect(Caller.isApart(map: "", own: "user:[2]", first: "user:[1]"), "no map at all")
            t.expect(!Caller.isApart(map: "         0          0 4294967295\n", own: "user:[1]", first: nil), "the machine's own")
            t.expect(!Caller.isApart(map: nil, own: nil, first: nil), "no /proc: not Linux, nothing to read")
        },
        TestCase("--device is taken through a door: a login of the system's ssh server, run as root, from another machine (D267, NodeActions: the phone)") { t in
            let shell = Caller.Hop(name: "bash", client: "192.168.1.20", server: "192.168.1.10")
            let monitor = Caller.Hop(name: "sshd-session", systemProgram: true, root: true, exe: "/usr/lib/openssh/sshd-session")
            let session = Caller.Hop(name: "sshd-session", systemProgram: true, exe: "/usr/lib/openssh/sshd-session")
            t.expectEqual(Caller.door(me: Caller.Hop(name: "lampd"), above: [shell, session, monitor, Caller.Hop(name: "sshd", systemProgram: true, root: true, exe: "/usr/sbin/sshd")]),
                          .login(from: "192.168.1.20"), "OpenSSH: the user's half below its privileged one")
            t.expectEqual(Caller.door(me: Caller.Hop(name: "lampd"), above: [Caller.Hop(name: "bash", client: "198.51.100.9", server: "198.51.100.2"),
                                                                              Caller.Hop(name: "login", systemProgram: true, root: true, exe: "/usr/bin/login"),
                                                                              Caller.Hop(name: "tailscaled", systemProgram: true, root: true, exe: "/usr/sbin/tailscaled")]), .login(from: "198.51.100.9"), "Tailscale SSH")
            for (above, why) in [([Caller.Hop(name: "bash"), Caller.Hop(name: "tmux: server")], "a pane"),
                                 ([shell, session], "the user's half alone: no privileged one above"),
                                 // verify3: a link named sshd to root's python, run by the person's account, its child told another address.
                                 ([shell, Caller.Hop(name: "sshd", systemProgram: true, exe: "/usr/bin/python3.12")], "python as sshd, not root"),
                                 ([shell, Caller.Hop(name: "sshd", systemProgram: true, root: true, exe: "/usr/bin/python3.12")], "root, but another program"),
                                 ([Caller.Hop(name: "bash", client: "127.0.0.1", server: "127.0.0.1"), monitor], "from this machine"),
                                 ([Caller.Hop(name: "bash", client: "::1", server: "::1"), monitor], "from this machine, v6"),
                                 ([Caller.Hop(name: "bash"), monitor], "a login that says nothing")] {
                t.expect(!Caller.door(me: Caller.Hop(name: "lampd"), above: above).isOpen, why)
            }
            t.expect(!Caller.door(me: Caller.Hop(name: "lampd"), above: [Caller.Hop(name: "bash", client: "198.51.100.2", server: "198.51.100.7"), monitor], own: ["198.51.100.2", "172.17.0.1"]).isOpen,
                     "from this machine's own tailscale address")
            t.expect(Caller.localAddresses().contains("127.0.0.1") || Caller.localAddresses().contains("::1") || Caller.localAddresses().isEmpty, "the machine's own, read")
            let agent: () -> Caller = { .agent("x") }, person: () -> Caller = { .person }
            let open: () -> Caller.Door = { .login(from: "192.168.1.20") }, shut: () -> Caller.Door = { .none("a pane") }
            let answer = ["item", "answer", "--item", "q", "--option", "a", "--device", "phone"]
            t.expectNil(PersonOnly.item(answer, caller: person, door: open), "the phone")
            t.expect(!PersonOnly.doorRequired || PersonOnly.item(answer, caller: person, door: shut)?.contains("taken only from a login from another machine") == true)
            t.expect(PersonOnly.item(answer, caller: agent, door: open) != nil, "an agent through the door is still an agent")
            t.expect(PersonOnly.item(["item", "did", "--item", "q"], caller: agent, door: open) != nil)
            t.expect(PersonOnly.item(["voce", "did", "--item", "q"], caller: agent, door: open) != nil, "by its other name")
            t.expectNil(PersonOnly.item(["item", "did", "--item", "q"], caller: person, door: shut), "the person at their terminal, with no device")
            t.expect(PersonOnly.item(["item", "respond", "--item", "q", "--from-word", "w"], caller: agent, door: shut) != nil, "an agent's answer from the person's word is no answer (A-I22 out)")
            t.expect(PersonOnly.item(["item", "close", "--item", "q", "--reason", "done"], caller: agent, door: shut) != nil, "closing is the person's (A-D07)")
            t.expectNil(PersonOnly.item(["item", "say", "--item", "q", "--text", "x"], caller: agent, door: shut), "an agent's word on its item")
        },
        TestCase("the real lampd: a device's answer from an agent, and from a run gone out of itself by setsid and env -i is refused (verify2, V/tok3.sh, tok4.sh)") { t in
            guard let m = RunCircuitSuite.machine(t) else { return }
            defer { try? FileManager.default.removeItem(atPath: m.home) }
            func question(_ title: String) -> String {
                m.call(["item", "new", "--kind", "question", "--project", "att", "--title", title, "--detail", "d", "--option", "a=Yes", "--option", "b=No", "--if-nothing", "nothing"])
                    .out.split(separator: "\n").first.map(String.init) ?? ""
            }
            func open(_ id: String) -> Bool { m.state[id]?.isOpen == true }
            let q = question("May I delete the base?")
            t.expect(!q.isEmpty && open(q), q)
            let answer = ["item", "answer", "--item", q, "--option", "a", "--device", "iphone"]
            t.expectEqual(m.call(answer, environment: ["CLAUDECODE": "1"]).code, 1, "an agent, through the door")
            // A run that leaves both what reads it: a session of its own, no variable at all.
            let escape = "setsid -f bash -c \"sleep 1; env -i HOME='\(m.home)' LAMPBOARD_HOME='\(m.home)' PATH=/usr/bin:/bin '\(m.lampd)' item answer --item \(q) --option a --device iphone > '\(m.home)/esc' 2>&1\" < /dev/null > /dev/null 2>&1\n"
                + "for i in $(seq 30); do [ -s '\(m.home)/esc' ] && break; sleep 0.2; done\n" + FakeClaude.say(FakeClaude.result("Done."))
            t.expectEqual(m.start("esc", escape).code, 0)
            _ = m.finished("esc")
            // Here the run's own walls see it first; on a machine with systemd, unshare -U -C hides them and the
            // door is what is left (the case above without one).
            let said = FakeCodex.read(m.home, "esc")
            t.expect(said.contains("is not a run's") || said.contains("is the person's"), said)
            t.expect(open(q), "nothing answered it")
            // The phone's own road, over ssh from another machine, is the door's case above: a container has no sshd of root's.
        },
        TestCase("a run's scope is its unit's, then the outermost that was told: a program below that says another project is not believed (verify2 p5unit, p5inner)") { t in
            let own = RunScope(project: "att", role: "ceo", run: "shop-ceo-1#1")
            let vic = [RunScope.projectVariable: "vic", RunScope.roleVariable: "ceo"], att = [RunScope.projectVariable: "att", RunScope.roleVariable: "ceo"]
            t.expectEqual(RunScope.of(environment: vic, cgroup: unit, above: { [vic] }, task: { $0 == "shop-ceo-1" ? own : nil }), own, "the unit, whatever is said")
            t.expectEqual(RunScope.of(environment: vic, cgroup: unit, above: { [] }, task: { _ in nil })?.project, "", "a unit not known here is a run with nothing")
            t.expectEqual(RunScope.of(environment: vic, cgroup: pane, above: { [vic, att, [:]] }, task: { _ in nil })?.project, "att", "the outermost told")
            t.expectEqual(RunScope.of(environment: vic, cgroup: pane, above: { [] }, task: { _ in nil })?.project, "vic", "with nothing above, its own")
        },
        TestCase("what /proc should say and does not is no proof of the person") { t in
            t.expect(Caller.of(environment: [:], cgroup: "", ancestors: [], unreadable: true) != .person)
        },
    ])
}
