import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

/// T-L03: the real `lampd`, killed by `kill -9` at any moment of a role's pause, its
/// resume or its end, and what the next pass finds. `ROLE_KILLS` says how many times
/// (12 when it does not). Needs `LAMPD_BIN`.
enum RoleKillSuite {

    /// The role's own process, the fake systemctl and `lampd` are each real; systemctl
    /// takes its time, so that the kill falls inside a step as well as around it.
    static func slow(_ b: RoleKeeperSuite.Bench) {
        b.probe.install("systemctl", """
        PATH=/usr/bin:/bin
        unit=$(printf '%s' "$*" | sed -n 's/.*\\(lampboard-task-[A-Za-z0-9.-]*\\)\\.service.*/\\1/p')
        echo "$2 $unit" >> "\(b.probe.root)/systemctl-calls"
        sleep 0.0$(od -An -N1 -tu1 /dev/urandom | tr -d ' ' | cut -c1)
        pid=$(cat "\(b.probe.root)/$unit.pid" 2>/dev/null)
        case "$2" in
          show) if [ -n "$pid" ] && [ -r /proc/$pid/status ] && ! grep -qs '^State:.Z' /proc/$pid/status; then echo active; else echo inactive; fi;;
          stop) [ -n "$pid" ] || exit 5; kill "$pid" 2>/dev/null; exit 0;;
        esac
        """)
    }

    static func lampd(_ binary: String, _ words: [String], _ b: RoleKeeperSuite.Bench) -> Process {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: binary)
        p.arguments = words
        p.environment = [ClaudeEngine.machineVariable: "cli", "LAMPBOARD_HOME": b.paths.home, "HOME": b.paths.home, "PATH": b.probe.bin + ":/usr/bin:/bin", "LAMPD_SYSTEMCTL": b.probe.bin + "/systemctl"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        return p
    }

    static let suite = TestSuite("lampd: killed in the middle of a role's phase", [
        TestCase("kill -9 at any moment of a pause, a resume or an end: the store whole, the state one of the table's, and the next pass finishes it, once") { t in
            guard let binary = ProcessInfo.processInfo.environment["LAMPD_BIN"], FileManager.default.fileExists(atPath: "/proc/self/stat") else { return t.fail("LAMPD_BIN is not set, or there is no /proc: nothing was tried") }
            let times = Int(ProcessInfo.processInfo.environment["ROLE_KILLS"] ?? "") ?? 12
            var caught: [String: Int] = [:]
            for n in 0..<times {
                let b = RoleKeeperSuite.Bench()
                defer { b.remove() }
                slow(b)
                do {
                    let verb = ["pause", "terminate", "resume"][n % 3]
                    let words = ["role", verb, "--project", b.project, "--role", "qa"] + (verb == "terminate" ? ["--yes"] : [])
                    let want: RoleState = ["pause": .paused, "terminate": .terminated, "resume": .ready][verb]!
                    // A resume goes from a pause already done; its run is of before the pause.
                    if verb == "resume" {
                        let first = lampd(binary, ["role", "pause", "--project", b.project, "--role", "qa"], b)
                        try first.run(); first.waitUntilExit()
                    }
                    let run = verb == "resume" ? nil : b.start("qa")
                    let before = try? b.store.standing("core-exec-team/qa")
                    let victim = lampd(binary, words, b)
                    try victim.run()
                    // 0 to 180 ms: before the first write, inside a step, between two, after the last.
                    usleep(UInt32.random(in: 0...180_000))
                    kill(victim.processIdentifier, SIGKILL)
                    victim.waitUntilExit()
                    let killed = victim.terminationReason == .uncaughtSignal
                    try Store.open(b.paths).check()
                    let found = try b.store.standing("core-exec-team/qa")
                    let state = found?.state ?? .ready
                    caught["\(verb) \(killed ? state.rawValue + (found?.operation?.leaseOwner != nil ? " held" : "") + (found?.operation?.hostComplete == true ? " host done" : "") : "ended first")", default: 0] += 1
                    t.expect(state == before?.state || state == want || found?.version ?? 1 > before?.version ?? 0, "\(n): \(state.rawValue)")
                    // What was not asked yet is asked again; what was is gone on with, by the round alone.
                    if state == (before?.state ?? .ready) && state != want { let again = lampd(binary, words, b); try again.run(); again.waitUntilExit() }
                    for _ in 0..<60 {
                        guard try b.store.standing("core-exec-team/qa")?.state != want else { break }
                        let round = lampd(binary, ["round"], b)
                        try round.run(); round.waitUntilExit()
                        usleep(120_000)
                    }
                    let end = try b.store.standing("core-exec-team/qa")
                    t.expectEqual(end?.state, want, "\(n): \(verb), caught at \(state.rawValue)")
                    t.expectNil(end?.operation?.leaseOwner, "\(n): nobody holds it")
                    if let run { t.expect(b.ended(run), "\(n): the run is gone") }
                    t.expectEqual(b.stops().count, run == nil ? 0 : 1, "\(n): why it was stopped, once")
                    t.expectEqual(end?.holds, verb == "pause" ? [.manual] : [], "\(n)")
                    // Each move one version, whoever died: pause 2, end 3, pause and resume 4, the first with its row.
                    t.expectEqual(end?.version, ["pause": 2, "terminate": 3, "resume": 4][verb], "\(n): \(verb)")
                    try Store.open(b.paths).check()
                } catch { t.fail("\(n): threw \(error)") }
            }
            if times >= 100 { print("kills: " + caught.sorted { $0.key < $1.key }.map { "\($0.key) ×\($0.value)" }.joined(separator: ", ")) }
        },
    ])
}
