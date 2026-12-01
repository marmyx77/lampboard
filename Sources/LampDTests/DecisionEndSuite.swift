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

/// A decision nobody took (A-D08), and a choice killed at any moment (A-D07). Cases of
/// Paperclip's `decision-target-work.test.ts` and `decisions-service.test.ts`.
enum DecisionEndSuite {

    typealias Q = RequestCircuitSuite
    typealias D = DecisionCircuitSuite

    static func sweep(_ lampd: RealLampD, limit: Int = 100) -> (expired: [String], failed: Int)? { try? D.desk(lampd).sweepAll(now: Date(), limit: limit) }
    static func set(_ lampd: RealLampD, _ item: String, _ state: WorkState) { D.sql(lampd, "UPDATE work SET state = '\(state.rawValue)', version = version + 1 WHERE item = '\(item)'") }
    static func reason(_ lampd: RealLampD, _ item: String) -> String? { D.row(lampd, item)?.reason }
    static func told(_ lampd: RealLampD, _ item: String) -> [String] { AnswerCourier.messages(Q.state(lampd), now: Date(), only: [item]).map { $0.word.message.text } }
    static let tells = #","tellsOrigin":true"#

    static let suite = TestSuite("lampd: the end of a decision", [

        // theirs: server/src/__tests__/decision-target-work.test.ts › decision target work › stays quiet with valid open decisions and wakes from the real terminal update
        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › expires strict decisions whose targets completed after they were proposed
        TestCase("what it was about is done since: it expires with why, its agent told once when it asked to be, and quiet before and after") { t in
            guard let lampd = D.home(t) else { return }
            t.expectEqual(D.propose(lampd, "d", D.ask(D.say("strict"), more: tells)).code, 0)
            t.expectEqual(D.propose(lampd, "quiet", D.ask(D.say("strict"))).code, 0)
            t.expectEqual(sweep(lampd)?.expired, [])
            set(lampd, "target", .done)
            t.expectEqual(lampd.run(["round"]).code, 0, "the round does it")
            t.expectEqual(["d", "quiet"].map { [D.row(lampd, $0)?.state.rawValue, reason(lampd, $0), Q.row(lampd, $0)?.state.rawValue, Q.state(lampd)[$0]?.closed?.reason.rawValue] },
                          Array(repeating: ["expired", "target_completed", "expired", "stale_target"], count: 2))
            t.expectEqual(told(lampd, "d"), ["Expired: what it was about is done already. Nothing of it was done."])
            t.expectEqual(told(lampd, "quiet"), [], "nobody is told who did not ask to be")
            let events = RegistroStore(paths: Q.desk(lampd).paths).load().events.count
            t.expectEqual(sweep(lampd)?.expired, [])
            t.expectEqual(RegistroStore(paths: Q.desk(lampd).paths).load().events.count, events)
        },

        // theirs: server/src/__tests__/decision-target-work.test.ts › decision target work › keeps lenient and intentional already-done proposals open and quiet
        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › keeps strict decisions that intentionally target an already-done issue
        TestCase("a lenient one stands whatever came of it, and one proposed on what was done already was meant so") { t in
            guard let lampd = D.home(t) else { return }
            t.expectEqual(D.propose(lampd, "lenient", D.ask(D.say("lenient"), more: tells)).code, 0)
            set(lampd, "target", .done)
            t.expectEqual(D.propose(lampd, "meant", D.ask(D.say("strict"), more: tells)).code, 0)
            t.expectEqual(sweep(lampd)?.expired, [])
            t.expectEqual(["lenient", "meant"].map { D.row(lampd, $0)?.state }, [.open, .open])
            t.expectEqual(["lenient", "meant"].flatMap { told(lampd, $0) }, [])
        },

        // theirs: server/src/__tests__/decision-target-work.test.ts › decision target work › expires a decision created after its target was cancelled
        // theirs: server/src/__tests__/decision-target-work.test.ts › decision target work › reconstructs %s target invalidation at startup
        TestCase("gone — cancelled before or since, withdrawn, or no longer in the Registro — it expires at the first look") { t in
            guard let lampd = D.home(t) else { return }
            for id in ["w", "x"] { D.piece(lampd, id) }
            set(lampd, "other", .cancelled)
            for (id, item) in [("before", "other"), ("since", "target"), ("withdrawn", "w"), ("lost", "x")] { t.expectEqual(D.propose(lampd, id, D.ask(D.say("strict", item: item), more: tells)).code, 0, id) }
            set(lampd, "target", .cancelled)
            D.sql(lampd, "DELETE FROM work WHERE item = 'w'")
            t.expectEqual(lampd.run(["item", "withdraw", "--item", "w"]).code, 0)
            let file = Q.desk(lampd).paths.stateDirectory + "/registro.jsonl"
            let lines = (try? String(contentsOfFile: file, encoding: .utf8)) ?? ""
            try? lines.split(separator: "\n").filter { !($0.contains("\"created\"") && $0.contains("\"The x\"")) }.joined(separator: "\n").appending("\n").write(toFile: file, atomically: true, encoding: .utf8)
            t.expectEqual(sweep(lampd)?.expired.sorted(), ["before", "lost", "since", "withdrawn"])
            for id in ["before", "since", "withdrawn", "lost"] {
                t.expectEqual(reason(lampd, id), "target_gone", id)
                t.expectEqual(told(lampd, id).count, 1, id)
            }
        },

        // theirs: server/src/__tests__/decision-target-work.test.ts › decision target work › includes a strict secondary effect reference in notification scope
        // theirs: server/src/__tests__/decision-target-work.test.ts › decision target work › waits for the last strict target to complete
        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › expires when a strict secondary target completes after proposal
        TestCase("a second item of a strict effect counts: gone, it expires; done, only with the last of them") { t in
            guard let lampd = D.home(t) else { return }
            let make = #"{"type":"create_task","item":"target","staleness":"strict","draft":{"title":"Next","role":"qa","waitsFor":["other"]}}"#
            t.expectEqual(D.propose(lampd, "d", D.ask(make)).code, 0)
            set(lampd, "target", .done)
            t.expectEqual(sweep(lampd)?.expired, [], "one of two")
            set(lampd, "other", .done)
            t.expectEqual(sweep(lampd)?.expired, ["d"])
            t.expectEqual(reason(lampd, "d"), "target_completed")
            D.piece(lampd, "third")
            t.expectEqual(D.propose(lampd, "e", D.ask(make.replacingOccurrences(of: "other", with: "third"))).code, 0)
            set(lampd, "third", .cancelled)
            t.expectEqual(sweep(lampd)?.expired, ["e"])
            t.expectEqual(reason(lampd, "e"), "target_gone")
        },

        // theirs: server/src/__tests__/decision-target-work.test.ts › decision target work › checks current state if a cancelled target reopened before reconciliation
        TestCase("what was gone and came back before the look is as it is: it stands") { t in
            guard let lampd = D.home(t) else { return }
            t.expectEqual(D.propose(lampd, "d", D.ask(D.say("strict"))).code, 0)
            set(lampd, "target", .cancelled)
            set(lampd, "target", .todo)
            t.expectEqual(sweep(lampd)?.expired, [])
            t.expectEqual(D.row(lampd, "d")?.state, .open)
        },

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › bounds expiration work to the configured batch size
        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › falls back to the default sweep batch size for invalid configuration
        // theirs: server/src/__tests__/decision-target-work.test.ts › decision target work › reaches a deleted target behind a full page of valid startup decisions
        // theirs: server/src/__tests__/decision-target-work.test.ts › decision target work › bounds startup pages and continues after more than one page of valid decisions
        TestCase("looked at in pages, the soonest to end first: a page is no more than its limit, the next goes on after it, and none is left behind a page that stands") { t in
            guard let lampd = D.home(t) else { return }
            t.expectEqual(D.propose(lampd, "seed", D.ask(D.say("strict", item: "other"))).code, 0)
            try? Q.store(lampd)?.write { tx in
                guard let one = try tx.get(Engine.Decision.self, "seed"), let request = try tx.get(Engine.Request.self, "seed") else { return }
                for n in 0..<120 {
                    let id = String(format: "s%03d", n)
                    var (a, b) = (request, one)
                    a.item = id
                    b.item = id
                    if n == 119 { b.snapshots = .object(["target": .null]); a.payload = (try? JSONDecoder().decode(Engine.JSON.self, from: Data(RequestDesk.text(request.payload).replacingOccurrences(of: "\"other\"", with: "\"gone\"").utf8))) ?? .null }
                    try tx.insert(a)
                    try tx.insert(b)
                }
            }
            // Items for the rows, so that each is an open question.
            try? RegistroStore(paths: Q.desk(lampd).paths).append((0..<120).map { n in
                RegistroEvent(at: Date(), .created(RegistroItem(id: String(format: "s%03d", n), kind: .question, title: "S\(n)", owner: ItemOwner(project: "shop"), account: "a", author: "x",
                                                                source: ItemSource(text: "s", via: "lampd item"), createdAt: Date())))
            })
            let page = try? D.desk(lampd).sweep(now: Date(), limit: 100)
            t.expectEqual([page?.expired.count, page?.failed], [0, 0])
            t.expect(page?.next != nil, "there is more")
            let second = try? D.desk(lampd).sweep(now: Date(), after: page?.next, limit: 100)
            t.expectEqual(second?.expired, ["s119"], "behind a full page that stands")
            t.expectEqual(second?.next, nil)
            D.sql(lampd, "UPDATE decisions SET expiresAt = '2020-01-01T00:00:00.000Z' WHERE item IN ('s001', 's002')")
            t.expectEqual(try? D.desk(lampd).sweep(now: Date(), limit: 1).expired, ["s001"], "the limit")
            t.expectEqual(try? D.desk(lampd).sweep(now: Date(), limit: 0).expired, ["s002"], "a limit that is none is one")
        },

        // theirs: server/src/__tests__/decision-target-work.test.ts › decision target work › continues past a failing first page and retains its failed candidate
        // theirs: server/src/__tests__/decision-target-work.test.ts › decision target work › retains failed expiry through drain and retries after the database recovers
        TestCase("one that cannot be written stops no other, is left as it was, and the next look finds it") { t in
            guard let lampd = D.home(t) else { return }
            for id in ["a", "b", "c"] { t.expectEqual(D.propose(lampd, id, D.ask(D.say("strict"), more: tells)).code, 0) }
            set(lampd, "target", .done)
            D.sql(lampd, "CREATE TRIGGER broken BEFORE UPDATE ON requests WHEN OLD.item = 'b' BEGIN SELECT RAISE(ABORT, 'broken'); END")
            let first = sweep(lampd, limit: 1)
            t.expectEqual([first?.expired ?? [], ["\(first?.failed ?? -1)"]], [["a", "c"], ["1"]])
            t.expectEqual([D.row(lampd, "b")?.state.rawValue, Q.row(lampd, "b")?.state.rawValue, Q.state(lampd)["b"]?.isOpen.description], ["open", "pending", "true"], "both halves undone")
            t.expectEqual(told(lampd, "b"), [])
            D.sql(lampd, "DROP TRIGGER broken")
            t.expectEqual(sweep(lampd)?.expired, ["b"])
            t.expectEqual(told(lampd, "b").count, 1)
        },

        // theirs: server/src/__tests__/decision-target-work.test.ts › decision target work › does not inspect unrelated open decisions on an ordinary scoped change
        // theirs: server/src/__tests__/decision-target-work.test.ts › decision target work › finishes admitted invalidation and leaves later rows for restart during shutdown
        TestCase("what stands is only read: a look at many open ones writes nothing; a look cut short leaves the rest for the next") { t in
            guard let lampd = D.home(t) else { return }
            for n in 0..<20 { t.expectEqual(D.propose(lampd, "d\(n)", D.ask(D.say("strict"))).code, 0) }
            let before = (0..<20).map { D.row(lampd, "d\($0)")?.version }
            for _ in 0..<3 { _ = sweep(lampd) }
            t.expectEqual((0..<20).map { D.row(lampd, "d\($0)")?.version }, before)
            set(lampd, "target", .done)
            let cut = try? D.desk(lampd).sweep(now: Date(), limit: 7)
            t.expectEqual(cut?.expired.count, 7)
            t.expectEqual(sweep(lampd)?.expired.count, 13)
        },

        TestCase("two looks at once, and a choice with them: each expires once, or is chosen, and never both") { t in
            guard let lampd = D.home(t) else { return }
            for n in 0..<8 { t.expectEqual(D.propose(lampd, "d\(n)", D.ask(D.say("strict", text: "n\(n)"), more: tells)).code, 0) }
            D.sql(lampd, "UPDATE decisions SET expiresAt = '2020-01-01T00:00:00.000Z'")
            DispatchQueue.concurrentPerform(iterations: 6) { n in
                if n < 3 { _ = sweep(lampd) } else { for k in 0..<8 { _ = D.choose(lampd, "d\(k)") } }
            }
            for n in 0..<8 {
                t.expectEqual(D.row(lampd, "d\(n)")?.state, .expired)
                t.expectEqual(told(lampd, "d\(n)").count, 1, "told once")
            }
            t.expectEqual(D.said(lampd, "target"), [], "past its time nothing is done")
        },

        TestCase("killed at any moment, two hundred times: every effect once, its words once, its answer once, whoever goes on with it") { t in
            var cut = Cut()
            // Ten homes of twenty: a Registro of thousands of lines is not what is tried here.
            for batch in 0..<10 { killed(t, (batch * 20)..<(batch * 20 + 20), &cut) }
            t.expect(cut.before > 0 && cut.middle > 20 && cut.after > 0 && cut.halves > 20, "killed before, in the middle and after: \(cut)")
        },
    ])

    struct Cut { var before = 0, middle = 0, after = 0, halves = 0 }
    static let each = 6

    static func killed(_ t: Assertions, _ range: Range<Int>, _ cut: inout Cut) {
        guard let lampd = D.home(t), let store = Q.store(lampd) else { return t.fail("no home") }
        for n in range {
            let id = "k\(n)"
            let effects = (0..<(each - 2)).map { D.say(text: "\(id)-\($0)") }
                + [#"{"type":"create_task","item":"target","staleness":"lenient","draft":{"title":"\#(id)","role":"qa"}}"#, #"{"type":"give","item":"other","staleness":"lenient","role":"qa","comment":"\#(id)-g"}"#]
            // Straight to the desk: the proposals are not what is tried here.
            guard propose(lampd, id, D.ask(effects.joined(separator: ","))), let process = started(lampd, id) else { return t.fail("not proposed \(id)") }
            kill(after: n, process, store, id, each)
            process.waitUntilExit()
            let state = try? store.read { try $0.get(Engine.Decision.self, id)?.state }, done = (try? store.read { try $0.all(Engine.DecisionEffectRun.self, where: "item = ?", [.text(id)]).count }) ?? 0
            if state == .open { cut.before += 1 } else if state == .running { cut.middle += 1 } else { cut.after += 1 }
            if state == .running, done > 0, done < each { cut.halves += 1 }
            if state == .open { t.expectEqual(D.choose(lampd, id).code, 0, id) } else if n % 2 == 0 { _ = try? D.desk(lampd).recover(now: Date(), grace: 0) } else { _ = D.choose(lampd, id) }
            _ = try? store.flush()
            let end = try? store.read { try $0.get(Engine.Decision.self, id)?.state }
            if end != .succeeded { t.fail("\(id): \(end?.rawValue ?? "none"), \(D.runs(lampd, id).map { "\($0.n)\($0.status.rawValue)\($0.error ?? "")" })") }
        }
        counted(t, lampd, store, range)
    }

    static func started(_ lampd: RealLampD, _ id: String) -> Process? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: lampd.binary)
        process.arguments = ["item", "respond", "--item", id, "--response", #"{"optionId":"yes"}"#, "--device", "iphone"]
        process.environment = ["HOME": lampd.home, ClaudeEngine.machineVariable: "cli", "LAMPBOARD_HOME": lampd.home, "PATH": "/usr/bin:/bin"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return (try? process.run()) == nil ? nil : process
    }

    static func counted(_ t: Assertions, _ lampd: RealLampD, _ store: Store, _ range: Range<Int>) {
        var answers: [String: Int] = [:], made: [String: Int] = [:], words: [String: Int] = [:], given = 0
        for event in RegistroStore(paths: Q.desk(lampd).paths).load().events {
            switch event.change {
            case .answered(let item, _, _, _, _, _): answers[item, default: 0] += 1
            case .created(let item) where item.id.hasPrefix("t-k"): made[item.id, default: 0] += 1
            case .said(_, let message, _): words[message.text, default: 0] += 1
            case .given(let item, _) where item == "other": given += 1
            default: break
            }
        }
        for n in range {
            t.expectEqual(answers["k\(n)"], 1, "k\(n) answered")
            t.expectEqual(made["t-k\(n)-\(each - 2)"], 1, "k\(n) made")
            for k in 0..<(each - 2) { t.expectEqual(words["k\(n)-\(k)"], 1, "k\(n)-\(k)") }
            t.expectEqual(words["k\(n)-g"], 1)
        }
        t.expectEqual(given, range.count)
        t.expectEqual(Q.state(lampd)["other"]?.givenTo, "shop/qa")
        t.expectEqual(try? store.read { try $0.query("SELECT count(*) AS n FROM decisionEffects WHERE status = 'executed'").first?["n"]?.int }, range.count * each)
        t.expectEqual(try? store.read { try $0.query("SELECT count(*) AS n FROM work WHERE item LIKE 't-k%'").first?["n"]?.int }, range.count)
    }

    static func propose(_ lampd: RealLampD, _ id: String, _ text: String) -> Bool {
        guard let request = ItemRequest.read(Q.json(text)).request else { return false }
        let item = RegistroItem(id: id, kind: .question, title: id, owner: ItemOwner(project: "shop", chain: [Q.agent]), account: "a", author: "x", source: ItemSource(text: id, via: "lampd item"), createdAt: Date())
        let filed = try? Q.desk(lampd).file(request, item: item, events: [RegistroEvent(at: Date(), .created(item))], by: RequestAsker(isPerson: true), now: Date())
        if case .written? = filed { return true }
        return false
    }

    /// When a number of its effects are written, from none to all, and some by the clock alone.
    static func kill(after n: Int, _ process: Process, _ store: Store, _ id: String, _ each: Int) {
        let wanted = n % (each + 3) - 1, end = Date().addingTimeInterval(5)
        if wanted < 0 {
            Thread.sleep(forTimeInterval: Double(n % 10) * 0.004)
        } else {
            while process.isRunning, Date() < end {
                let (state, done) = (try? store.read { tx in
                    (try tx.get(Engine.Decision.self, id)?.state, try tx.query("SELECT count(*) AS n FROM decisionEffects WHERE item = ?", [.text(id)]).first?["n"]?.int ?? 0)
                }) ?? (nil, 0)
                if state == .succeeded || state == .running && done >= wanted { break }
            }
        }
        _ = signal9(process.processIdentifier)
    }

    static func signal9(_ pid: Int32) -> Int32 {
        #if canImport(Glibc)
        return Glibc.kill(pid, SIGKILL)
        #elseif canImport(Musl)
        return Musl.kill(pid, SIGKILL)
        #else
        return Darwin.kill(pid, SIGKILL)
        #endif
    }
}
