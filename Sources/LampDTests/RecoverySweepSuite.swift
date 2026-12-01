import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// The sweep, over a machine made of a list: what each item comes to, and what is asked for.
extension RecoverySuite {

    static let t0 = WorkF.t0
    typealias Machine = WorkF.Machine

    /// A team with the retries on: every brake said to be there, in this check alone.
    static func on(_ p: LampDPaths) -> Machine {
        WorkF.shop(p)
        WorkF.switchOn(p)
        let m = Machine(p)
        m.executor.brakes = Set(RetrySwitch.Brake.allCases)
        RecoveryDesk.allowance = hourly
        // And its roles, not only its director, are run by lampd (D333).
        _ = try? Store.open(p).write { try $0.set(RoleSwitch.name, to: RoleSwitch.on, by: "check") }
        // And the person has let them be run by the team's agent (D262).
        if let team = TeamsConfig.load(p.teamsFile).projects["shop"] { CheckoutSuite.letRoles(p, team, ["qa", "cto"]) }
        return m
    }
    /// The brake of these checks, in lane A's place: six in an hour, and 2, 4, 8, 15 minutes between two.
    static let hourly: RecoveryDesk.Brake = { tx, project, item in
        let mine = try tx.query("SELECT at FROM recoveryClaims WHERE project = ? AND item = ? AND outcome <> 'not_started' AND at > ? ORDER BY at DESC",
                                [.text(project), .text(item), .text(EngineRowCodec.stamp(tx.at.addingTimeInterval(-3600)))]).compactMap { $0["at"]?.text.flatMap(EngineRowCodec.date) }
        if mine.count >= 6 { return mine[5].addingTimeInterval(3600) }
        guard let last = mine.first else { return nil }
        let next = last.addingTimeInterval(min(15 * 60, 120 * pow(2, Double(mine.count - 1))))
        return next > tx.at ? next : nil
    }
    /// The switch off, and a brake that lets everything pass: what holds is the switch.
    static func off(_ p: LampDPaths) -> Machine {
        WorkF.shop(p)
        RecoveryDesk.allowance = { _, _, _ in nil }
        return Machine(p)
    }

    static func problem(_ p: LampDPaths, _ id: String, role: String = "qa", kind: ItemKind = .problem, waiting: WaitingReason? = nil, author: String? = nil, at: Date) {
        let item = RegistroItem(id: id, kind: kind, title: id, owner: ItemOwner(project: "shop", role: role), account: "default", author: author ?? role,
                                source: ItemSource(text: id, via: "lampd item"), createdAt: at, waiting: waiting)
        try? RegistroStore(paths: p).append([RegistroEvent(at: at, .created(item))])
    }
    /// The director's last run failed: what is blocked with no reason of its own is nobody's (D207).
    static func directorFailed(_ p: LampDPaths, at: Date) {
        _ = try? Store.open(p).write { tx in
            try tx.insert(Engine.Execution(id: "ceo-failed", origin: "auto", status: "failed", spec: StoreChild.spec("ceo-failed"), createdAt: at, updatedAt: at))
            try tx.insert(Engine.Run(execution: "ceo-failed", n: 1, project: "shop", role: "ceo", state: .failed, unit: "u", account: "a", at: at))
        }
    }
    static func close(_ p: LampDPaths, _ id: String, at: Date) { try? RegistroStore(paths: p).append([RegistroEvent(at: at, .closed(item: id, reason: .recovered, by: "lampd"))]) }
    static func claims(_ m: Machine) -> [String] {
        ((try? Store.open(m.p).read { try $0.query("SELECT item, violation, outcome FROM recoveryClaims ORDER BY at, rowid") }) ?? []).map { "\($0["item"]?.text ?? "?") \($0["violation"]?.text ?? "?") \($0["outcome"]?.text ?? "?")" }
    }
    static func ends(_ m: Machine) -> [String] { ((try? Store.open(m.p).read { try $0.query("SELECT verdict FROM recoveryRuns ORDER BY at, rowid") }) ?? []).compactMap { $0["verdict"]?.text } }
    static func mine(_ m: Machine) -> [String] { m.wakes().filter { $0.actor == RecoveryDesk.actor }.map { "\($0.reason)\($0.item.map { ":" + $0 } ?? "") \($0.state.rawValue)\($0.state == .held ? "(\($0.holdReason ?? "?"))" : "")" } }
    static func sweep(_ m: Machine, _ now: Date) -> [String: RecoveryDesk.Outcome] {
        let teams = TeamsConfig.load(m.p.teamsFile)
        return RecoveryDesk(paths: m.p).sweep(project: "shop", team: teams.projects["shop"]!, executor: m.executor, stopped: RegistroSwitches(paths: m.p).stopped, on: m.executor.retriesOn(try! Store.open(m.p)), now: now)
    }
    static func round(_ m: Machine, _ now: Date) { _ = try? RegistroRound(paths: m.p, waker: m.waker).run(now: now) }
    /// Whether the project's one signal (D207) names the item, and is open.
    static func absent(_ m: Machine, _ id: String) -> Bool? {
        m.registro().all.last { $0.item.identityKey == AssignedWork.key("shop") && ($0.item.detail ?? "").contains("\(id) (") }?.isOpen
    }
    static func sql(_ p: LampDPaths, _ words: String, _ values: [SQLValue] = []) { _ = try? Store.open(p).write { try $0.query(words, values) } }

    static let sweeps = TestSuite("lampd: work nobody has, taken up", [

        TestCase("retries off: an item with no path is said, and nothing is asked for, whatever the road: no wake, no claim, no run") { t in
            WorkF.with(t) { p in
                let m = off(p)
                problem(p, "p1", at: t0 - 600)
                problem(p, "b1", kind: .blocked, at: t0 - 600)
                directorFailed(p, at: t0 - 700)
                for s in stride(from: 0.0, through: 7200, by: 300) { round(m, t0 + s) }
                t.expectEqual(mine(m), [])
                t.expectEqual(claims(m), [])
                t.expectEqual(m.launcher.units.filter { $0.command.contains { $0.contains("-qa-") } }.count, 0)
                t.expectEqual([absent(m, "p1"), absent(m, "b1")], [true, true])
            }
        },

        // The director is the one role lampd runs by itself, so the switch alone holds its items:
        // with retries off recovery asks nothing of it either (D242), whatever its team's work does.
        TestCase("retries off: the director's own items, its last run failed: recovery claims nothing and asks for no wake") { t in
            WorkF.with(t) { p in
                let m = off(p)
                problem(p, "d1", role: "ceo", at: t0 - 600)
                problem(p, "d2", role: "ceo", kind: .blocked, at: t0 - 600)
                directorFailed(p, at: t0 - 700)
                for s in stride(from: 0.0, through: 7200, by: 300) { round(m, t0 + s) }
                t.expectEqual(mine(m), [], "recovery asked a wake of the director with retries off")
                t.expectEqual(claims(m), [], "recovery claimed the director's items with retries off")
            }
        },

        TestCase("retries on and the roles' word off (D333): what is absent of a role is said, and nothing is asked of it; the director's is taken up") { t in
            WorkF.with(t) { p in
                let m = on(p)
                _ = try? Store.open(p).write { try $0.set(RoleSwitch.name, to: "off", by: "check") }
                problem(p, "p1", at: t0 - 600)
                problem(p, "d1", role: "ceo", at: t0 - 600)
                let out = sweep(m, t0)
                t.expectEqual(out["p1"], .left(RecoveryDesk.notRun))
                guard case .repaired = out["d1"] else { return t.fail("\(String(describing: out["d1"]))") }
                for s: Double in [65, 400, 4000] { round(m, t0 + s) }
                t.expectEqual(m.runs().filter { $0.role == "qa" }.count, 0)
                t.expectEqual(absent(m, "p1"), true, "and it is said")
            }
        },

        TestCase("with no brake put, nothing passes, though the retries are on: not the sweep, not a run's end, not a missing word") { t in
            WorkF.with(t) { p in
                let m = on(p)
                RecoveryDesk.allowance = RecoveryDesk.noBrake
                problem(p, "p1", at: t0 - 600)
                guard case .capped = sweep(m, t0)["p1"] else { return t.fail("\(sweep(m, t0))") }
                _ = TeamCommand.queueWake(paths: p, project: "shop", role: nil, text: "Look.", now: t0 + 1)
                m.look(t0 + 2)
                _ = m.run(t0 + 5, failure: odd)
                for s in [10.0, 200, 4000] { round(m, t0 + s) }
                t.expectEqual([claims(m), mine(m)], [[], []])
                t.expectEqual(m.launcher.units.count, 1)
                t.expectEqual(absent(m, "p1"), true, "and it is said")
            }
        },

        // theirs: server/src/__tests__/assigned-work-invariant.test.ts › assigned-work invariant sweep › a deploy-interrupted in_progress task with nothing pending gets exactly one continuation; the stranded sweep leaves it
        TestCase("E-R4: an item with no path while another of its role runs: one wake of its own, one run, no absence; its words without a code") { t in
            WorkF.with(t) { p in
                let m = on(p)
                problem(p, "p1", at: t0 - 600)
                round(m, t0)
                t.expectEqual(mine(m), ["issue_assigned:p1 held(gathering)"])
                t.expectEqual(claims(m), ["p1 no_pending_path queued"])
                t.expectNil(absent(m, "p1"), "repaired alone, no item")
                t.expectEqual(sweep(m, t0 + 5)["p1"], .ok, "the next look sees its wake")
                t.expectEqual([sweep(m, t0 - 3600)["p1"], sweep(m, t0 - 86_400)["p1"]], [.ok, .ok], "and the clock going back")
                round(m, t0 + 65)
                t.expectEqual(m.launcher.units.count, 1)
                t.expectEqual(m.runs().map { $0.role ?? "-" }, ["qa"])
                let read = m.run(t0 + 70, text: "Fixed.") { problem(p, "said", kind: .decided, at: t0 + 72) }
                t.expect(read != nil, "started")
                t.expectEqual(mine(m).first, "issue_assigned:p1 delivered")
                t.expectNil(absent(m, "p1"), "none")
                let words = (try Store.open(p).read { try $0.query("SELECT message FROM recoveryClaims") }).first?["message"]?.text ?? ""
                t.expect(words.hasPrefix("Continued by itself") && !words.contains("_"), words)
                // Ended and still open: left for ninety seconds, then one more.
                t.expectEqual(sweep(m, t0 + 80)["p1"], .settling(t0 + 160))
                round(m, t0 + 170)
                t.expectEqual(mine(m).last, "issue_continuation_needed:p1 held(gathering)")
            }
        },

        // theirs: server/src/__tests__/issue-recovery-actions.test.ts › preserves a concurrent %s decision when stale stranded recovery waits for the issue lock
        // theirs: server/src/__tests__/assigned-work-invariant.test.ts › assigned-work invariant sweep › re-runs the predicate under the row lock: a question asked after the first read stops the repair
        TestCase("E-R5: the facts are read again under the lock: what came between the look and the claim stops it") { t in
            WorkF.with(t) { p in
                let m = on(p)
                problem(p, "b1", kind: .blocked, waiting: .review, at: t0 - 600)
                RecoveryFault.at = { point in
                    guard point == .recoveryRead else { return }
                    RecoveryFault.at = nil
                    problem(p, "q1", kind: .readyToTry, at: t0 - 1)
                }
                defer { RecoveryFault.at = nil }
                t.expectEqual(sweep(m, t0)["b1"], .changed)
                t.expectEqual(claims(m), [])
                t.expectEqual(mine(m), [])
                // theirs: server/src/__tests__/assigned-work-invariant.test.ts › assigned-work invariant sweep › continues a refused Retry only after its pending question is actually resolved
                for s in [10.0, 20, 30] { t.expectEqual(sweep(m, t0 + s)["b1"], .ok, "it waits on its review") }
                close(p, "q1", at: t0 + 40)
                guard case .repaired = sweep(m, t0 + 50)["b1"] else { return t.fail("answered, and not gone on with: \(claims(m))") }
            }
        },

        TestCase("E-R5: a wake, or a run, that came between the look and the claim stops it too") { t in
            WorkF.with(t) { p in
                let m = on(p)
                problem(p, "p1", at: t0 - 600)
                RecoveryFault.at = { point in
                    guard point == .recoveryRead else { return }
                    RecoveryFault.at = nil
                    _ = try? Store.open(p).write { tx in try tx.insert(WakeDesk.make(.init(project: "shop", role: "qa"), .assigned, source: .assignment, item: "p1", by: .person, "check", at: t0)) }
                }
                defer { RecoveryFault.at = nil }
                t.expectEqual(sweep(m, t0)["p1"], .changed)
                t.expectEqual([claims(m), mine(m)], [[], []])
            }
        },

        // theirs: server/src/__tests__/assigned-work-invariant.test.ts › assigned-work invariant sweep › two servers sweeping the same violation at once create one wake
        TestCase("E-R5: fifty lampd at once over the same item: one claim, one wake, one run") { t in
            WorkF.with(t) { p in
                _ = on(p)
                _ = FileManager.default.createFile(atPath: p.home + "/brakes", contents: nil)
                try LampDPaths.makeDirectory(WorkChild.units(p.home))
                problem(p, "p1", at: t0 - 600)
                let all = (0..<50).map { _ in WorkChild.spawn(["look", p.home, "\(t0.timeIntervalSince1970)", "-", "-", "1", "-"]) }
                all.forEach { $0.waitUntilExit() }
                let m = Machine(p)
                t.expectEqual(claims(m), ["p1 no_pending_path queued"])
                t.expectEqual(mine(m), ["issue_assigned:p1 held(gathering)"])
                let more = (0..<50).map { _ in WorkChild.spawn(["look", p.home, "\((t0 + 70).timeIntervalSince1970)", "-", "-", "1", "-"]) }
                more.forEach { $0.waitUntilExit() }
                WorkCrashSuite.settle(p.home)
                t.expectEqual(m.runs().count, 1)
                t.expectEqual(mine(m).first, "issue_assigned:p1 delivered", "\(m.runs().map { "\($0.state) \($0.errorCode ?? "-") \($0.detail ?? "-")" })")
            }
        },

        // theirs: server/src/__tests__/assigned-work-invariant.test.ts › assigned-work invariant sweep › a refused or later-declined continuation stays a violation, says so, and is tried again under the cap
        TestCase("E-R7: a role that cannot start: tried again after 2, 4, 8 minutes, six hours at most, and said; the moment it can, it goes") { t in
            WorkF.with(t) { p in
                let m = on(p)
                RecoveryDesk.allowance = { _, _, _ in nil }
                problem(p, "p1", at: t0 - 600)
                // The folder it would work in is gone: no start can be.
                let folder = ExecutorSuite.folder(p)
                try FileManager.default.moveItem(atPath: folder, toPath: folder + "-away")
                // Each is asked, gathers for its minute, is refused, and the next waits for twice as long.
                var s = 0.0
                for (n, wait) in [0.0, 120, 240, 480, 960, 1920, 3840, 7680, 15_360, 21_600, 21_600].enumerated() {
                    if n > 0 {
                        m.look(t0 + s + wait - 5)
                        t.expectEqual(claims(m).count, n, "not before \(wait) s: \(claims(m).last ?? "")")
                        s += wait + 1
                    }
                    m.look(t0 + s)
                    t.expectEqual(claims(m).count, n + 1, "asked after \(wait) s")
                    m.look(t0 + s + 61)
                    s += 61
                    t.expectEqual(claims(m).last, "p1 no_pending_path not_started", "\(wait): \(mine(m).suffix(1)) \(m.runs().suffix(2).map { "\($0.state) \($0.errorCode ?? "-")" })")
                }
                t.expect(claims(m).allSatisfy { $0 == "p1 no_pending_path not_started" }, "\(claims(m))")
                let words = (try Store.open(p).read { try $0.query("SELECT message FROM recoveryClaims ORDER BY at") }).compactMap { $0["message"]?.text }
                t.expectEqual(Array(words.prefix(2)), [RecoveryPace.refused, RecoveryPace.refusedAgain])
                t.expectEqual(absent(m, "p1"), nil, "the look alone says nothing; the round does")
                round(m, t0 + s)
                t.expectEqual(absent(m, "p1"), true, "refused: now it is the person's to know")
                // It can start: the state changed, and it is asked at once.
                try FileManager.default.moveItem(atPath: folder + "-away", toPath: folder)
                m.look(t0 + s + 21_700); m.look(t0 + s + 21_770)
                t.expectEqual(m.runs().last?.state, .launched, "it can: it goes")
                t.expectEqual(claims(m).last, "p1 no_pending_path queued")
            }
        },

        // theirs: server/src/__tests__/assigned-work-invariant.test.ts › assigned-work invariant sweep › leaves a task blocked under an active recovery hold to the hold's owner and reports it
        TestCase("E-R9: a block of eight days is said to be old, and gets no run; one that somebody answers for is left to them") { t in
            WorkF.with(t) { p in
                let m = on(p)
                problem(p, "old", kind: .blocked, at: t0 - 8 * 86_400)
                directorFailed(p, at: t0 - 8 * 86_400)
                problem(p, "held", at: t0 - 7200)
                try Store.open(p).write { tx in
                    try RecoveryDesk.upsert(tx, RecoveryAction(id: "ra-1", project: "shop", item: "held", role: "qa", cause: .stranded, fingerprint: "f", owner: .person, nextAction: "look", maxAttempts: 1, at: t0))
                }
                let out = sweep(m, t0)
                t.expectEqual(out["old"], .stale)
                t.expectEqual(out["held"], .left("its owner"))
                t.expectEqual([claims(m), mine(m)], [[], []])
                round(m, t0 + 10)
                let said = m.registro().all.first { $0.item.identityKey == AssignedWork.key("shop") }?.item.detail ?? ""
                t.expect(said.contains("for more than a week"), said)
            }
        },

        // theirs: server/src/__tests__/assigned-work-invariant.test.ts › assigned-work invariant sweep › leaves a run owned by another live server alone, and settles one whose owner is proven gone
        // theirs: server/src/services/fresh-continuation-fallback.test.ts › does not mistake a recycled PID for the old writer
        // theirs: server/src/services/fresh-continuation-fallback.test.ts › keeps the task workspace when the old local writer is proven gone
        // theirs: server/src/services/fresh-continuation-fallback.test.ts › leaves a task waiting on $title for the person
        TestCase("E-R2: the person's Stop of its run is a wait: it is not taken up again; nor a process that is not proven gone") { t in
            WorkF.with(t) { p in
                let m = on(p)
                problem(p, "p1", at: t0 - 600)
                round(m, t0); round(m, t0 + 65)
                let run = m.runs()[0]
                sql(p, "UPDATE runs SET state = 'cancelled', startedAt = ?, endedAt = ?, stopRequestedAt = ?, stopSource = ? WHERE id = ?", [.text(EngineRowCodec.stamp(t0 + 70)), .text(EngineRowCodec.stamp(t0 + 80)), .text(EngineRowCodec.stamp(t0 + 75)), .text(RunCancellation.Source.operator.rawValue), .text(run.id)])
                for s in [300.0, 600, 4000] { t.expectEqual(sweep(m, t0 + s)["p1"], .ok, "\(s)"); m.look(t0 + s + 1) }
                t.expectEqual(m.runs().filter { $0.role == "qa" }.count, 1, "\(m.said()) \(m.runs().map { "\($0.id) \($0.state) \($0.lane?.rawValue ?? "-") \($0.createdAt.timeIntervalSince(t0))" })")
                // Lost, and its process recorded in another space of numbers: nobody is sure.
                sql(p, "UPDATE runs SET state = 'failed', errorCode = 'process_lost', stopRequestedAt = NULL, stopSource = NULL, bootId = 'boot-1', pid = 4, processStart = '1 pid:[1] 00000000-0000-4000-8000-000000000000' WHERE id = ?", [.text(run.id)])
                let boot = RunIdentity.spaceNow().flatMap(RunIdentity.parts)?.boot ?? ""
                sql(p, "UPDATE runs SET processStart = ? WHERE id = ?", [.text("1 pid:[1] \(boot)"), .text(run.id)])
                t.expectEqual(sweep(m, t0 + 9000)["p1"], .left("a process that is not proven gone"))
                // Another boot of the machine is proof.
                m.executor.bootId = "boot-2"
                guard case .repaired = sweep(m, t0 + 9001)["p1"] else { return t.fail("\(sweep(m, t0 + 9001))") }
            }
        },

        TestCase("E-Q14: a queued run passed over for more than an hour: lampd's own is replaced and its wakes go on with the new one; the person's is left, and said once") { t in
            WorkF.with(t) { p in
                let m = on(p)
                problem(p, "p1", at: t0 - 9000)
                let at: (Double) -> SQLValue = { .text(EngineRowCodec.stamp(t0 + $0)) }
                func queued(person: Bool) throws -> String {
                    try m.executor.ledger.transact(now: t0 - 8000) { tx in
                        let record = TaskRecord(id: person ? "pq" : "aq", spec: ExecutorSuite.spec(p, id: person ? "pq" : "aq"), origin: person ? .person : .auto, team: .init(project: "shop", role: "qa"), status: .ready, at: t0 - 8000)
                        try tx.put(record)
                        let run = try TaskExecutor.queue(tx, record, by: "check")
                        let wake = WakeDesk.make(.init(project: "shop", role: "qa"), .continuationNeeded, source: .automation, item: "p1", by: person ? .person : .lampd, "check", at: t0 - 8000)
                        try tx.insert(wake)
                        try WakeDesk.attach(tx, wake, to: run.id)
                        return run.id
                    }
                }
                func passedOver() throws {
                    for n in 1...5 {
                        try m.executor.ledger.transact(now: t0 - 4000) { tx in
                            let record = TaskRecord(id: "o\(n)", spec: ExecutorSuite.spec(p, id: "o\(n)"), origin: .auto, team: .init(project: "shop", role: "qa"), status: .done, at: t0 - 4000)
                            try tx.put(record)
                            let run = try TaskExecutor.queue(tx, record, by: "check")
                            try tx.query("UPDATE runs SET state = 'succeeded', startedAt = ?, endedAt = ? WHERE id = ?", [at(-4000 + Double(n)), at(-3900), .text(run.id)])
                        }
                    }
                }
                let mineRun = try queued(person: false)
                t.expectEqual(sweep(m, t0)["p1"], .ok, "in line")
                try passedOver()
                guard case .replaced = sweep(m, t0)["p1"] else { return t.fail("\(sweep(m, t0)) \(claims(m))") }
                t.expectEqual(m.runs().first { $0.id == mineRun }.map { "\($0.state) \($0.errorCode ?? "-")" }, "cancelled queued_run_stalled")
                let carried = m.wakes().filter { $0.item == "p1" }
                t.expect(carried.count == 2 && carried.allSatisfy { $0.state != .cancelled }, "\(m.said())")
                t.expectEqual(claims(m), ["p1 queued_run_stalled queued"])
            }
            WorkF.with(t) { p in
                let m = on(p)
                problem(p, "p1", at: t0 - 9000)
                try m.executor.ledger.transact(now: t0 - 8000) { tx in
                    let record = TaskRecord(id: "pq", spec: ExecutorSuite.spec(p, id: "pq"), origin: .person, team: .init(project: "shop", role: "qa"), status: .ready, at: t0 - 8000)
                    try tx.put(record)
                    let run = try TaskExecutor.queue(tx, record, by: "check")
                    let wake = WakeDesk.make(.init(project: "shop", role: "qa"), .personMessage, source: .onDemand, item: "p1", by: .person, "check", at: t0 - 8000)
                    try tx.insert(wake)
                    try WakeDesk.attach(tx, wake, to: run.id)
                    for n in 1...5 {
                        let other = TaskRecord(id: "o\(n)", spec: ExecutorSuite.spec(p, id: "o\(n)"), origin: .auto, team: .init(project: "shop", role: "qa"), status: .done, at: t0 - 4000)
                        try tx.put(other)
                        let run = try TaskExecutor.queue(tx, other, by: "check")
                        try tx.query("UPDATE runs SET state = 'succeeded', startedAt = ?, endedAt = ? WHERE id = ?", [.text(EngineRowCodec.stamp(t0 - 4000 + Double(n))), .text(EngineRowCodec.stamp(t0 - 3900)), .text(run.id)])
                    }
                }
                for s in [0.0, 60, 120] { t.expectEqual(sweep(m, t0 + s)["p1"], .left("the person's work")) }
                t.expectEqual(m.runs().first { $0.execution == "pq" }?.state, .queued, "left in line")
                t.expectEqual(try Store.open(p).read { try RecoveryDesk.open($0, project: "shop") }.map(\.cause), [.queueStalled], "said once")
            }
        },

        // theirs: server/src/__tests__/assigned-work-invariant.test.ts › assigned-work invariant sweep › a wake deferred behind a run that ended long ago is not a pending path; a fresh one still is
        // theirs: server/src/__tests__/assigned-work-invariant.test.ts › assigned-work invariant sweep › a wake claimed long ago that never became a run is not a pending path
        TestCase("E-R1: a wake behind a run that ended long ago, or taken up long ago by none, is no path; a fresh one is, and one that a moment or the person lets go") { t in
            WorkF.with(t) { p in
                let m = on(p)
                for id in ["old", "fresh", "taken", "limit", "stopped"] { problem(p, id, at: t0 - 9000) }
                try Store.open(p).write { tx in
                    func wake(_ item: String, _ state: WakeState, _ hold: WakeAdmission.Hold?, ago: Double, run: String? = nil) throws {
                        var one = WakeDesk.make(.init(project: "shop", role: "qa"), .blockersResolved, source: .automation, item: item, by: .lampd, "check", at: t0 - ago)
                        one.state = state
                        one.holdReason = hold?.rawValue
                        one.run = run
                        try tx.insert(one)
                        try tx.query("UPDATE wakes SET updatedAt = ? WHERE item = ?", [.text(EngineRowCodec.stamp(t0 - ago)), .text(item)])
                    }
                    try wake("old", .held, .behind, ago: 1800)
                    try wake("fresh", .held, .behind, ago: 60)
                    try wake("taken", .claimed, nil, ago: 900, run: nil)
                    try wake("limit", .held, .quota, ago: 9000)
                    try wake("stopped", .held, .stoppedByPerson, ago: 9000)
                }
                let state = m.registro(), team = TeamsConfig.load(p.teamsFile).projects["shop"]!
                let facts = RecoveryDesk(paths: p).facts(project: "shop", team: team, state: state, stopped: false, now: t0)
                let v = Dictionary(uniqueKeysWithValues: AssignedWork.check(state, project: "shop", facts: facts).map { ($0.item, $0.verdict) })
                t.expectEqual(v["old"], .violation(.noPendingPath))
                t.expectEqual(v["fresh"], .intent(.queuedWake))
                t.expectEqual(v["taken"], .violation(.noPendingPath))
                t.expectEqual(v["limit"], .intent(.queuedWake))
                t.expectEqual(v["stopped"], .waiting(.userStop), "the person stopped it, and has not said otherwise")
            }
        },

        TestCase("E-R4: a role the team does not have gets nothing; nor a project with no folder") { t in
            WorkF.with(t) { p in
                let m = on(p)
                problem(p, "p1", role: "ghost", at: t0 - 600)
                var team = TeamsConfig.load(p.teamsFile).projects["shop"]!
                team.roles = ["ceo", "qa"]
                let desk = RecoveryDesk(paths: p)
                t.expectEqual(desk.sweep(project: "shop", team: team, executor: m.executor, stopped: false, on: true, now: t0)["p1"], .left("a role the team does not have"))
                team.roles = ["ghost"]; team.folder = nil
                t.expectEqual(desk.sweep(project: "shop", team: team, executor: m.executor, stopped: false, on: true, now: t0)["p1"], .left("a role the team does not have"))
                t.expectEqual(mine(m), [])
            }
        },

        TestCase("D207: what nobody will pick up is one signal for the project, its first three named; a card of one item from before is passed; none left, it closes") { t in
            WorkF.with(t) { p in
                let m = off(p)
                for id in ["p1", "p2", "p3", "p4"] { problem(p, id, at: t0 - 600) }
                let old = RegistroItem(id: "absence-p1", kind: .problem, title: "Nobody will pick this up: p1", owner: ItemOwner(project: "shop", role: "qa"), account: "default",
                                       author: "lampd", source: ItemSource(text: "p1", via: "invariant"), createdAt: t0 - 3600, identityKey: "shop:absence:p1", probeEvery: 600)
                try RegistroStore(paths: p).append([RegistroEvent(at: t0 - 3600, .created(old))])
                round(m, t0); round(m, t0 + 700)
                let signals = { m.registro().all.filter { $0.item.kind == .problem && $0.item.identityKey?.hasPrefix("shop:absence") == true } }
                let open = signals().filter(\.isOpen)
                t.expectEqual(open.map(\.item.identityKey), [AssignedWork.key("shop")], "one, and the old one passed: \(signals().map { "\($0.item.identityKey ?? "-") \($0.isOpen)" })")
                let said = open.first?.item.detail ?? ""
                t.expect(said.components(separatedBy: "\n").count == 4 && said.contains("and 1 more then"), said)
                for id in ["p1", "p2", "p3", "p4"] { close(p, id, at: t0 + 800) }
                round(m, t0 + 1400); round(m, t0 + 2100); round(m, t0 + 2800)
                t.expectEqual(signals().filter(\.isOpen).count, 0, "none left: it passes and closes")
                t.expectEqual(signals().filter { $0.item.identityKey == AssignedWork.key("shop") }.count, 1, "never a second")
            }
        },

        TestCase("E-R1: the round and what the person sees judge by the same facts") { t in
            WorkF.with(t) { p in
                let m = off(p)
                problem(p, "p1", at: t0 - 600); problem(p, "p2", at: t0 - 600)
                _ = m.executor.start(TaskSpec(id: "qa-1", adapter: .command, folder: ExecutorSuite.folder(p), instructions: "x", command: ExecutorSuite.adapter(p)), origin: .auto, team: .init(project: "shop", role: "qa"), now: t0)
                sql(p, "UPDATE executions SET item = 'p1' WHERE id = 'qa-1'")
                let state = m.registro(), team = TeamsConfig.load(p.teamsFile).projects["shop"]!
                let seen = AssignedWork.violations(state, project: "shop", facts: RecoveryDesk(paths: p).facts(project: "shop", team: team, state: state, stopped: false, now: t0 + 10))
                t.expectEqual(seen.map(\.item), ["p2"])
                let round = m.waker.absences(project: "shop", team: team, now: t0 + 10, stopped: false).compactMap { event -> String? in
                    if case .created(let item) = event.change { return item.detail }; return nil
                }
                t.expectEqual(round.count, 1, "one signal")
                t.expect(round.first?.contains("p2 (") == true && round.first?.contains("p1 (") == false, "the same: \(round)")
            }
        },
    ])
}
