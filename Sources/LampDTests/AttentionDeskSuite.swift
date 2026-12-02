import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// What a run's life leaves the person, over the engine (A-A16, A-A19, A-A21).
enum AttentionDeskSuite {

    static let t0 = WorkF.t0
    typealias Machine = WorkF.Machine
    static func cards(_ m: Machine, _ prefix: String) -> [RegistroState.Entry] { m.registro().all.filter { $0.isOpen && ($0.item.identityKey?.hasPrefix(prefix) ?? false) } }

    static let suite = TestSuite("lampd: what a run's life leaves the person", [

        // theirs: server/src/__tests__/attention-service-confirmations.test.ts › attention service: failed runs and confirmations › suppresses failed-run attention after a newer run for the same issue
        // theirs: server/src/__tests__/attention-service-confirmations.test.ts › attention service: failed runs and confirmations › hides a failed run only after a newer run of the same agent on the same issue or task
        TestCase("A-A16: a task fails three times: one card, with the step that tries it again; a newer run takes it away; another task's run does not") { t in
            WorkF.with(t) { p in
                let m = RetrySuite.machine(p)
                RetrySuite.taskFailed(p, m, "t1", failure: WorkF.busy)
                m.executor.dispatchDue(now: t0 + 35, enabled: []); _ = m.run(t0 + 36, failure: WorkF.busy)
                m.executor.dispatchDue(now: t0 + 100, enabled: []); _ = m.run(t0 + 101, failure: WorkF.busy)
                let card = cards(m, AttentionDesk.failedPrefix)
                t.expectEqual(card.count, 1); t.expectEqual(card.first?.item.step, AttentionDesk.retryStep("t1"))
                _ = m.executor.start(RunSuite.spec(p, "other"), origin: .person, now: t0 + 200)
                _ = m.executor.claim(id: "other", run: 1, now: t0 + 201)
                m.executor.dispatchDue(now: t0 + 202, enabled: [])
                t.expectEqual(cards(m, AttentionDesk.failedPrefix).count, 1, "another task's run")
                guard case .started = m.executor.retry(.init(execution: "t1"), now: t0 + 300) else { return t.fail("the step does not work") }
                _ = m.executor.claim(id: "t1", run: 4, now: t0 + 301)
                m.executor.dispatchDue(now: t0 + 302, enabled: [])
                t.expectEqual(cards(m, AttentionDesk.failedPrefix).count, 0, "the newer run is the answer now")
                let closed = m.registro().all.first { $0.item.identityKey == "executor:failed:t1" }
                t.expectEqual(closed?.closed?.reason, .recovered); t.expectEqual(closed?.closedBy, AttentionDesk.newerRun)
            }
        },

        // theirs: server/src/__tests__/attention-current-cards.test.ts › attention current cards (PAP-749 task 2a) › keeps unresolved ownership recovery visible when a task is %s
        TestCase("A-A19: a run nobody can prove ended: one card that says so with what to do; it stays while nothing is done, and goes when it is resumed") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                _ = m.executor.start(RunSuite.spec(p), origin: .person, now: t0)
                _ = m.executor.claim(id: "t1", run: 1, now: t0 + 1)
                m.control.states["lampboard-task-t1"] = .unknown
                m.executor.reap(now: t0 + 1 + TaskExecutor.lostLimit(TaskRunner.defaultDeadline) + 10)
                let at = t0 + TaskExecutor.lostLimit(TaskRunner.defaultDeadline) + 20
                m.executor.dispatchDue(now: at, enabled: [])
                let card = cards(m, AttentionDesk.failedPrefix)
                t.expectEqual(card.count, 1); t.expect(card.first?.item.detail?.contains("lampd task resume --id t1") == true, card.first?.item.detail ?? "")
                t.expectEqual(card.first?.item.step, "lampd task resume --id t1", "«Go on from there» runs it")
                m.executor.dispatchDue(now: at + 3600, enabled: [])
                t.expectEqual(cards(m, AttentionDesk.failedPrefix).count, 1, "nothing done, it stays")
                _ = m.executor.resume(id: "t1", now: at + 3700)
                _ = m.executor.claim(id: "t1", run: 2, now: at + 3701)
                m.executor.dispatchDue(now: at + 3702, enabled: [])
                t.expectEqual(cards(m, AttentionDesk.failedPrefix).count, 0)
            }
        },

        // theirs: server/src/__tests__/attention-current-cards.test.ts › attention current cards (PAP-749 task 2a) › clears an agent's last provider error when the task finishes without another run
        TestCase("A-A21: a role in error: one card with its reason; a new reason is a new card; gone when it is well") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                func set(_ error: String?, _ s: Double) throws {
                    try Store.open(p).write { tx in
                        var role = try tx.get(Engine.Role.self, "shop/qa") ?? Engine.Role(project: "shop", role: "qa", state: .ready, at: t0)
                        role.error = error
                        try tx.save(role)
                    }
                    m.executor.dispatchDue(now: t0 + s, enabled: [])
                }
                try set("its command is not there: /opt/qa/run", 10)
                try set("its command is not there: /opt/qa/run", 20)
                t.expectEqual(cards(m, AttentionDesk.rolePrefix).map { $0.item.detail ?? "" }, ["its command is not there: /opt/qa/run"])
                t.expectEqual(cards(m, AttentionDesk.rolePrefix).first?.item.step, "lampd role clear --project shop --role qa", "its step is Paperclip's clear-error (T-L20)")
                try set("its folder is gone", 30)
                t.expectEqual(cards(m, AttentionDesk.rolePrefix).map { $0.item.detail ?? "" }, ["its folder is gone"])
                try set(nil, 40)
                t.expectEqual(cards(m, AttentionDesk.rolePrefix).count, 0)
            }
        },

        TestCase("A-A17, the circuit: QA waits on the engineer, who waits on what nobody runs: one card, holds 2; a run on the leaf takes it away; a table not there is said") { t in
            WorkF.with(t) { p in
                let m = Machine(p)
                let store = try Store.open(p)
                func look(_ s: Double) { m.executor.dispatchDue(now: t0 + s, enabled: []) }
                func cards() -> [RegistroState.Entry] { m.registro().all.filter { $0.isOpen && ($0.item.identityKey?.hasPrefix(AttentionDesk.blockerPrefix) ?? false) } }
                try store.write { tx in
                    for (item, state, role) in [("qa-1", WorkState.blocked, "qa"), ("eng-1", .blocked, "eng"), ("leaf-1", .todo, nil)] as [(String, WorkState, String?)] {
                        try tx.insert(Engine.Work(item: item, project: "shop", role: role, state: state, at: t0))
                    }
                }
                look(10)
                // Where the store has part C's and lane requests' tables already (p-base), there is nothing to say of them.
                let there = try store.read { try $0.query("SELECT name FROM sqlite_master WHERE type = 'table' AND name IN ('workLinks', 'workWaits')").count }
                if there < 2 {
                    t.expect(cards().first?.item.detail?.contains("could not be read") == true, "neither table is here yet: said, not taken for nothing")
                } else {
                    t.expect(cards().allSatisfy { $0.item.detail?.contains("could not be read") != true }, "both tables are here: nothing is said of them")
                }
                // Part C's step 27 and lane requests' step 66, as they are written there.
                try store.write { tx in
                    try tx.query("CREATE TABLE IF NOT EXISTS workLinks (item TEXT NOT NULL, kind TEXT NOT NULL CHECK (kind IN ('blocked_by', 'child_of')), other TEXT NOT NULL, by TEXT NOT NULL, at TEXT NOT NULL, PRIMARY KEY (item, kind, other), CHECK (item <> other)) STRICT")
                    try tx.query("CREATE TABLE IF NOT EXISTS workWaits (item TEXT NOT NULL, waitsFor TEXT NOT NULL, PRIMARY KEY (item, waitsFor)) STRICT")
                    try tx.query("INSERT INTO workLinks VALUES ('qa-1', 'blocked_by', 'eng-1', 'qa', ?)", [.text(EngineRowCodec.stamp(t0))])
                    try tx.query("INSERT INTO workWaits VALUES ('eng-1', 'leaf-1')")
                }
                look(20)
                t.expectEqual(cards().map(\.item.identityKey), [AttentionDesk.blockerPrefix + "leaf-1"])
                t.expect(cards().first?.item.title.hasSuffix("holds 2 pieces of work") == true, cards().first?.item.title ?? "none")
                look(30)
                t.expectEqual(cards().count, 1, "one, at every look")
                // The leaf is taken up: a run of its own.
                _ = m.executor.start(RunSuite.spec(p, "leafrun"), origin: .person, now: t0 + 40)
                try store.write { tx in
                    guard var leaf = try tx.get(Engine.Work.self, "leaf-1") else { return }
                    leaf.run = "leafrun#1"
                    try tx.save(leaf)
                }
                look(50)
                t.expectEqual(cards().count, 0, "something is on it now")
            }
        },

        // theirs: server/src/__tests__/attention-service-confirmations.test.ts › attention service: failed runs and confirmations › shows only the newest pending confirmation per issue and kind
        TestCase("A-A23 in lampd's Inbox: an agent asks again: only the newest shows; answered, the older stays out; another addressee's is its own") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                for (id, at) in [("c-old", 0.0), ("c-new", 10.0), ("c-other", 5.0)] {
                    // A project of no team: its questions are the person's own.
                    TeamSuite.write(p, ["new", "--kind", "question", "--project", "solo", "--role", "qa", "--title", "Ship \(id)?", "--id", id], at: t0 + at)
                }
                try Store.open(p).write { tx in
                    for (id, at, to) in [("c-old", 0.0, "you"), ("c-new", 10.0, "you"), ("c-other", 5.0, "ceo")] {
                        var r = Engine.Request(item: id, project: "solo", kind: .requestConfirmation, payload: .object([:]), at: t0 + at)
                        r.addressee = to
                        try tx.insert(r)
                    }
                }
                func shown() -> Set<String> { Set(ItemReach.inbox(paths: p, state: RegistroStore(paths: p).state(), now: t0 + 60, heartbeat: t0 + 60).rows.map(\.id)) }
                t.expect(!shown().contains("c-old") && shown().contains("c-new") && shown().contains("c-other"), "\(shown())")
                try Store.open(p).write { tx in _ = try tx.move(Engine.Request.self, "c-new", seen: .pending, event: .accept, by: "check") }
                t.expect(!shown().contains("c-old"), "the newest answered: the older does not come back")
                try Store.open(p).write { tx in
                    var r = Engine.Request(item: "c-newer", project: "solo", kind: .requestConfirmation, payload: .object([:]), at: t0 + 20)
                    r.addressee = "you"
                    r.state = .cancelled
                    try tx.insert(r)
                }
                t.expect(!shown().contains("c-old"), "a cancelled one after it does not undo the answer")
            }
        },

        TestCase("A-A23 in lampd's Inbox: one written parallel, one on another subject, one that governs a tool: each stands, none folds another") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let asks: [(String, Double, String)] = [
                    ("p-a", 0, #""parallel":true,"#), ("p-b", 1, #""parallel":true,"#), ("p-c", 2, #""parallel":true,"#),
                    ("s-a", 3, #""subject":"plan","#), ("s-b", 4, #""subject":"price","#),
                    ("g-a", 5, ""), ("g-b", 6, "")]
                for (id, at, _) in asks {
                    TeamSuite.write(p, ["new", "--kind", "question", "--project", "solo", "--role", "qa", "--title", "Ship \(id)?", "--id", id], at: t0 + at)
                }
                try Store.open(p).write { tx in
                    for (id, at, top) in asks {
                        let tool = id == "g-a" ? #","toolAction":{"tool":"deploy"}"# : ""
                        let text = #"{"kind":"request_confirmation",\#(top)"payload":{"version":1,"prompt":"Ship?"\#(tool)}}"#
                        let payload = try JSONDecoder().decode(Engine.JSON.self, from: Data(text.utf8))
                        var r = Engine.Request(item: id, project: "solo", kind: .requestConfirmation, payload: payload, at: t0 + at)
                        r.addressee = "you"
                        try tx.insert(r)
                    }
                }
                let shown = Set(ItemReach.inbox(paths: p, state: RegistroStore(paths: p).state(), now: t0 + 60, heartbeat: t0 + 60).rows.map(\.id))
                t.expect(["p-a", "p-b", "p-c"].allSatisfy(shown.contains), "parallel, beside one another: \(shown)")
                t.expect(shown.contains("s-a") && shown.contains("s-b"), "another subject is another ask: \(shown)")
                t.expect(shown.contains("g-a") && shown.contains("g-b"), "a tool's own confirmation is not ordinary: \(shown)")
            }
        },

        // Red 9's family, the live box on 193e76cd: writer's run began at 03:02:19.225Z and failed at .544; its card,
        // kept to the second (03:02:19Z), was closed by that very run as «a newer run of the same work».
        TestCase("A-A16, red 9: the run whose failure made the card, begun in the card's own second, is no newer run: the card stays") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                WorkF.item(p, "b1", at: t0)
                m.look(t0 + 1); m.look(t0 + 61)
                _ = m.run(t0 + 70, failure: #"{"category":"other","detail":"it broke","resetsAt":null}"#)
                guard let card = cards(m, AttentionDesk.failedPrefix).first, let run = m.runs().last(where: { $0.role == "ceo" }) else { return t.fail("no card") }
                // Begun in the card's second, after its whole moment: as the box had it.
                try Store.open(p).write { try $0.query("UPDATE runs SET startedAt = ? WHERE id = ?", [.text(EngineRowCodec.stamp(card.openedAt + 0.225)), .text(run.id)]) }
                AttentionDesk(paths: p).look(try Store.open(p), now: t0 + 90)
                t.expectEqual(cards(m, AttentionDesk.failedPrefix).count, 1, "its own run does not take it away")
            }
        },
        TestCase("A-A16: a role's card goes with a newer run of that role, not of another role nor of the role's other tasks' project") { t in
            WorkF.with(t) { p in
                WorkF.shop(p)
                let m = Machine(p)
                WorkF.item(p, "b1", at: t0)
                m.look(t0 + 1); m.look(t0 + 61)
                _ = m.run(t0 + 70, failure: #"{"category":"other","detail":"it broke","resetsAt":null}"#)
                t.expectEqual(cards(m, AttentionDesk.failedPrefix).map(\.item.identityKey), ["executor:failed:shop/ceo"])
                // Another role of the same project runs.
                _ = m.executor.start(RunSuite.spec(p, "qa-task"), origin: .person, team: .init(project: "shop", role: "qa"), now: t0 + 100)
                _ = m.executor.claim(id: "qa-task", run: 1, now: t0 + 101)
                m.executor.dispatchDue(now: t0 + 102, enabled: [])
                t.expectEqual(cards(m, AttentionDesk.failedPrefix).count, 1, "another role's run is no answer")
                _ = TeamCommand.queueWake(paths: p, project: "shop", role: nil, now: t0 + 200)
                m.look(t0 + 201)
                let director = m.runs().last { $0.role == "ceo" }
                _ = m.executor.claim(id: director?.execution ?? "?", run: director?.n ?? 0, now: t0 + 202)
                m.executor.dispatchDue(now: t0 + 203, enabled: [])
                t.expectEqual(cards(m, AttentionDesk.failedPrefix).count, 0, "the director's newer run is")
            }
        },
    ])
}
