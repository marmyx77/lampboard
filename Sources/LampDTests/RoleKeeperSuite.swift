import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// T-L01…T-L05, T-L15…T-L18 with the engine's store and real processes: a role's
/// runs are `sleep`s, systemctl a script over their numbers, the agent a fake
/// `claude`. Paperclip's lifecycle.test.ts, driver-scope.test.ts and
/// agent-permissions-routes.test.ts.
enum RoleKeeperSuite {

    final class Bench {
        let probe = RoleProbeSuite.Bench()
        let paths: LampDPaths
        let folder: String
        let project = "core-exec-team"
        var processes: [Process] = []
        var now = Date()
        var environment: [String: String]
        var logged: [String] = []

        init(roles: [String] = ["ceo", "cto", "qa"]) {
            paths = F.home("role-keeper")
            folder = probe.root + "/core-exec-team"
            try? FileManager.default.copyItem(atPath: TeamSuite.fixtures + "/core-exec-team", toPath: folder)
            try? FileManager.default.createDirectory(atPath: paths.configDirectory, withIntermediateDirectories: true)
            let entry = TeamsConfig.Team(mode: .org, director: "ceo", folder: folder, roles: roles)
            try? (try? TeamsConfig(projects: [project: entry]).encoded())?.write(to: URL(fileURLWithPath: paths.teamsFile))
            probe.install("systemctl", """
            PATH=/usr/bin:/bin
            unit=$(printf '%s' "$*" | sed -n 's/.*\\(lampboard-task-[A-Za-z0-9.-]*\\)\\.service.*/\\1/p')
            echo "$2 $unit" >> "\(probe.root)/systemctl-calls"
            [ -f "\(probe.root)/blind" ] && exit 1
            pid=$(cat "\(probe.root)/$unit.pid" 2>/dev/null)
            case "$2" in
              show) if [ -n "$pid" ] && grep -qsv '^State:.Z' /proc/$pid/status && ! grep -qs '^State:.Z' /proc/$pid/status; then echo active; else echo inactive; fi;;
              stop) [ -n "$pid" ] || exit 5; kill "$pid" 2>/dev/null; exit 0;;
            esac
            """)
            environment = ["LAMPD_SYSTEMCTL": probe.bin + "/systemctl"]
        }

        func remove() {
            processes.forEach { if $0.isRunning { kill($0.processIdentifier, SIGKILL) } }
            F.remove(paths)
            probe.remove()
        }

        var runs: SystemdRoleRuns { SystemdRoleRuns(paths: paths, environment: environment)! }
        var keeper: RoleKeeper {
            RoleKeeper(paths: paths, runs: runs, probe: RoleProbe(process: LiveTaskProcess(), trusted: probe.trusted, now: { self.now }),
                       now: { self.now }, log: { self.logged.append($0) })
        }
        var store: EngineRoleStore { EngineRoleStore(try! Store.open(paths)) }
        func role(_ name: String) -> RoleStanding? { try? keeper.standings(project).first { $0.role == name } }
        func ask(_ command: RoleLifecycle.Command, _ name: String, _ caller: Caller = .person) -> TeamCommand.Output {
            RoleCommand.ask(command, project: project, role: name, caller: caller, keeper: keeper)
        }
        func gate(_ name: String) -> RoleGate.Answer { RoleGate(paths: paths).ask(project, name) }
        func later(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }

        /// A run of the role going: its row, its unit, and a process of its own.
        @discardableResult
        func start(_ name: String, stubborn: Bool = false) -> Process {
            let id = "core-\(name)-\(processes.count + 1)"
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", stubborn ? "trap '' TERM; while :; do sleep 0.1; done" : "exec sleep 300"]
            process.standardOutput = FileHandle.nullDevice
            try? process.run()
            if stubborn { usleep(200_000) }
            processes.append(process)
            let unit = TaskExecutor.unitName(id)
            probe.write(unit + ".pid", "\(process.processIdentifier)")
            let spec = TaskSpec(id: id, adapter: .claude, folder: folder, instructions: "x")
            let record = TaskRecord(id: id, spec: spec, origin: .auto, team: .init(project: project, role: name), status: .ready, at: now)
            let run = TaskRunRecord(task: id, run: 1, unit: unit, phase: .started, at: now, account: "a")
            try? TaskLedger(paths: paths).write(tasks: [record], runs: [run])
            return process
        }

        func ended(_ process: Process) -> Bool {
            for _ in 0..<50 where process.isRunning { usleep(20_000) }
            return !process.isRunning
        }
        func stops() -> [RoleStop] { (try? Store.open(paths).read { try $0.all(RoleStop.self, order: "run") }) ?? [] }
    }

    static func bench(_ name: String, _ body: @escaping (Assertions, Bench) throws -> Void) -> TestCase {
        TestCase(name) { t in
            let b = Bench()
            defer { b.remove() }
            do { try body(t, b) } catch { t.fail("threw: \(error)") }
        }
    }

    static let suite = TestSuite("lampd: a role's life", kept + pause + resume + end + verified + gated)

    static let kept: [TestCase] = [
        bench("everything of a standing is kept and read back, the work's row with the contract's") { t, b in
            let at = Date(timeIntervalSince1970: 1_800_000_000.5)
            var s = RoleStanding(id: "core-exec-team/qa", state: .verifying, work: .error, holds: [.manual, .budget], version: 1, updatedAt: at)
            var op = RoleOperation(id: "op", resumeState: .preparing, pauseCause: [.budget])
            op.hostComplete = true; op.completedSteps = ["a"]; op.attempts = 3; op.leaseOwner = "o"; op.leaseUntil = at
            op.leaseHolder = .init(bootId: "b:1", pid: 42); op.retryAt = at; op.retryRequired = true; op.verificationFailures = 2
            op.waitingForSignal = true; op.recheckRequested = true; op.pendingReason = "why"; op.pendingPasses = 4
            s.operation = op; s.requiredSteps = ["a", "b"]; s.error = "e"; s.pausedAt = at
            try b.store.update(s.id) { _ in s }
            t.expectEqual(try b.store.standing(s.id), s)
            t.expectEqual(try b.store.all(), [s])
            t.expectEqual(try Store.open(b.paths).read { try $0.get(Engine.Role.self, s.id)?.pauseReason }, .manual, "the first hold is the reason")
        },
        bench("a state moves by compare-and-set, each step the table's, and no other way") { t, b in
            let id = "core-exec-team/qa"
            try b.store.update(id) { _ in RoleStanding(id: id, state: .verifying, updatedAt: b.now) }
            var two = try b.store.standing(id)!
            two.state = .ready
            t.expectEqual(try b.store.update(id) { _ in two }?.version, 2)
            var bad = try b.store.standing(id)!
            bad.state = .terminated
            t.expect((try? b.store.update(id) { _ in bad }) == nil, "ready does not go to terminated")
            t.expectEqual(try b.store.standing(id)?.state, .ready, "and nothing of it was written")
        },
        bench("two passes at once: one takes the phase, the other finds it taken") { t, b in
            let id = "core-exec-team/qa"
            try b.store.update(id) { _ in RoleStanding(id: id, state: .pausing, holds: [.manual], operation: RoleOperation(id: "op"), updatedAt: b.now) }
            final class Slow: RoleDriver, @unchecked Sendable {
                let lock = NSLock(); var hosted = 0
                func host(_ role: RoleStanding) throws -> RoleStep { lock.lock(); hosted += 1; lock.unlock(); usleep(150_000); return .complete }
            }
            let slow = Slow()
            let group = DispatchGroup()
            let paths = b.paths
            for _ in 0..<4 {
                DispatchQueue.global().async(group: group) {
                    guard let store = try? Store.open(paths) else { return }
                    try? RoleWorker(store: EngineRoleStore(store), driver: slow).process(id)
                }
            }
            group.wait()
            t.expectEqual(slow.hosted, 1)
            t.expectEqual(try b.store.standing(id)?.state, .paused)
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/restart-verification.test.ts › verifies again at once when the verifier's process is proven gone, not after the lease
        // theirs: server/src/modules/agent-lifecycle/__tests__/restart-verification.test.ts › never takes over a verification whose process is alive
        bench("restart-verification.test.ts :66, :76 the work of a process that died is taken at once; of one that lives, never") { t, b in
            let id = "core-exec-team/qa"
            func held(_ holder: RoleOperation.LeaseHolder) throws {
                var s = RoleStanding(id: id, state: .pausing, holds: [.manual], operation: RoleOperation(id: "op"), updatedAt: b.now)
                s.operation?.leaseOwner = "other"; s.operation?.leaseUntil = b.now.addingTimeInterval(100); s.operation?.leaseHolder = holder
                try b.store.update(id) { found in found.map { f in var f = f; f.operation = s.operation; return f } ?? s }
            }
            let living = b.start("cto")
            try held(.init(bootId: RoleKeeper.boot(of: living.processIdentifier)!, pid: living.processIdentifier))
            try b.keeper.pass()
            t.expectEqual(try b.store.standing(id)?.operation?.leaseOwner, "other")
            kill(living.processIdentifier, SIGKILL)
            t.expect(b.ended(living))
            try b.keeper.pass()
            t.expectEqual(try b.store.standing(id)?.state, .paused)
            t.expect(RoleKeeper.isGone(.init(bootId: "another boot:1", pid: ProcessInfo.processInfo.processIdentifier)), "the same number in another boot")
            t.expect(!RoleKeeper.isGone(RoleKeeper.me!))
            t.expect(RoleKeeper.me!.bootId.hasPrefix(RoleKeeper.bootId + ":") && RoleKeeper.bootId.count > 30, RoleKeeper.me!.bootId)
            // A process that ended and that nobody has waited for holds nothing.
            let parent = Process()
            parent.executableURL = URL(fileURLWithPath: "/bin/sh")
            parent.arguments = ["-c", "sleep 0.2 & echo $! > \"\(b.probe.root)/zombie\"; exec sleep 30"]
            try parent.run()
            b.processes.append(parent)
            for _ in 0..<100 where b.probe.read("zombie").isEmpty { usleep(10_000) }
            let zombie = Int32(b.probe.read("zombie").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            let holder = RoleOperation.LeaseHolder(bootId: RoleKeeper.boot(of: zombie) ?? "", pid: zombie)
            t.expect(!RoleKeeper.isGone(holder))
            usleep(600_000)
            t.expect(FileManager.default.fileExists(atPath: "/proc/\(zombie)"), "still in the table")
            t.expect(RoleKeeper.isGone(holder))
        },
    ]

    static let pause: [TestCase] = [
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › records what a pause stopped each active run for
        bench("lifecycle.test.ts :419 pausing a running role stops its process and writes down why it was stopped") { t, b in
            let run = b.start("qa")
            let out = b.ask(.pause, "qa")
            t.expect(b.ended(run), "the process is gone")
            b.later(5); try b.keeper.pass()
            t.expectEqual(b.role("qa")?.state, .paused, out.text)
            t.expectEqual(b.role("qa")?.holds, [.manual])
            t.expectEqual(b.stops().map(\.phase), ["pausing"])
            t.expectEqual(b.stops().first?.holds, [.manual])
            t.expectEqual(b.gate("qa"), .held([.manual]))
            t.expectEqual(TaskLedger(paths: b.paths).snapshot().all.count, 1, "its task is kept")
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › records the pause's original cause on runs it stops after a resume removed the holds
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › keeps a budget pause's cause when the budget is resumed before the pause's Stop runs
        bench("lifecycle.test.ts :432, :444 the cause a pause began with is what is written, even when the hold is gone before the stop") { t, b in
            let run = b.start("qa")
            _ = try Store.open(b.paths).write { tx in try RoleGate.budget(true, project: b.project, role: "qa", in: tx) }
            _ = try Store.open(b.paths).write { tx in try RoleGate.budget(false, project: b.project, role: "qa", in: tx) }
            t.expectEqual(b.role("qa")?.state, .pausing)
            t.expectEqual(b.role("qa")?.holds, [])
            try b.keeper.pass()
            t.expect(b.ended(run))
            t.expectEqual(b.stops().first?.holds, [.budget])
            b.later(5); try b.keeper.pass()
            t.expectEqual(b.role("qa")?.state, .ready, "and it goes on by itself")
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › does not cancel a reporting agent when its manager pauses
        // theirs: server/src/modules/agent-lifecycle/__tests__/driver-scope.test.ts › lifecycle host stop scope › pauses only the requested agent without loading its company peers
        bench("lifecycle.test.ts :545 and driver-scope.test.ts :10 a manager's pause touches nobody below it") { t, b in
            let manager = b.start("cto"), report = b.start("qa")
            _ = b.ask(.pause, "cto")
            t.expect(b.ended(manager))
            t.expect(report.isRunning)
            t.expectEqual(b.gate("qa"), .go)
            t.expect(!b.probe.read("systemctl-calls").contains("core-qa"), "the report's run is not even looked at")
        },
        bench("a run that will not end keeps the role pausing, with the reason; what cannot be told is not gone") { t, b in
            let run = b.start("qa", stubborn: true)
            t.expectEqual(b.ask(.pause, "qa").code, 3)
            t.expect(run.isRunning)
            t.expectEqual(b.role("qa")?.state, .pausing)
            t.expectEqual(b.role("qa")?.operation?.pendingReason, "a run is still stopping")
            t.expect(!b.gate("qa").goes)
            b.later(5); try b.keeper.pass()
            t.expectEqual(b.role("qa")?.state, .pausing)
            kill(run.processIdentifier, SIGKILL)
            t.expect(b.ended(run))
            b.probe.write("blind", "")
            b.later(60); try b.keeper.pass()
            t.expectEqual(b.role("qa")?.state, .pausing, "systemctl that does not answer proves nothing")
            try FileManager.default.removeItem(atPath: b.probe.root + "/blind")
            b.later(120); try b.keeper.pass()
            t.expectEqual(b.role("qa")?.state, .paused)
        },
        bench("a run given up for lost, and a start whose launch never answered, are stopped too; a finished one is not looked at") { t, b in
            for phase in [TaskRunRecord.Phase.lost, .launchTimedOut] {
                let run = b.start("qa")
                let id = "core-qa-\(b.processes.count)"
                try TaskLedger(paths: b.paths).write(runs: [TaskRunRecord(task: id, run: 1, unit: TaskExecutor.unitName(id), phase: phase, at: b.now, account: "a")])
                _ = b.ask(.pause, "qa")
                t.expect(b.ended(run), phase.rawValue)
                b.later(60); try b.keeper.pass(); _ = b.ask(.resume, "qa")
            }
            let done = b.start("cto")
            try TaskLedger(paths: b.paths).write(runs: [TaskRunRecord(task: "core-cto-3", run: 1, unit: TaskExecutor.unitName("core-cto-3"), phase: .finished, at: b.now, account: "a")])
            t.expectEqual(b.ask(.pause, "cto").code, 0)
            t.expect(done.isRunning, "its number may be anybody's now")
        },
        TestCase("what systemd says of a unit: gone, there, or not told; a unit it does not know is stopped") { t in
            let bench = RoleProbeSuite.Bench()
            defer { bench.remove() }
            let paths = F.home("systemctl")
            defer { F.remove(paths) }
            let runs = SystemdRoleRuns(paths: paths, environment: ["LAMPD_SYSTEMCTL": bench.bin + "/systemctl"])!
            let run = RoleRun(id: "a#1", role: "qa", unit: "lampboard-task-a")
            for (word, want) in [("inactive", false), ("failed", false), ("active", true), ("activating", true), ("deactivating", true), ("reloading", true),
                                 ("maintenance", nil), ("", nil)] as [(String, Bool?)] {
                bench.install("systemctl", "echo '\(word)'")
                t.expectEqual(runs.alive(run), want, word)
            }
            bench.install("systemctl", "echo inactive; exit 1")
            t.expectNil(runs.alive(run))
            for (code, fine) in [(0, true), (5, true), (1, false)] {
                bench.install("systemctl", "exit \(code)")
                t.expectEqual((try? runs.stop(run)) != nil, fine, "\(code)")
            }
        },
        bench("a role paused while its pause is under way is the same pause") { t, b in
            _ = b.ask(.pause, "qa"); let version = b.role("qa")?.version
            t.expectEqual(b.ask(.pause, "qa").code, 0)
            t.expectEqual(b.role("qa")?.version, version)
        },
    ]

    static let resume: [TestCase] = [
        bench("pause by hand, then budget, then raise: the role stays paused; resumed, it is ready") { t, b in
            _ = b.ask(.pause, "qa")
            let store = try Store.open(b.paths)
            _ = try store.write { tx in try RoleGate.budget(true, project: b.project, role: "qa", in: tx) }
            t.expectEqual(RoleCommand.list(project: b.project, json: false, keeper: b.keeper).text.split(separator: "\n").last.map(String.init),
                          "core-exec-team/qa: paused. Paused: you + its budget")
            t.expectEqual(b.ask(.resume, "qa").text, "core-exec-team/qa: paused. Paused: its budget")
            _ = b.ask(.pause, "qa")
            _ = try store.write { tx in try RoleGate.budget(false, project: b.project, role: "qa", in: tx) }
            b.later(5); try b.keeper.pass()
            t.expectEqual(b.role("qa")?.state, .paused)
            t.expectEqual(b.role("qa")?.holds, [.manual])
            t.expectEqual(b.ask(.resume, "qa").code, 0)
            t.expectEqual(b.role("qa")?.state, .ready)
            t.expectEqual(b.gate("qa"), .go)
        },
        bench("budget, then paused by hand: both hold it, and a Resume lifts the person's alone") { t, b in
            let store = try Store.open(b.paths)
            _ = try store.write { tx in try RoleGate.budget(true, project: b.project, role: "qa", in: tx) }
            b.later(5); try b.keeper.pass()
            _ = b.ask(.pause, "qa")
            t.expectEqual(b.role("qa")?.holds, [.budget, .manual])
            _ = b.ask(.resume, "qa")
            t.expectEqual(b.role("qa")?.holds, [.budget])
            t.expectEqual(b.role("qa")?.state, .paused)
            t.expect(!b.gate("qa").goes)
        },
        bench("a role that is over is not said to be paused") { t, b in
            _ = b.ask(.pause, "qa"); _ = b.ask(.terminate, "qa")
            t.expectEqual(RoleCommand.list(project: b.project, json: false, keeper: b.keeper).text.split(separator: "\n").last.map(String.init), "core-exec-team/qa: terminated")
        },
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › keeps agent termination board-only through %s, even for an agent allowed to configure the target
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › keeps pausing an agent board-only through %s, even for an agent allowed to configure the target
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › applies the resume change-grant decision to PATCH status idle from an agent
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › lets a granted agent resume through PATCH status idle
        bench("agent-permissions-routes.test.ts :1753, :1797, :1842, :1874 an agent pauses, resumes, ends, tries and approves nobody, not even with a grant") { t, b in
            for command in [RoleLifecycle.Command.pause, .resume, .terminate, .retry, .approve, .reject] {
                let out = b.ask(command, "qa", .agent("run from an agent's session"))
                t.expectEqual(out.code, 2, command.rawValue)
                t.expect(out.text.contains("is the person's to ask"), out.text)
            }
            t.expect(!Store.exists(b.paths), "and nothing was written")
            _ = b.ask(.pause, "qa")
            t.expectEqual(b.ask(.resume, "qa", .agent("x")).code, 2)
            t.expectEqual(b.role("qa")?.holds, [.manual], "its own hold is not the agent's to lift")
        },
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › still lets a board user terminate through PATCH status
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › still lets a board user pause through PATCH status
        bench("agent-permissions-routes.test.ts :1777, :1823 the person pauses and ends") { t, b in
            t.expectEqual(b.ask(.pause, "qa").code, 0)
            t.expectEqual(b.ask(.terminate, "qa").code, 0)
            t.expectEqual(b.role("qa")?.state, .terminated)
        },
        // theirs: server/src/__tests__/agent-permissions-routes.test.ts › agent permission routes › keeps the invalid-org-chain resume guard on PATCH status idle
        bench("agent-permissions-routes.test.ts :1893 a resume is refused, with what to mend, while its manager is over") { t, b in
            _ = b.ask(.pause, "qa")
            _ = b.ask(.terminate, "cto")
            let out = b.ask(.resume, "qa")
            t.expectEqual(out.code, 2)
            t.expect(out.text.contains("qa answers to cto, which is no longer a role"), out.text)
            t.expectEqual(b.role("qa")?.holds, [.manual])
        },
        bench("a role nobody knows, a verb that is not asked by hand") { t, b in
            t.expectEqual(b.ask(.pause, "nobody").code, 2)
            t.expectEqual(b.ask(.complete, "qa").text, "complete is not asked by hand")
            t.expectEqual(b.ask(.reconcile, "qa").text, "reconcile is not asked by hand")
            t.expectEqual(b.ask(.resume, "qa").code, 0, "a role that is ready is resumed for nothing")
        },
    ]

    static let end: [TestCase] = [
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › does not advance termination while a cancelled process still runs
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › revokes keys at termination and waits for cleanup before deletion
        bench("lifecycle.test.ts :528, :905 an end stops the role's run and those it leaves with nobody, and is over only when they are gone") { t, b in
            let cto = b.start("cto", stubborn: true), qa = b.start("qa")
            t.expectEqual(b.ask(.terminate, "cto").code, 3)
            t.expect(b.ended(qa), "qa answered to cto: its run is stopped too")
            t.expect(cto.isRunning)
            t.expectEqual(b.role("cto")?.state, .terminating)
            t.expectEqual(b.gate("cto"), .no("cto is no longer a role"))
            kill(cto.processIdentifier, SIGKILL)
            t.expect(b.ended(cto))
            b.later(60); try b.keeper.pass()
            t.expectEqual(b.role("cto")?.state, .terminated)
            t.expectEqual(Set(b.stops().map(\.phase)), ["terminating"])
            t.expectEqual(b.role("qa")?.state, .ready, "qa itself is not ended")
            t.expectEqual(b.ask(.resume, "cto").code, 2)
            t.expectEqual(b.ask(.terminate, "cto").code, 0, "ended twice is ended")
        },
        // theirs: server/src/modules/agent-lifecycle/__tests__/verification-retry.test.ts › still completes termination and cleanup when verification needs repair
        bench("verification-retry.test.ts :302 an end goes on when the role's test needs a person") { t, b in
            _ = try b.keeper.hire(project: b.project, role: "new")
            t.expectEqual(b.ask(.terminate, "new").code, 0)
            t.expectEqual(b.role("new")?.state, .terminated)
        },
        bench("a role that leaves its team by «Change team» is ended, its run with it, its folder kept") { t, b in
            let run = b.start("qa")
            setenv("LAMPD_SYSTEMCTL", b.environment["LAMPD_SYSTEMCTL"]!, 1)
            defer { unsetenv("LAMPD_SYSTEMCTL") }
            let lines = TeamCommand.ended(["qa", "cto"], project: b.project, paths: b.paths, now: b.now)
            t.expect(b.ended(run))
            t.expect(lines.count >= 1 && lines[0].hasPrefix("qa "), lines.joined())
            b.later(10); try b.keeper.pass()
            t.expectEqual(try b.store.standing("core-exec-team/qa")?.state, .terminated)
            t.expect(FileManager.default.fileExists(atPath: b.folder + "/agents/qa/AGENTS.md"))
        },
        bench("…and by the verb itself: team apply without it stops its run and ends its life") { t, b in
            let run = b.start("qa")
            setenv("LAMPD_SYSTEMCTL", b.environment["LAMPD_SYSTEMCTL"]!, 1)
            defer { unsetenv("LAMPD_SYSTEMCTL") }
            let (files, _) = TeamFolder.read(folder: b.folder)
            guard var team = TeamFolder.check(folder: b.folder).team else { return t.fail("no team") }
            team.roles.removeAll { $0.slug == "qa" }
            let new = TeamWriter.files(team)
            let out = TeamCommand.apply(paths: b.paths, folder: b.folder, change: .init(files: new.filter { files[$0.key] != $0.value }, remove: ["qa"]), now: b.now)
            t.expectEqual(out.code, 0, out.text)
            t.expect(b.ended(run), "its run is stopped")
            t.expect(out.text.contains("qa "), out.text)
            b.later(10); try b.keeper.pass()
            t.expectEqual(try b.store.standing("core-exec-team/qa")?.state, .terminated)
        },
        bench("a role that left with no run and no life leaves nothing behind") { t, b in
            t.expectNil(try b.keeper.end(project: b.project, role: "qa"))
            t.expect(!Store.exists(b.paths))
            _ = b.ask(.pause, "cto")
            t.expectNil(try b.keeper.end(project: b.project, role: "qa"))
            t.expectNil(try b.store.standing("core-exec-team/qa"))
        },
    ]

    static let verified: [TestCase] = [
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › runs the saved harness test and keeps a failed configuration out of ready
        // theirs: server/src/modules/agent-lifecycle/__tests__/lifecycle.test.ts › keeps %s authentication warnings out of ready
        bench("lifecycle.test.ts :470, :481 a new role is not ready until its agent said hello: signed out, parked; signed in and retried, ready") { t, b in
            b.probe.fake(stderr: "Please run claude login sk-fake-LEAK", exit: 1)
            try FileManager.default.createDirectory(atPath: b.folder + "/agents/new", withIntermediateDirectories: true)
            for name in ["TEAM.md", ".lampboard.yaml"] { t.expect(FileManager.default.fileExists(atPath: b.folder + "/" + name)) }
            // qa begun again as a new role: its files are there.
            _ = try b.keeper.hire(project: b.project, role: "qa")
            t.expectEqual(b.gate("qa"), .no("qa is not ready yet"))
            try b.keeper.pass()
            t.expectEqual(b.role("qa")?.state, .verifying, "the round prepares it and goes no further")
            t.expectEqual(b.probe.calls, [], "the round spends nothing")
            let out = b.ask(.retry, "qa")
            t.expectEqual(out.code, 1, out.text)
            t.expect(out.text.contains("Authentication failed"), out.text)
            t.expect(!out.text.contains("LEAK"))
            t.expectEqual(b.role("qa")?.operation?.retryRequired, true)
            let calls = b.probe.calls.count
            b.later(86_400); try b.keeper.pass(); try b.keeper.pass(trying: true)
            t.expectEqual(b.probe.calls.count, calls, "parked: nothing tries again alone")
            b.probe.fake(stdout: [RoleProbeSuite.initLine, RoleProbeSuite.hello])
            t.expectEqual(b.ask(.retry, "qa").code, 0)
            t.expectEqual(b.role("qa")?.state, .ready)
            t.expectEqual(b.gate("qa"), .go)
        },
        bench("a role whose folder is not in the team does not get past being prepared") { t, b in
            _ = try b.keeper.hire(project: b.project, role: "ghost")
            try b.keeper.pass()
            t.expectEqual(b.role("ghost")?.state, .preparing)
            t.expect(b.role("ghost")?.error?.contains("working directory") == true, b.role("ghost")?.error ?? "")
        },
        bench("a pause and a resume of a role being tried are no yes to the test; with nobody to test it, it is not ready") { t, b in
            b.probe.fake(stdout: [RoleProbeSuite.initLine, RoleProbeSuite.hello])
            _ = try b.keeper.hire(project: b.project, role: "qa")
            try b.keeper.pass()
            _ = b.ask(.pause, "qa"); b.later(5); try b.keeper.pass()
            t.expectEqual(b.role("qa")?.state, .paused)
            _ = b.ask(.resume, "qa")
            t.expectEqual(b.role("qa")?.state, .verifying, "back where it was")
            t.expectEqual(b.probe.calls, [])
            var blind = b.keeper
            blind.probe = nil
            try blind.pass(only: "core-exec-team/qa", trying: true)
            t.expectEqual(b.role("qa")?.state, .verifying)
            t.expect(b.role("qa")?.error?.contains("could not be run") == true, b.role("qa")?.error ?? "")
        },
        bench("a role that stands is not begun again by being added") { t, b in
            _ = b.ask(.pause, "qa")
            t.expectEqual(try b.keeper.hire(project: b.project, role: "qa").state, .paused)
        },
        bench("STOP holds the test of a role as it holds its runs") { t, b in
            b.probe.fake(stdout: [RoleProbeSuite.initLine, RoleProbeSuite.hello])
            _ = try b.keeper.hire(project: b.project, role: "qa")
            try b.keeper.pass()
            try RegistroSwitches(paths: b.paths).setStopped(project: b.project, true)
            _ = b.ask(.retry, "qa")
            t.expectEqual(b.probe.calls, [])
            t.expectEqual(b.role("qa")?.state, .verifying)
        },
    ]

    static let gated: [TestCase] = [
        bench("a paused director is not woken: its wake waits, and one run starts when it goes on (T-L15)") { t, b in
            _ = b.ask(.pause, "ceo")
            let queued = TeamCommand.queueWake(paths: b.paths, project: b.project, role: "ceo", now: b.now)
            t.expectEqual(queued.text, "a wake of ceo waits until it goes on (Paused: you)")
            for _ in 0..<3 {
                t.expectEqual(TeamCommand.wake(paths: b.paths, project: b.project, role: "ceo", trigger: nil, now: b.now).code, 3)
            }
            t.expectEqual(WakeDesk(paths: b.paths).ledgers()["core-exec-team/ceo"]?.pending.count, 1, "kept")
            _ = b.ask(.resume, "ceo")
            let starts = (0..<3).map { _ in TeamCommand.wake(paths: b.paths, project: b.project, role: "ceo", trigger: nil, now: b.now).code }
            t.expectEqual(starts.filter { $0 == 0 }.count, 1, "once")
        },
        bench("the gate, state by state: ready alone goes; one that waits for a yes, or is on its way, does not") { t, b in
            for state in RoleState.allCases {
                let id = "core-exec-team/s-\(state.rawValue)"
                try b.store.update(id) { _ in RoleStanding(id: id, state: state, operation: RoleOperation(id: "o"), updatedAt: b.now) }
                t.expectEqual(RoleGate(paths: b.paths).ask(b.project, "s-\(state.rawValue)").goes, state == .ready, state.rawValue)
            }
            try RegistroSwitches(paths: b.paths).setStopped(true)
            t.expect(RoleCommand.list(project: b.project, json: false, keeper: b.keeper).text.contains("s-ready: ready. Paused: STOP"))
            let json = RoleCommand.list(project: b.project, json: true, keeper: b.keeper).text
            let wire = (try? JSONSerialization.jsonObject(with: Data(json.utf8))) as? [[String: Any]] ?? []
            t.expectEqual(wire.count, RoleState.allCases.count + 3)
            t.expect(wire.allSatisfy { $0["startable"] as? Bool == false && ($0["holds"] as? [String]) == ["stop"] }, json)
        },
        bench("a budget raised for a role that keeps no life writes nothing; one spent begins it; spent twice is one hold") { t, b in
            let store = try Store.open(b.paths)
            t.expectNil(try store.write { tx in try RoleGate.budget(false, project: b.project, role: "qa", in: tx) })
            t.expectNil(try b.store.standing("core-exec-team/qa"))
            t.expectEqual(try store.write { tx in try RoleGate.budget(true, project: b.project, role: "qa", in: tx) }?.holds, [.budget])
            t.expectNil(try store.write { tx in try RoleGate.budget(true, project: b.project, role: "qa", in: tx) })
            t.expectEqual(b.gate("qa"), .held([.budget]))
            struct Undone: Error {}
            t.expect((try? store.write { tx in _ = try RoleGate.budget(false, project: b.project, role: "qa", in: tx); throw Undone() }) == nil)
            t.expectEqual(b.gate("qa"), .held([.budget]), "undone with the cost that was")
        },
        bench("a role that is over takes no wake; one being prepared keeps it") { t, b in
            _ = b.ask(.terminate, "qa")
            t.expectEqual(TeamCommand.queueWake(paths: b.paths, project: b.project, role: "qa", now: b.now).code, 3)
            _ = try b.keeper.hire(project: b.project, role: "new")
            t.expectEqual(TeamCommand.queueWake(paths: b.paths, project: b.project, role: "new", now: b.now).code, 0)
        },
        bench("STOP at every instant: written before, during and after a role's every move, no look at the gate says go") { t, b in
            let switches = RegistroSwitches(paths: b.paths)
            for stop in [true, false] {
                func set(_ on: Bool) throws { if stop { try switches.setStopped(on) } else { try switches.setStopped(project: b.project, on) } }
                for command in [RoleLifecycle.Command.pause, .resume, .pause, .resume] {
                    try set(true)
                    t.expect(!b.gate("qa").goes, "before")
                    _ = b.ask(command, "qa")
                    try b.keeper.pass()
                    t.expect(!b.gate("qa").goes, "after \(command.rawValue)")
                    t.expectEqual(TeamCommand.wake(paths: b.paths, project: b.project, role: "qa", trigger: .message, now: b.now).code, 3)
                    t.expectEqual(try b.store.standing("core-exec-team/qa")?.holds.contains(.stop), false, "never stored")
                    try set(false)
                }
                b.later(120); try b.keeper.pass()
                t.expect(b.gate("qa").goes, "lifted, the role is what it was, with nothing to undo")
            }
        },
        bench("STOP is seen even when the store does not open; a store that does not open starts nobody") { t, b in
            _ = b.ask(.pause, "qa"); _ = b.ask(.resume, "qa")
            try RegistroSwitches(paths: b.paths).setStopped(true)
            try Data("not a database".utf8).write(to: URL(fileURLWithPath: Store.file(b.paths)))
            t.expectEqual(b.gate("qa"), .held([.stop]))
            try RegistroSwitches(paths: b.paths).setStopped(false)
            t.expect(!b.gate("qa").goes)
            t.expectEqual(TeamCommand.wake(paths: b.paths, project: b.project, role: "ceo", trigger: .message, now: b.now).code, 3)
        },
        TestCase("who asks: an agent's variables, the unit of a run, a program above; else the person") { t in
            func of(_ env: [String: String] = [:], _ cgroup: String = "", _ above: [String] = []) -> Bool { Caller.of(environment: env, cgroup: cgroup, ancestors: above) == .person }
            // A pane of zellij is anybody's who can type in it, a run included (D267, verify6): not the person.
            t.expect(!of(["PATH": "/bin"], "0::/user.slice/app.slice/zellij.service", ["bash", "zellij", "systemd"]))
            t.expect(of(["PATH": "/bin"], "0::/user.slice/user-1000.slice/session-3.scope", ["bash"]), "a shell with nothing above it to say otherwise")
            for name in ["CLAUDECODE", "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_ENTRYPOINT", "LAMPBOARD_RUN_MARK", "CODEX_SANDBOX", "OPENCODE"] {
                t.expect(!of([name: "1"]), name)
                t.expect(of([name: ""]), "\(name) empty is not set")
            }
            t.expect(!of([:], "0::/user.slice/user-1000.slice/user@1000.service/app.slice/lampboard-task-x.service"))
            for program in ["claude", "codex", "opencode", "agy"] { t.expect(!of([:], "", ["bash", program, "zsh"]), program) }
        },
        TestCase("who asks, for real: a shell a program named claude started is an agent's, whatever it unsets") { t in
            let b = RoleProbeSuite.Bench()
            defer { b.remove() }
            b.install("claude", "/bin/sh -c 'echo $$ > \"\(b.root)/pid\"; exec sleep 30' & sleep 30")
            let process = Process()
            process.executableURL = URL(fileURLWithPath: b.bin + "/claude")
            try? process.run()
            defer { process.terminate() }
            for _ in 0..<100 where b.read("pid").isEmpty { usleep(20_000) }
            let pid = Int32(b.read("pid").trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
            let above = Caller.ancestors(of: pid)
            t.expectEqual(above.first, "claude")
            // Never 0 or 1: that is this process's own group, or everybody.
            if pid > 1 { kill(pid, SIGKILL) } else { t.fail("no pid was written") }
        },
    ]
}

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif
