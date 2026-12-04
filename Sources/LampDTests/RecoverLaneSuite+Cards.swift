import Foundation
@testable import LampBoardCore
@testable import LampDKit
import TestKit

/// Recover by itself, where it meets the person's cards and verdicts: «Drop it» on a role's card of
/// failed runs (A-A16), and the person's verdict after a round of changes (A-I27, A-A18).
extension RecoverLaneSuite {

    // MARK: «Drop it» on a role's card of failed runs

    /// The real binary, in this home, as the person at a terminal.
    static func binary(_ p: LampDPaths, _ words: [String]) -> (out: String, code: Int32) {
        // The test home's folders, where the binary looks for them in a home.
        let fm = FileManager.default
        try? fm.createDirectory(atPath: p.home + "/.local/state", withIntermediateDirectories: true)
        try? fm.createSymbolicLink(atPath: p.home + "/.local/state/lampd", withDestinationPath: p.stateDirectory)
        try? fm.createSymbolicLink(atPath: p.home + "/.config", withDestinationPath: p.home)
        if !fm.fileExists(atPath: p.home + "/lampd") { try? fm.createSymbolicLink(atPath: p.home + "/lampd", withDestinationPath: p.configDirectory) }
        let here = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("LampD").path
        let process = Process(), out = Pipe()
        process.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["LAMPD_BIN"] ?? here)
        process.arguments = words
        process.environment = ["HOME": p.home, "LAMPBOARD_HOME": p.home, "PATH": "/usr/bin:/bin"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = out
        guard (try? process.run()) != nil else { return ("not started", -1) }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        return (text, process.terminationStatus)
    }

    static let drop = TestSuite("lampd: recover by itself — «Drop it» on a role's card of failed runs", [

        TestCase("A-A16: a role's second failed run folds into the card it had: its step and lampd's seal go together, and «Drop it» from the real binary drops the latest task") { t in
            WorkF.with(t) { p in
                let m = RetrySuite.woken(p, false)
                _ = m.run(t0 + 70, failure: WorkF.busy)
                WorkF.item(p, "b2", at: t0 + 600)
                m.look(t0 + 601); m.look(t0 + 661)
                _ = m.run(t0 + 670, failure: WorkF.busy)
                let tasks = Set(m.runs().map(\.execution))
                t.expectEqual(tasks.count, 2, "two tasks of ceo's: \(m.runs().map(\.id))")
                let cards = m.registro().all.filter { $0.isOpen && $0.item.identityKey == "executor:failed:shop/ceo" }
                guard cards.count == 1, let card = cards.first else { return t.fail("one card of ceo's failures: \(cards.map(\.item.id))") }
                t.expect(CardProof(paths: p).holds(card.item), "the card's step is lampd's, as it is now: \(card.item.step ?? "-")")
                let latest = m.runs().last!.execution
                t.expectEqual(card.item.step, AttentionDesk.retryStep(latest))
                let dropped = binary(p, ["item", "drop", "--item", card.item.id])
                t.expectEqual(dropped.code, 0, dropped.out)
                t.expectEqual(((try? Store.open(p).read { try $0.record(latest) }) ?? nil)?.status, .dropped)
            }
        },
    ])

    // MARK: the person's verdict after a round of changes (A-I27)

    static let verdictRound = TestSuite("lampd: recover by itself — the person's verdict after a round of changes (A-I27)", [

        TestCase("A-I27: review required, delivered, changes asked, delivered again: the person's approve is taken, or refused saying what is missing, never «moved a moment ago»") { t in
            guard let task = RequiredReviewCircuitSuite.Task(t) else { return }
            let lampd = task.lampd
            func inReview() {
                try? RequestCircuitSuite.store(lampd)?.write { tx in
                    _ = try tx.query("UPDATE work SET state = 'in_review', version = version + 1 WHERE item = 'w'")
                    try WorkReviewDesk.handedOver(tx, "w", by: "shop/ceo")
                }
            }
            // Delivered: both deliverables approved by the person, on this revision.
            task.approve("copy", as: "c1"); task.approve("visual", as: "c2")
            inReview()
            try? RequestCircuitSuite.store(lampd)?.write { try WorkReviewDesk.set($0, "w", .notCreator, by: "you") }
            let changes = lampd.run(["work", "verdict", "--item", "w", "--changes", "--note", "Tighter copy, please."])
            t.expectEqual(changes.code, 0, changes.out + changes.err)
            // Delivered again by its role's run, which read the person's note: the copy changed, so its approval is of what was before.
            DecisionCircuitSuite.sql(lampd, "UPDATE wakes SET state = 'delivered' WHERE item = 'w' AND state IN ('requested', 'queued', 'held')")
            RequestTargetSuite.write("copy 2", task.folder + "/copy.md")
            inReview()
            let refused = lampd.run(["work", "verdict", "--item", "w", "--approve"])
            t.expect(!(refused.out + refused.err).contains("moved a moment ago"), refused.out + refused.err)
            t.expectEqual(refused.code == 0, task.missing().isEmpty, "\(refused.code) \(refused.out)\(refused.err) missing: \(task.missing())")
            // Approved again on what it is now: the verdict is taken.
            task.approve("copy", as: "c3")
            let approved = lampd.run(["work", "verdict", "--item", "w", "--approve"])
            t.expectEqual(approved.code, 0, approved.out + approved.err)
            t.expectEqual(DecisionCircuitSuite.work(lampd, "w")?.state, .done)
        },

        TestCase("A-A18: a stalled review is in front of the person: section «needs you», amber, To do in the decide group; covered, it is not") { t in
            guard let lampd = AgentAnswerSuite.home(t) else { return }
            // A decided item, as the live sweep had it: news by its kind.
            lampd.run(["item", "new", "--project", "shop", "--kind", "decided", "--title", "The w", "--id", "w"])
            let now = Date()
            try? RequestCircuitSuite.store(lampd)?.write { tx in
                try tx.insert(Engine.Work(item: "w", project: "shop", role: "engineer", state: .inReview, at: now))
                let spec = TaskSpec(id: "e1", adapter: .claude, folder: "/w/shop", instructions: "x")
                try tx.insert(Engine.Execution(id: "e1", item: "w", origin: "auto", status: "ready", spec: spec, createdAt: now, updatedAt: now))
                var run = Engine.Run(execution: "e1", n: 1, state: .succeeded, unit: "u", account: "a", at: now)
                run.endedAt = now
                try tx.insert(run)
                try WorkReviewDesk.handedOver(tx, "w", by: "shop/engineer")
            }
            let paths = RequestCircuitSuite.desk(lampd).paths
            func row() -> RegistroInbox.Row? {
                let state = RegistroStore(paths: paths).state(), now = Date()
                return RegistroInbox(state: state, context: ItemReach.context(paths: paths, state: state, now: now, heartbeat: now)).rows.first { $0.id == "w" }
            }
            t.expectEqual(row()?.section, .needsYou, "stalled")
            t.expectEqual(row()?.mark, .amber)
            t.expectEqual(row()?.place?.kind, ItemAsk.decide.rawValue)
            t.expectEqual(ReviewRuleSuite.card(lampd, "c1", to: "shop/qa").code, 0)
            t.expectEqual(row()?.section, .fyi, "a request looks after it: not the person's yet")
        },
    ])

    // MARK: T-R30: a routine run whose run the person dropped

    static let routineDrop = TestSuite("lampd: recover by itself — a routine's failed run, dropped by the person (T-R30)", [

        TestCase("T-R30: a routine fires, qa's run fails, the person drops its card with the real binary: the held wake is cancelled with why, and the routine run ends failed") { t in
            WorkF.with(t) { p in
                CheckoutSuite.team(p, items: [])
                _ = try? Store.open(p).write { try $0.set(RoleSwitch.name(project: "shop"), to: RoleSwitch.on, by: "check") }
                let clock = RoutineSuite.Clock()
                clock.now = t0
                guard let d = RoutineSuite.desk(t, p, clock), let r = try? RoutineSuite.make(d, role: "qa") else { return t.fail("no routine") }
                let fired = try? d.fire(r.id, key: nil, given: [:], by: "you")
                let round = RoutineRound.live(paths: p, config: LampDConfig.load(p.configFile).config, now: { clock.now })
                _ = try? round.run(now: { clock.now })
                let m = Machine(p)
                m.look(t0 + 1); m.look(t0 + 61)
                guard let qa = m.runs().last(where: { $0.role == "qa" }) else { return t.fail("qa never ran: \(m.said())") }
                _ = m.run(t0 + 70, failure: WorkF.busy)
                m.look(t0 + 100)
                t.expectEqual(try? d.runs(r.id).first?.state, .itemCreated, "it waits for its wake: held, \(m.said())")
                guard let card = m.registro().all.first(where: { $0.isOpen && $0.item.identityKey == "executor:failed:shop/qa" }) else { return t.fail("no card: \(m.registro().all.map(\.item.title))") }
                let dropped = binary(p, ["item", "drop", "--item", card.item.id])
                t.expectEqual(dropped.code, 0, dropped.out)
                t.expectEqual(((try? Store.open(p).read { try $0.record(qa.execution) }) ?? nil)?.status, .dropped)
                let wake = m.wakes().first { $0.reason == WakeReason.routine.rawValue }
                t.expectEqual(wake?.state, .cancelled, "\(m.said())")
                t.expect(wake?.error?.contains("dropped") == true, wake?.error ?? "no reason")
                clock.now = t0 + 200
                _ = try? round.run(now: { clock.now })
                let run = try? d.runs(r.id).first { $0.id == fired?.id }
                t.expectEqual(run?.state, .failed)
                t.expect(run?.error?.contains("cancelled") == true, run?.error ?? "-")
            }
        },
    ])

    // MARK: E-R15 with real processes

    static let promise = TestSuite("lampd: recover by itself — real runs: one that only promises (E-R15), a watchdog filing a bug (A-M14)", [

        TestCase("E-R15: work ceo made and gave to qa, whose runs only promise: continued twice, then said exhausted at once, though the brake would hold a start") { t in
            EngineCircuitSuite.with(t) { c in
                let project = EngineCircuitSuite.project
                let plan = "Next, I will update the order page and then run the tests."
                EngineCircuitSuite.agent(c, [CostCircuit.say(["type": "system", "subtype": "init", "session_id": "11111111-1111-4111-8111-111111111111"]),
                                             CostCircuit.say(["type": "assistant", "session_id": "11111111-1111-4111-8111-111111111111", "message": ["id": "m1", "model": "m", "content": [["type": "text", "text": plan]]] as [String: Any]]),
                                             CostCircuit.say(["type": "result", "subtype": "success", "is_error": false, "result": plan, "session_id": "11111111-1111-4111-8111-111111111111", "total_cost_usd": 0.01,
                                                              "modelUsage": ["claude-sonnet-5": ["inputTokens": 1, "costUSD": 0.01]]] as [String: Any])])
                _ = try Store.open(c.paths).write { tx in
                    try tx.set(RoleSwitch.name(project: project), to: RoleSwitch.on, by: "check")
                    try tx.set(RetrySwitch.name, to: "on", by: "check")
                }
                var item = RegistroItem(id: "pl", kind: .decided, title: "The order page", detail: nil, owner: ItemOwner(project: project, role: "ceo"), account: "", author: "ceo",
                                        source: ItemSource(text: "ceo's", via: "cli"), createdAt: Date())
                item.edition = 1
                try RegistroStore(paths: c.paths).append([RegistroEvent(at: Date(), .created(item))])
                let given = c.lampd(["work", "assign", "--item", "pl", "--to", "qa"])
                t.expectEqual(given.code, 0, given.out + given.err)
                let verdicts = { (try? Store.open(c.paths).read { try $0.query("SELECT verdict FROM recoveryRuns l JOIN runs r ON r.id = l.run WHERE r.role = 'qa' ORDER BY r.createdAt").compactMap { $0["verdict"]?.text } }) ?? [] }
                let qa = { EngineCircuitSuite.runs(c).filter { $0.role == "qa" } }
                for n in 1...3 {
                    EngineCircuitSuite.round(c)
                    guard c.until(120, { if qa().count < n { EngineCircuitSuite.round(c) }; return qa().count >= n && qa()[n - 1].state.isEnded }) else { return t.fail("qa's run \(n) never ended: \(qa().map { "\($0.id) \($0.state.rawValue)" }) \(((try? Store.open(c.paths).read { try $0.all(Engine.Wake.self) }) ?? []).map { "\($0.role) \($0.reason) \($0.state.rawValue) \($0.holdReason ?? "-") \($0.error ?? "-")" }) \(verdicts())") }
                    t.expectEqual(qa()[n - 1].liveness, "plan_only", "run \(n)")
                    // The hour's runs, put an hour back, but not the last: its brake would hold a start.
                    if n < 3 { RecoverySuite.sql(c, "UPDATE runs SET createdAt = ?1, launchedAt = ?1, startedAt = ?1, endedAt = ?1", [RecoverySuite.ago(3700)]) }
                    EngineCircuitSuite.round(c)
                }
                t.expectEqual(verdicts(), ["liveness 1", "liveness 2", "liveness exhausted"], "\(EngineCircuitSuite.wakes(c))")
                let cards = RegistroStore(paths: c.paths).state().all.filter { $0.isOpen && $0.item.source.via == ItemSource.executor && $0.item.kind == .problem }
                t.expectEqual(cards.count, 1, "\(cards.map(\.item.title))")
                t.expectEqual(EngineCircuitSuite.wakes(c).filter { $0.hasPrefix("missing_issue_comment") }, [], "no word asked of it")
            }
        },

        TestCase("A-M14: from inside a real watchdog run, `lampd item bug` as its prompt teaches it files the card apart, with both links") { t in
            EngineCircuitSuite.with(t) { c in
                let project = EngineCircuitSuite.project
                let old = Date().addingTimeInterval(-120)
                let made = [("a", "The shop's release"), ("b", "Its order page")].map { id, title -> RegistroEvent in
                    var item = RegistroItem(id: id, kind: .decided, title: title, detail: nil, owner: ItemOwner(project: project, role: "ceo"), account: "", author: "you",
                                            source: ItemSource(text: title, via: "cli"), createdAt: old)
                    item.edition = 1
                    return RegistroEvent(at: old, .created(item))
                }
                try RegistroStore(paths: c.paths).append(made)
                _ = try Store.open(c.paths, now: { old }).write { tx in
                    try tx.insert(Engine.Work(item: "a", project: project, role: "cto", state: .inProgress, at: old))
                    try tx.insert(Engine.Work(item: "b", project: project, role: "qa", state: .todo, at: old))
                    try tx.link("b", "child_of", "a", by: "check")
                    try tx.set(RoleSwitch.name(project: project), to: RoleSwitch.on, by: "check")
                    try tx.set(RetrySwitch.name, to: "on", by: "check")
                }
                let set = WatchdogCommand.run(paths: c.paths, item: "a", role: "ceo", instructions: nil, clear: false, now: old)
                t.expectEqual(set.code, 0, set.text)
                EngineCircuitSuite.agent(c, ["\"\(c.binary)\" item bug --from b --title 'The order page drops orders after noon' --evidence https://example.com/log/1 --evidence https://example.com/log/2 >> \"\(c.home)/bug.out\" 2>&1",
                                             CostCircuit.ended(1)])
                let reviewed = { (try? Store.open(c.paths).read { try $0.all(Engine.Wake.self, where: "reason = ? AND state = 'delivered'", [.text(WakeReason.watchdogReview.rawValue)]) }.count) ?? 0 }
                guard c.until(90, { EngineCircuitSuite.round(c); return reviewed() > 0 && !EngineCircuitSuite.runs(c).contains { !$0.state.isEnded } }) else {
                    return t.fail("no watchdog run: \(EngineCircuitSuite.wakes(c))")
                }
                let said = (try? String(contentsOfFile: c.home + "/bug.out", encoding: .utf8)) ?? ""
                t.expect(said.contains("filed apart from a"), said)
                let bug = RegistroStore(paths: c.paths).state().all.first { $0.item.title == "The order page drops orders after noon" }
                t.expect(bug?.item.source.via == "watchdog" && bug?.item.detail?.contains("- https://example.com/log/1\n- https://example.com/log/2") == true, "\(String(describing: bug?.item))")
                // In the person's Inbox, as theirs lists a product bug follow-up (red 5, 193e76cd: item show found it, inbox did not).
                // theirs: server/src/routes/issues.ts#resolveTaskWatchdogProductBugFollowUp at dadbc495
                let rows = c.lampd(["inbox"]).out, json = c.lampd(["inbox", "--json"]).out
                t.expect(rows.contains("The order page drops orders after noon"), "in its rows: \(rows)")
                t.expect(json.contains("The order page drops orders after noon") && json.contains(bug?.item.id ?? "?"), "in its JSON: \(json.prefix(800))")
            }
        },
        // Red 8, the live box on 2087e03e: the watchdog was woken, and no verb of its run could open again
        // work a role closed by mistake; only item say went, and the work stayed done.
        // theirs: server/src/routes/issues.ts (a task-watchdog run's scoped grant: transition inside the watched subtree) at dadbc495
        TestCase("E-M6: from inside a real watchdog run, `lampd item reopen` opens again work of the tree it watches, with its words, and wakes its role; work outside the tree is refused") { t in
            EngineCircuitSuite.with(t) { c in
                let project = EngineCircuitSuite.project
                let old = Date().addingTimeInterval(-120)
                let made = [("a", "The shop's release"), ("b", "Its order page"), ("z", "Another piece")].map { id, title -> RegistroEvent in
                    var item = RegistroItem(id: id, kind: .decided, title: title, detail: nil, owner: ItemOwner(project: project, role: "ceo"), account: "", author: "you",
                                            source: ItemSource(text: title, via: "cli"), createdAt: old)
                    item.edition = 1
                    return RegistroEvent(at: old, .created(item))
                }
                try RegistroStore(paths: c.paths).append(made + [RegistroEvent(at: old.addingTimeInterval(1), .resolved(item: "b", by: "qa", result: nil)),
                                                                 RegistroEvent(at: old.addingTimeInterval(1), .resolved(item: "z", by: "qa", result: nil))])
                _ = try Store.open(c.paths, now: { old }).write { tx in
                    try tx.insert(Engine.Work(item: "a", project: project, role: "cto", state: .inProgress, at: old))
                    try tx.insert(Engine.Work(item: "b", project: project, role: "qa", state: .done, at: old))
                    try tx.insert(Engine.Work(item: "z", project: project, role: "qa", state: .done, at: old))
                    try tx.link("b", "child_of", "a", by: "check")
                    try tx.set(RoleSwitch.name(project: project), to: RoleSwitch.on, by: "check")
                    try tx.set(RetrySwitch.name, to: "on", by: "check")
                }
                let set = WatchdogCommand.run(paths: c.paths, item: "a", role: "ceo", instructions: nil, clear: false, now: old)
                t.expectEqual(set.code, 0, set.text)
                EngineCircuitSuite.agent(c, ["\"\(c.binary)\" item reopen --item b --why 'Closed before the page was fixed.' >> \"\(c.home)/reopen.out\" 2>&1",
                                             "\"\(c.binary)\" item reopen --item z >> \"\(c.home)/reopen.out\" 2>&1", CostCircuit.ended(1)])
                let reviewed = { (try? Store.open(c.paths).read { try $0.all(Engine.Wake.self, where: "reason = ? AND state = 'delivered'", [.text(WakeReason.watchdogReview.rawValue)]) }.count) ?? 0 }
                guard c.until(90, { EngineCircuitSuite.round(c); return reviewed() > 0 && !EngineCircuitSuite.runs(c).contains { !$0.state.isEnded } }) else {
                    return t.fail("no watchdog run: \(EngineCircuitSuite.wakes(c))")
                }
                let said = (try? String(contentsOfFile: c.home + "/reopen.out", encoding: .utf8)) ?? ""
                let state = RegistroStore(paths: c.paths).state()
                t.expect(state["b"]?.isOpen == true, "b open again: \(said)")
                t.expect(state["b"]?.thread.contains { $0.message.text == "Closed before the page was fixed." } == true, "with the watchdog's words")
                t.expect(state["z"]?.isOpen == false && said.contains("z is not part of a"), "outside the tree: refused: \(said)")
                let row = try? Store.open(c.paths).read { try $0.get(Engine.Work.self, "b") }
                t.expect(row?.state.isOver == false, "its work is to be done again: \(String(describing: row))")
                let woken = (try? Store.open(c.paths).read { try $0.all(Engine.Wake.self, where: "role = 'qa' AND item = 'b'") }) ?? []
                t.expect(!woken.isEmpty, "its role woken: \(EngineCircuitSuite.wakes(c))")
            }
        },
    ])

    // MARK: work given to a role: its corrective asks reach it

    /// Work pl, made by ceo, given to qa as the Registro says it («core-exec-team/qa», team-qualified),
    /// with retries on and the team's roles running.
    static func given(_ c: CostCircuit, _ body: [String]) throws {
        let project = EngineCircuitSuite.project
        EngineCircuitSuite.agent(c, body)
        _ = try Store.open(c.paths).write { tx in
            try tx.set(RoleSwitch.name(project: project), to: RoleSwitch.on, by: "check")
            try tx.set(RetrySwitch.name, to: "on", by: "check")
        }
        var item = RegistroItem(id: "pl", kind: .decided, title: "The order page", detail: nil, owner: ItemOwner(project: project, role: "ceo"), account: "", author: "ceo",
                                source: ItemSource(text: "ceo's", via: "cli"), createdAt: Date())
        item.edition = 1
        try RegistroStore(paths: c.paths).append([RegistroEvent(at: Date(), .created(item)), RegistroEvent(at: Date(), .given(item: "pl", to: "\(project)/qa"))])
    }

    /// One round, as if a while had passed: what ended an hour back, a role's rest over. Only
    /// once qa's last run has ended by itself: a round while it exits would settle it first.
    static func later(_ c: CostCircuit) {
        RecoverySuite.sql(c, "UPDATE runs SET createdAt = ?1, launchedAt = ?1, startedAt = ?1, endedAt = ?1 WHERE endedAt IS NOT NULL", [RecoverySuite.ago(3700)])
        RecoverySuite.sql(c, "UPDATE wakes SET holdUntil = ?, requestedAt = ? WHERE state = 'held' AND holdReason IN ('min_interval', 'gathering', 'cooldown')", [RecoverySuite.ago(1), RecoverySuite.ago(600)])
        EngineCircuitSuite.round(c)
    }

    static func qaWakes(_ c: CostCircuit) -> [String] {
        ((try? Store.open(c.paths).read { try $0.all(Engine.Wake.self, where: "role = 'qa'", order: "requestedAt, rowid") }) ?? []).map { "\($0.reason) \($0.state.rawValue)\($0.holdReason.map { "(\($0))" } ?? "")\($0.error.map { " (\($0))" } ?? "")" }
    }

    static let givenWork = TestSuite("lampd: recover by itself — work given to a role, with real processes: what it is asked reaches it (E-R17, A-M08)", [
        TestCase("E-W25: a busy routine never starves work given to its role: the work waited first, so the next slot is its, and the routine's run comes after (theirs: oldest first)") { t in
            EngineCircuitSuite.with(t) { c in
                RoutineCircuitSuite.slow(c)
                _ = try Store.open(c.paths).write { tx in
                    try tx.set(RoleSwitch.name(project: EngineCircuitSuite.project), to: RoleSwitch.on, by: "check")
                    try tx.set(RetrySwitch.name, to: "on", by: "check")
                }
                let d = try RoutineCircuitSuite.desk(c)
                let r = try d.create(project: EngineCircuitSuite.project, title: "Sitemap check", text: "Look at the sitemap.", role: "qa", catchUp: .skip, inputs: RoutineInputs(), by: "you")
                _ = try d.update(r.id, base: nil, RoutineCircuitSuite.busy(.alwaysEnqueue), asker: .person)
                try d.turn(true, by: .person)
                let qa = { EngineCircuitSuite.runs(c).filter { $0.role == "qa" } }
                // The routine's first run is going when the work is given.
                _ = try d.fire(r.id, key: nil, source: .schedule, by: "lampd")
                t.expect(c.until(30) { EngineCircuitSuite.round(c); return qa().contains { $0.startedAt != nil } }, "the routine's run: \(qa().map(\.state)) \(qaWakes(c))")
                var item = RegistroItem(id: "pl", kind: .decided, title: "The order page", detail: nil, owner: ItemOwner(project: EngineCircuitSuite.project, role: "ceo"), account: "",
                                        author: "ceo", source: ItemSource(text: "ceo's", via: "cli"), createdAt: Date())
                item.edition = 1
                try RegistroStore(paths: c.paths).append([RegistroEvent(at: Date(), .created(item)), RegistroEvent(at: Date(), .given(item: "pl", to: "\(EngineCircuitSuite.project)/qa"))])
                EngineCircuitSuite.round(c)
                // The clock rings again while it works: the routine's next run waits too, asked after the work.
                sleep(1)
                _ = try d.fire(r.id, key: nil, source: .schedule, by: "lampd")
                EngineCircuitSuite.round(c)
                _ = FileManager.default.createFile(atPath: c.home + "/go", contents: Data())
                t.expect(c.until(30) { EngineCircuitSuite.round(c); return qa().first?.state.isEnded == true }, "the first run ends: \(qa().map(\.state))")
                try? FileManager.default.removeItem(atPath: c.home + "/go")
                // The spacing of starts by itself is over; what waits keeps its order.
                RecoverySuite.sql(c, "UPDATE runs SET launchedAt = ?1, startedAt = ?1 WHERE startedAt IS NOT NULL", [RecoverySuite.ago(600)])
                RecoverySuite.sql(c, "UPDATE wakes SET holdUntil = ? WHERE state = 'held'", [RecoverySuite.ago(1)])
                t.expect(c.until(30) { EngineCircuitSuite.round(c); return qa().count >= 2 }, "a second run: \(qa().map(\.state)) \(qaWakes(c))")
                let second = qa().dropFirst().first
                let took = ((try? Store.open(c.paths).read { try $0.all(Engine.Wake.self, where: "run = ?", [.text(second?.id ?? "")]) }) ?? []).map(\.reason)
                t.expect(took.contains(WakeReason.assigned.rawValue), "the next slot is the work's, not the routine's: \(took) \(qaWakes(c))")
                t.expect(!took.contains(WakeReason.routine.rawValue), "the routine's run comes after: \(took)")
                _ = FileManager.default.createFile(atPath: c.home + "/go", contents: Data())
            }
        },

        TestCase("E-R17: given to qa, whose run ends without a word: «word asked» wakes qa and its run is asked, never cancelled as somebody else's") { t in
            EngineCircuitSuite.with(t) { c in
                try given(c, [CostCircuit.ended(1)])
                let qa = { EngineCircuitSuite.runs(c).filter { $0.role == "qa" } }
                guard c.until(120, { if qa().last?.state.isEnded ?? true { later(c) }; return qa().count >= 2 && qa()[1].state.isEnded }) else { return t.fail("never asked again: \(qaWakes(c))") }
                t.expectEqual(qaWakes(c).prefix(2).map { $0 }, ["issue_assigned delivered", "missing_issue_comment delivered"])
            }
        },

        TestCase("A-M08: given to qa, whose run says its word and leaves the work in progress: the handoff, or its word asked, wakes qa and its run is asked, never cancelled as somebody else's") { t in
            EngineCircuitSuite.with(t) { c in
                // Its word, and it ends only once the Registro has it (under load the write can land after the end).
                try given(c, ["\"\(c.binary)\" item new --kind decided --project \(EngineCircuitSuite.project) --role qa --title 'The order page: half of it done' --id pl-half >> \"\(c.home)/say.out\" 2>&1",
                              "for i in $(seq 50); do \"\(c.binary)\" item show --item pl-half > /dev/null 2>&1 && break; sleep 0.2; done", CostCircuit.ended(1)])
                let qa = { EngineCircuitSuite.runs(c).filter { $0.role == "qa" } }
                guard c.until(120, { if qa().last?.state.isEnded ?? true { later(c) }; return qa().count >= 2 && qa()[1].state.isEnded }) else {
                    let seen = (try? Store.open(c.paths).read { tx in
                        (try tx.query("SELECT run, verdict FROM recoveryRuns").compactMap { "\($0["run"]?.text ?? "") \($0["verdict"]?.text ?? "")" }, try tx.query("SELECT run, kind FROM runEvents WHERE kind = 'work.progress'").count)
                    }).map { "\($0.0) progress \($0.1)" } ?? "-"
                    let note = RegistroStore(paths: c.paths).state()["pl"].map { "\($0.wroteBackAt.map { "\($0)" } ?? "no word back")" } ?? "no pl"
                    return t.fail("never asked again: \(qaWakes(c)) \(seen) \(note) \((try? String(contentsOfFile: c.home + "/say.out", encoding: .utf8)) ?? "")")
                }
                let pl = RegistroStore(paths: c.paths).state()["pl"]
                // Its word is the run's when the Registro holds it at the run's end; under load it can
                // land after (1 in 4, the lane's runs), and then its word is asked instead. Either way the
                // ask reaches qa and is delivered: never cancelled as somebody else's.
                let asked = qaWakes(c).prefix(2).map { $0 }
                t.expect(asked.first == "issue_assigned delivered" && ["finish_successful_run_handoff delivered", "missing_issue_comment delivered"].contains(asked.last ?? ""),
                         "\(asked) \(pl.map { "\($0.wroteBackAt.map { "\($0)" } ?? "-")" } ?? "")")
            }
        },
        // Red 13, the live box on 193e76cd: writer said four words from its run with item say and left the work
        // in progress; «word asked», then «word exhausted». Its comment is its word, as theirs' run-authored comment.
        TestCase("A-M08, red 13: given to qa, whose run only comments on its work (item say) and leaves it in progress: its word is said, the handoff is asked; the comment is qa's") { t in
            EngineCircuitSuite.with(t) { c in
                try given(c, ["\"\(c.binary)\" item say --item pl --text 'Half of it is done; the rest tomorrow.' >> \"\(c.home)/say.out\" 2>&1", CostCircuit.ended(1)])
                let qa = { EngineCircuitSuite.runs(c).filter { $0.role == "qa" } }
                guard c.until(120, { if qa().last?.state.isEnded ?? true { later(c) }; return qa().count >= 2 && qa()[1].state.isEnded }) else {
                    return t.fail("never asked again: \(qaWakes(c)) \((try? String(contentsOfFile: c.home + "/say.out", encoding: .utf8)) ?? "")")
                }
                t.expectEqual(qaWakes(c).prefix(2).map { $0 }, ["issue_assigned delivered", "finish_successful_run_handoff delivered"])
                let said = RegistroStore(paths: c.paths).state()["pl"]?.thread.first { $0.message.text.hasPrefix("Half of it") }?.message
                t.expectEqual(said?.name, "qa", "the comment is its role's: \(String(describing: said))")
            }
        },

        // The live box on dc072100: qa's run called `lampd item resolve` (exit 0); the Registro kept it
        // resolved by «agent», not by qa, so the fold never took the run as its closer and it went on
        // for eight minutes, its cause empty. A run's word on an item is its role's, whatever the verb.
        TestCase("E-M3, red 13's family: qa's run resolves its work with `lampd item resolve` and stays quiet: resolved by qa, its closer, folded at once") { t in
            EngineCircuitSuite.with(t) { c in
                try given(c, ["\"\(c.binary)\" item resolve --item pl --result 'It is done.' >> \"\(c.home)/resolve.out\" 2>&1", "sleep 20", CostCircuit.ended(1)])
                let qa = { EngineCircuitSuite.runs(c).filter { $0.role == "qa" } }
                let resolved = c.until(90) {
                    if qa().isEmpty { EngineCircuitSuite.round(c) }
                    return RegistroStore(paths: c.paths).state()["pl"]?.isOpen == false && qa().first?.state == .running
                }
                guard resolved, let run = qa().first, let entry = RegistroStore(paths: c.paths).state()["pl"] else {
                    return t.fail("never resolved while it ran: \(qaWakes(c)) \((try? String(contentsOfFile: c.home + "/resolve.out", encoding: .utf8)) ?? "")")
                }
                t.expectEqual(entry.settledBy, "qa", "signed by its role")
                t.expect(TaskExecutor.closedBy(run, entry), "the run is its closer")
                var ex = ExecutorSuite.executor(c.paths, ExecutorSuite.FakeLauncher(paths: c.paths))
                ex.cleanup = RecoverLaneSuite.cleanup(RecoverLaneSuite.Box([]))
                t.expectEqual(ex.foldSilent(try Store.open(c.paths), now: Date().addingTimeInterval(400)).folded, 1)
                let row = try Store.open(c.paths).read { try $0.get(Engine.Run.self, run.id) }
                t.expectEqual(row?.state, .succeeded); t.expectEqual(row?.cause, "source_resolved")
            }
        },

        // The collaudo on dc072100, retries off: the person answered dev's question («Blue.») and dev's
        // person_answered wake was held min_interval, its run started 91 s later, under the spacing of
        // starts by itself. D329: the person's answer never waits on that spacing, nor on the cap.
        TestCase("D329: a role that has just run, the person answers its question: the role starts at once, never held by the spacing of starts by itself") { t in
            EngineCircuitSuite.with(t) { c in
                try given(c, [CostCircuit.ended(1)])
                let qa = { EngineCircuitSuite.runs(c).filter { $0.role == "qa" } }
                guard c.until(90, { if qa().isEmpty { EngineCircuitSuite.round(c) }; return qa().first?.state.isEnded == true }) else { return t.fail("qa never ran: \(qaWakes(c))") }
                let card = RegistroItem(id: "q1", kind: .question, title: "Which colour?", owner: ItemOwner(project: EngineCircuitSuite.project, role: "qa"), account: "", author: "qa",
                                        source: ItemSource(text: "qa's", via: "lampd item"), createdAt: Date())
                try RegistroStore(paths: c.paths).append([RegistroEvent(at: Date(), .created(card))])
                let answered = c.lampd(["item", "answer", "--item", "q1", "--text", "Blue.", "--device", "mac"])
                t.expectEqual(answered.code, 0, answered.out + answered.err)
                let asked = Date()
                let went = c.until(30) { EngineCircuitSuite.round(c); return qa().count >= 2 }
                let q1 = RegistroStore(paths: c.paths).state()["q1"]
                t.expect(went, "the person's answer started qa at once: \(qaWakes(c)) all: \(EngineCircuitSuite.wakes(c)) q1 open \(String(describing: q1?.isOpen)) closed \(String(describing: q1?.closed)) runs \(EngineCircuitSuite.runs(c).map { "\($0.role ?? "-") \($0.state.rawValue)" })")
                if let second = qa().dropFirst().first { t.expect((second.createdAt).timeIntervalSince(asked) < 30, "\(second.createdAt.timeIntervalSince(asked)) s") }
                t.expect(!qaWakes(c).contains { $0.contains("person_answered") && $0.contains("min_interval") }, "\(qaWakes(c))")
            }
        },
    ])

    // MARK: E-R4…R7: what the sweep took up, said

    static let sweepSaid = TestSuite("lampd: recover by itself — what the sweep took up, in `lampd retries` (E-R4…R7)", [

        TestCase("E-R4, E-R6: work of qa's with no path is claimed and woken, and `lampd retries` says it: the hour's count, the item, why, the try and how it went") { t in
            WorkF.with(t) { p in
                let m = RecoverySuite.on(p)
                RecoverySuite.problem(p, "p1", at: t0 - 600)
                RecoverySuite.round(m, t0)
                t.expectEqual(RecoverySuite.claims(m), ["p1 no_pending_path queued"])
                let said = RetriesCommand.run(paths: p, verb: nil, now: t0 + 10).text
                t.expect(said.contains("Taken up by itself in the last hour: 1"), said)
                t.expect(said.contains("- p1 (qa): no_pending_path, try 1, queued — Continued by itself"), said)
            }
        },
    ])

    // MARK: E-R18's ladder for the word asked for, its pace, and D410

    /// qa's run on a ended well and left no word: asked for it; that ask's run fails. The moment it failed.
    static func wordAskFailed(_ s: WorkWakesSuite.Team, item: String = "a") -> Date {
        _ = s.person(["assign", "--item", item, "--to", "qa"]); s.look(1)
        _ = s.m.run(s.now + 5, text: "Looked.")
        s.look(400); s.look(400)
        _ = s.runAll(failure: #"{"category":"other","detail":"it broke while writing the word","resetsAt":null}"#)
        return s.now + 5
    }

    static func wordAsks(_ s: WorkWakesSuite.Team) -> [Engine.Wake] { s.m.wakes().filter { $0.reason == WakeReason.missingComment.rawValue && $0.item == "a" } }

    static let ladder = TestSuite("lampd: recover by itself — a corrective run that fails, on the repair ladder (E-R18, D410)", [

        // The live sweep's red (b2 on 2087e03e): its run left no word, the run asked for one failed, and it went to «Press Retry» at once.
        TestCase("E-R18: a corrective run asked for a word that fails is asked again a minute later, the same role; not handed to the person at once") { t in
            WorkWakesSuite.with(t) { s in
                RecoveryDesk.allowance = TaskExecutor.recoveryAllowance(brakes: Set(RetrySwitch.Brake.allCases))
                _ = wordAskFailed(s)
                t.expectEqual(wordAsks(s).count, 1, "\(s.wakes())")
                for _ in 0..<20 where wordAsks(s).count < 2 { s.look(60) }
                let again = wordAsks(s).dropFirst().first
                t.expectEqual(again?.role, "qa", "asked again: \(s.wakes()) \(s.runs())")
                if let until = again?.holdUntil, let at = again?.requestedAt { t.expect((60...66).contains(until.timeIntervalSince(at)), "\(until.timeIntervalSince(at))") }
                else { t.fail("not held on the ladder: \(String(describing: again))") }
                let cards = try Store.open(s.p).read { try RecoveryDesk.actions($0, "item = 'a' AND state IN ('active', 'escalated')") }
                t.expectEqual(cards.map(\.cause.rawValue), [], "nothing for the person yet")
            }
        },

        // theirs: server/src/services/recovery/service.ts#reconcileDispositionRepair at dadbc495 (its own ladder; continuationAllowance spaces only the assigned-work sweep's)
        TestCase("E-R18, E-R6: an ask of the ladder starts on the ladder's step, a minute after; the 2, 4, 8, 15 minutes of a repair's spacing are not added to it") { t in
            WorkWakesSuite.with(t) { s in
                RecoveryDesk.allowance = TaskExecutor.recoveryAllowance(brakes: Set(RetrySwitch.Brake.allCases))
                let failed = wordAskFailed(s)
                func asked() -> Bool { s.m.runs().contains { $0.role == "qa" && $0.state == .launched } }
                for _ in 0..<40 where !asked() { s.look(10) }
                t.expect(asked(), "launched: \(s.runs()) \(s.wakes())")
                // The ladder's minute, then the role's own two minutes since its last start (WakeBrake.minInterval,
                // ours and older than the ladder): 115 s here. A repair's spacing on top gave 295 s.
                t.expect(s.now.timeIntervalSince(failed) < 125, "on the ladder's step, not a repair's spacing: \(s.now.timeIntervalSince(failed)) s \(s.wakes())")
            }
        },

        // The live box on dc072100 (A-M08): the person wrote m08d and gave it to dev; dev's run said four words
        // (item say) and left it in progress: «ended well», nothing asked, read as the person's own item. Theirs:
        // assigned to an agent, no assigneeUserId: the item is the role's, and its disposition is asked for.
        // theirs: server/src/services/recovery/successful-run-handoff.ts#decideSuccessfulRunHandoff (issue.assigneeUserId) at dadbc495
        TestCase("A-M08: the person's item given to qa, whose run says words and leaves it in progress: its disposition is asked, the same role") { t in
            WorkWakesSuite.with(t) { s in
                RecoveryDesk.allowance = TaskExecutor.recoveryAllowance(brakes: Set(RetrySwitch.Brake.allCases))
                TeamSuite.write(s.p, ["new", "--kind", "decided", "--project", "shop", "--title", "A run with a word and no next step", "--id", "m"], at: s.now)
                _ = s.person(["assign", "--item", "m", "--to", "qa"]); s.look(1)
                guard let run = s.m.runs().last(where: { $0.role == "qa" && $0.state == .launched }) else { return t.fail("qa's run: \(s.runs()) \(s.wakes())") }
                let at = s.now
                _ = s.runAll(during: { TaskExecutor.saidBy(paths: s.p, run: run.id, item: "m", now: at) })
                s.look(400); s.look(400)
                let handoff = s.m.wakes().filter { $0.reason == WakeReason.successHandoff.rawValue && $0.item == "m" }
                t.expectEqual(handoff.map(\.role), ["qa"], "its disposition asked: \(s.wakes()) \(s.runs()) \((try? Store.open(s.p).read { tx in (try tx.query("SELECT run, verdict FROM recoveryRuns").compactMap { "\($0["run"]?.text ?? "") \($0["verdict"]?.text ?? "")" }, try tx.query("SELECT item, state FROM work").map { "\($0["item"]?.text ?? "") \($0["state"]?.text ?? "")" }) }).map { "\($0)" } ?? "")")
            }
        },

        // The live box on dc072100: dev, asked for its word, said four words (item say) and left the work in
        // progress; «ended well», nothing asked. Theirs: the asked run that commented is «satisfied», not
        // retry_exhausted, so its disposition is still asked for.
        // theirs: server/src/services/heartbeat/run-lifecycle.ts (issueCommentStatus satisfied) at dadbc495
        // theirs: server/src/services/recovery/successful-run-handoff.ts#decideSuccessfulRunHandoff at dadbc495
        TestCase("A-M08: its word asked, the run asked says it (item say) and leaves the work in progress: its disposition is asked, the same role") { t in
            WorkWakesSuite.with(t) { s in
                RecoveryDesk.allowance = TaskExecutor.recoveryAllowance(brakes: Set(RetrySwitch.Brake.allCases))
                _ = s.person(["assign", "--item", "a", "--to", "qa"]); s.look(1)
                _ = s.m.run(s.now + 5, text: "Looked.")
                s.look(400); s.look(400)
                t.expectEqual(wordAsks(s).count, 1, "\(s.wakes())")
                guard let asked = s.m.runs().last(where: { $0.role == "qa" && $0.state == .launched }) else { return t.fail("the word's run: \(s.runs()) \(s.wakes())") }
                let at = s.now
                _ = s.runAll(during: { TaskExecutor.saidBy(paths: s.p, run: asked.id, item: "a", now: at) })
                for _ in 0..<4 { s.look(60) }
                let handoff = s.m.wakes().filter { $0.reason == WakeReason.successHandoff.rawValue && $0.item == "a" }
                t.expectEqual(handoff.map(\.role), ["qa"], "its disposition asked: \(s.wakes()) \(s.runs()) \((try? Store.open(s.p).read { tx in (try tx.query("SELECT run, verdict FROM recoveryRuns").compactMap { "\($0["run"]?.text ?? "") \($0["verdict"]?.text ?? "")" }, try tx.query("SELECT item, state FROM work").map { "\($0["item"]?.text ?? "") \($0["state"]?.text ?? "")" }) }).map { "\($0)" } ?? "")")
            }
        },

        // The live box on 32d5c643: the run asked for its word failed, was asked again, failed 2 minutes on, and then
        // nothing for 14 minutes; both failures read «handoff repaired». Theirs: five attempts, then the person.
        // theirs: server/src/services/recovery/disposition-repair.ts#DISPOSITION_REPAIR_MAX_ATTEMPTS at dadbc495
        TestCase("E-R18: every corrective run fails: asked again on each step of the ladder, five tries in all, then given to the person; never stuck after the second") { t in
            WorkWakesSuite.with(t) { s in
                RecoveryDesk.allowance = TaskExecutor.recoveryAllowance(brakes: Set(RetrySwitch.Brake.allCases))
                _ = wordAskFailed(s)
                for _ in 0..<60 { s.look(60); _ = s.runAll(failure: #"{"category":"other","detail":"it broke while writing the word","resetsAt":null}"#) }
                let cards = try Store.open(s.p).read { try RecoveryDesk.actions($0, "item = 'a' AND state IN ('active', 'escalated')") }
                t.expectEqual(wordAsks(s).count, DispositionRepair.attempts, "the word asked, then the ladder's tries: \(s.wakes()) \(s.runs())")
                t.expectEqual(cards.count, 1, "then the person: \(cards.map(\.cause.rawValue)) \(s.runs())")
            }
        },

        // The live box on b17a0c1e: the five tries spent and the card out, the person gave dev another piece of work;
        // e18's held asks rode its wake and ran twice more. Theirs: a wakeup request is over with its run; spent, nothing of it stands.
        TestCase("E-R18: the ladder spent and the person told, its asks are over: the person's word on another item does not carry them") { t in
            WorkWakesSuite.with(t) { s in
                RecoveryDesk.allowance = TaskExecutor.recoveryAllowance(brakes: Set(RetrySwitch.Brake.allCases))
                _ = wordAskFailed(s)
                for _ in 0..<60 { s.look(60); _ = s.runAll(failure: #"{"category":"other","detail":"it broke while writing the word","resetsAt":null}"#) }
                let cards = try Store.open(s.p).read { try RecoveryDesk.actions($0, "item = 'a' AND state IN ('active', 'escalated')") }
                t.expectEqual(cards.count, 1, "the person told: \(s.runs())")
                let open = wordAsks(s).filter { !$0.state.isOver }
                t.expectEqual(open.map(\.state.rawValue), [], "nothing of the ladder stands")
                _ = s.person(["assign", "--item", "b", "--to", "qa"]); s.look(1)
                let carried = try Store.open(s.p).read { tx in try s.m.runs().filter { $0.role == "qa" && $0.state == .launched }.flatMap { try WakeDesk.wakes(tx, of: $0.id, [.queued, .claimed]) }.map { "\($0.reason):\($0.item ?? "-")" } }
                t.expect(!carried.contains { $0.hasSuffix(":a") }, "only b's: \(carried)")
            }
        },

        // The live box on d1054c7c: dev's no-word card for e18 was written again for w25, and its «task resume» named w25 alone.
        // Theirs: one recovery per source issue and cause; a newer run of the same agent on the same task hides the older.
        TestCase("A-A16, E-R18: two pieces of work of one role, each ladder spent: a card each, and each resumes its own task") { t in
            WorkWakesSuite.with(t) { s in
                RecoveryDesk.allowance = TaskExecutor.recoveryAllowance(brakes: Set(RetrySwitch.Brake.allCases))
                let broke = #"{"category":"other","detail":"it broke while writing the word","resetsAt":null}"#
                for item in ["a", "b"] {
                    _ = wordAskFailed(s, item: item)
                    for _ in 0..<60 { s.look(60); _ = s.runAll(failure: broke) }
                }
                let cards = s.m.registro().all.filter { $0.isOpen && $0.item.identityKey?.hasPrefix("executor:failed:shop/qa") == true }
                // Its task is in its id, `failed-<task>-<second>`: its words name no command (item 56).
                let resumed = cards.compactMap { card -> String? in
                    guard card.item.id.hasPrefix("failed-"), let dash = card.item.id.lastIndex(of: "-") else { return nil }
                    return String(card.item.id[card.item.id.index(card.item.id.startIndex, offsetBy: "failed-".count)..<dash])
                }
                t.expect(cards.allSatisfy { !($0.item.detail ?? "").contains("lampd ") }, "no command for the person to type")
                let items = try Store.open(s.p).read { tx in try resumed.map { try tx.record($0)?.item ?? "-" } }
                t.expectEqual(Set(items), ["a", "b"], "a card for each, each its own: \(cards.map { "\($0.item.identityKey ?? "-") \($0.item.detail ?? "-")" })")
            }
        },

        TestCase("D410: retries off, a corrective run that fails is not asked again by itself; the person's word on it still goes at once") { t in
            WorkWakesSuite.with(t) { s in
                RecoveryDesk.allowance = TaskExecutor.recoveryAllowance(brakes: Set(RetrySwitch.Brake.allCases))
                _ = s.person(["assign", "--item", "a", "--to", "qa"]); s.look(1)
                _ = s.m.run(s.now + 5, text: "Looked.")
                s.look(400); s.look(400)
                t.expectEqual(wordAsks(s).count, 1, "\(s.wakes())")
                s.put(RetrySwitch.name, "off")
                _ = s.runAll(failure: #"{"category":"other","detail":"it broke while writing the word","resetsAt":null}"#)
                for _ in 0..<20 { s.look(60) }
                t.expectEqual(wordAsks(s).count, 1, "not asked again: \(s.wakes())")
                t.expect(!s.m.runs().contains { $0.role == "qa" && $0.state == .launched }, "nothing started by itself: \(s.runs())")
                let at = s.now
                try RegistroStore(paths: s.p).append([RegistroEvent(at: at, .said(item: "a", message: ItemMessage(id: "m-you-9", by: "you", text: "Say where it stands.", at: at), back: nil))])
                for _ in 0..<6 where !s.m.runs().contains(where: { $0.role == "qa" && $0.state == .launched }) { s.look(10) }
                t.expect(s.m.runs().contains { $0.role == "qa" && $0.state == .launched }, "the person's word goes: \(s.runs()) \(s.wakes())")
            }
        },
    ])
}
