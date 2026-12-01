import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#elseif canImport(Darwin)
import Darwin
#endif

/// What a run's end asks for, and the question about one nobody can prove.
extension RecoverySuite {

    static let odd = #"{"category":"other","detail":"exit 1","resetsAt":null}"#
    static func cards(_ m: Machine) -> [RegistroState.Entry] { m.registro().all.filter { $0.isOpen && $0.item.identityKey?.hasPrefix("executor:failed:") == true } }
    static func actions(_ m: Machine) -> [RecoveryAction] { (try? Store.open(m.p).read { try RecoveryDesk.actions($0, "1") }) ?? [] }
    /// A director woken by the person's word, at work at `t0 + 5`.
    static func woken(_ m: Machine, _ text: String = "Look.", _ at: Double = 0) {
        _ = TeamCommand.queueWake(paths: m.p, project: "shop", role: nil, text: text, now: t0 + at)
        m.look(t0 + at + 1)
    }

    /// Two runs of one item, by the wakes that carried it, or of one role, whose times meet.
    static func overlaps(_ tx: StoreTransaction, items: Set<String>) throws -> [String] {
        func meet(_ runs: [Engine.Run]) -> [(Engine.Run, Engine.Run)] {
            let sorted = runs.filter { $0.startedAt != nil }.sorted { ($0.startedAt!, $0.id) < ($1.startedAt!, $1.id) }
            return zip(sorted, sorted.dropFirst()).filter { $1.startedAt! <= ($0.endedAt ?? .distantFuture) }
        }
        var out: [String] = []
        for item in items.sorted() {
            let ids = Set(try tx.query("SELECT run FROM wakes WHERE item = ? AND run IS NOT NULL", [.text(item)]).compactMap { $0["run"]?.text })
            out += meet(try ids.compactMap { try tx.get(Engine.Run.self, $0) }).map { "\(item): \($0.0.id) and \($0.1.id)" }
        }
        let byRole = Dictionary(grouping: try tx.all(Engine.Run.self).filter { $0.role != nil }, by: { "\($0.project ?? "")/\($0.role!)" })
        for (role, runs) in byRole.sorted(by: { $0.key < $1.key }) { out += meet(runs).map { "\(role): \($0.0.id) and \($0.1.id)" } }
        return out
    }

    static let endings = TestSuite("lampd: what a run's end asks for", [

        TestCase("retries off: a run that failed, that left no word, that only promised, asks for nothing, and what it would have asked is written") { t in
            WorkF.with(t) { p in
                let m = off(p)
                woken(m)
                _ = m.run(t0 + 5, failure: odd)
                for s in [100.0, 400, 4000] { m.look(t0 + s) }
                t.expectEqual(mine(m), [])
                t.expectEqual(ends(m), ["off: continued: issue_continuation_needed"])
                t.expectEqual(m.launcher.units.count, 1)
                t.expectEqual(actions(m), [])
            }
            WorkF.with(t) { p in
                let m = off(p)
                woken(m)
                _ = m.run(t0 + 5, text: "")
                sql(p, "UPDATE runs SET liveness = 'plan_only'")
                for s in [100.0, 400] { m.look(t0 + s) }
                t.expectEqual(mine(m), [])
                t.expectEqual(m.launcher.units.count, 1)
            }
        },

        // theirs: server/src/modules/wake-queue/application/use-cases.test.ts › carries the chain's retry accounting into an immediate continuation
        // theirs: server/src/modules/wake-queue/application/use-cases.test.ts › escalates through the recovery port for a blocked outcome, after the transaction resolves
        // theirs: server/src/__tests__/issue-recovery-actions.test.ts › escalates stranded assigned work into a source action instead of a recovery issue
        // theirs: server/src/services/fresh-continuation-fallback.test.ts › continues a task whose run ended with $errorCode in exactly one fresh run from saved work
        // theirs: server/src/services/fresh-continuation-fallback.test.ts › falls back for a failure code nobody has classified yet
        TestCase("E-W12: a run that fails for its own fault: one continuation, told what was cut; that one fails too: one card with the cause and the next step, and nothing more") { t in
            WorkF.with(t) { p in
                let m = on(p)
                woken(m)
                _ = m.run(t0 + 5, failure: odd)
                m.look(t0 + 10)
                t.expectEqual(mine(m), ["issue_continuation_needed held(gathering)"])
                m.look(t0 + 130)
                t.expectEqual(m.launcher.units.count, 2, "\(m.said())")
                let read = m.run(t0 + 135, failure: odd) ?? ""
                t.expect(read.contains("was cut off before it finished") && read.contains("Look."), read)
                for s in [140.0, 300, 900, 9000] { m.look(t0 + s) }
                t.expectEqual(m.launcher.units.count, 2, "no third: \(mine(m))")
                t.expectEqual(cards(m).count, 1, "one card")
                let said = cards(m).first?.item
                t.expect(said?.title == "ceo's work could not continue" && said?.detail?.contains("after 2 tries") == true && said?.detail?.contains("Press Retry") == true, "\(said?.title ?? "-") \(said?.detail ?? "-")")
                t.expectEqual(actions(m).map { "\($0.cause.rawValue) \($0.owner.word) \($0.attempts)" }, ["continuation_failed person 2"])
                t.expectEqual(ends(m), ["continued: issue_continuation_needed", "blocked: immediate_execution_path"])
                // The person's word ends it, and the record with it.
                woken(m, "Again.", 9100)
                _ = m.run(t0 + 9105, text: "Done.")
                m.look(t0 + 9110)
                t.expect(m.said().contains("person_message delivered"), "\(m.said())")
            }
        },

        // theirs: server/src/modules/wake-queue/application/use-cases.test.ts › does not re-queue or escalate a run a person stopped (%s)
        // theirs: server/src/__tests__/issue-recovery-actions.test.ts › stands down while the latest run was cancelled by a board operator
        // theirs: server/src/__tests__/issue-recovery-actions.test.ts › stands down after an operator interrupt cancellation
        // theirs: server/src/__tests__/issue-recovery-actions.test.ts › classifies model lookup failures as configuration incomplete without waking a recovery owner
        // Verifier six (real systemd): retries off, a director's 529, started again at 19, 34 and 38 minutes by «Nobody will pick this up».
        TestCase("D329: retries off, a director's run fails: the cards lampd writes of it (an absence, a failure) wake nobody for two hours; the person's word does") { t in
            WorkF.with(t) { p in
                let m = off(p)
                // qa's card for its director (a role's own card is no wake of its own, D329).
                problem(p, "b1", role: "ceo", kind: .blocked, author: "qa", at: t0 - 10)
                m.look(t0 + 1); m.look(t0 + 61)
                t.expectEqual(m.launcher.units.count, 1)
                _ = m.run(t0 + 70, failure: WorkF.busy)
                for s in stride(from: 120.0, through: 7200, by: 120) { round(m, t0 + s); m.look(t0 + s + 30) }
                t.expectEqual(m.launcher.units.count, 1, "started again by itself: \(m.said())")
                let cards = m.wakes().filter { $0.actor == WakeDesk.cardActor }
                t.expect(!cards.isEmpty, "the cards were there to wake it: \(m.said()) \(m.registro().all.filter(\.isOpen).map(\.item.id))")
                t.expect(cards.allSatisfy { $0.state == .held && $0.holdReason == WakeAdmission.Hold.automaticOff.rawValue || $0.state == .cancelled }, "\(cards.map { "\($0.reason) \($0.state) \($0.holdReason ?? "-")" })")
                _ = TeamCommand.queueWake(paths: p, project: "shop", role: nil, text: "Look.", now: t0 + 7300)
                m.look(t0 + 7301)
                t.expectEqual(m.launcher.units.count, 2, "the person's word starts it")
            }
        },

        // Verifier seven at a5df85ba: a captured «PROBLEM:» (author agent) and a cap's card under the worker's name woke the director.
        TestCase("D329: a card lampd writes wakes nobody while nothing starts by itself, whatever author it names: what its capture took, a cap's, a park's; a role's own card does") { t in
            WorkF.with(t) { p in
                let m = off(p)
                func card(_ id: String, author: String, via: String, waiting: WaitingReason? = nil) {
                    let item = RegistroItem(id: id, kind: .blocked, title: id, owner: ItemOwner(project: "shop", role: "qa"), account: "default", author: author,
                                            source: ItemSource(text: id, via: via), createdAt: t0, waiting: waiting)
                    try? RegistroStore(paths: p).append([RegistroEvent(at: t0, .created(item))])
                }
                card("captured", author: "agent", via: "block")
                card("capped", author: "qa", via: ItemSource.executor, waiting: .budget)
                card("netted", author: "agent", via: "net")
                for s in stride(from: 1.0, through: 7200, by: 300) { round(m, t0 + s); m.look(t0 + s + 30) }
                t.expectEqual(m.launcher.units.count, 0, "started by itself: \(m.said())")
                let held = m.wakes().filter { $0.item != nil }
                t.expect(!held.isEmpty && held.allSatisfy { $0.state == .held && $0.holdReason == WakeAdmission.Hold.automaticOff.rawValue && $0.actor == WakeDesk.cardActor },
                         "\(held.map { "\($0.item ?? "-") \($0.state) \($0.holdReason ?? "-") \($0.actor)" })")
                // The team's own conversation goes on: a role's card wakes its director.
                problem(p, "asked", kind: .blocked, waiting: .question, at: t0 + 7300)
                m.look(t0 + 7301); m.look(t0 + 7400)
                t.expectEqual(m.launcher.units.count, 1, "a role's own card: \(m.said())")
            }
        },

        TestCase("D329: a role's own card never wakes that role; nor one about an item whose newest run of that role failed, while nothing starts by itself") { t in
            WorkF.with(t) { p in
                let m = off(p)
                problem(p, "mine", role: "qa", kind: .blocked, waiting: .question, author: "ceo", at: t0)
                m.look(t0 + 1); m.look(t0 + 100)
                t.expectEqual(m.said().filter { $0.contains("mine") }, [], "the director's own card is no wake of its own")
                t.expectEqual(m.launcher.units.count, 0)
                // The director's newest run about i1 failed: qa's card about i1 waits.
                try Store.open(p).write { tx in
                    var x = Engine.Execution(id: "d", origin: "auto", status: "failed", spec: StoreChild.spec("d"), createdAt: t0, updatedAt: t0)
                    x.project = "shop"; x.item = "i1"
                    try tx.insert(x)
                    try tx.insert(Engine.Run(execution: "d", n: 1, project: "shop", role: "ceo", state: .failed, unit: "u", account: "a", at: t0 + 101))
                }
                problem(p, "i1", role: "qa", kind: .blocked, waiting: .question, at: t0 + 200)
                m.look(t0 + 201); m.look(t0 + 300)
                t.expectEqual(m.said().filter { $0.contains(":i1") }, ["item_blocked:i1 held(automatic_off)"])
                t.expectEqual(m.launcher.units.count, 0, "no restart by the back door")
            }
        },

        TestCase("D329: the director's starts for its roles' cards count under the hour's cap: the seventh in an hour waits, and its launch says it was a card's") { t in
            WorkF.with(t) { p in
                let m = off(p)
                for n in 1...7 {
                    problem(p, "c\(n)", kind: .blocked, waiting: .question, at: t0 + Double(n) * 400)
                    m.look(t0 + Double(n) * 400 + 1); m.look(t0 + Double(n) * 400 + 100)
                    _ = m.run(t0 + Double(n) * 400 + 110)
                }
                let ceo = m.runs().filter { $0.role == "ceo" }
                t.expectEqual(ceo.filter { $0.startedAt != nil || $0.state == .succeeded }.count, 6, "\(ceo.map { "\($0.id) \($0.state)" })")
                t.expectEqual(ceo.last?.state, .queued, "the seventh waits")
                let marked = try Store.open(p).read { try $0.query("SELECT count(DISTINCT run) AS n FROM runEvents WHERE kind = ?", [.text(RetryDesk.cardKind)]) }.first?["n"]?.int
                t.expectEqual(marked, 6, "each launch says it was a card's")
                // The person's word is not a card's: the role goes now, and the word after it.
                _ = TeamCommand.queueWake(paths: p, project: "shop", role: nil, text: "Now.", now: t0 + 3200)
                m.look(t0 + 3201); m.look(t0 + 3260)
                t.expect(m.runs().filter { $0.role == "ceo" }.last?.state != .queued, "the person's word: \(m.runs().suffix(2).map { "\($0.id) \($0.state) \($0.notBefore.map { "\($0.timeIntervalSince(t0))" } ?? "-") \($0.detail ?? "-")" }) \(m.said().suffix(3))")
            }
        },

        TestCase("E-W12: not after the person's Stop, nor a cap's, nor for what wants a hand; after a control-plane end, yes") { t in
            for (code, asked) in [(#"{"category":"loginRequired","detail":"sign in","resetsAt":null}"#, false), (#"{"category":"modelNotFound","detail":"no model","resetsAt":null}"#, false)] {
                WorkF.with(t) { p in
                    let m = on(p)
                    woken(m)
                    _ = m.run(t0 + 5, failure: code)
                    for s in [10.0, 200, 4000] { m.look(t0 + s) }
                    t.expectEqual(mine(m).isEmpty, !asked, code)
                    t.expectEqual(m.launcher.units.count, 1)
                }
            }
            WorkF.with(t) { p in
                let m = on(p)
                woken(m)
                _ = m.run(t0 + 5, text: "Done.") { _ = m.executor.stop(id: m.runs()[0].execution, .requested(by: .user, id: "person", reason: "Stop", at: t0 + 6), now: { t0 + 6 }, patience: 0, nap: {}) }
                for s in [10.0, 200, 4000] { m.look(t0 + s) }
                t.expectEqual(m.runs().map { "\($0.state) \($0.stopSource ?? "-")" }, ["cancelled operator"])
                t.expectEqual(mine(m), [], "a person stopped it")
                // However its task stands: the Stop is on the run.
                sql(p, "UPDATE executions SET status = 'failed'")
                sql(p, "DELETE FROM recoveryRuns")
                m.look(t0 + 5000)
                t.expectEqual(mine(m), [], "nor then")
                t.expectEqual(m.launcher.units.count, 1)
            }
            // theirs: server/src/__tests__/issue-recovery-actions.test.ts › still recovers system-cancelled runs with no operator attribution
            // theirs: server/src/modules/wake-queue/application/use-cases.test.ts › still recovers a control-plane cancelled run that no person stopped
            WorkF.with(t) { p in
                let m = on(p)
                woken(m)
                _ = m.run(t0 + 5, failure: odd)
                sql(p, "UPDATE runs SET state = 'failed', errorCode = 'unclassified', stopRequestedAt = NULL")
                m.look(t0 + 10)
                t.expectEqual(mine(m).count, 1)
            }
        },

        TestCase("E-W12: a task of no team too: one continuation on its own conversation, then its card") { t in
            WorkF.with(t) { p in
                let m = on(p)
                _ = m.executor.start(ExecutorSuite.spec(p, id: "t1"), origin: .person, now: t0)
                _ = m.run(t0 + 5, failure: odd)
                m.look(t0 + 10)
                t.expectEqual(m.runs().map { "\($0.id) \($0.state.rawValue)" }, ["t1#1 failed", "t1#2 launched"])
                _ = m.run(t0 + 15, failure: odd)
                for s in [20.0, 300, 9000] { m.look(t0 + s) }
                t.expectEqual(m.runs().count, 2)
                t.expectEqual(cards(m).map(\.item.title), ["Task t1 could not continue"])
            }
        },

        // theirs: server/src/__tests__/heartbeat-comment-wake-batching.test.ts › queues exactly one follow-up run when an issue-bound run exits without a comment
        TestCase("E-R17: a run the person spoke to that left no word is asked once; then it is said, and not asked again") { t in
            WorkF.with(t) { p in
                let m = on(p)
                woken(m)
                _ = m.run(t0 + 5, text: "Done.")
                m.look(t0 + 10)
                t.expectEqual(mine(m), ["missing_issue_comment held(gathering)"])
                m.look(t0 + 130)
                t.expect(m.run(t0 + 135, text: "Done.")?.contains("left no word") == true, "told why")
                for s in [140.0, 400, 9000] { m.look(t0 + s) }
                t.expectEqual(m.launcher.units.count, 2, "once")
                t.expectEqual(ends(m).last, "word exhausted")
                t.expectEqual(cards(m).map(\.item.title), ["ceo's work: no word of what was done"])
            }
            // theirs: server/src/__tests__/heartbeat-comment-wake-batching.test.ts › treats the automatic run summary as fallback-only when the run already posted a comment
            WorkF.with(t) { p in
                let m = on(p)
                WorkF.item(p, "b1", at: t0 - 10)
                woken(m)
                _ = m.run(t0 + 5, text: "NOTE b1: do it.")
                for s in [10.0, 400] { m.look(t0 + s) }
                t.expectEqual(mine(m).filter { $0.hasPrefix("missing") }, [], "it left one")
            }
        },

        TestCase("E-R15: a run that only promised is continued twice, with its own next step; then one card, and no third") { t in
            WorkF.with(t) { p in
                let m = on(p)
                WorkF.item(p, "b1", at: t0 - 100)
                m.look(t0); m.look(t0 + 61)
                var at = 70.0
                for n in 1...2 {
                    _ = m.run(t0 + at, text: "I will look at it.")
                    sql(p, "UPDATE runs SET liveness = 'plan_only'")
                    m.look(t0 + at + 5)
                    t.expect(ends(m).last == "liveness \(n)", "\(ends(m))")
                    at += 400
                    m.look(t0 + at - 200); m.look(t0 + at - 10)
                    t.expectEqual(m.launcher.units.count, n + 1, "\(m.said())")
                }
                let read = m.run(t0 + at, text: "I will look at it.") ?? ""
                t.expect(read.contains("ended without concrete progress"), read)
                sql(p, "UPDATE runs SET liveness = 'plan_only'")
                for s in [10.0, 400, 2000] { m.look(t0 + at + s) }
                t.expectEqual(ends(m).filter { $0.hasPrefix("liveness") }, ["liveness 1", "liveness 2", "liveness exhausted"])
                t.expectEqual(cards(m).map(\.item.title), ["ceo's work: no progress"])
            }
        },

        // theirs: server/src/__tests__/assigned-work-invariant.test.ts › assigned-work invariant sweep › a running run whose owner is proven gone is settled first, then the task gets its continuation within the bound
        TestCase("E-R12, E-R10: the machine starts again in the middle of a run: proven dead at the first look, with what is known of it, and gone on with once") { t in
            WorkF.with(t) { p in
                let m = on(p)
                woken(m)
                // Nobody to ask of the unit: the boot alone is the proof.
                m.control.states[m.launcher.units[0].name] = .unknown
                let run = m.runs()[0].id
                sql(p, "UPDATE runs SET state = 'running', startedAt = ?, bootId = 'boot-0', pid = 7, pgid = 7, workStarted = 1, lastOutputAt = ? WHERE id = ?", [.text(EngineRowCodec.stamp(t0 + 5)), .text(EngineRowCodec.stamp(t0 + 8)), .text(run)])
                sql(p, "UPDATE wakes SET state = 'claimed'")
                m.look(t0 + 20)
                t.expectEqual(m.runs()[0].state, .failed)
                t.expectEqual(m.runs()[0].errorCode, "process_lost")
                t.expectEqual(m.runs().dropFirst().map { "\($0.lane?.rawValue ?? "-")" }, ["restart"])
                let note = try Store.open(p).read { try $0.query("SELECT payload FROM runEvents WHERE kind = 'recovery.process_lost'") }
                t.expect(note.count == 1 && note[0]["payload"]?.text?.contains(#""controllerReplaced":true"#) == true, "\(note)")
                for s in [25.0, 60, 400] { m.look(t0 + s) }
                t.expectEqual(m.runs().count, 2, "once")
                t.expectEqual(mine(m), [], "its lane has it: nothing of recovery's beside")
            }
        },

        // theirs: server/src/services/fresh-continuation-fallback.test.ts › starts no run for a task that finished while its continuation was pending
        // theirs: server/src/services/fresh-continuation-fallback.test.ts › relies on saved input only while it still holds an undelivered message (already taken by the cut-off run: %s)
        TestCase("E-W24: a retry that waits, and its item closed meanwhile: cancelled, «item closed»; with the person's answer on it, the answer is read all the same") { t in
            for answered in [false, true] {
                WorkF.with(t) { p in
                    let m = on(p)
                    WorkF.item(p, "b1", at: t0)
                    if answered {
                        TeamSuite.write(p, ["new", "--kind", "only_you", "--project", "shop", "--role", "ceo", "--title", "Pick one?", "--id", "q1", "--if-nothing", "waits"], at: t0 - 100)
                        WorkF.answer(p, "q1", "blue", at: t0)
                    }
                    m.look(t0 + 1); m.look(t0 + 61)
                    _ = m.run(t0 + 70, failure: WorkF.busy)
                    t.expectEqual(m.states(), ["failed", "scheduled"])
                    close(p, "b1", at: t0 + 80)
                    m.look(t0 + 85)
                    if answered {
                        for s in [130.0, 200] { m.look(t0 + s) }
                        t.expect(m.run(t0 + 210)?.contains("→ blue") == true, "\(m.said()) \(m.states())")
                        t.expect(m.registro()["q1"]?.delivery.delivered == true, "kept")
                        t.expectEqual(m.states(), ["failed", "succeeded"], "by the retry itself")
                    } else {
                        t.expectEqual(m.runs().last.map { "\($0.state) \($0.errorCode ?? "-") \($0.detail ?? "-")" }, "cancelled item_closed item closed")
                        for s in [130.0, 400] { m.look(t0 + s) }
                        t.expectEqual(m.launcher.units.count, 1, "\(m.said())")
                    }
                }
            }
        },

        // theirs: server/src/__tests__/issue-confirm-run-stopped-routes.test.ts › shows a board action instead of an endless wait, then records the confirmed stop (storage chaos ST1)
        TestCase("E-R25: a run nobody can prove is asked of the person once; «it has stopped» goes on with it; seen alive, it is left; another's card, or its words changed, decides nothing") { t in
            func given(_ p: LampDPaths, _ m: Machine) -> String? {
                woken(m)
                let run = m.runs()[0].id
                sql(p, "UPDATE runs SET state = 'running', startedAt = ?, bootId = 'boot-1' WHERE id = ?", [.text(EngineRowCodec.stamp(t0 + 5)), .text(run)])
                sql(p, "UPDATE wakes SET state = 'claimed'")
                m.control.other = .unknown
                m.look(t0 + 8 * 86_400)
                return m.registro().all.first { $0.isOpen && $0.item.id.hasPrefix("recovery-") }?.item.id
            }
            WorkF.with(t) { p in
                let m = off(p)
                guard let card = given(p, m) else { return t.fail("not asked: \(m.states())") }
                t.expectEqual(m.states(), ["unknown"])
                t.expectEqual(cards(m).count, 0, "one card, not two")
                for s in [10.0, 20, 4000] { m.look(t0 + 8 * 86_400 + s) }
                t.expectEqual(m.registro().all.filter { $0.item.id.hasPrefix("recovery-") }.count, 1, "once")
                t.expect(ItemReserved.isCard(card), "an agent may not answer it")
                try RegistroStore(paths: p).append([RegistroEvent(at: t0 + 9 * 86_400, .answered(item: card, option: OwnerQuestion.stopped, text: nil, seq: nil, device: "phone"))])
                m.look(t0 + 9 * 86_400 + 5)
                t.expectEqual(m.states(), ["cancelled", "launched"], "\(actions(m).map(\.nextAction))")
                m.look(t0 + 9 * 86_400 + 60)
                t.expectEqual(m.runs().count, 2, "once")
            }
            // theirs: server/src/__tests__/issue-confirm-run-stopped-routes.test.ts › refuses to confirm while a runner for the run is still running on this host
            WorkF.with(t) { p in
                let m = off(p)
                guard let card = given(p, m) else { return t.fail("not asked") }
                m.control.other = .active(invocation: nil)
                try RegistroStore(paths: p).append([RegistroEvent(at: t0 + 9 * 86_400, .answered(item: card, option: OwnerQuestion.stopped, text: nil, seq: nil, device: "phone"))])
                m.look(t0 + 9 * 86_400 + 5)
                t.expectEqual(m.states(), ["unknown"])
                t.expectEqual(actions(m).first?.nextAction, "its process is seen on this machine")
            }
            WorkF.with(t) { p in
                let m = off(p)
                guard let card = given(p, m) else { return t.fail("not asked") }
                // The card that was answered is not the one lampd wrote.
                sql(p, "UPDATE recoveryActions SET note = 'another'")
                try RegistroStore(paths: p).append([RegistroEvent(at: t0 + 9 * 86_400, .answered(item: card, option: OwnerQuestion.stopped, text: nil, seq: nil, device: "phone"))])
                m.look(t0 + 9 * 86_400 + 5)
                t.expectEqual(m.states(), ["unknown"])
            }
            // theirs: server/src/__tests__/issue-confirm-run-stopped-routes.test.ts › reports a stop that was already recorded without recording another
            WorkF.with(t) { p in
                let m = off(p)
                guard let card = given(p, m) else { return t.fail("not asked") }
                m.control.other = .active(invocation: nil)
                try RegistroStore(paths: p).append([RegistroEvent(at: t0 + 9 * 86_400, .answered(item: card, option: OwnerQuestion.working, text: nil, seq: nil, device: "phone"))])
                for s in [5.0, 60, 4000] { m.look(t0 + 9 * 86_400 + s) }
                t.expectEqual(m.states(), ["unknown"], "left, and not asked again")
                t.expectEqual(m.registro().all.filter { $0.item.id.hasPrefix("recovery-") }.count, 1)
                sql(p, "UPDATE runs SET state = 'cancelled', endedAt = ? ", [.text(EngineRowCodec.stamp(t0 + 9 * 86_400))])
            }
        },

        // theirs: server/src/services/fresh-continuation-fallback.test.ts › never starts a second run when a person's Retry already continued the task
        // theirs: server/src/services/fresh-continuation-fallback.test.ts › records a pending continuation for an ordinary continuation wake and delivers it once
        // theirs: server/src/services/fresh-continuation-fallback.test.ts › leaves a paused agent's task waiting with that reason, not idle and not consumed
        // theirs: server/src/services/fresh-continuation-fallback.test.ts › keeps the continuation pending while the agent's daily run limit declines it, then delivers it
        TestCase("E-R22: a continuation that waits: the person's «Run now» takes it in its own run, and there is no second; a paused role keeps it, said, and goes on once when it stands") { t in
            WorkF.with(t) { p in
                let m = on(p)
                woken(m)
                _ = m.run(t0 + 5, failure: odd)
                m.look(t0 + 10)
                _ = TeamCommand.queueWake(paths: p, project: "shop", role: nil, now: t0 + 20)
                m.look(t0 + 21)
                t.expectEqual(m.launcher.units.count, 2, "\(m.said())")
                _ = m.run(t0 + 25, text: "Done.") { problem(p, "said", role: "ceo", kind: .decided, at: t0 + 26) }
                for s in [30.0, 200, 4000] { m.look(t0 + s) }
                t.expectEqual(mine(m), ["issue_continuation_needed delivered"])
                t.expectEqual(m.launcher.units.count, 2, "\(m.said())")
            }
            WorkF.with(t) { p in
                let m = on(p)
                woken(m)
                _ = m.run(t0 + 5, failure: odd)
                // The run's end has settled the role already (T-L20): it is paused over that.
                try Store.open(p).write { tx in
                    var role = try tx.get(Engine.Role.self, "shop/ceo") ?? Engine.Role(project: "shop", role: "ceo", state: .paused, at: t0)
                    role.state = .paused
                    role.holds = [.manual]
                    try tx.save(role)
                }
                for s in [10.0, 200, 4000] { m.look(t0 + s) }
                t.expectEqual(m.launcher.units.count, 1)
                t.expectEqual([ends(m), mine(m)], [[], []], "kept still: nothing is asked of it, and nothing is forgotten")
                sql(p, "UPDATE roles SET state = 'ready', holds = '[]'")
                for s in [4100.0, 4300] { m.look(t0 + s) }
                t.expectEqual(m.launcher.units.count, 2, "once it stands: \(m.said())")
                _ = m.run(t0 + 4310, text: "Done.") { problem(p, "said", role: "ceo", kind: .decided, at: t0 + 4311) }
                m.look(t0 + 4320); m.look(t0 + 9000)
                t.expectEqual(m.launcher.units.count, 2)
            }
        },

        // theirs: server/src/services/fresh-continuation-fallback.test.ts › delivers a committed continuation after a crash before its run was created
        TestCase("what the hundred kills call two at once is seen: two runs of one item, or of one role, whose times meet; one after the other is none") { t in
            WorkF.with(t) { p in
                _ = off(p)
                try Store.open(p).write { tx in
                    for (n, start, end) in [(1, 0.0, 10.0), (2, 5.0, 20.0), (3, 30.0, 40.0)] {
                        var run = Engine.Run(execution: "x\(n)", n: 1, project: "shop", role: "qa", state: .succeeded, unit: "u\(n)", account: "a", at: t0)
                        run.startedAt = t0 + start; run.endedAt = t0 + end
                        var x = Engine.Execution(id: "x\(n)", origin: "auto", status: "done", spec: StoreChild.spec("x\(n)"), createdAt: t0, updatedAt: t0)
                        x.project = "shop"
                        try tx.insert(x); try tx.insert(run)
                        var wake = WakeDesk.make(.init(project: "shop", role: "qa"), .assigned, source: .assignment, item: n == 3 ? "j" : "i", by: .lampd, "check", at: t0)
                        wake.run = run.id
                        try tx.insert(wake)
                    }
                }
                t.expectEqual(try Store.open(p).read { try overlaps($0, items: ["i", "j"]) }, ["i: x1#1 and x2#1", "shop/qa: x1#1 and x2#1"])
            }
        },

        TestCase("E-R5, E-W12: killed -9 at each point of the claim and of a run's end, a hundred times: no item without its run, none with two at once, no claim left open") { t in
            WorkF.with(t) { p in
                _ = on(p)
                _ = FileManager.default.createFile(atPath: p.home + "/brakes", contents: nil)
                try LampDPaths.makeDirectory(WorkChild.units(p.home))
                let points = ["recoveryRead", "recoveryClaimed", "recoveryAdmitted", "recoveryJudged", "receipt", "admitted", "launching", "launched", "begun", "firstStatement", "beforeCommit", "committed"]
                var now = t0, killed = 0, i = 0, reached = Set<String>()
                while killed < 100, i < 400 {
                    defer { i += 1 }
                    let point = points[i % points.count], nth = i / points.count % 5 + 1
                    problem(p, "k\(i)", at: now - 200)
                    for look in 0..<3 {
                        let child = WorkCrashSuite.look(p, now + Double(look) * 65, fault: point, nth: nth)
                        if child.terminationReason == .uncaughtSignal { killed += 1; reached.insert(point) }
                    }
                    WorkCrashSuite.settle(p.home)
                    // What is left of it is finished with nobody killed: each look at the pace of a refusal.
                    func ran() -> Bool {
                        ((try? Store.open(p).read { try $0.query("SELECT 1 FROM wakes WHERE item = ? AND actor = ? AND state = 'delivered'", [.text("k\(i)"), .text(RecoveryDesk.actor)]) }) ?? []).isEmpty == false
                    }
                    var at = now + 300
                    for _ in 0..<20 where !ran() { _ = WorkCrashSuite.look(p, at); WorkCrashSuite.settle(p.home); at += 300 }
                    if !ran() {
                        func rows(_ sql: String, _ names: [String]) -> [String] {
                            let found = (try? Store.open(p).read { try $0.query(sql, [.text("k\(i)")]) }) ?? []
                            return found.map { row in names.map { row[$0]?.text ?? "-" }.joined(separator: " ") }
                        }
                        let said = rows("SELECT reason, state, holdReason, run FROM wakes WHERE item = ?", ["reason", "state", "holdReason", "run"])
                            + rows("SELECT id, state, errorCode FROM runs WHERE role = 'qa' AND ? IS NOT NULL ORDER BY createdAt DESC LIMIT 3", ["id", "state", "errorCode"])
                            + rows("SELECT outcome, message FROM recoveryClaims WHERE item = ?", ["outcome", "message"])
                        t.fail("k\(i), killed at \(point) (\(nth)): nobody ran it: \(said)")
                    }
                    close(p, "k\(i)", at: at)
                    now = at + 4000
                }
                _ = WorkCrashSuite.look(p, now); WorkCrashSuite.settle(p.home); _ = WorkCrashSuite.look(p, now + 100); WorkCrashSuite.settle(p.home)
                for _ in 0..<3 { now += 4000; _ = WorkCrashSuite.look(p, now); WorkCrashSuite.settle(p.home) }
                t.expect(killed >= 100, "killed \(killed)")
                for point in points.prefix(3) + ["begun", "beforeCommit", "committed"] { t.expect(reached.contains(point), "never killed at \(point)") }
                let m = Machine(p)
                let store = try Store.open(p)
                try store.check()
                try store.read { tx in
                    let wakes = try tx.all(Engine.Wake.self, where: "actor = ?", [.text(RecoveryDesk.actor)])
                    let delivered = Dictionary(grouping: wakes.filter { $0.state == .delivered }, by: { $0.item ?? "?" })
                    let all = Set((0..<i).map { "k\($0)" })
                    t.expectEqual(all.subtracting(delivered.keys).sorted(), [], "an item nobody ran")
                    t.expectEqual(try tx.query("SELECT count(*) AS n FROM recoveryClaims WHERE outcome = 'pending'").first?["n"]?.int, 0, "no claim left open")
                    // Each claim has one wake, and each wake one claim or one run's end.
                    let claims = try tx.query("SELECT wake FROM recoveryClaims").compactMap { $0["wake"]?.text }
                    t.expectEqual(Set(claims).count, claims.count)
                    let open = try tx.all(Engine.Run.self).filter { !$0.state.isEnded }
                    t.expectEqual(open.map { "\($0.id) \($0.state)" }, [])
                    // None with two at once: of an item, by the wakes that carried it; of a role.
                    t.expectEqual(try overlaps(tx, items: all), [], "two runs at once")
                }
                let log = ((try? String(contentsOfFile: p.home + "/read.log", encoding: .utf8)) ?? "").split(separator: "\n").compactMap { $0.split(separator: " ").first.map(String.init) }
                t.expectEqual(Set(log).count, log.count, "a run that ran twice")
                t.expectEqual(claims(m).filter { $0.hasSuffix("pending") }, [])
            }
        },
    ])

    static let circuit = TestSuite("lampd: recovery, with real processes", [

        TestCase("E-R10: the unit of a run killed, whole: at the next round it is lost with proof, said once, and its wake waits; nothing starts by itself") { t in
            with(t) { c in
                EngineCircuitSuite.agent(c, ["sleep 60"])
                EngineCircuitSuite.runNow(c, "Look.")
                EngineCircuitSuite.round(c)
                guard EngineCircuitSuite.going(c), let unit = EngineCircuitSuite.runs(c).first?.unit,
                      let sid = (try? String(contentsOfFile: c.home + "/pids/\(unit)", encoding: .utf8)).flatMap({ Int32($0.trimmed) }),
                      let claude = (try? String(contentsOfFile: c.home + "/claude.pid", encoding: .utf8)).flatMap({ Int32($0.trimmed) }),
                      c.until(20, { EngineCircuitSuite.runs(c).first?.pid != nil }) else { return t.fail("not running, or not named: \(EngineCircuitSuite.runs(c).map { "\($0.state) \($0.pid ?? 0)" })") }
                kill(sid, SIGKILL); kill(-claude, SIGKILL)
                t.expect(c.until { !BudgetCircuitSuite.alive(c) }, "gone")
                let from = Date()
                EngineCircuitSuite.round(c)
                t.expectEqual(EngineCircuitSuite.runs(c).map { "\($0.state.rawValue) \($0.errorCode ?? "-")" }, ["failed process_lost"], "within one round: \(Date().timeIntervalSince(from)) s")
                EngineCircuitSuite.round(c, 3)
                t.expectEqual(EngineCircuitSuite.wakes(c), ["person_message held(retry_off)"])
                t.expectEqual(BudgetCircuitSuite.units(c), 1)
                let said = RegistroStore(paths: c.paths).state().all.filter { $0.item.identityKey?.hasPrefix("executor:failed:") == true }
                t.expectEqual(said.map { $0.count }, [1], "once")
                let note = try Store.open(c.paths).read { try $0.query("SELECT payload FROM runEvents WHERE kind = 'recovery.process_lost'") }
                t.expect(note.count == 1 && note[0]["payload"]?.text?.contains(#""localCheck":"not_observed_alive""#) == true, "\(note)")
            }
        },

        // theirs: server/src/services/fresh-continuation-fallback.test.ts › continues an interrupted governed action as a fresh run, never a replay, and keeps the audit trail
        TestCase("E-R22: killed -9 in the middle of a git push: the run that goes on is told of that push, to look before it does it again; what had a result is not in it") { t in
            with(t) { c in
                func use(_ id: String, _ command: String) -> String {
                    CostCircuit.say(["type": "assistant", "session_id": "11111111-1111-4111-8111-111111111111", "message": ["id": "m\(id)", "model": "m", "content": [["type": "tool_use", "id": id, "name": "Bash", "input": ["command": command]]]] as [String: Any]])
                }
                EngineCircuitSuite.agent(c, [CostCircuit.say(["type": "system", "subtype": "init", "session_id": "11111111-1111-4111-8111-111111111111"]), use("a", "ls"),
                                             CostCircuit.say(["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "a", "content": "x"]]] as [String: Any]]),
                                             use("b", "git push origin main"), "touch \(c.home)/pushing", "sleep 60"])
                EngineCircuitSuite.runNow(c, "Push it.")
                EngineCircuitSuite.round(c)
                guard EngineCircuitSuite.going(c), c.until(20, { FileManager.default.fileExists(atPath: c.home + "/pushing") }), let unit = EngineCircuitSuite.runs(c).first?.unit,
                      let sid = (try? String(contentsOfFile: c.home + "/pids/\(unit)", encoding: .utf8)).flatMap({ Int32($0.trimmed) }),
                      let claude = (try? String(contentsOfFile: c.home + "/claude.pid", encoding: .utf8)).flatMap({ Int32($0.trimmed) }) else { return t.fail("not running") }
                // Killed once lampd has kept the push in the run's own log, which the note is read from,
                // never on a clock: under load half a second was not always enough. A kill that lands
                // before lampd read the tool use leaves the cut in the note and not the push, and that is
                // Paperclip's too: its note names only what was persisted for the run (toolInvocations,
                // the run's receipts: fresh-continuation-fallback.ts#unverifiedActions at dadbc495).
                guard let started = EngineCircuitSuite.runs(c).first?.id, c.until(20, {
                    RecoveryDesk(paths: c.paths).cutNote(run: started, state: RegistroStore(paths: c.paths).state())?.contains("git push origin main") == true
                }) else { return t.fail("lampd never kept the push in the run's log") }
                kill(sid, SIGKILL); kill(-claude, SIGKILL)
                t.expect(c.until { !BudgetCircuitSuite.alive(c) }, "gone")
                EngineCircuitSuite.round(c)
                let run = EngineCircuitSuite.runs(c)[0].id
                let note = RecoveryDesk(paths: c.paths).cutNote(run: run, state: RegistroStore(paths: c.paths).state()) ?? "none"
                t.expect(note.contains("Bash «git push origin main»") && note.contains("first check whether it took effect") && !note.contains("«ls»"), note)
                t.expect(note.contains("«Push it.»"), "what the person had said: \(note)")
                // As a run would go on: the retries on, in this check's own process, over the same home.
                WorkF.switchOn(c.paths)
                var executor = TaskExecutor(paths: c.paths, launcher: SystemdRunLauncher(tool: c.home + "/bin/systemd-run"), selfPath: c.binary, windows: { _ in .none },
                                            environment: ["HOME": c.home, ClaudeEngine.machineVariable: "cli", "LAMPBOARD_HOME": c.home, "PATH": "\(c.home)/bin:/usr/bin:/bin"])
                executor.brakes = Set(RetrySwitch.Brake.allCases)
                RecoveryDesk.allowance = hourly
                executor.control = SystemctlControl(tool: c.home + "/bin/systemctl")
                sql(c, "DELETE FROM recoveryRuns")
                EngineCircuitSuite.agent(c, [CostCircuit.ended(1)])
                let teams = TeamsConfig.load(c.paths.teamsFile)
                executor.recover(now: Date(), enabled: [project], teams: teams, stopped: false)
                sql(c, "UPDATE wakes SET requestedAt = ?, holdUntil = NULL, holdReason = 'gathering' WHERE actor = 'recovery'", [ago(600)])
                sql(c, "UPDATE runs SET launchedAt = ?, startedAt = ?", [ago(900), ago(900)])
                executor.recover(now: Date(), enabled: [project], teams: teams, stopped: false)
                t.expect(EngineCircuitSuite.over(c, 2), "\(EngineCircuitSuite.wakes(c)) \(EngineCircuitSuite.runs(c).map(\.state))")
                t.expect(EngineCircuitSuite.told(c).contains("git push origin main"), "told")
                t.expectEqual(EngineCircuitSuite.wakes(c).sorted(), ["issue_continuation_needed delivered", "person_message delivered"])
            }
        },
    ])
}
