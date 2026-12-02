import Foundation
@testable import LampBoardCore
import TestKit

/// What a retry is counted against, and what holds it (E-T2, T5, T9, R6, R8, R19, Q3).
/// Paperclip's cases at dadbc495 beside LampBoard's own: `automatic-run-brake.ts` and
/// `continuationAllowance` have none of theirs.
enum RetryRulesSuite {

    static let now = Date(timeIntervalSince1970: 1_800_000_000)
    static func at(_ seconds: Double) -> Date { now.addingTimeInterval(seconds) }
    static func minutes(_ ago: Double...) -> [Date] { ago.map { at(-$0 * 60) } }

    static func links(_ rows: (Engine.RetryLane?, Int)...) -> [RetryPlan.Link] { rows.map { .init(lane: $0.0, attempt: $0.1, at: now) } }
    static func spent(_ rows: (Engine.RetryLane?, Int)...) -> RetryPlan.Accounting {
        RetryPlan.Accounting.read(rows.map { .init(lane: $0.0, attempt: $0.1, at: now) }, now: now)
    }

    static func facts(_ change: (inout RetryGate.Facts) -> Void = { _ in }) -> RetryGate.Facts {
        var f = RetryGate.Facts(run: "run-1", role: "agent-1", item: "issue-1")
        change(&f)
        return f
    }
    static func code(_ change: (inout RetryGate.Facts) -> Void) -> RetryGate.Code? { RetryGate.decide(facts(change)).code }

    static func failed(_ n: Int, _ ago: Double, code: RunErrorClass? = nil, never: Bool = true) -> RetryBrake.Run {
        .init(id: "f\(n)", state: .failed, startedAt: at(-ago - 1), endedAt: at(-ago), code: code, neverStarted: never)
    }
    static func well(_ id: String, _ when: Double, start: Double? = nil) -> RetryBrake.Run {
        .init(id: id, state: .succeeded, startedAt: at(start ?? when - 1), endedAt: at(when), workStarted: true, hasOutput: true)
    }
    static func opened(_ when: Double = 0) -> RetryBrake.Brake { RetryBrake.look(.init(), (0..<12).map { failed($0, 60 - when) }, now: at(when)) }
    static func held(_ start: RetryBrake.Start) -> Date? { if case .held(let until) = start { return until }; return nil }
    static func gone(_ start: RetryBrake.Start) -> RetryBrake.Brake? { if case .go(let brake) = start { return brake }; return nil }

    static func json(_ text: String) -> Engine.JSON? { try? JSONDecoder().decode(Engine.JSON.self, from: Data(text.utf8)) }
    static func set(_ current: Concurrency.Policy, _ input: Engine.JSON?) -> Concurrency.Policy? {
        if case .success(let patch) = Concurrency.patch(input) { return Concurrency.apply(patch, to: current) }
        return nil
    }

    static let suite = TestSuite("Retries: the brakes", [

        // theirs: server/src/services/execution-recovery-attempt.test.ts › failure attempts across resource waits › preserves prior failures through subscription waits without trusting unrelated context
        // theirs: server/src/services/execution-recovery-attempt.test.ts › failure attempts across resource waits › preserves prior failures through repeated workspace waits
        TestCase("E-T2 :8, :18 preserves prior failures through a limit's waits and a folder's, which spend none") { t in
            t.expectEqual(spent((.transient, 1), (.quota, 1), (.quota, 2), (.quota, 3)).failures, 1)
            t.expectEqual(spent((.transient, 1), (.workspaceBusy, 12)).failures, 1)
            t.expectEqual(spent((.quota, 4)).failures, 0, "theirs reads a count from before its ledger: here every count is a row of its own")
        },
        // theirs: server/src/services/execution-recovery-attempt.test.ts › failure attempts across resource waits › keeps ambiguous historical counts without treating a historical productive count as failures
        TestCase("E-T2 :26 a continuation is no failure") { t in t.expectEqual(spent((.maxTurns, 4)).failures, 0); t.expectEqual(spent((.maxTurns, 4)).maxTurns, 4) },
        // theirs: server/src/services/execution-recovery-attempt.test.ts › persisted independent accounting › %s cannot erase prior infrastructure debits or spend more
        TestCase("E-T2 :33 no other lane can erase prior debits or spend more") { t in
            for lane in Engine.RetryLane.allCases where lane != .transient { t.expectEqual(spent((.transient, 2), (lane, 20)).failures, 2, lane.rawValue) }
            t.expect(Engine.RetryLane.allCases.contains(.storage), "the storage lane among them (E-T18)")
            t.expectEqual([spent((.storage, 4)).failures, spent((.storage, 4)).storage, spent((.transient, 1), (.storage, 4)).failures], [0, 4, 1])
        },
        // theirs: server/src/services/heartbeat/retries.ts#storage-unavailable at dadbc495 (HB/retries.ts:532-540): its own lane, uncharged
        TestCase("E-T18: a disk that cannot hold a run waits in its own lane, six looks five minutes apart, no failure spent; then it is said once") { t in
            var chain = links((.transient, 2))
            for n in 1...RetryPlan.storageMax {
                t.expectEqual(RetryPlan.after(.storage, chain: chain, now: now, sample: 0.5), .retry(lane: .storage, attempt: n, max: RetryPlan.storageMax, at: at(RetryPlan.storageDelay)))
                chain += links((.storage, n))
            }
            t.expectEqual(RetryPlan.after(.storage, chain: chain, now: now, sample: 0.5), .exhausted(lane: .storage, attempts: RetryPlan.storageMax, max: RetryPlan.storageMax))
            t.expectEqual(RetryPlan.Accounting.read(chain, now: now).failures, 2, "uncharged")
            t.expectEqual(RetryPlan.after(.transient, chain: chain, now: now, sample: 0.5), .exhausted(lane: .transient, attempts: 2, max: 2), "and it gave none back")
            let later = try? JSONDecoder().decode([Engine.RetryLane].self, from: Data(#"["storage","a lane of a later lampd"]"#.utf8))
            t.expectEqual(later, [.storage, .monitor], "a lane it does not know counts nothing")
        },
        // theirs: server/src/services/execution-recovery-attempt.test.ts › persisted independent accounting › never lowers the current failure count from a partial or stale ledger
        TestCase("E-T2 :38 never lowers the failure count from a partial chain") { t in
            t.expectEqual(spent((.transient, 2), (.transient, 1)).failures, 2); t.expectEqual(spent((.transient, 2), (nil, 1)).failures, 2); t.expectEqual(spent((.transient, 2)).failures, 2)
        },
        // theirs: server/src/services/execution-recovery-attempt.test.ts › interrupted preparation retries › keeps the failure count when scheduling an interrupted-preparation retry
        // theirs: server/src/services/execution-recovery-attempt.test.ts › interrupted preparation retries › counts consecutive interrupted preparations in their own lane, never as failures
        // theirs: server/src/services/execution-recovery-attempt.test.ts › interrupted preparation retries › keeps the interrupted-preparation count across a wait retry in between
        // theirs: server/src/services/execution-recovery-attempt.test.ts › interrupted preparation retries › still charges a real failure after interrupted preparations
        TestCase("E-T2 :77, :84, :93, :104 a preparation counts in its own lane, across a wait, and a real failure after it is charged") { t in
            t.expectEqual([spent((.transient, 1)).preparations, spent((.transient, 1), (.preparation, 1)).failures], [0, 1])
            t.expectEqual([spent((.preparation, 5)).preparations, spent((.preparation, 5)).failures, RetryPlan.preparationMax], [5, 0, 12])
            t.expectEqual(spent((.preparation, 5), (.workspaceBusy, 1)).preparations, 5)
            let chain = links((.transient, 1), (.preparation, 3))
            t.expectEqual(RetryPlan.after(.transient, chain: chain, now: now, sample: 0.5), .retry(lane: .transient, attempt: 2, max: 2, at: at(60)))
        },
        // theirs: server/src/services/execution-recovery-attempt.test.ts › agent directory waits › keep their count through alternating workspace waits and stop at the bound
        TestCase("E-T2 :127 counts alternate with waits and stop at the bound") { t in
            var chain = links((.transient, 1))
            var preparations = 0
            while case .retry(let lane, let attempt, _, _) = RetryPlan.after(.neverStarted, chain: chain, now: now, sample: 0.5), preparations < 50 {
                chain += links((lane, attempt), (.workspaceBusy, preparations + 1))
                preparations += 1
                t.expectEqual(RetryPlan.Accounting.read(chain, now: now).preparations, preparations)
            }
            t.expectEqual(preparations, 12); t.expectEqual(RetryPlan.Accounting.read(chain, now: now).failures, 1)
        },

        // The live sweep's red (b2 on 2087e03e): a role that cannot start was tried seven times in under four minutes.
        // theirs: server/src/services/recovery/assigned-work-sweep.ts#refusalsInState at dadbc495 (an unchanged state: 2 min × 2ⁿ, 6 h at most)
        TestCase("E-R7: a start refused again in the same words is not tried at a preparation's pace: at once, then 2, 4, 8 minutes… never past six hours; other words begin again") { t in
            let no = "the run could not start: agent.py is not an executable here"
            var chain = [RetryPlan.Link(lane: nil, attempt: 0, at: now)]
            var waits: [TimeInterval] = []
            while case .retry(let lane, let attempt, _, let when) = RetryPlan.after(.neverStarted, chain: chain, now: now, sample: 0.5, refusal: no), waits.count < 50 {
                waits.append(when.timeIntervalSince(now))
                chain[chain.count - 1].refusal = no
                chain.append(.init(lane: lane, attempt: attempt, at: now))
            }
            t.expectEqual(waits.map { Int($0 / 60) }, [0, 2, 4, 8, 16, 32, 64, 128, 256, 360, 360, 360], "\(waits)")
            t.expectEqual(RetryPlan.unchanged([.init(lane: nil, attempt: 0, at: now, refusal: no), .init(lane: .preparation, attempt: 1, at: now)], refusal: "the folder is gone"), 0, "another state")
            t.expectEqual(RetryPlan.after(.neverStarted, chain: [.init(lane: nil, attempt: 0, at: now, refusal: no), .init(lane: .preparation, attempt: 1, at: now)], now: now, sample: 0.5, refusal: "the folder is gone"),
                          .retry(lane: .preparation, attempt: 2, max: RetryPlan.preparationMax, at: at(30)), "a changed state: a preparation's pace")
            t.expectEqual(RecoveryPace.delay(1), 120)
        },

        TestCase("E-T9, E-R6: six in a rolling hour, whatever asks; at the cap, when the oldest leaves; an hour on the dot is out") { t in
            let six = minutes(50, 40, 30, 20, 10, 5)
            t.expectEqual(RetryAllowance.underCap(Array(six.dropFirst()), now: now), .allowed)
            t.expectEqual(RetryAllowance.underCap(six, now: now), .refused(until: at(600), capped: true))
            t.expectEqual(RetryAllowance.underCap(six + minutes(60), now: now), .refused(until: at(600), capped: true), "an hour ago is out")
            t.expectEqual(RetryAllowance.underCap(minutes(60, 50, 40, 30, 20, 10), now: now), .allowed)
            t.expectEqual(RetryAllowance.underCap(minutes(50, 45, 40, 30, 20, 10, 5), now: now), .refused(until: at(900), capped: true), "past it, the sixth newest leaves")
        },

        TestCase("E-R6: below the cap, 2, 4, 8 and then 15 minutes after the last; spaced by others' starts too") { t in
            t.expectEqual(RetryAllowance.continuation([], now: now), .allowed)
            for (n, spacing) in [(1, 2.0), (2, 4), (3, 8), (4, 15), (5, 15)] {
                let recent = (0..<n).map { at(-Double($0) * 60) }
                t.expectEqual(RetryAllowance.continuation(recent, now: now), .refused(until: at(spacing * 60), capped: false), "\(n)")
                let before = recent.map { $0.addingTimeInterval(-spacing * 60) }
                t.expectEqual(RetryAllowance.continuation(before, now: now), .allowed, "\(n), on the dot")
            }
            t.expectEqual(RetryAllowance.continuation([], now: now, spacedBy: [at(-30)]), .refused(until: at(90), capped: false))
            t.expectEqual(RetryAllowance.continuation(minutes(59, 58, 57, 56, 55, 54), now: now), .refused(until: at(60), capped: true), "the cap before the spacing")
        },

        TestCase("E-R8: ten in a rolling minute, the machine's") { t in
            let nine = (0..<9).map { at(-Double($0)) }
            t.expectEqual(RetryAllowance.machine(nine, now: now), .allowed)
            t.expectEqual(RetryAllowance.machine(nine + [at(-30)], now: now), .refused(until: at(30), capped: true))
            t.expectEqual(RetryAllowance.machine(nine + [at(-60)], now: now), .allowed)
        },

        // theirs: server/src/modules/run-dispatch/domain/policy.test.ts › decideScheduledRetryGate › blocks with $errorCode
        TestCase("E-T5: each rule alone stops it, with its code (policy.test.ts:78-222)") { t in
            t.expectEqual(RetryGate.decide(facts()), .allowed)
            t.expectEqual(code { $0.budget = "spent" }, .budgetBlocked); t.expectEqual(code { $0.invokable = false }, .notInvokable)
            t.expectEqual(code { $0.wakesOn = false }, .wakesOff); t.expectEqual(code { $0.itemFound = false }, .itemNotFound)
            t.expectEqual(code { $0.owner = "agent-2" }, .reassigned); t.expectEqual(code { $0.status = "cancelled" }, .cancelled)
            t.expectEqual(code { $0.status = "done" }, .terminal); t.expectEqual(code { $0.kind = .maxTurns; $0.status = "todo" }, .notInProgress)
            t.expectEqual(code { $0.kind = .maxTurns; $0.lockRun = "run-2" }, .lockChanged)
            t.expectEqual(code { $0.inReview = true; $0.participant = "agent-2" }, .participantChanged)
            t.expectEqual(code { $0.paused = "held" }, .paused); t.expectEqual(code { $0.dependencies = ["issue-2"] }, .dependencies)
            t.expectEqual(code { $0.kind = .repair; $0.repair = .init(); $0.repair?.matches = false }, .repairSuperseded)
            t.expectEqual(code { $0.kind = .repair; $0.repair = .init(); $0.repair?.active = true }, .repairSuperseded)
            t.expectEqual(code { $0.pendingResponse = "a question of its own" }, .waitingForResponse)
            t.expectEqual(code { $0.item = nil; $0.status = "done"; $0.owner = nil }, nil, "of nothing in particular")
            t.expectEqual(Set(RetryGate.Code.allCases.filter(\.passes)), [.budgetBlocked, .paused, .dependencies, .wakesOff])
        },
        // theirs: server/src/modules/run-dispatch/domain/policy.test.ts › decideScheduledRetryGate › allows a disposition repair retry when the fingerprint matches and no other path is active
        TestCase(":225 allows a disposition repair retry when the fingerprint matches and no other path is active") { t in
            t.expectNil(code { $0.kind = .repair; $0.repair = .init() })
        },
        // theirs: server/src/modules/run-dispatch/domain/policy.test.ts › decideScheduledRetryGate › allows a reassigned issue when the retry is a non-assignee workspace-busy retry
        // theirs: server/src/modules/run-dispatch/domain/policy.test.ts › decideQueuedRunStaleness › allows a non-assignee workspace-busy retry to bypass the ownership check
        TestCase(":242, :507 allows a reassigned issue when the retry is a non-assignee workspace-busy retry") { t in
            t.expectNil(code { $0.owner = "agent-2"; $0.notOwnersWait = true })
        },
        // theirs: server/src/modules/run-dispatch/domain/policy.test.ts › decideScheduledRetryGate › keeps the legacy missing-issue exception's precondition: issue_not_found is reported the same way for a non-max-turn retry as for a max-turn retry
        TestCase(":251 issue_not_found is reported the same way for a non-max-turn retry as for a max-turn retry") { t in
            t.expectEqual(code { $0.itemFound = false }, code { $0.itemFound = false; $0.kind = .maxTurns }); t.expectEqual(code { $0.itemFound = false }, .itemNotFound)
        },
        // theirs: server/src/modules/run-dispatch/domain/policy.test.ts › native replacement execution authority › rejects a task blocked after safe replacement was scheduled
        // theirs: server/src/modules/run-dispatch/domain/policy.test.ts › native replacement execution authority › rejects another owner's lock at both retry gates: %j
        TestCase(":535, :542 rejects a task blocked, or another owner's lock, after a replacement was scheduled") { t in
            t.expectEqual(code { $0.kind = .replacement; $0.status = "blocked" }, .blocked)
            t.expectEqual(code { $0.kind = .replacement; $0.lockRun = "newer"; $0.checkoutRun = nil }, .lockChanged)
            t.expectEqual(code { $0.kind = .replacement; $0.lockRun = nil; $0.checkoutRun = "newer" }, .lockChanged)
            for owner in [nil, "run-1"] { t.expectNil(code { $0.kind = .replacement; $0.lockRun = owner; $0.checkoutRun = owner }) }
        },

        TestCase("E-R19: twelve in ten minutes with four in five failed before starting open it; eleven do not, nor nine good of twelve; what the person repairs is healthy") { t in
            func state(_ runs: [RetryBrake.Run]) -> RetryBrake.State { RetryBrake.look(.init(), runs, now: now).state }
            t.expectEqual(state((0..<12).map { failed($0, 60) }), .open); t.expectEqual(state((0..<11).map { failed($0, 60) }), .closed)
            t.expectEqual(state((0..<10).map { failed($0, 60) } + [well("a", -5), well("b", -4)]), .open, "10 of 12")
            t.expectEqual(state((0..<9).map { failed($0, 60) } + [well("a", -5), well("b", -4), well("c", -3)]), .closed, "9 of 12")
            t.expectEqual(state((0..<12).map { failed($0, 601) }), .closed, "eleven minutes ago")
            for own in RetryBrake.outcomesOwned { t.expectEqual(RetryBrake.outcome(failed(1, 1, code: own)), .healthy, own.rawValue) }
            t.expectEqual(RetryBrake.outcome(failed(1, 1, never: false)), .healthy, "it worked and then failed")
            t.expectEqual(RetryBrake.outcome(.init(id: "x", state: .failed, endedAt: now, workStarted: false)), .failedBeforeStarting)
            for s in [RunState.cancelled, .interrupted, .queued] { t.expectEqual(RetryBrake.outcome(.init(id: "x", state: s)), .neutral) }
        },
        TestCase("E-R19: five in a row that cannot reach the provider open it; four do not, nor with one between") { t in
            let five = (0..<5).map { failed($0, Double(60 - $0), code: .connection, never: false) }
            t.expectEqual(RetryBrake.look(.init(), five, now: now).state, .open); t.expectEqual(RetryBrake.look(.init(), Array(five.dropFirst()), now: now).state, .closed)
            t.expectEqual(RetryBrake.look(.init(), five + [well("w", -10)], now: now).state, .closed)
            t.expect(RetryBrake.line(RetryBrake.look(.init(), five, now: now))?.contains("could not reach the provider") == true)
        },
        TestCase("E-R19: open, one try a minute and no more; a try lost is given to another; two that start, after two minutes, let it half open") { t in
            let brake = opened()
            t.expectEqual(brake.state, .open); t.expectEqual(brake.openedAt, now)
            let runs = (0..<12).map { failed($0, 60) }
            guard let first = gone(RetryBrake.start("p1", brake, runs, now: now)) else { return t.fail("no try") }
            t.expectEqual(first.probe, "p1")
            t.expectEqual(held(RetryBrake.start("p2", first, runs + [.init(id: "p1", state: .running, startedAt: at(1))], now: at(30))), at(60))
            t.expectEqual(held(RetryBrake.start("p2", first, runs + [.init(id: "p1", state: .running, startedAt: at(1))], now: at(61))), at(62), "still going")
            t.expect(gone(RetryBrake.start("p2", first, runs + [.init(id: "p1", state: .queued)], now: at(11))) != nil, "it never came")
            let ran = runs + [well("p1", 10, start: 1)]
            let after = RetryBrake.look(first, ran, now: at(60))
            t.expectEqual([after.state.rawValue, "\(after.probes)", after.probe ?? "-"], ["open", "2", "-"], "not before two minutes")
            t.expectEqual(RetryBrake.look(after, ran, now: at(120)).state, .halfOpen)
            let failedProbe = RetryBrake.look(first, runs + [.init(id: "p1", state: .failed, startedAt: at(1), endedAt: at(2), neverStarted: true)], now: at(130))
            t.expectEqual([failedProbe.state.rawValue, "\(failedProbe.probes)"], ["open", "0"])
            t.expect(gone(RetryBrake.start("p3", failedProbe, runs, now: at(130))) != nil, "a minute later, another")
        },
        TestCase("E-R19: half open, two in its first minute and twice as many each after; six minutes close it; failing again shuts it since when it first opened") { t in
            var brake = opened()
            brake = RetryBrake.look(brake, [well("a", 30), well("b", 40)], now: at(121))
            t.expectEqual(brake.state, .halfOpen)
            for (minute, rate) in [(0, 2), (1, 4), (2, 8)] {
                for n in 0..<rate {
                    guard let next = gone(RetryBrake.start("r\(n)", brake, [], now: at(121 + Double(minute) * 60 + 1))) else { t.fail("minute \(minute), \(n)"); continue }
                    brake = next
                }
                t.expectEqual(held(RetryBrake.start("x", brake, [], now: at(121 + Double(minute) * 60 + 2))), at(121 + Double(minute + 1) * 60))
            }
            t.expectEqual(RetryBrake.look(brake, [], now: at(121 + 359)).state, .halfOpen); t.expectEqual(RetryBrake.look(brake, [], now: at(121 + 360)).state, .closed)
            let again = RetryBrake.look(brake, (0..<12).map { .init(id: "g\($0)", state: .failed, endedAt: at(200), neverStarted: true) }, now: at(210))
            t.expectEqual(again.state, .open); t.expectEqual(again.openedAt, now, "since the first")
        },
        TestCase("E-R19: nothing at all for a quarter of an hour closes it; a clock that goes back leaves nothing waiting for a moment far off") { t in
            let brake = opened()
            t.expectEqual(RetryBrake.look(brake, [], now: at(899)).state, .open); t.expectEqual(RetryBrake.look(brake, [], now: at(900)).state, .closed)
            guard var probed = gone(RetryBrake.start("p", brake, [], now: now)) else { return t.fail("no try") }
            probed = RetryBrake.look(probed, [], now: at(-7200))
            t.expectEqual(probed.nextProbeAt, at(-7200 + 60)); t.expectEqual(probed.changedAt, at(-7200))
            t.expectNil(RetryBrake.line(.init()))
        },

        // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › normalizes max-turn exhaustion into scheduler stop metadata
        // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › does not normalize unstructured max-turn text into scheduler stop metadata
        // theirs: server/src/__tests__/claude-local-execute.test.ts › claude execute › does not normalize fallback stdout/stderr max-turn text into scheduler stop metadata
        TestCase("E-T6 :715, :756, :795 a turn limit is read from the structure, whose session goes; from no words at all") { t in
            func result(_ subtype: String, _ text: String) -> String {
                #"{"type":"result","subtype":"\#(subtype)","session_id":"s","is_error":true,"result":"\#(text)","usage":{"input_tokens":1,"cache_read_input_tokens":0,"output_tokens":1}}"#
            }
            let hit = RunErrorSuite.run([result("error_max_turns", "Maximum turns reached.")]).failure?.code
            t.expectEqual(hit, .maxTurns); t.expectEqual(hit?.dropsSession, true)
            let said = RunErrorSuite.run([result("error", "Tool output said: Maximum turns reached.")]).failure?.code
            t.expect(said != nil && said != .maxTurns && said?.dropsSession == false, "\(String(describing: said))")
            let printed = RunErrorSuite.run(["attacker-controlled tool output: max turns exhausted"], stderr: "Maximum turns reached.\n").failure?.code
            t.expect(printed != nil && printed != .maxTurns, "\(String(describing: printed))")
        },

        // Verifier six, E-T6 at d7f26012: the default of two and the cap of ten had no case.
        TestCase("E-T6: two continuations of a turn limit unless the role says more, and never more than ten; none when it says none") { t in
            func after(_ done: Int, _ most: Int? = nil) -> RetryPlan.Verdict {
                let chain = [RetryPlan.Link(lane: nil, attempt: 0, at: now)] + (0..<done).map { RetryPlan.Link(lane: .maxTurns, attempt: $0 + 1, at: now) }
                return most.map { RetryPlan.after(.maxTurns, chain: chain, now: now, sample: 0.5, maxTurns: $0) } ?? RetryPlan.after(.maxTurns, chain: chain, now: now, sample: 0.5)
            }
            let soon = at(RetryPlan.maxTurnsDelay)
            t.expectEqual(after(0), .retry(lane: .maxTurns, attempt: 1, max: 2, at: soon), "the first, of two")
            t.expectEqual(after(1), .retry(lane: .maxTurns, attempt: 2, max: 2, at: soon))
            t.expectEqual(after(2), .exhausted(lane: .maxTurns, attempts: 2, max: 2), "a third is the person's")
            t.expectEqual(after(9, 50), .retry(lane: .maxTurns, attempt: 10, max: 10, at: soon), "fifty asked is ten")
            t.expectEqual(after(10, 50), .exhausted(lane: .maxTurns, attempts: 10, max: 10))
            t.expectEqual(after(0, 0), .exhausted(lane: .maxTurns, attempts: 0, max: 0), "none said is none")
            t.expectEqual(after(0, -3), .exhausted(lane: .maxTurns, attempts: 0, max: 0))
        },

        // theirs: server/src/modules/execution-admission/domain/policy.test.ts › task execution policy › keeps never-configured distinct from explicit unlimited
        TestCase(":13 keeps never-configured distinct from explicit unlimited") { t in
            t.expectEqual(set(.absent, .null), .configured(nil)); t.expectEqual(set(.absent, json(#"{"maxConcurrentTasks":null}"#)), .configured(nil))
            t.expectEqual(set(.absent, json(#"{"maxConcurrentTasks":3}"#)), .configured(3)); t.expect(Concurrency.Policy.absent != .configured(nil))
        },
        // theirs: server/src/modules/execution-admission/domain/policy.test.ts › task execution policy › preserves the current value for omitted policies and fields
        TestCase(":19 preserves the current value for omitted policies and fields") { t in
            for current in [Concurrency.Policy.absent, .configured(nil), .configured(2)] { t.expectEqual(set(current, nil), current); t.expectEqual(set(current, json("{}")), current) }
            t.expectEqual(set(.configured(2), json(#"{"maxConcurrentTasks":2}"#)), .configured(2)); t.expectEqual(set(.configured(nil), .null), .configured(nil))
        },
        // theirs: server/src/modules/execution-admission/domain/policy.test.ts › task execution policy › clears or replaces a configured maximum
        TestCase(":31 clears or replaces a configured maximum") { t in
            t.expectEqual(set(.configured(2), .null), .configured(nil)); t.expectEqual(set(.configured(2), json(#"{"maxConcurrentTasks":null}"#)), .configured(nil))
            t.expectEqual(set(.configured(nil), json(#"{"maxConcurrentTasks":1}"#)), .configured(1))
        },
        // theirs: server/src/modules/execution-admission/domain/policy.test.ts › task execution policy › rejects maximum %s
        TestCase(":37 rejects maximum %s") { t in
            for bad in ["0", "-1", "1.5", "2147483648", "\"2\"", "true", "{}"] { t.expectNil(set(.absent, json("{\"maxConcurrentTasks\":\(bad)}")), bad) }
            for bad in [Double.nan, .infinity] { t.expectNil(set(.absent, .object(["maxConcurrentTasks": .number(bad)]))) }
        },
        // theirs: server/src/modules/execution-admission/domain/policy.test.ts › task execution policy › rejects malformed policies and unknown fields
        TestCase(":43 rejects malformed policies and unknown fields") { t in
            for bad in ["1", "\"unlimited\"", "[]", #"{"maxConcurrentTasks":1,"perTaskOverride":3}"#] { t.expectNil(set(.absent, json(bad)), bad) }
            t.expectEqual(set(.absent, json(#"{"maxConcurrentTasks":2147483647}"#)), .configured(2_147_483_647))
        },
        TestCase("E-Q3: the first scope that is full says so; one with no limit, said or not, never is") { t in
            t.expectNil(Concurrency.full([.init(scope: "this machine", going: 99, maximum: nil)]))
            t.expectNil(Concurrency.full([.init(scope: "shop", going: 1, maximum: 2)]))
            t.expectEqual(Concurrency.full([.init(scope: "this machine", going: 2, maximum: 20), .init(scope: "shop", going: 2, maximum: 2)]), "2 of 2 runs of shop are going")
        },
    ])
}
