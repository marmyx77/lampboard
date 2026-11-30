import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The review a task needs, on the real `lampd` (A-I41): an agent asks for it, opens its cards and
/// is told it is not done; the person judges the exact file, and only they do. Cases of
/// Paperclip's `required-quality-review` (review), by line.
enum RequiredReviewCircuitSuite {

    typealias Q = RequestCircuitSuite
    typealias T = RequestTargetSuite

    struct Task {
        let lampd: RealLampD, folder: String
        init?(_ t: Assertions, require: Bool = true, other: Bool = false) {
            guard let lampd = RealLampD(t) else { return nil }
            (self.lampd, folder) = (lampd, T.folder(lampd))
            T.write("copy 1", folder + "/copy.md")
            T.write("png 1", folder + "/visual.png")
            for id in ["w"] + (other ? ["v"] : []) { work(id) }
            if require { _ = self.require(["copy=Blog copy", "visual=Supporting visual"]) }
        }
        func work(_ id: String, _ state: WorkState = .inProgress) {
            lampd.run(["item", "new", "--project", "shop", "--kind", "question", "--title", "Write \(id)", "--id", id, "--session", Q.agent])
            try? Q.store(lampd)?.write { try $0.insert(Engine.Work(item: id, project: "shop", role: "ceo", state: state, at: Date())) }
        }
        func require(_ deliverables: [String], of item: String = "w", session: String? = Q.agent) -> RealLampD.Out {
            lampd.run(["item", "require", "--item", item] + deliverables.flatMap { ["--deliverable", $0] }, session: session)
        }
        func target(_ key: String) -> String { T.file(folder, key == "copy" ? "copy.md" : "visual.png") }
        func ask(_ id: String, _ key: String, prompt: String = "Approve this output?", idempotency: String? = nil, target: String? = nil, task: String = "w", session: String = Q.agent) -> RealLampD.Out {
            let more = idempotency.map { #","idempotencyKey":"\#($0)""# } ?? ""
            return lampd.run(["item", "new", "--project", "shop", "--id", id, "--request", "-", "--session", session], session: session, input: #"{"kind":"request_confirmation"\#(more),"payload":{"version":1,"prompt":"\#(prompt)","qualityReview":{"key":"\#(key)","task":"\#(task)"},"target":\#(target ?? self.target(key))}}"#)
        }
        func batch(_ id: String, _ rows: [(id: String, key: String)], hash: String = "") -> RealLampD.Out {
            let items = rows.map { #"{"id":"\#($0.id)","label":"\#($0.id)","qualityReview":{"key":"\#($0.key)","task":"w"\#(hash)},"target":\#(target($0.key))}"# }.joined(separator: ",")
            return Q.file(lampd, id, #"{"kind":"request_item_verdicts","payload":{"version":1,"prompt":"Review","items":[\#(items)]}}"#)
        }
        func yes(_ id: String) -> Int32 { Q.respond(lampd, id, #"{"decision":"accept"}"#).code }
        func approve(_ key: String, as id: String) { _ = ask(id, key); _ = yes(id) }
        func missing(_ item: String = "w") -> [String] {
            let out = lampd.run(["item", "require", "--item", item], session: Q.agent)
            let json = (try? JSONSerialization.jsonObject(with: Data(out.out.utf8))) as? [String: Any]
            return (json?["missing"] as? [[String: Any]])?.map { "\($0["key"] ?? "") \($0["reason"] ?? "")" } ?? ["\(json?["required"] ?? out.err)"]
        }
        /// What the engine says of the work being done.
        func finish(_ item: String = "w") -> String {
            guard let store = Q.store(lampd), let out = try? store.write({ tx -> String in
                guard let work = try tx.get(Engine.Work.self, item) else { return "none" }
                switch try tx.move(Engine.Work.self, item, seen: work.state, version: work.version, event: .finish, by: "a run") {
                case .moved, .same: return "done"
                case .refused(_, let why): return why
                case .lost: return "lost"
                }
            }) else { return "threw" }
            return out
        }
        func pending() -> [String] { ((try? Q.store(lampd)?.read { try $0.all(Engine.Request.self, where: "state = 'pending'", order: "item") }) ?? []).map(\.item) }
    }
    static let theirs = "server/src/__tests__/required-quality-review.test.ts"

    static let suite = TestSuite("lampd: the review a task needs", gate + cards)

    static let gate: [TestCase] = [

        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › does not gate existing tasks without the opt-in requirement
        TestCase("review :57: a task that asks for no review is done as ever") { t in
            guard let w = Task(t, require: false) else { return }
            t.expectEqual(w.missing(), ["0"])
            w.lampd.run(["item", "say", "--item", "w", "--text", "Go on", "--device", "iphone"])
            t.expectEqual(w.finish(), "done")
            t.expectEqual(w.lampd.run(["item", "resolve", "--item", "w"], session: Q.agent).code, 0)
        },

        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › rejects completion from file presence and unrelated accepted plan/confirmation
        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › rejects a native done claim until required output approvals exist
        TestCase("review :62, :303: not done because the file is there, nor by a yes to something else; the agent that says it is done is told what is wanting") { t in
            guard let w = Task(t) else { return }
            t.expectEqual(Q.file(w.lampd, "other", T.confirm(w.target("copy"))).code, 0)
            t.expectEqual(w.yes("other"), 0)
            t.expectEqual(w.missing(), ["copy missing", "visual missing"])
            t.expect(w.finish().contains("Blog copy (copy): missing"), w.finish())
            let said = w.lampd.run(["item", "resolve", "--item", "w"], session: Q.agent)
            t.expect(said.code == 1 && said.err.contains("the person's review is wanting"), said.err)
            t.expect(Q.state(w.lampd)["w"]?.isOpen == true, "still open")
            for (id, target) in [("a", #"{"type":"custom","key":"k","revision":"1"}"#), ("b", T.file(w.folder, "none.md")), ("c", T.file(w.lampd.home, "x.md"))] {
                t.expectEqual(w.ask(id, "copy", target: target).code, 1, id)
            }
            let none = Q.file(w.lampd, "d", #"{"kind":"request_confirmation","payload":{"version":1,"prompt":"P","qualityReview":{"key":"copy","task":"w"}}}"#)
            t.expectEqual([none.code, w.ask("e", "video").code, w.ask("f", "copy", task: "nowhere").code], [1, 1, 1])
            t.expectEqual(w.pending(), [])
        },

        TestCase("a plan is no output of the work: its review is not one") { t in
            guard let w = Task(t) else { return }
            try? Q.store(w.lampd)?.write { tx in
                let spec = TaskSpec(id: "t", adapter: .claude, folder: w.folder, instructions: "x"), now = Date()
                try tx.insert(Engine.Execution(id: "t", item: "w", origin: "auto", status: "ready", spec: spec, createdAt: now, updatedAt: now))
                try tx.query("INSERT INTO planRuns (execution, n, path) VALUES ('t', 1, 'copy.md')", [])
            }
            let out = w.ask("a", "copy")
            t.expect(out.code == 1 && out.err.contains("not of its plan"), out.err)
        },

        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › accepts exact canonical human quality approvals without publishing or completing automatically
        TestCase("review :71: both judged, the work may be said done, and is not said so by itself") { t in
            guard let w = Task(t) else { return }
            w.approve("copy", as: "a")
            t.expectEqual(w.missing(), ["visual missing"])
            w.approve("visual", as: "b")
            t.expectEqual(w.missing(), [])
            w.lampd.run(["round"])
            t.expectEqual(DecisionCircuitSuite.work(w.lampd, "w")?.state, .inProgress)
            t.expect(Q.state(w.lampd)["w"]?.isOpen == true, "nothing is closed by it")
            w.lampd.run(["item", "say", "--item", "w", "--text", "Fine", "--device", "iphone"])
            t.expectEqual(w.lampd.run(["item", "resolve", "--item", "w"], session: Q.agent).code, 0)
            t.expectEqual(w.finish(), "done")
        },

        TestCase("the verdict is the person's: an agent's respond is refused, and their words written by it are not one") { t in
            guard let w = Task(t) else { return }
            _ = w.ask("a", "copy")
            t.expectEqual(w.lampd.run(["item", "respond", "--item", "a", "--device", "iphone", "--response", #"{"decision":"accept"}"#], session: Q.agent).code, 1)
            let word = RequestRightsSuite.say(w.lampd, "a", "Yes, fine")
            let out = w.lampd.run(["item", "respond", "--item", "a", "--from-word", word, "--response", #"{"decision":"accept"}"#], session: Q.agent)
            t.expect(out.code != 0, out.out)
            t.expectEqual(w.missing(), ["copy pending", "visual missing"], "and a word on it does not close it")
            t.expectEqual(w.yes("a"), 0)
            t.expectEqual(w.missing(), ["visual missing"])
        },

        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › protects accepted requirements from agent removal or weakening and permits audited human edits
        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › does not silently drop a required review when reusing an open task by title or idempotency key
        TestCase("review :77, :91: an agent neither takes it away nor weakens it nor puts another in its place; the person does") { t in
            guard let w = Task(t) else { return }
            let gone = w.lampd.run(["item", "require", "--item", "w", "--none"], session: Q.agent)
            t.expect(gone.code == 1 && gone.err.contains("only the person"), gone.err)
            t.expectEqual(w.require(["copy=Blog copy"]).code, 1)
            t.expectEqual(w.require(["copy=Blog copy", "visual=Another"]).code, 1)
            t.expectEqual(w.require(["visual=Supporting visual", "copy=Blog copy"]).code, 0, "the same, said again")
            t.expectEqual(w.missing().count, 2)
            t.expectEqual(w.require(["copy=Blog copy"], session: nil).code, 0)
            t.expectEqual(w.missing(), ["copy missing"])
            t.expectEqual(w.lampd.run(["item", "require", "--item", "w", "--none"]).code, 0)
            t.expectEqual(w.finish(), "done")
            for bad in [["Copy=x"], ["copy"], ["copy=a", "copy=b"]] where bad != ["copy"] { t.expectEqual(w.require(bad, session: nil).code, 1, "\(bad)") }
            t.expectEqual(w.require(["copy=a"], of: "nowhere").code, 1)
        },

        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › requires reopening before adding an unsatisfied review contract to an already-completed task
        TestCase("review :84: a task that is done is opened again before it asks for a review") { t in
            guard let w = Task(t, require: false) else { return }
            t.expectEqual(w.finish(), "done")
            let out = w.require(["copy=Blog copy"], session: nil)
            t.expect(out.code == 1 && out.err.contains("open it again"), out.err)
            _ = try? Q.store(w.lampd)?.write { tx in
                guard let work = try tx.get(Engine.Work.self, "w") else { return }
                _ = try tx.move(Engine.Work.self, "w", seen: .done, version: work.version, event: .reopen, by: "test")
            }
            t.expectEqual(w.require(["copy=Blog copy"], session: nil).code, 0)
            t.expect(w.finish() != "done", "and now it is asked")
        },

        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › rejects stale revisions, removed attachments and changed requirement identities
        TestCase("review :98: a file changed after its yes, one that is gone, and a requirement that changed want another") { t in
            guard let w = Task(t) else { return }
            w.approve("copy", as: "a")
            w.approve("visual", as: "b")
            T.write("copy 2", w.folder + "/copy.md")
            t.expectEqual(w.missing(), ["copy stale"])
            w.lampd.run(["round"])
            t.expectEqual(w.missing(), ["copy stale"], "a round does not take the new one for the old")
            try? FileManager.default.removeItem(atPath: w.folder + "/visual.png")
            t.expectEqual(w.missing(), ["copy stale", "visual stale"])
            T.write("copy 1", w.folder + "/copy.md")
            t.expectEqual(w.missing(), ["visual stale"], "what was approved is there again")
            t.expectEqual(w.require(["copy=Revised scope", "visual=Supporting visual"], session: nil).code, 0)
            t.expectEqual(w.missing(), ["copy stale", "visual stale"])
        },

        TestCase("a choice that says the work is done does not go round its review: the effect is refused and says why") { t in
            typealias C = DecisionCircuitSuite
            guard let lampd = C.home(t) else { return }
            t.expectEqual(lampd.run(["item", "require", "--item", "target", "--deliverable", "copy=Copy"], session: Q.agent).code, 0)
            for (id, item, wanted) in [("d1", "target", WorkState.todo), ("d2", "other", .done)] {
                t.expectEqual(C.propose(lampd, id, C.ask(#"{"type":"set_status","item":"\#(item)","staleness":"lenient","status":"done"}"#)).code, 0)
                let out = C.choose(lampd, id)
                t.expectEqual(C.work(lampd, item)?.state, wanted, out.out + out.err)
                t.expectEqual(Q.state(lampd)[item]?.isOpen, item == "target", item)
            }
            let runs = try? Q.store(lampd)?.read { try $0.query("SELECT status, error FROM decisionEffects WHERE item = 'd1'") }
            t.expect(runs?.first?["status"]?.text != "executed", "\(String(describing: runs))")
        },
    ]

    static let cards: [TestCase] = [

        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › evaluates each item verdict: copy rejection cannot be masked by visual approval or answered status
        TestCase("review :107: a list judged one by one: a no is not hidden by a yes, and what is required is what lampd writes") { t in
            guard let w = Task(t) else { return }
            t.expectEqual(w.batch("c", [("copy", "copy"), ("visual", "visual")], hash: #","requirementHash":"\#(String(repeating: "f", count: 64))""#).code, 0)
            let twice = w.batch("d", [("first", "copy"), ("second", "copy")])
            t.expect(twice.code == 1 && twice.err.contains("unique"), twice.err)
            t.expectEqual(w.lampd.run(["item", "respond", "--item", "c", "--device", "x", "--response", #"{"verdicts":[{"id":"copy","verdict":"approve"}]}"#], session: Q.agent).code, 1)
            t.expectEqual(Q.respond(w.lampd, "c", #"{"verdicts":[{"id":"copy","verdict":"reject","reason":"Rewrite the opening"},{"id":"visual","verdict":"approve"}]}"#).code, 0)
            t.expectEqual(w.missing(), ["copy not_approved"])
            w.approve("copy", as: "e")
            t.expectEqual(w.missing(), [])
        },

        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › refuses an ordinary item-review batch when its %s target becomes stale
        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › records ordinary item verdicts when both bound outputs are still current
        TestCase("review :123, :141: an ordinary list whose file changed or went takes no verdict and keeps waiting; one as it was takes them") { t in
            for stale in ["change", "remove", "none"] {
                guard let w = Task(t, require: false) else { return }
                let items = ["copy", "visual"].map { #"{"id":"\#($0)","label":"\#($0)","target":\#(w.target($0))}"# }.joined(separator: ",")
                t.expectEqual(Q.file(w.lampd, "c", #"{"kind":"request_item_verdicts","payload":{"version":1,"prompt":"Review","items":[\#(items)]}}"#).code, 0)
                if stale == "change" { T.write("copy 2", w.folder + "/copy.md") }
                if stale == "remove" { try? FileManager.default.removeItem(atPath: w.folder + "/visual.png") }
                let out = Q.respond(w.lampd, "c", #"{"verdicts":[{"id":"copy","verdict":"approve"},{"id":"visual","verdict":"approve"}]}"#)
                t.expectEqual(out.code, stale == "none" ? 0 : 1, stale + out.err)
                t.expectEqual(Q.row(w.lampd, "c")?.state, stale == "none" ? .answered : .pending, stale)
                if stale != "none" { t.expectNil(Q.row(w.lampd, "c")?.result, stale) }
            }
        },

        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › stamps quality bindings before idempotent replay and rejects cross-task targets
        TestCase("review :152: the same key again is the same card; a task of another project, and one that asks for nothing, take none") { t in
            guard let w = Task(t, other: true) else { return }
            t.expectEqual(w.ask("a", "copy", idempotency: "same").code, 0)
            t.expectEqual(w.ask("b", "copy", idempotency: "same").code, 0)
            t.expectEqual(w.pending(), ["a"])
            t.expectEqual(w.ask("c", "copy", idempotency: "cross", task: "v").code, 1)
            w.lampd.run(["item", "new", "--project", "blog", "--kind", "question", "--title", "x", "--id", "theirs"])
            _ = w.require(["copy=x"], of: "theirs", session: nil)
            t.expectEqual(w.ask("d", "copy", task: "theirs").code, 1)
            t.expectEqual(w.pending(), ["a"])
        },

        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › reuses repeated agent quality requests with fresh idempotency keys and keeps distinct outputs actionable
        TestCase("review :159: asked again under other keys, twelve at once, it is the card that waits; each key is remembered, and after the answer it is that answer; another question of it is refused, another output is its own") { t in
            guard let w = Task(t) else { return }
            t.expectEqual(w.ask("first", "copy", idempotency: "k0").code, 0)
            DispatchQueue.concurrentPerform(iterations: 12) { n in _ = w.ask("r\(n)", "copy", idempotency: "retry-\(n)") }
            t.expectEqual(w.pending(), ["first"])
            t.expectEqual(w.ask("nokey", "copy").code, 0)
            t.expectEqual(w.ask("visual", "visual").code, 0)
            t.expectEqual(w.pending(), ["first", "visual"])
            let another = w.ask("x", "copy", prompt: "Another copy request")
            t.expect(another.code == 1 && another.err.contains("first waits for the person's review of copy already"), another.err)
            t.expectEqual(w.batch("y", [("copy", "copy")]).code, 1)
            t.expectEqual(w.ask("z", "copy", session: "00000000-0000-4000-8000-0000000000ff").code, 1, "another agent's")
            t.expectEqual(w.pending(), ["first", "visual"])
            t.expectEqual(w.yes("first"), 0)
            let replay = w.ask("again", "copy", idempotency: "retry-0")
            t.expect(replay.code == 0 && replay.out.contains("first"), replay.out + replay.err)
            t.expectEqual(w.ask("changed", "copy", prompt: "Changed request", idempotency: "retry-0").code, 1)
            t.expectEqual(w.missing(), ["visual pending"])
            let keys = try? Q.store(w.lampd)?.read { try $0.query("SELECT key FROM requestAliases WHERE item = 'first' ORDER BY key").compactMap { $0["key"]?.text } }
            t.expectEqual(keys.map(Set.init), Set((0..<12).map { "retry-\($0)" }))
            t.expectEqual(w.ask("fresh", "copy", idempotency: "fresh").code, 0)
            t.expectEqual(w.pending(), ["fresh", "visual"], "a new key after the answer is a new card")
        },

        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › bounds acknowledged retry keys while preserving already-acknowledged replay
        TestCase("review :195: a hundred other keys and no more, and those remembered still find their card") { t in
            guard let w = Task(t) else { return }
            t.expectEqual(w.ask("first", "copy", idempotency: "original").code, 0)
            try? Q.store(w.lampd)?.write { tx in
                for n in 0..<100 { try tx.query("INSERT INTO requestAliases (project, key, item, at) VALUES ('shop', 'retry-\(n)', 'first', 'x')", []) }
            }
            let one = w.ask("more", "copy", idempotency: "one-too-many")
            t.expect(one.code == 1 && one.err.contains("100 other keys"), one.err)
            t.expectEqual(w.yes("first"), 0)
            for key in ["retry-99", "original"] { t.expect(w.ask("a-\(key)", "copy", idempotency: key).out.contains("first"), key) }
        },

        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › allows a fresh review for an answered item while another output in its batch remains pending
        TestCase("review :206: what was judged in a list may be asked again while the rest of it waits; the rest may not") { t in
            guard let w = Task(t) else { return }
            t.expectEqual(w.batch("c", [("copy", "copy"), ("visual", "visual")]).code, 0)
            t.expectEqual(Q.respond(w.lampd, "c", #"{"verdicts":[{"id":"copy","verdict":"reject","reason":"Revise"}]}"#).code, 0)
            t.expectEqual(w.ask("next", "copy").code, 0)
            let out = w.ask("dup", "visual")
            t.expect(out.code == 1 && out.err.contains("c waits"), out.err)
            t.expectEqual(w.pending(), ["c", "next"])
        },

        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › caps pending quality cards task-wide even when previous requirement keys or reviewers differ
        TestCase("review :217: ten cards of a task wait at once, whatever they were of, and another task's are its own") { t in
            guard let w = Task(t, other: true) else { return }
            try? Q.store(w.lampd)?.write { tx in
                for n in 0..<10 {
                    try tx.insert(Engine.Request(item: "prior-\(n)", project: "shop", kind: .requestConfirmation, payload: Q.json(#"{"kind":"request_confirmation","payload":{"version":1,"prompt":"P"}}"#), resolver: "person", at: Date()))
                    try tx.query("INSERT INTO reviewCards (item, task, slot, hash) VALUES ('prior-\(n)', 'w', 'prior-\(n)', 'a')", [])
                }
            }
            let out = w.ask("a", "copy")
            t.expect(out.code == 1 && out.err.contains("10 reviews of w wait"), out.err)
            t.expectEqual(w.require(["copy=x"], of: "v").code, 0)
            t.expectEqual(w.ask("b", "copy", task: "v").code, 0)
        },

        // theirs: server/src/__tests__/required-quality-review.test.ts › required human quality review › locks the task before a verdict output and rechecks closure after a concurrent task transition
        TestCase("review :227: a task that ended meanwhile takes no verdict: asked in the write itself") { t in
            for ended in [WorkState.Event.cancel, .finish] {
                guard let w = Task(t) else { return }
                t.expectEqual(w.ask("a", "copy").code, 0)
                _ = w.lampd.run(["item", "require", "--item", "w", "--none"])
                _ = try? Q.store(w.lampd)?.write { tx in
                    guard let work = try tx.get(Engine.Work.self, "w") else { return }
                    _ = try tx.move(Engine.Work.self, "w", seen: work.state, version: work.version, event: ended, by: "test")
                }
                let out = Q.respond(w.lampd, "a", #"{"decision":"accept"}"#)
                t.expect(out.code == 1 && out.err.contains("has ended"), out.err)
                t.expectEqual(Q.row(w.lampd, "a")?.state, .pending)
            }
        },
    ]
}
