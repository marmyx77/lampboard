import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// What lampd keeps of an item that went wrong, and more of the sweep's shapes.
extension RecoverySuite {

    static func action(_ id: String, item: String = "i", cause: RecoveryAction.Cause = .stranded, fingerprint: String = "f", owner: RecoveryAction.Owner = .lampd, run: String? = nil, most: Int = 3) -> RecoveryAction {
        RecoveryAction(id: id, project: "shop", item: item, role: "qa", cause: cause, fingerprint: fingerprint, owner: owner, nextAction: "n", maxAttempts: most, run: run, at: t0)
    }

    static let actionsKept = TestSuite("lampd: what it does about an item that went wrong", [

        // theirs: server/src/__tests__/issue-recovery-actions.test.ts › converges two service instances after their real inserts compete for one active source
        // theirs: server/src/__tests__/issue-recovery-actions.test.ts › reuses the same source-scoped action when latest run IDs change while the cause stays the same
        TestCase("E-R21: the same item, cause and what it depends on are one open record, whoever writes it; another cause, or another fingerprint, is another") { t in
            WorkF.with(t) { p in
                _ = off(p)
                let store = try Store.open(p)
                let ids = try store.write { tx in try (0..<5).map { try RecoveryDesk.upsert(tx, action("a\($0)")).id } }
                t.expectEqual(Set(ids), ["a0"])
                // theirs: server/src/__tests__/issue-recovery-actions.test.ts › gives a distinct recovery identity and a new operator notice when the unresolved base ref changes
                try store.write { tx in
                    try RecoveryDesk.upsert(tx, action("b", fingerprint: "g"))
                    try RecoveryDesk.upsert(tx, action("c", cause: .configuration))
                    try RecoveryDesk.upsert(tx, action("d", item: "j"))
                }
                t.expectEqual(try store.read { try RecoveryDesk.open($0, project: "shop") }.count, 4)
                // Two writers that both saw none: the file refuses the second.
                var refused = false
                do { try store.write { try $0.query("INSERT INTO recoveryActions (id, project, item, cause, fingerprint, owner, nextAction, state, attempts, maxAttempts, offersRetry, createdAt, updatedAt) SELECT 'z', project, item, cause, fingerprint, owner, nextAction, state, attempts, maxAttempts, offersRetry, createdAt, updatedAt FROM recoveryActions WHERE id = 'a0'") } } catch { refused = true }
                t.expect(refused, "one open record, in the file itself")
            }
        },

        // theirs: server/src/__tests__/issue-recovery-actions.test.ts › does not reactivate an action resolved between the active read and update
        // theirs: server/src/__tests__/issue-recovery-actions.test.ts › resolves an active recovery action and removes it from active projections
        TestCase("E-R21: settled once; the same trouble again is a new record, and the one before stays as it was settled") { t in
            WorkF.with(t) { p in
                _ = off(p)
                let store = try Store.open(p)
                try store.write { tx in
                    try RecoveryDesk.upsert(tx, action("a"))
                    t.expect(try RecoveryDesk.settle(tx, action: "a", .resolved, .restored), "first")
                    t.expect(try !RecoveryDesk.settle(tx, action: "a", .cancelled, .cancelled), "not twice")
                    t.expectEqual(try RecoveryDesk.upsert(tx, action("b")).id, "b")
                    t.expectEqual(try RecoveryDesk.upsert(tx, action("c")).id, "b")
                }
                let all = try store.read { try RecoveryDesk.actions($0, "1") }
                t.expectEqual(all.map { "\($0.id) \($0.state.rawValue) \($0.outcome?.rawValue ?? "-")" }, ["a resolved restored", "b active -"])
            }
        },

        // theirs: server/src/__tests__/issue-recovery-actions.test.ts › folds stale recovery during read projection after the source issue reaches done
        // theirs: server/src/__tests__/issue-recovery-actions.test.ts › keeps active recovery visible when a plain comment does not create a live path
        TestCase("E-R21: a word on the item leaves it open; a run of it that ends well, or its end, settles it") { t in
            WorkF.with(t) { p in
                let m = off(p)
                problem(p, "i", at: t0 - 600); problem(p, "j", at: t0 - 600)
                try Store.open(p).write { tx in try RecoveryDesk.upsert(tx, action("a", owner: .person)); try RecoveryDesk.upsert(tx, action("b", item: "j", owner: .person)) }
                try RegistroStore(paths: p).append([RegistroEvent(at: t0 + 1, .directorNote(item: "i", text: "seen"))])
                _ = sweep(m, t0 + 5)
                func state() -> [String] { actions(m).map { "\($0.id) \($0.state.rawValue)" } }
                t.expectEqual(state(), ["a active", "b active"])
                close(p, "i", at: t0 + 10)
                _ = sweep(m, t0 + 15)
                t.expectEqual(state(), ["a resolved", "b active"])
                try m.executor.ledger.transact(now: t0 + 20) { tx in
                    let record = TaskRecord(id: "x", spec: ExecutorSuite.spec(p, id: "x"), origin: .auto, team: .init(project: "shop", role: "qa"), status: .done, at: t0 + 20)
                    try tx.put(record)
                    let run = try TaskExecutor.queue(tx, record, by: "check")
                    let wake = WakeDesk.make(.init(project: "shop", role: "qa"), .continuationNeeded, source: .automation, item: "j", by: .lampd, "check", at: t0 + 20)
                    try tx.insert(wake)
                    try tx.query("UPDATE wakes SET state = 'delivered', run = ? WHERE id = ?", [.text(run.id), .text(wake.id)])
                    try tx.query("UPDATE runs SET state = 'succeeded', startedAt = ?, endedAt = ? WHERE id = ?", [.text(EngineRowCodec.stamp(t0 + 21)), .text(EngineRowCodec.stamp(t0 + 30)), .text(run.id)])
                }
                _ = sweep(m, t0 + 40)
                t.expectEqual(state(), ["a resolved", "b resolved"])
            }
        },

        // theirs: server/src/__tests__/assigned-work-invariant.test.ts › assigned-work invariant sweep › leaves tasks waiting on an approval, a question, a dependency or a declared unblock action
        // theirs: server/src/__tests__/assigned-work-invariant.test.ts › assigned-work invariant sweep › an unknown block reason is repaired, not treated as a reason to wait
        // theirs: server/src/__tests__/assigned-work-invariant.test.ts › assigned-work invariant sweep › a task blocked after a legacy run's retries ran out, with no hold left, is restored and continued once
        TestCase("E-R2, E-R4: what waits on somebody is left, and gets no wake; a block that says nothing is taken up, once") { t in
            WorkF.with(t) { p in
                let m = on(p)
                let old = t0 - 7200
                // Its director's last run failed: a block that says nothing is nobody's (D207).
                directorFailed(p, at: old)
                problem(p, "approval", kind: .blocked, waiting: .approval, at: old); problem(p, "o", kind: .onlyYou, at: old)
                problem(p, "credential", kind: .blocked, waiting: .credential, at: old)
                problem(p, "declared", kind: .blocked, at: old)
                problem(p, "dependent", role: "coder", kind: .blocked, waiting: .dependency, at: old)
                problem(p, "unknown", role: "writer", kind: .blocked, at: old)
                problem(p, "his", role: "cto", kind: .blocked, waiting: .credential, at: old)
                try RegistroStore(paths: p).append([RegistroEvent(at: old + 1, .given(item: "declared", to: "you")), RegistroEvent(at: old + 1, .given(item: "dependent", to: "cto"))])
                let out = sweep(m, t0)
                for id in ["approval", "credential", "declared", "dependent"] { t.expectEqual(out[id], .ok, id) }
                guard case .repaired = out["unknown"] else { return t.fail("\(String(describing: out["unknown"]))") }
                t.expectEqual(claims(m), ["unknown unknown_block queued"])
                // theirs: server/src/__tests__/assigned-work-invariant.test.ts › assigned-work invariant sweep › stops scheduling a task once it leaves eligibility
                close(p, "unknown", at: t0 + 5)
                m.look(t0 + 10); m.look(t0 + 200); m.look(t0 + 4000)
                t.expectEqual(claims(m).count, 1)
                t.expectEqual(m.runs().filter { $0.role == "writer" }.count, 0, "closed before it started: \(mine(m))")
            }
        },

        TestCase("D207: the director has what is blocked while it runs, before it first ran, or when its last run went well; not after one that failed or was cut short") { t in
            WorkF.with(t) { p in
                let store = try Store.open(p)
                func directed() throws -> Bool { try store.read { try RecoveryDesk.directed($0, project: "shop", director: "ceo") } }
                t.expect(try directed(), "never ran: started with it")
                try store.write { tx in
                    try tx.insert(Engine.Execution(id: "d", origin: "auto", status: "done", spec: StoreChild.spec("d"), createdAt: t0, updatedAt: t0))
                    try tx.insert(Engine.Run(execution: "d", n: 1, project: "shop", role: "ceo", state: .succeeded, unit: "u", account: "a", at: t0))
                    try tx.insert(Engine.Run(execution: "d", n: 2, project: "shop", role: "qa", state: .failed, unit: "u", account: "a", at: t0 + 2))
                }
                t.expect(try directed(), "went well; another role's failure is not its own")
                try store.write { try $0.insert(Engine.Run(execution: "d", n: 3, project: "shop", role: "ceo", state: .failed, unit: "u", account: "a", at: t0 + 3)) }
                t.expect(try !directed(), "its last failed")
                try store.write { try $0.insert(Engine.Run(execution: "d", n: 4, project: "shop", role: "ceo", state: .queued, unit: "u", account: "a", at: t0 + 4)) }
                t.expect(try !directed(), "queued again is not running: its last failed")
                try store.write { try $0.query("UPDATE runs SET state = 'running' WHERE n = 4") }
                t.expect(try directed(), "running")
                try store.write { try $0.query("UPDATE runs SET state = 'timed_out' WHERE n = 4") }
                t.expect(try !directed(), "cut short")
                try store.write { try $0.query("UPDATE runs SET state = 'running' WHERE n = 4") }
                t.expect(try store.read { try RecoveryDesk(paths: p).read($0, project: "shop", state: RegistroState(), limits: [:], director: "ceo", stopped: false, owner: nil, now: t0 + 10).directed }, "the facts every judge reads say it")
                t.expect(try store.read { try RecoveryDesk.directed($0, project: "other", director: "ceo") }, "another project's failures are not this one's")
                t.expect(try !store.read { try RecoveryDesk.directed($0, project: "shop", director: nil) }, "no director")
            }
        },

        // theirs: server/src/__tests__/issue-confirm-run-stopped-routes.test.ts › judges every parked task on a list page together
        // theirs: server/src/__tests__/issue-confirm-run-stopped-routes.test.ts › lets only a board member with change access confirm the stop
        TestCase("E-R25: two runs nobody can prove are two questions, each its own; an agent that answers is refused") { t in
            with(t) { c in
                for id in ["u1", "u2"] {
                    let executor = TaskExecutor(paths: c.paths, launcher: ExecutorSuite.FakeLauncher(paths: c.paths), selfPath: c.binary, windows: { _ in .none })
                    _ = executor.start(TaskSpec(id: id, adapter: .claude, folder: c.home + "/work/" + project, instructions: "x"), origin: .person, now: Date())
                }
                sql(c, "UPDATE runs SET state = 'unknown'")
                sql(c, "UPDATE executions SET status = 'unknown'")
                c.lampd(["round"])
                let cards = RegistroStore(paths: c.paths).state().all.filter { $0.isOpen && $0.item.id.hasPrefix("recovery-") }
                t.expectEqual(cards.count, 2)
                guard let card = cards.first?.item.id else { return }
                let said = c.lampd(["item", "answer", "--item", card, "--option", OwnerQuestion.stopped], environment: ["CLAUDECODE": "1"])
                t.expect(said.code != 0, "an agent's answer: \(said.out) \(said.err)")
                c.lampd(["round"])
                t.expectEqual(EngineCircuitSuite.runs(c).map(\.state), [.unknown, .unknown])
            }
        },

        TestCase("E-Q14: with no systemd-run here: for an hour nothing is said; then one card, at the round; when it is back the run starts, once, and the card goes; STOP and a pause are no stall") { t in
            WorkF.with(t) { p in
                let m = off(p)
                try RegistroSwitches(paths: p).setStopped(true)
                guard case .queued = m.executor.start(ExecutorSuite.spec(p, id: "t1"), origin: .person, now: t0) else { return t.fail("not queued") }
                func cards() -> [RegistroState.Entry] { m.registro().all.filter { $0.isOpen && $0.item.identityKey == RecoveryDesk.stalledKey("t1") } }
                func starts() -> Int { m.launcher.units.filter { $0.name.hasSuffix("-t1") }.count }
                // No waker: nothing here can start anything.
                func bare(_ s: Double) { _ = try? RegistroRound(paths: p, waker: nil).run(now: t0 + s) }
                for s: Double in [60, 4000, 8000] { bare(s) }
                t.expectEqual(cards().count, 0, "STOP is what it waits for")
                try RegistroSwitches(paths: p).setStopped(false)
                sql(p, "UPDATE runs SET queuedAt = ?", [.text(EngineRowCodec.stamp(t0 + 8000))])
                for s: Double in [8060, 9000, 11_500] { bare(s) }
                t.expectEqual(cards().count, 0, "not before the hour")
                for s: Double in [11_601, 11_700, 20_000] { bare(s) }
                t.expectEqual(cards().map { "\($0.item.title) \($0.count)" }, ["Task t1 keeps being passed over 1"], "once")
                round(m, t0 + 20_100)
                t.expectEqual(starts(), 1, "it is back")
                round(m, t0 + 20_200); round(m, t0 + 20_300)
                t.expectEqual([cards().count, starts()], [0, 1])
            }
        },

        TestCase("E-R3, E-R7: with retries on, the engine's clock looks again at the end of a run's grace, and when a refused state may be asked; off, nothing is due") { t in
            WorkF.with(t) { p in
                let m = off(p)
                _ = m.executor.start(ExecutorSuite.spec(p, id: "t1"), origin: .person, now: t0)
                let store = try Store.open(p)
                try store.write { tx in
                    try tx.query("UPDATE runs SET state = 'succeeded', startedAt = ?, endedAt = ?", [.text(EngineRowCodec.stamp(t0)), .text(EngineRowCodec.stamp(t0 + 10))])
                    try tx.query("INSERT INTO recoveryClaims (id, project, role, item, violation, stateKey, attempt, outcome, message, refusedAt, at, updatedAt) VALUES ('c', 'shop', 'qa', 'i', 'no_pending_path', 'k', 1, 'not_started', 'm', ?, ?, ?)",
                                 Array(repeating: .text(EngineRowCodec.stamp(t0)), count: 3))
                }
                let all = Set(RetrySwitch.Brake.allCases)
                t.expectEqual(try store.read { try RecoveryDesk.moments($0, after: t0 + 20, built: all) }, [], "retries off: nothing is due")
                WorkF.switchOn(p)
                t.expectEqual(try store.read { try RecoveryDesk.moments($0, after: t0 + 20, built: []) }, [], "the word with no brake: nothing is due")
                t.expectEqual(try store.read { try RecoveryDesk.moments($0, after: t0 + 20, built: all) }, [t0 + 100, t0 + 120])
                t.expectEqual(try store.read { try RecoveryDesk.moments($0, after: t0 + 101, built: all) }, [t0 + 120])
                t.expectEqual(try store.read { try RecoveryDesk.moments($0, after: t0 + 500, built: all) }, [])
            }
        },

        TestCase("E-R23: a role's trouble: fails twice, and its team says what and since when; a start that reached nobody is no trouble; one that ends well takes it away") { t in
            with(t) { c in
                func trouble() -> RoleTrouble? { RecoveryDesk(paths: c.paths).troubles(project: project)["ceo"] }
                EngineCircuitSuite.agent(c, ["echo boom >&2", "exit 3"])
                for n in 1...2 {
                    EngineCircuitSuite.runNow(c, "Look \(n).")
                    t.expect(c.until(60) { EngineCircuitSuite.round(c); return EngineCircuitSuite.runs(c).filter { $0.state == .failed }.count >= n }, "\(EngineCircuitSuite.runs(c).map(\.state))")
                }
                guard let said = trouble() else { return t.fail("no trouble: \(EngineCircuitSuite.runs(c).map { "\($0.state) \($0.detail ?? "-") \($0.workStarted.map(String.init) ?? "-")" })") }
                t.expect(said.times >= 2 && !said.reason.isEmpty, "\(said)")
                let live = c.lampd(["team", "live"])
                t.expect(live.out.contains(#""trouble""#), "\(live.out.prefix(300)) \(live.err.prefix(200))")
                sql(c, "UPDATE runs SET workStarted = 0")
                t.expectNil(trouble(), "nobody was reached: it is as it was")
                sql(c, "UPDATE runs SET workStarted = 1")
                EngineCircuitSuite.agent(c, [CostCircuit.ended(1)])
                EngineCircuitSuite.runNow(c, "Again.")
                t.expect(c.until(90) { EngineCircuitSuite.round(c); return EngineCircuitSuite.runs(c).contains { $0.state == .succeeded } }, "\(EngineCircuitSuite.runs(c).map(\.state))")
                t.expectNil(trouble())
            }
        },

        TestCase("E-Q12, E-R11: the lampd that started a run is gone; another ends and records it, once, and reads its log meanwhile") { t in
            with(t) { c in
                EngineCircuitSuite.agent(c, [CostCircuit.spent("m1", 60), "while [ ! -f \(c.home)/go ]; do sleep 0.1; done", CostCircuit.ended(5)])
                EngineCircuitSuite.runNow(c, "Look.")
                // Each verb is a lampd of its own: the one that launched the unit has ended already.
                EngineCircuitSuite.round(c)
                guard EngineCircuitSuite.going(c), let run = EngineCircuitSuite.runs(c).first else { return t.fail("not running") }
                let log = c.lampd(["task", "log", "--id", run.execution])
                t.expect(log.out.contains("m1") || log.out.contains("x"), "its log, while it goes: \(log.out.prefix(200)) \(log.err.prefix(200))")
                EngineCircuitSuite.round(c, 2)
                t.expectEqual(EngineCircuitSuite.runs(c).map(\.state), [.running], "nobody takes it for lost")
                _ = FileManager.default.createFile(atPath: c.home + "/go", contents: nil)
                t.expect(EngineCircuitSuite.over(c), "ended")
                EngineCircuitSuite.round(c, 2)
                t.expectEqual(EngineCircuitSuite.runs(c).map(\.state), [.succeeded])
                t.expectEqual(EngineCircuitSuite.wakes(c), ["person_message delivered"])
                t.expectEqual(BudgetCircuitSuite.units(c), 1)
            }
        },
    ])
}
