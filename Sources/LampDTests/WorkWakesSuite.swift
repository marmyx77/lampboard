import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The wakes of a role's work, from the cause to the run (E-W8, W15 to W19, W21, E-Q8, Q9),
/// with a machine made of lists and the words that let lampd start anything put on by hand.
enum WorkWakesSuite {

    static let t0 = WorkF.t0

    final class Team {
        let p: LampDPaths, m: WorkF.Machine
        var now = t0 + 1000
        init(_ p: LampDPaths, items: [String], roles: Bool = true, automatic: Bool = true) {
            self.p = p
            CheckoutSuite.team(p, items: items)
            m = WorkF.Machine(p)
            // What the director reads of the items written is read, and settled.
            m.look(now); now += 200; m.look(now); _ = m.run(now); now += 4000
            if roles { put(RoleSwitch.name) }
            if automatic { put(RetrySwitch.name); m.executor.brakes = Set(RetrySwitch.Brake.allCases) }
        }
        func put(_ name: String, _ word: String = "on") { try? Store.open(p).write { try $0.set(name, to: word, by: "check") } }
        func person(_ args: [String]) -> TeamCommand.Output { WorkCommand.run(args, paths: p, caller: .person, now: now) }
        func by(_ role: String, _ args: [String], _ run: String = "r#1") -> TeamCommand.Output { WorkCommand.run(args, paths: p, caller: .run(id: run, project: "shop", role: role), now: now) }
        func close(_ item: String) { try? RegistroStore(paths: p).append([RegistroEvent(at: now, .resolved(item: item, by: "qa", result: nil))]) }
        /// Looks until nothing more is asked for, a while apart; each run ends well.
        @discardableResult
        func settle(_ looks: Int = 4, run: Bool = true, step: Double = 400, failure: String? = nil, during: @escaping () -> Void = {}) -> [String] {
            var read: [String] = []
            for _ in 0..<looks {
                now += step
                m.look(now)
                if run { read += runAll(failure: failure, during: during) }
            }
            return read
        }
        /// Every unit that was asked for and has not run.
        func runAll(failure: String? = nil, during: @escaping () -> Void = {}) -> [String] {
            m.runs().filter { $0.state == .launched && $0.role != nil }.compactMap { row in
                let line = failure.map { ExecutorSuite.answer(row.execution, outcome: "fail", failure: $0) } ?? ExecutorSuite.answer(row.execution, text: "Done.")
                let process = WorkF.Process(line: line, during: during)
                let at = now + 5
                m.executor.exec(id: row.execution, run: row.n, process: process, claude: nil, home: p.home, now: { at })
                m.control.states[row.unit] = .inactive
                return process.read
            }
        }
        func look(_ seconds: Double = 100) { now += seconds; m.look(now) }
        var units: [String] { m.launcher.units.map(\.name) }
        /// `role reason:item state(hold)` of those about work.
        func wakes(_ role: String? = nil) -> [String] {
            m.wakes().filter { ($0.source == .assignment || WakeReason(rawValue: $0.reason)?.isDerived == false) && (role == nil || $0.role == role) }
                .map { "\($0.role) \($0.reason)\($0.item.map { ":" + $0 } ?? "") \($0.state.rawValue)\($0.state == .held ? "(\($0.holdReason ?? "?"))" : "")" }
        }
        func runs(_ role: String? = nil) -> [String] { m.runs().filter { $0.role != nil && (role == nil || $0.role == role) }.dropFirst(role == nil || role == "ceo" ? 1 : 0).map { "\($0.role ?? "-") \($0.state.rawValue)" + ($0.errorCode.map { " \($0)" } ?? "") } }
        func work(_ item: String) -> String { CheckoutSuite.said(p, item) }
        func item(_ id: String) { WorkF.item(p, id, at: now) }
        /// Made of it, not started: admitted and not dispatched.
        func queue(_ role: String) -> String? {
            let team = TeamsConfig.load(p.teamsFile).projects["shop"]!
            return (try? WakeDesk(paths: p).pass(TeamWaker.role(p, .init(project: "shop", role: role), team: team, now: now), now: now))?.run
        }
    }

    static func with(_ t: Assertions, _ items: [String] = ["a", "b", "c"], roles: Bool = true, automatic: Bool = true, _ body: (Team) throws -> Void) {
        WorkF.with(t) { p in try body(Team(p, items: items, roles: roles, automatic: automatic)) }
    }

    static let assignment = TestSuite("lampd: work given to a role", [

        TestCase("E-W15: given by the person, its role is woken at once, once, and its run has it in hand; not while it is for later") { t in
            with(t) { s in
                t.expectEqual(s.person(["assign", "--item", "a", "--to", "qa", "--backlog"]).code, 0)
                s.settle(2)
                t.expectEqual(s.wakes("qa"), [])
                t.expectEqual(s.person(["assign", "--item", "a", "--to", "qa"]).text, "a is qa's")
                t.expectEqual(s.person(["assign", "--item", "a", "--to", "qa"]).text, "a is qa's already")
                s.look(1)
                t.expectEqual(s.wakes("qa"), ["qa issue_assigned:a queued"])
                var during = ""
                let read = s.m.run(s.now + 5, during: { during = s.work("a") })
                t.expect(during.hasPrefix("in_progress qa "), during)
                t.expect(read?.contains("You are qa of shop.") == true && read?.contains("Your piece of work is a.") == true && read?.contains("director") == false, read ?? "nothing")
                s.settle(5)
                t.expectEqual(s.wakes("qa"), ["qa issue_assigned:a delivered"])
                t.expectEqual(s.runs("qa"), ["qa succeeded"])
            }
        },

        // theirs: server/src/__tests__/issue-reassignment-queued-run.test.ts › issue reassignment with a queued run › cancels the old assignee's never-started run and wakes the new assignee at once (run holds the lock: %s)
        // theirs: server/src/__tests__/issue-reassignment-queued-run.test.ts › issue reassignment with a queued run › leaves a queued lock holder that is not the outgoing assignee's run alone
        TestCase("E-W15: given to another while the first's run is in line: that run is cancelled, its wake is nobody's, the other runs at once; a run of anybody else stays") { t in
            with(t) { s in
                _ = s.person(["assign", "--item", "a", "--to", "cto"])
                _ = s.person(["assign", "--item", "b", "--to", "ceo"])
                s.now += 10
                let mine = s.queue("cto"), other = s.queue("ceo")
                t.expect(mine != nil && other != nil, "\(s.wakes())")
                t.expectEqual(s.person(["assign", "--item", "a", "--to", "qa"]).code, 0)
                t.expectEqual(s.m.runs().first { $0.id == mine }.map { "\($0.state.rawValue) \($0.errorCode ?? "-")" }, "cancelled item_reassigned")
                t.expectEqual(s.m.runs().first { $0.id == other }?.state, .queued)
                t.expectEqual(s.wakes("cto"), ["cto issue_assigned:a cancelled"])
                s.look(1)
                t.expect(s.wakes("qa") == ["qa issue_assigned:a queued"], "\(s.wakes())")
                s.settle(4)
                t.expectEqual(s.runs("qa"), ["qa succeeded"])
                t.expect(!s.runs("cto").contains { $0.contains("succeeded") })
            }
        },

        TestCase("D333: lampd runs no role but a director until its own word is on: receipts wait, and a fresh machine has it off") { t in
            with(t, roles: false) { s in
                t.expect(!TeamWaker.runsRoles(s.p, project: "shop"), "off, as it has always been")
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                _ = TeamCommand.queueWake(paths: s.p, project: "shop", role: "qa", text: "Look.", now: s.now)
                let before = s.units.count
                s.settle(6)
                t.expectEqual(s.units.count, before)
                t.expectEqual(s.wakes("qa"), ["qa issue_assigned:a held(roles_off)", "qa person_message held(roles_off)"])
                // One in line from when the word was on does not start either.
                s.put(RoleSwitch.name)
                s.now += 4000
                _ = s.queue("qa")
                s.put(RoleSwitch.name, "off")
                s.settle(3)
                t.expectEqual(s.units.count, before)
                s.put(RoleSwitch.name)
                s.settle(5)
                t.expectEqual(s.wakes("qa").filter { $0.hasSuffix("delivered") }.count, 2, "\(s.wakes("qa"))")
            }
        },

        TestCase("D335, D332, D404: given by a director from its run while the team's roles do not start: kept, then once on the person's word, retries off; by nobody of another team; a role that takes its own wakes nobody") { t in
            with(t, roles: false, automatic: false) { s in
                _ = s.person(["assign", "--item", "a", "--to", "ceo", "--backlog"])
                t.expectEqual(s.by("ceo", ["assign", "--item", "a", "--to", "qa"]).code, 0)
                t.expectEqual(s.by("ceo", ["assign", "--item", "b", "--to", "ceo"]).code, 0)
                s.settle(5)
                t.expectEqual(s.wakes(), ["qa issue_assigned:a held(automatic_off)"])
                // The brakes of this check: none (D410 builds them all in lampd).
                s.m.executor.brakes = []
                s.put(RetrySwitch.name)
                s.settle(3)
                t.expectEqual(s.wakes(), ["qa issue_assigned:a held(automatic_off)"], "the word of retries, with no brakes, is not the team's")
                s.put(RoleSwitch.name(project: "shop"))
                s.settle(5)
                t.expectEqual(s.wakes(), ["qa issue_assigned:a delivered"])
                t.expectEqual(WorkCommand.run(["assign", "--item", "c", "--to", "qa"], paths: s.p, caller: .run(id: "x#1", project: "other", role: "ceo"), now: s.now).code, 2)
                try Store.open(s.p).write { tx in
                    let wake = WakeDesk.make(.init(project: "shop", role: "ceo"), .assigned, source: .assignment, item: "b", by: .role, "other/ceo", key: "k", at: s.now)
                    t.expect(try !WakeDesk.request(tx, wake).made)
                    t.expectEqual(try tx.get(Engine.Wake.self, wake.id).map { "\($0.state.rawValue) \($0.error ?? "-")" }, "skipped another_team")
                }
            }
        },

        TestCase("T-C12: an item given to a role on the Mac or the phone is its work, once for each gift; kept while its team's roles do not start; whatever the person says after stands") { t in
            with(t, roles: false, automatic: false) { s in
                try RegistroStore(paths: s.p).append([RegistroEvent(at: s.now, .given(item: "a", to: "shop/qa"))])
                s.settle(3)
                t.expectEqual(s.wakes("qa"), ["qa issue_assigned:a held(automatic_off)"])
                t.expectEqual(s.work("a"), "todo qa -")
                t.expectEqual(s.person(["assign", "--item", "a", "--to", "cto"]).code, 0)
                s.settle(3)
                t.expectEqual(s.work("a").split(separator: " ").dropFirst().first, "cto", "and the gift does not take it back")
                t.expectEqual(s.wakes("qa"), ["qa issue_assigned:a cancelled"])
                try RegistroStore(paths: s.p).append([RegistroEvent(at: s.now + 1, .given(item: "a", to: "you")), RegistroEvent(at: s.now + 2, .given(item: "a", to: "shop/qa"))])
                s.now += 10
                s.settle(2)
                t.expectEqual(s.work("a").split(separator: " ").dropFirst().first, "qa", "given again, it is another gift")
            }
        },

        TestCase("E-W8: a role's wake for what another's run has in hand waits, and goes when that run ends") { t in
            with(t) { s in
                _ = s.person(["assign", "--item", "a", "--to", "cto"])
                s.look(1)
                _ = s.m.run(s.now + 5, during: {
                    _ = s.person(["assign", "--item", "a", "--to", "qa"])
                    s.now += 1
                    s.m.look(s.now)
                    t.expectEqual(s.wakes("qa"), ["qa issue_assigned:a held(item_held)"])
                    t.expect(s.work("a").hasPrefix("todo qa ") && !s.work("a").hasSuffix("-"), "its hold stays with the run: \(s.work("a"))")
                    s.settle(2, run: false, step: 5)
                    t.expectEqual(s.runs("qa"), [])
                })
                s.settle(3)
                t.expectEqual(s.wakes("qa"), ["qa issue_assigned:a delivered"])
                t.expectEqual(s.runs("qa"), ["qa succeeded"])
            }
        },

        TestCase("G8, E-W14: the answer to a role's question, given while the role is woken for a piece of work, is read by that run and delivered") { t in
            with(t, []) { s in
                WorkF.item(s.p, "q1", at: s.now)
                s.item("a")
                s.now += 100
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                WorkF.answer(s.p, "q1", "yes, the box one", at: s.now)
                let read = s.settle(4).joined()
                t.expect(read.contains("yes, the box one"), "the run carries the answer: \(read)")
                t.expectEqual(s.m.wakes().filter { $0.reason == "person_answered" }.map { "\($0.item ?? "?") \($0.state.rawValue)" }, ["q1 delivered"])
                let q1 = RegistroStore(paths: s.p).state()["q1"]
                t.expect(q1?.delivery.delivered == true, "the card says it arrived: \(String(describing: q1?.delivery)) runs \(s.runs()) wakes \(s.m.wakes().map { "\($0.role) \($0.reason) \($0.item ?? "-") \($0.state.rawValue) \($0.run ?? "-")" })")
            }
        },

        TestCase("G8: what came of a role's request is never behind its piece of work: the one run about the work reads it") { t in
            with(t, []) { s in
                s.item("a")
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                let at = s.now + 1
                try? Store.open(s.p, now: { at }).write { tx in
                    _ = try WakeDesk.request(tx, WakeDesk.make(.init(project: "shop", role: "qa"), .interactionResolved, source: .automation, item: "r1",
                                                               payload: .object(["text": .string("r1 was accepted by the person.")]), by: .person, "phone",
                                                               key: "interaction:r1:accepted", at: at))
                }
                let read = s.settle(4).joined()
                t.expect(read.contains("r1 was accepted by the person."), read)
                t.expectEqual(s.runs("qa"), ["qa succeeded"], "one run, about the work, with it")
                t.expectEqual(s.m.wakes().filter { $0.reason == "interaction_resolved" }.map(\.state), [.delivered])
            }
        },

        TestCase("E-W9: two answers to two questions of one role are two receipts, both read") { t in
            with(t, []) { s in
                for id in ["q1", "q2"] { WorkF.item(s.p, id, at: s.now) }
                s.now += 100
                for id in ["q1", "q2"] { WorkF.answer(s.p, id, "yes \(id)", at: s.now) }
                let read = s.settle(5).joined()
                t.expect(read.contains("yes q1") && read.contains("yes q2"), read)
                t.expectEqual(s.m.wakes().filter { $0.reason == "person_answered" }.map { "\($0.item ?? "?") \($0.state.rawValue)" }.sorted(), ["q1 delivered", "q2 delivered"])
            }
        },

        // theirs: server/src/services/issue-execution-policy.ts (changes requested: in_progress for the returnAssignee) at dadbc495, with
        // server/src/services/heartbeat.ts#shouldAutoCheckoutIssueForWake (no checkout for execution_*: the issue is the returnAssignee's already)
        TestCase("changes asked on work in review: the run woken for them has it in hand at once, and hands it over again with no take") { t in
            with(t) { s in
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                s.settle(3)
                _ = try? Store.open(s.p).write { tx in _ = try tx.query("UPDATE work SET state = 'in_review', run = NULL, lockedAt = NULL, version = version + 1 WHERE item = 'a'") }
                let changes = s.person(["verdict", "--item", "a", "--changes", "--note", "Say which pages went."])
                t.expectEqual(changes.code, 0, changes.text)
                // Somebody will look at it when it is handed over again: the person's own review (A-M07).
                let required = try? RequiredReviewDesk(paths: s.p).require(RequiredReview(slots: [.init(key: "look", label: "A look")]), of: "a", by: RequestAsker(isPerson: true), now: s.now)
                t.expectEqual(required, .written)
                // The look put to the person on a card, as `item new --request` files it: only then is review a way (J4).
                func card() -> RequestDesk.Filed? {
                    // In shop's own folder, as its team names it.
                    let folder = TeamsConfig.load(s.p.teamsFile).projects["shop"]?.folder ?? s.p.home + "/shop"
                    try? FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                    RequestTargetSuite.write("The pages\n", folder + "/pages.md")
                    let ask = #"{"kind":"request_confirmation","payload":{"version":1,"prompt":"Approve the pages?","qualityReview":{"key":"look","task":"a"},"target":{"type":"file","folder":"\#(folder)","path":"pages.md"}}}"#
                    guard case .success(let read) = RequestCommand.read(["new", "--project", "shop", "--request", ask], input: { Data() }) else { return nil }
                    let item = RegistroItem(id: "look-a", kind: .question, title: "Approve the pages?", owner: ItemOwner(project: "shop", role: "qa"), account: "default", author: "qa",
                                            source: ItemSource(text: "look", via: "lampd item"), createdAt: s.now)
                    return try? RequestDesk(paths: s.p).file(read.request, item: item, events: [RegistroEvent(at: s.now, .created(item))], by: RequestAsker(isPerson: false), now: s.now)
                }
                var during = "", bare: TeamCommand.Output?, filed: RequestDesk.Filed?, review: TeamCommand.Output?
                let read = s.settle(3, during: {
                    guard review == nil else { return }
                    during = s.work("a")
                    let run = during.split(separator: " ").last.map(String.init) ?? "-"
                    bare = s.by("qa", ["review", "--item", "a"], run)
                    filed = card()
                    review = s.by("qa", ["review", "--item", "a"], run)
                }).joined()
                t.expect(bare.map { $0.code != 0 && $0.text.hasPrefix("invalid_issue_disposition") && $0.text.contains("qualityReview") } == true, "nothing put to the person: \(bare?.text ?? "never ran")")
                t.expectEqual(filed, .written(replaced: []))
                t.expect(during.hasPrefix("in_progress qa ") && !during.hasSuffix(" -"), "in its run's hands: \(during)")
                t.expectEqual(review?.code, 0, review?.text ?? "never ran")
                t.expect(read.contains("It was checked out for you"), read)
                t.expect(s.work("a").hasPrefix("in_review qa "), s.work("a"))
                t.expectEqual(s.wakes("qa").filter { $0.contains("execution_changes_requested") }, ["qa execution_changes_requested:a delivered"])
            }
        },

        // theirs: server/src/services/heartbeat.ts (wakes coalesce per agent and task: another issue's wake is a run of its own) at dadbc495
        TestCase("a run started again by the person, about one piece of work, takes no wake of another: that one has a run of its own") { t in
            for how in ["resume", "retry"] {
                with(t) { s in
                    _ = s.person(["assign", "--item", "b", "--to", "qa"])
                    s.settle(3, failure: how == "retry" ? "boom" : nil)
                    guard let task = s.m.runs().last(where: { $0.role == "qa" })?.execution else { return t.fail("\(how): no run of b") }
                    _ = s.person(["assign", "--item", "a", "--to", "qa"])
                    s.now += 1
                    let started: String?
                    if how == "resume" {
                        _ = s.m.executor.resume(id: task, now: s.now)
                        started = s.m.runs().last { $0.execution == task }?.id
                    } else {
                        if case .started(let run, _) = s.m.executor.retry(.init(execution: task), now: s.now) { started = run } else { started = nil }
                    }
                    guard let started else { return t.fail("\(how): nothing started: \(s.runs("qa")) \(s.wakes("qa"))") }
                    let onIt = s.m.wakes().filter { $0.run == started }.compactMap(\.item)
                    t.expect(!onIt.contains("a"), "\(how): a's wake rides on b's run \(started): \(onIt)")
                    s.settle(4)
                    let ofA = s.m.runs().filter { run in (try? Store.open(s.p).read { try $0.get(Engine.Execution.self, run.execution)?.item }) == "a" }
                    t.expect(!ofA.isEmpty, "\(how): a has a run of its own: \(s.runs("qa")) \(s.wakes("qa"))")
                }
            }
        },
    ])

    static let claims = TestSuite("lampd: work read again before anything is spent", [

        // theirs: server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › cancels an environment-blocker fresh-session retry whose task is reassigned before adapter dispatch
        // theirs: server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › rejects ownership changes immediately before the final continuation handoff
        TestCase("E-Q8: closed, given to another, put off, between the launch and the start: cancelled before any token, with its code, and its wake is nobody's") { t in
            let changes: [(String, (Team) -> Void)] = [
                ("item_terminal_status", { $0.close("a"); _ = try? Store.open($0.p).write { [p = $0.p] in try CheckoutDesk.follow($0, RegistroStore(paths: p).state()) } }),
                ("item_owner_changed", { s in _ = try? Store.open(s.p).write { try $0.query("UPDATE work SET role = 'cto' WHERE item = 'a'") } }),
                ("item_in_backlog", { s in _ = try? Store.open(s.p).write { try $0.query("UPDATE work SET state = 'backlog' WHERE item = 'a'") } }),
                ("item_not_found", { s in _ = try? Store.open(s.p).write { try $0.query("DELETE FROM work WHERE item = 'a'") } }),
            ]
            for (code, change) in changes {
                with(t) { s in
                    _ = s.person(["assign", "--item", "a", "--to", "qa"])
                    s.look(1)
                    change(s)
                    t.expect(s.m.run(s.now + 5) == nil, "\(code): it ran")
                    let run = s.m.runs().last!
                    t.expectEqual([run.state.rawValue, run.errorCode, run.workStarted.map { "\($0)" }], ["cancelled", code, "false"])
                }
            }
            // And the same in line, before a unit is asked for.
            for (code, change) in changes {
                with(t) { s in
                    _ = s.person(["assign", "--item", "a", "--to", "qa"])
                    s.now += 1
                    guard let run = s.queue("qa") else { return t.fail("not queued") }
                    let before = s.units.count
                    change(s)
                    _ = s.m.executor.dispatch(run, now: s.now + 5)
                    t.expectEqual(s.m.runs().first { $0.id == run }.map { "\($0.state.rawValue) \($0.errorCode ?? "-")" }, "cancelled \(code)")
                    t.expectEqual(s.units.count, before)
                    t.expectEqual(s.wakes("qa"), ["qa issue_assigned:a cancelled"], code)
                }
            }
        },

        // theirs: server/src/__tests__/heartbeat-stale-queue-invalidation.test.ts › heartbeat stale queued-run invalidation › delivers a person's message saved behind a system continuation cancelled at claim because its task closed
        TestCase("E-Q8: the person's words start it all the same where it ended; a run whose last may still be going waits for that to be known") { t in
            with(t) { s in
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                s.settle(2)
                s.close("a")
                s.settle(1)
                t.expectEqual(s.work("a"), "done qa -")
                let wake = WakeDesk.make(.init(project: "shop", role: "qa"), .commented, source: .onDemand, item: "a", payload: .object(["text": .string("One more thing.")]), by: .person, "you", at: s.now)
                try Store.open(s.p).write { try WakeDesk.request($0, wake) }
                t.expect(s.settle(3).joined().contains("One more thing."), "\(s.wakes("qa"))")
                try Store.open(s.p).write { tx in
                    try tx.query("UPDATE work SET state = 'todo' WHERE item = 'a'")
                    try tx.query("UPDATE runs SET state = 'unknown' WHERE role = 'qa'")
                    try tx.query("UPDATE runs SET state = 'succeeded' WHERE id IN (SELECT id FROM runs WHERE role = 'qa' ORDER BY createdAt LIMIT 1)")
                    let last = try tx.all(Engine.Run.self, where: "role = 'qa'", order: "createdAt DESC").first!
                    let f = try CheckoutDesk.facts(tx, last, item: "a", role: "qa", wakes: [])
                    t.expect(!f.reconciliation, "the one that ended well is the other")
                    var new = last
                    new.n += 1
                    new.id = Engine.Run.id(last.execution, new.n)
                    new.state = .queued
                    new.createdAt = s.now + 1
                    t.expect(try CheckoutDesk.facts(tx, new, item: "a", role: "qa", wakes: []).reconciliation)
                }
            }
        },

        // theirs: server/src/__tests__/heartbeat-dependency-scheduling.test.ts › heartbeat dependency-aware queued run selection › cancels stale queued runs when issue blockers are still unresolved
        // theirs: server/src/modules/run-dispatch/domain/policy.test.ts › decideQueuedRunStaleness › rejects unresolved dependencies added after replacement promotion
        TestCase("E-Q9: what it waits for, added while it was in line: the run is cancelled as a wait and not a failure, its wake waits, and it starts when that ends") { t in
            with(t) { s in
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                s.now += 1
                guard let run = s.queue("qa") else { return t.fail("not queued") }
                let before = s.units.count
                t.expectEqual(s.person(["depends", "--item", "a", "--on", "b"]).code, 0)
                _ = s.m.executor.dispatch(run, now: s.now)
                t.expectEqual(s.m.runs().first { $0.id == run }.map { "\($0.state.rawValue) \($0.errorCode ?? "-")" }, "cancelled item_dependencies_blocked")
                t.expectEqual(s.wakes("qa"), ["qa issue_assigned:a held(dependency)"])
                s.settle(4)
                t.expectEqual(s.units.count, before)
                s.close("b")
                s.settle(4)
                t.expectEqual(s.runs("qa").filter { $0 == "qa succeeded" }.count, 1, "\(s.wakes("qa"))")
                t.expect(s.wakes("qa").allSatisfy { $0.hasSuffix("delivered") }, "\(s.wakes("qa"))")
                let wake = WakeDesk.make(.init(project: "shop", role: "qa"), .commented, source: .onDemand, item: "a", payload: .object(["text": .string("Look at it anyway.")]), by: .person, "you", at: s.now)
                _ = s.person(["depends", "--item", "a", "--on", "c"])
                try Store.open(s.p).write { try WakeDesk.request($0, wake) }
                t.expect(s.settle(3).joined().contains("Look at it anyway."), "the person's words are not held by it")
            }
        },

        TestCase("E-X4: stopped while it waits in line, a piece of work in progress goes back to be done, and nothing starts; one another run has is left") { t in
            with(t) { s in
                _ = s.person(["assign", "--item", "a", "--to", "qa"])
                s.settle(2)
                t.expectEqual(s.work("a"), "in_progress qa -")
                let wake = WakeDesk.make(.init(project: "shop", role: "qa"), .commented, source: .onDemand, item: "a", payload: .object(["text": .string("And this.")]), by: .person, "you", at: s.now)
                try Store.open(s.p).write { try WakeDesk.request($0, wake) }
                s.now += 10
                guard let run = s.queue("qa"), let execution = s.m.runs().first(where: { $0.id == run })?.execution else { return t.fail("not queued") }
                let before = s.units.count
                guard case .never = s.m.executor.stop(id: execution, .requested(by: .user, id: "you", reason: "Stop", at: s.now), now: { s.now }) else { return t.fail("not stopped in line") }
                t.expectEqual(s.work("a"), "todo qa -")
                s.settle(4)
                t.expectEqual(s.units.count, before, "\(s.wakes("qa"))")
                try Store.open(s.p).write { tx in
                    try tx.query("UPDATE work SET state = 'in_progress' WHERE item = 'a'")
                    let stopped = try tx.get(Engine.Run.self, run)!
                    let other = CheckoutSuite.self
                    _ = other
                    try tx.query("UPDATE runs SET state = 'queued' WHERE role = 'qa' AND id <> ?", [.text(run)])
                    try CheckoutDesk.stoppedWaiting(tx, stopped)
                    t.expectEqual(try tx.get(Engine.Work.self, "a")?.state, .inProgress, "another run of it is there")
                    try tx.query("UPDATE runs SET state = 'succeeded' WHERE role = 'qa' AND id <> ?", [.text(run)])
                    try tx.query("UPDATE work SET role = 'cto' WHERE item = 'a'")
                    try CheckoutDesk.stoppedWaiting(tx, stopped)
                    t.expectEqual(try tx.get(Engine.Work.self, "a")?.state, .inProgress, "another's")
                }
            }
        },

        TestCase("E-Q4: a burst of twenty recoveries and the person's own: theirs is next; the counters are read from the starts before") { t in
            with(t) { s in
                try Store.open(s.p).write { tx in
                    for i in 0..<20 {
                        let id = "rec\(i)"
                        try tx.insert(Engine.Work(item: "w\(i)", project: "shop", role: "cto", state: .inProgress, at: s.now))
                        try tx.query("INSERT INTO workFacts (item, assignment, updatedAt) VALUES (?, 1, ?)", [.text("w\(i)"), .text(EngineRowCodec.stamp(s.now))])
                        var row = Engine.Execution(id: id, origin: "auto", status: "ready", spec: ExecutorSuite.spec(s.p, id: id), createdAt: s.now, updatedAt: s.now)
                        row.project = "shop"; row.role = "cto"; row.item = "w\(i)"
                        try tx.insert(row)
                        var run = Engine.Run(execution: id, n: 1, project: "shop", role: "cto", state: .queued, unit: "u\(i)", account: "a", at: s.now - 2400)
                        run.queuedAt = s.now - 2400
                        try tx.insert(run)
                        var wake = WakeDesk.make(.init(project: "shop", role: "cto"), .continuationNeeded, source: .automation, item: "w\(i)", by: .lampd, "recovery", key: id, at: s.now - 2400)
                        wake.state = .queued
                        wake.run = run.id
                        try tx.insert(wake)
                    }
                }
                _ = TeamCommand.queueWake(paths: s.p, project: "shop", role: nil, text: "Now.", now: s.now)
                guard let mine = s.queue("ceo") else { return t.fail("not queued \(s.wakes("ceo"))") }
                let line = try Store.open(s.p).read { try s.m.executor.line($0, now: s.now) }
                t.expectEqual(line.first?.run.id, mine)
                t.expectEqual(line.count, 21)
                t.expectEqual(line.dropFirst().filter { $0.place.kind(s.now) != .recoveryBacklog }.count, 0)
                // Three starts of work since the recoveries began to wait: the fourth is theirs.
                try Store.open(s.p).write { tx in
                    try tx.query("DELETE FROM wakes WHERE run = ?", [.text(mine)])
                    try tx.query("UPDATE runs SET state = 'cancelled' WHERE id = ?", [.text(mine)])
                    for i in 0..<3 {
                        let run = CheckoutSuite.self
                        _ = run
                        var row = Engine.Execution(id: "done\(i)", origin: "auto", status: "done", spec: ExecutorSuite.spec(s.p, id: "done\(i)"), createdAt: s.now, updatedAt: s.now)
                        row.project = "shop"; row.role = "qa"
                        try tx.insert(row)
                        var one = Engine.Run(execution: "done\(i)", n: 1, project: "shop", role: "qa", state: .succeeded, unit: "d\(i)", account: "a", at: s.now - 100)
                        one.startedAt = s.now - 90 + Double(i)
                        one.endedAt = s.now - 80
                        try tx.insert(one)
                    }
                    var row = Engine.Execution(id: "work", origin: "auto", status: "ready", spec: ExecutorSuite.spec(s.p, id: "work"), createdAt: s.now, updatedAt: s.now)
                    row.project = "shop"; row.role = "qa"
                    try tx.insert(row)
                    try tx.insert(Engine.Run(execution: "work", n: 1, project: "shop", role: "qa", state: .queued, unit: "w", account: "a", at: s.now))
                    t.expectEqual(try CheckoutDesk.starts(tx, now: s.now).recovery, 3)
                }
                let next = try Store.open(s.p).read { try s.m.executor.line($0, now: s.now) }
                t.expect(next.first?.run.execution.hasPrefix("rec") == true, "\(next.prefix(2).map(\.run.id))")
            }
        },
    ])
}
