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
            t.expectEqual(Caller.of(environment: ["TERM": "xterm"], cgroup: pane, ancestors: ["bash", "tmux: server"], parentCgroup: pane), .person)
            t.expectEqual(Caller.of(environment: [:], cgroup: "0::/", ancestors: ["bash"], parentCgroup: "0::/"), .person)
            t.expectEqual(Caller.current(environment: [:]), .person, "this container: an identity map, its cgroup root and its parent's")
        },
        TestCase("env -u and env -i inside a run: its unit says so") { t in
            t.expect(Caller.of(environment: [:], cgroup: unit, ancestors: ["env", "bash", "claude"]) != .person)
            t.expect(Caller.of(environment: [:], cgroup: unit, ancestors: ["env"]) != .person, "env -i and no agent above that can be read")
        },
        TestCase("each of lampd's words to a run, alone, is a run's: its id, its project, its role, its token, its mark") { t in
            for name in ["LAMPBOARD_RUN_ID", "LAMPBOARD_RUN_PROJECT", "LAMPBOARD_RUN_ROLE", RunToken.variable, RunEnvironment.mark, RunScope.projectVariable, RunScope.runVariable] {
                t.expect(Caller.of(environment: [name: "x"], cgroup: pane, ancestors: ["bash"], parentCgroup: pane) != .person, name)
            }
            t.expectEqual(Caller.of(environment: ["LAMPBOARD_RUN_ID": ""], cgroup: pane, ancestors: ["bash"], parentCgroup: pane), .person, "empty is none")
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
        TestCase("what /proc should say and does not is no proof of the person") { t in
            t.expect(Caller.of(environment: [:], cgroup: "", ancestors: [], unreadable: true) != .person)
        },
    ])
}
