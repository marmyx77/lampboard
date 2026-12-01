import Foundation
import LampBoardCore
@testable import LampDKit
import TestKit

/// The requests' circuit: the real `lampd`, filed by an agent, answered by the person,
/// read back by the agent. Cases of Paperclip's `issue-thread-interactions-service` (svc),
/// `issue-thread-interaction-routes` (routes) and `question-pattern-validation`, by line.
enum RequestCircuitSuite {

    final class Said: @unchecked Sendable {
        private let lock = NSLock()
        private var lines: [String] = []
        func add(_ line: String) { lock.lock(); lines.append(line); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
    }

    static let agent = "0f9a1b2c-3d4e-4f50-8a61-72839405a6b7"
    static let other = "1f9a1b2c-3d4e-4f50-8a61-72839405a6b7"

    static func json(_ text: String) -> Engine.JSON { (try? JSONDecoder().decode(Engine.JSON.self, from: Data(text.utf8))) ?? .null }
    static func store(_ lampd: RealLampD) -> Store? { try? Store.open(LampDPaths.current(environment: ["HOME": lampd.home, "LAMPBOARD_HOME": lampd.home])) }
    static func desk(_ lampd: RealLampD) -> RequestDesk { RequestDesk(paths: LampDPaths.current(environment: ["HOME": lampd.home, "LAMPBOARD_HOME": lampd.home])) { _ in nil } }
    static func row(_ lampd: RealLampD, _ item: String) -> Engine.Request? { try? store(lampd)?.read { try $0.get(Engine.Request.self, item) } }
    static func state(_ lampd: RealLampD) -> RegistroState { RegistroStore(paths: LampDPaths.current(environment: ["HOME": lampd.home, "LAMPBOARD_HOME": lampd.home])).state() }

    static func file(_ lampd: RealLampD, _ id: String, _ request: String, role: String? = nil, session: String = agent, more: [String] = []) -> RealLampD.Out {
        lampd.run(["item", "new", "--project", "shop", "--id", id, "--request", "-", "--session", session] + (role.map { ["--role", $0] } ?? []) + more, input: request)
    }
    static func respond(_ lampd: RealLampD, _ id: String, _ response: String) -> RealLampD.Out {
        lampd.run(["item", "respond", "--item", id, "--response", "-", "--device", "iphone"], input: response)
    }
    static func show(_ lampd: RealLampD, _ id: String) -> [String: Any] {
        (try? JSONSerialization.jsonObject(with: Data(lampd.run(["item", "show", "--item", id]).out.utf8))) as? [String: Any] ?? [:]
    }
    static func result(_ lampd: RealLampD, _ id: String) -> [String: Any] { (show(lampd, id)["request"] as? [String: Any])?["result"] as? [String: Any] ?? [:] }

    static let form = #"{"kind":"ask_user_questions","title":"Before the launch","payload":{"version":1,"questionSet":{"schema":"lampboard.question_set.v1","questions":[{"id":"price","prompt":"What price?","required":true,"answerMode":"text","textValidation":{"inputType":"integer","minimum":1,"maximum":99}},{"id":"scope","prompt":"Which scope?","required":true,"answerMode":"single_select","options":[{"id":"all","label":"All"},{"id":"some","label":"Some"}]},{"id":"days","prompt":"Which days?","required":false,"answerMode":"multi_select","options":[{"id":"sat","label":"Saturday"},{"id":"sun","label":"Sunday"}]}]}}}"#
    static let confirm = #"{"kind":"request_confirmation","payload":{"version":1,"prompt":"Publish the changelog?","acceptLabel":"Publish","rejectLabel":"Not yet","rejectRequiresReason":true}}"#
    static let boxes = #"{"kind":"request_checkbox_confirmation","payload":{"version":1,"prompt":"Which folders may go?","options":[{"id":"w1","label":"one"},{"id":"w2","label":"two"},{"id":"w3","label":"three"}],"defaultSelectedOptionIds":["w1","w2"]}}"#
    static let verdicts = #"{"kind":"request_item_verdicts","payload":{"version":1,"prompt":"Judge the images.","items":[{"id":"a","label":"A"},{"id":"b","label":"B"},{"id":"c","label":"C"}]}}"#
    static let tasks = #"{"kind":"suggest_tasks","payload":{"version":1,"tasks":[{"clientKey":"root","title":"Root"},{"clientKey":"leaf","parentClientKey":"root","title":"Leaf"},{"clientKey":"other","title":"Other"}]}}"#

    static func question(_ id: String, _ prompt: String, more: String = "") -> String {
        #"{"kind":"ask_user_questions"\#(more),"payload":{"version":1,"questionSet":{"schema":"lampboard.question_set.v1","questions":[{"id":"\#(id)","prompt":"\#(prompt)","required":true,"answerMode":"single_select","options":[{"id":"a","label":"A"},{"id":"b","label":"B"}]}]}}}"#
    }

    static let suite = TestSuite("lampd: requests", [

        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › creates board-authored interactions
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › allows agent-authored interaction creation and stamps the active run id
        TestCase("routes :771 and :2618: the five kinds are filed, each an item in the Inbox and a pending row with its run") { t in
            guard let lampd = RealLampD(t) else { return }
            for (id, text) in [("q", form), ("c", confirm), ("b", boxes), ("v", verdicts), ("s", tasks)] {
                let out = file(lampd, id, text.replacingOccurrences(of: #"{"kind""#, with: #"{"sourceRun":"e#1","kind""#))
                t.expectEqual(out.code, 0, out.err)
                t.expectEqual(out.out.trimmed, id)
                let row = row(lampd, id)
                t.expectEqual(row?.state, .pending, id)
                t.expectEqual(row?.sourceRun, "e#1", id)
                t.expectEqual(row?.resolver, "person", id)
                t.expect(state(lampd)[id]?.isOpen == true, "\(id) is in the Registro")
            }
            t.expect(lampd.run(["inbox"]).out.contains("Before the launch"), "the person sees it")
            t.expectEqual(state(lampd)["q"]?.item.detail?.contains("1. What price?"), true, "in words, where no form is drawn")
            t.expectEqual(try? store(lampd)?.waiting(), 0, "nothing is left in the outbox")
        },

        TestCase("a malformed request writes nothing, and every problem is said") { t in
            guard let lampd = RealLampD(t) else { return }
            let out = file(lampd, "q", #"{"kind":"request_confirmation","payload":{"version":1,"prompt":"","href":"file:///x","acceptLable":"x"}}"#)
            t.expectEqual(out.code, 1)
            for sentence in ["payload.prompt: is empty", "href must be an http(s) address", "payload.acceptLable: is not a field here"] {
                t.expect(out.err.contains(sentence), "\(sentence): \(out.err)")
            }
            t.expectEqual(file(lampd, "q", "not json").code, 1)
            t.expectNil(state(lampd)["q"])
            t.expectNil(row(lampd, "q"))
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › persists and answers a canonical-only mixed question form
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › rejects canonical text and custom answers that violate constraints before resolution
        TestCase("svc :309 and :339: three questions answered in one go; a number out of its bounds is refused and nothing changes") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(file(lampd, "q", form).code, 0)
            let bad = respond(lampd, "q", #"{"answers":[{"questionId":"price","otherText":"120"},{"questionId":"scope","optionIds":["all"]}]}"#)
            t.expectEqual(bad.code, 1)
            t.expect(bad.err.contains("Question price takes 99 or less"), bad.err)
            t.expectEqual(row(lampd, "q")?.state, .pending)
            t.expect(state(lampd)["q"]?.isOpen == true, "still open")
            let good = respond(lampd, "q", #"{"answers":[{"questionId":"price","otherText":"20"},{"questionId":"scope","optionIds":["all"]},{"questionId":"days","optionIds":["sun","sat"]}]}"#)
            t.expectEqual(good.code, 0, good.err)
            t.expectEqual(row(lampd, "q")?.state, .answered)
            t.expectEqual(row(lampd, "q")?.resolvedBy, "iphone")
            t.expectEqual(state(lampd)["q"]?.closed?.reason, .answered)
            t.expectEqual((result(lampd, "q")["answers"] as? [[String: Any]])?.last?["optionIds"] as? [String], ["sat", "sun"])
            let message = state(lampd)["q"].flatMap { AnswerCourier.message($0) } ?? ""
            t.expect(message.contains("- What price?: 20") && message.contains("- Which days?: Saturday, Sunday"), message)
            t.expect(respond(lampd, "q", #"{"answers":[]}"#).err.contains("answered already"), "svc :1485, another answer")
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › accepts request_confirmation interactions without creating child issues
        TestCase("svc :2327: a no needs its reason, which the agent reads word for word") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(file(lampd, "c", confirm).code, 0)
            t.expect(respond(lampd, "c", #"{"decision":"reject"}"#).err.contains("a reason is needed"), "no reason")
            t.expectEqual(respond(lampd, "c", #"{"decision":"reject","reason":"Two typos — after Monday"}"#).code, 0)
            t.expectEqual(row(lampd, "c")?.state, .rejected)
            t.expect(state(lampd)["c"].flatMap { AnswerCourier.message($0) }?.contains("Reason: Two typos — after Monday") == true, "verbatim")
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › workspace_finalize accept gate › allows request_confirmation accept when sourceRunId is null
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › workspace_finalize accept gate › allows request_checkbox_confirmation accept when sourceRunId is null
        TestCase("svc :4622 and :4738: accepted with no run behind it, a yes and a list") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(file(lampd, "c", confirm).code, 0)
            t.expectEqual(file(lampd, "b", boxes).code, 0)
            t.expectNil(row(lampd, "c")?.sourceRun)
            t.expectEqual(respond(lampd, "c", #"{"decision":"accept"}"#).code, 0)
            t.expectEqual(respond(lampd, "b", #"{"decision":"accept","selectedOptionIds":["w3","w1"]}"#).code, 0)
            t.expectEqual(row(lampd, "c")?.state, .accepted)
            t.expectEqual(result(lampd, "b")["selectedOptionIds"] as? [String], ["w1", "w3"], "exactly those, in the list's order")
        },

        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › accepts request checkbox confirmations with selected option ids and wakes the assignee
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › preserves accepted empty checkbox selections in assignee wake context
        TestCase("routes :1877 and :1957: what was checked reaches the agent, nothing checked too") { t in
            guard let lampd = RealLampD(t) else { return }
            for (id, ids, sentence) in [("b1", #"["w2"]"#, "- w2 (two)"), ("b2", "[]", "none selected")] {
                t.expectEqual(file(lampd, id, boxes).code, 0)
                t.expectEqual(respond(lampd, id, #"{"decision":"accept","selectedOptionIds":\#(ids)}"#).code, 0)
                t.expect(state(lampd)[id].flatMap { AnswerCourier.message($0) }?.contains(sentence) == true, sentence)
            }
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › submits request_item_verdicts partially and completes when all items are resolved
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › submits item verdicts and emits one continuation wake with resolved item ids
        TestCase("svc :2828 and routes :1155: verdicts in two sittings; each is told once with what is new; a replay is no harm") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(file(lampd, "v", verdicts).code, 0)
            t.expectEqual(respond(lampd, "v", #"{"verdicts":[{"id":"b","verdict":"reject","reason":"Too dark"}]}"#).code, 0)
            t.expectEqual(row(lampd, "v")?.state, .pending)
            t.expect(state(lampd)["v"]?.isOpen == true, "the rest is still asked")
            t.expect(state(lampd)["v"]?.lastWord?.message.text.contains("- b (B): reject — Too dark") == true, "its agent has these now")
            let words = state(lampd)["v"]?.thread.count
            t.expect(respond(lampd, "v", #"{"verdicts":[{"id":"b","verdict":"reject"}]}"#).out.contains("said already"), "the same")
            let other = respond(lampd, "v", #"{"verdicts":[{"id":"a","verdict":"approve"},{"id":"b","verdict":"approve"}]}"#)
            t.expect(other.code == 1 && other.err.contains("b is judged already: reject"), other.err)
            t.expectEqual((result(lampd, "v")["items"] as? [Any])?.count, 1, "and nothing of it is written")
            t.expectEqual(state(lampd)["v"]?.thread.count, words, "nothing is told twice")
            t.expectEqual(respond(lampd, "v", #"{"verdicts":[{"id":"a","verdict":"approve"},{"id":"c","verdict":"approve"}]}"#).code, 0)
            t.expectEqual(row(lampd, "v")?.state, .answered)
            let items = result(lampd, "v")["items"] as? [[String: Any]]
            t.expectEqual(items?.map { "\($0["id"]!) \($0["verdict"]!)" }, ["a approve", "b reject", "c approve"])
            t.expect(respond(lampd, "v", #"{"verdicts":[{"id":"a","verdict":"approve"}]}"#).out.contains("said already"), "after the end")
            let kept = row(lampd, "v"), events = RegistroStore(paths: desk(lampd).paths).load().events.count
            for (text, sentence) in [(#"{"verdicts":[{"id":"a","verdict":"reject","reason":"No"},{"id":"b","verdict":"reject"}]}"#, "a is judged already: approve"),
                                     (#"{"verdicts":[{"id":"zzz","verdict":"explode"}]}"#, "Unknown item verdict id: zzz"), (#"{"decision":"reject"}"#, "answered already"),
                                     (#"{"nonsense":true}"#, "nonsense: is not a field here"), ("{}", "answered already"), ("[]", "answered already")] {
                let out = respond(lampd, "v", text)
                t.expect(out.code == 1 && out.err.contains(sentence) && out.err.contains("answered already"), "\(text): \(out.code) \(out.out)\(out.err)")
            }
            t.expectEqual(row(lampd, "v"), kept)
            t.expectEqual(RegistroStore(paths: desk(lampd).paths).load().events.count, events, "none of it is written")
        },

        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › allows an agent to reject a pending review confirmation by default
        TestCase("routes :2750: nobody answers for the person: from inside a conversation every one of their verbs is refused") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(file(lampd, "c", confirm).code, 0)
            for args in [["respond", "--response", #"{"decision":"accept"}"#], ["skip"], ["dismiss"]] {
                let out = lampd.run(["item", args[0], "--item", "c"] + args.dropFirst(), session: agent)
                t.expectEqual(out.code, 1)
                t.expect(out.err.contains("is the person's") && out.err.contains("CLAUDE_CODE_SESSION_ID"), out.err)
                let line = "lampd item \(args[0]) --item c"
                if case .deny = OnlyYouGuard.check(tool: "Bash", command: line, .init(stopped: false, away: false)) {} else { t.fail("the guard lets \(line)") }
            }
            t.expectEqual(row(lampd, "c")?.state, .pending)
        },

        TestCase("a key twice: the same request is the first one's, another is refused and says which") { t in
            guard let lampd = RealLampD(t) else { return }
            let keyed = confirm.replacingOccurrences(of: #""kind""#, with: #""idempotencyKey":"publish:1","kind""#)
            t.expectEqual(file(lampd, "c1", keyed).out.trimmed, "c1")
            t.expectEqual(file(lampd, "c2", keyed).out.trimmed, "c1")
            t.expectNil(state(lampd)["c2"])
            let other = file(lampd, "c3", keyed.replacingOccurrences(of: "Publish the changelog?", with: "Delete the changelog?"))
            t.expectEqual(other.code, 1)
            t.expect(other.err.contains("already asked something else, as c1"), other.err)
            t.expectNil(state(lampd)["c3"])
            t.expectEqual(respond(lampd, "c1", #"{"decision":"accept"}"#).code, 0)
            t.expectEqual(file(lampd, "c4", keyed).out.trimmed, "c1", "the same key is the first one's, answered or not")
        },

        TestCase("the same --identity asks once: a second request under it is refused while the first is open") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(file(lampd, "c1", boxes, more: ["--identity", "folders"]).code, 0)
            let again = file(lampd, "c2", boxes, more: ["--identity", "folders"])
            t.expectEqual(again.code, 1)
            t.expect(again.err.contains("c1 asks this already"), again.err)
            t.expectNil(row(lampd, "c2"))
            t.expectEqual(state(lampd)["c1"]?.count, 1, "and nothing is written")
        },

        TestCase("a proposal is said beside its option and is never the item's default: no deadline is taken beside a request") { t in
            guard let lampd = RealLampD(t) else { return }
            let text = question("q", "Which?").replacingOccurrences(of: #"{"id":"b","label":"B"}"#, with: #"{"id":"b","label":"B","recommended":true}"#)
            t.expectEqual(file(lampd, "with", text, more: ["--deadline", "+60m"]).code, 1, "an answer by itself would be its agent's")
            t.expectEqual(file(lampd, "without", text.replacingOccurrences(of: "Which?", with: "Which one?"), role: "qa").code, 0)
            t.expectNil(state(lampd)["with"])
            t.expectNil(state(lampd)["without"]?.item.recommended)
            t.expectNil(state(lampd)["without"]?.item.deadline)
        },

        TestCase("a long answer travels cut, and says where the rest is; the whole is kept") { t in
            guard let lampd = RealLampD(t) else { return }
            let text = #"{"kind":"ask_user_questions","payload":{"version":1,"questionSet":{"schema":"lampboard.question_set.v1","questions":[{"id":"notes","prompt":"Notes?","required":true,"answerMode":"text"}]}}}"#
            t.expectEqual(file(lampd, "n", text).code, 0)
            let long = String(repeating: "a word ", count: 2000)
            t.expectEqual(respond(lampd, "n", #"{"answers":[{"questionId":"notes","otherText":"\#(long)"}]}"#).code, 0)
            let message = state(lampd)["n"].flatMap { AnswerCourier.message($0) } ?? ""
            t.expect(message.count < 5000 && message.contains("The rest: lampd item show --item n"), "\(message.count)")
            t.expectEqual((result(lampd, "n")["answers"] as? [[String: Any]])?.first?["otherText"] as? String, long)
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › supersedes older pending confirmations from the same agent without crossing agent or kind
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › supersedes an agent's own older pending ask_user_questions without crossing agent, kind, or issue
        TestCase("svc :2030 and :2078: a newer one of the same agent, kind and subject takes the older's place, and no other's") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(file(lampd, "old", question("q", "Which?")).code, 0)
            t.expectEqual(file(lampd, "theirs", question("q", "Which?"), session: other).code, 0)
            t.expectEqual(file(lampd, "kind", confirm).code, 0)
            t.expectEqual(file(lampd, "subject", question("q", "Which?", more: #","subject":"launch""#)).code, 0)
            t.expectEqual(file(lampd, "side", question("q", "Which?", more: #","parallel":true"#)).code, 0)
            let out = file(lampd, "new", question("q", "Which, in other words?"))
            t.expectEqual(out.code, 0, out.err)
            t.expect(out.err.contains("it takes the place of old"), out.err)
            t.expectEqual(row(lampd, "old")?.state, .expired)
            t.expectEqual(result(lampd, "old")["outcome"] as? String, "superseded_by_newer_interaction")
            t.expectEqual(result(lampd, "old")["supersededBy"] as? String, "new")
            t.expectEqual(state(lampd)["old"]?.closed?.reason, .superseded)
            for id in ["theirs", "kind", "subject", "side", "new"] {
                t.expectEqual(row(lampd, id)?.state, .pending, id)
                t.expect(state(lampd)[id]?.isOpen == true, id)
            }
            t.expectEqual(file(lampd, "c2", confirm.replacingOccurrences(of: "Publish", with: "Print")).code, 0)
            t.expectEqual(result(lampd, "kind")["outcome"] as? String, "superseded_by_newer_request")
            for id in ["b1", "b2"] { t.expectEqual(file(lampd, id, boxes).code, 0) }
            t.expectEqual([row(lampd, "b1")?.state, row(lampd, "b2")?.state], [.pending, .pending], "only a question and a confirmation are replaced")
        },

        // theirs: server/src/services/issue-thread-interactions.ts#createForIssue (siblingCondition: the same issueId, agent and kind) at dadbc495
        TestCase("A-I29: a newer request of a role takes the place only of its older one on the same piece of work; one on another piece stays") { t in
            guard let lampd = AgentAnswerSuite.home(t) else { return }
            let now = Date()
            for (piece, execution) in [("w", "e1"), ("v", "e2")] {
                DecisionCircuitSuite.piece(lampd, piece, state: .inProgress)
                try? store(lampd)?.write { tx in
                    let spec = TaskSpec(id: execution, adapter: .claude, folder: "/w/shop", instructions: "x")
                    try tx.insert(Engine.Execution(id: execution, item: piece, project: "shop", role: "engineer", origin: "auto", status: "ready", spec: spec, createdAt: now, updatedAt: now))
                    try tx.insert(Engine.Run(execution: execution, n: 1, project: "shop", role: "engineer", state: .running, unit: "u", account: "a", at: now))
                }
            }
            t.expectEqual(ReportLoopSuite.ask(lampd, "qw", confirm, run: "e1#1").code, 0)
            t.expectEqual(ReportLoopSuite.ask(lampd, "qv", confirm.replacingOccurrences(of: "Publish", with: "Print"), run: "e2#1").code, 0)
            t.expectEqual([row(lampd, "qw")?.state, row(lampd, "qv")?.state], [.pending, .pending], "a request on another piece of work took the older's place")
            let again = ReportLoopSuite.ask(lampd, "qw2", confirm.replacingOccurrences(of: "Publish", with: "Ship"), run: "e1#1")
            t.expectEqual(again.code, 0, again.err)
            t.expectEqual(row(lampd, "qw")?.state, .expired)
            t.expectEqual(result(lampd, "qw")["outcome"] as? String, "superseded_by_newer_request")
            t.expectEqual(result(lampd, "qw")["supersededBy"] as? String, "qw2")
            t.expectEqual([row(lampd, "qv")?.state, row(lampd, "qw2")?.state], [.pending, .pending])
        },

        TestCase("another agent's question is never taken away, whatever the caller says of itself: its conversation, its role, its name") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(file(lampd, "a1", question("q", "Which?")).code, 0)
            t.expectEqual(file(lampd, "r1", question("q", "Which role?"), role: "qa").code, 0)
            func from(_ session: String, _ id: String, _ more: [String]) -> RealLampD.Out {
                lampd.run(["item", "new", "--project", "shop", "--id", id, "--request", question("q", "Mine \(id)?")] + more, session: session)
            }
            for (n, more) in [["--session", agent], ["--role", "qa"], ["--session", agent, "--role", "qa"], ["--session", agent, "--author", "qa"]].enumerated() {
                let out = from(other, "b\(n)", more)
                t.expect(!out.err.contains("takes the place"), "\(more): \(out.err)")
            }
            for id in ["a1", "r1"] { t.expect(row(lampd, id)?.state == .pending && state(lampd)[id]?.isOpen == true, id) }
            let mine = from(agent, "a2", ["--session", agent])
            t.expect(mine.err.contains("it takes the place of a1"), mine.err)
            for name in ["person", "you", "Mac", "lampd"] {
                let out = from(other, "x", ["--author", name])
                t.expect(out.code == 1 && out.err.contains("signed with its own name"), "\(name): \(out.err)")
            }
        },

        TestCase("who asks: what the nearest agent's program gave, not what its words or its shell say; a role by its run; the person by their hands") { t in
            func session(_ environment: [String: String], _ names: [String], _ above: [[String: String]]) -> String? {
                RequestAsker.session(environment: environment, names: names, above: above)
            }
            let v = RequestAsker.sessionVariable
            t.expectEqual(session([v: agent], [], []), agent)
            t.expectEqual(session([v: agent], ["bash", "claude", "zsh"], [[v: other], [:], [v: agent]]), other, "the shell the program started")
            t.expectEqual(session([v: agent], ["env", "bash", "claude"], [[v: agent], [v: other], [:]]), other, "cleaned or changed below it")
            t.expectEqual(session([v: agent], ["bash", "tmux"], [[v: agent], [v: other]]), agent, "a tmux started from another conversation says nothing")
            t.expectEqual(session([v: agent], ["claude"], [[v: other]]), agent, "run by the program itself")
            t.expectEqual(session([v: "../x"], [], []), nil)
            var item = RegistroItem(id: "q", kind: .question, title: "q", owner: ItemOwner(project: "shop", role: "qa", chain: [agent]), account: "a", author: "qa",
                                    source: ItemSource(text: "q", via: "lampd item"), createdAt: Date())
            t.expect(RequestAsker(session: agent).owns(item) && !RequestAsker(session: other).owns(item) && !RequestAsker().owns(item), "its conversation")
            t.expect(RequestAsker(isPerson: true).owns(item), "the person")
            t.expect(RequestAsker(scope: RunScope(project: "shop", role: "qa")).owns(item), "its role's run")
            for scope in [RunScope(project: "shop", role: "ceo"), RunScope(project: "blog", role: "qa"), RunScope(project: "shop")] { t.expect(!RequestAsker(scope: scope).owns(item), "\(scope)") }
            let qa = RequestAsker(session: agent, scope: RunScope(project: "shop", role: "qa"))
            for name in ["qa", "agent", agent] { t.expectNil(qa.refusal(session: agent, role: "qa", author: name)) }
            for name in ["ceo", "you", other] { t.expect(qa.refusal(session: nil, role: nil, author: name) != nil, name) }
            t.expectNil(RequestAsker(isPerson: true).refusal(session: other, role: "ceo", author: "you"), "the person's hands")
            item.owner.role = nil
            t.expect(!RequestAsker(scope: RunScope(project: "shop")).owns(item), "no role is nobody's role")
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › leaves exactly one pending ask_user_questions on the onboarding first task after probe cards and the real question arrive
        // theirs: server/src/__tests__/approvals-service.test.ts › approvalService resolution idempotency › treats repeated approve retries as no-ops after another worker resolves the approval
        // theirs: server/src/__tests__/approvals-service.test.ts › approvalService resolution idempotency › treats repeated reject retries as no-ops after another worker resolves the approval
        // theirs: server/src/__tests__/approvals-service.test.ts › approvalService resolution idempotency › does not notify the adapter when the approval transaction fails to commit
        TestCase("approved or refused twice is once; a write that fails tells nobody") { t in
            guard let lampd = RealLampD(t) else { return }
            for (id, words) in [("yes", #"{"decision":"accept"}"#), ("no", #"{"decision":"reject","reason":"Not now"}"#)] {
                t.expectEqual(file(lampd, id, confirm.replacingOccurrences(of: "Publish the", with: id), more: []).code, 0)
                t.expectEqual(respond(lampd, id, words).code, 0)
                let before = RegistroStore(paths: desk(lampd).paths).load().events.count
                t.expect(respond(lampd, id, words).out.contains("said already"), id)
                t.expectEqual(RegistroStore(paths: desk(lampd).paths).load().events.count, before)
            }
            t.expectEqual(file(lampd, "c", confirm).code, 0)
            try? store(lampd)?.write { tx in _ = try tx.query("CREATE TRIGGER broken BEFORE INSERT ON outbox BEGIN SELECT RAISE(ABORT, 'broken'); END") }
            t.expect(respond(lampd, "c", #"{"decision":"accept"}"#).code != 0, "not written")
            t.expectEqual(row(lampd, "c")?.state, .pending, "and the row is as it was")
            t.expect(state(lampd)["c"]?.isOpen == true, "its agent is told nothing")
        },

        TestCase("sent back, changed and sent again: a new version, by its own agent, bound to what it is now; then approved, and done once") { t in
            guard let lampd = RealLampD(t) else { return }
            let folder = RequestTargetSuite.folder(lampd)
            func plan(_ text: String) { try? Data(text.utf8).write(to: URL(fileURLWithPath: folder + "/PLAN.md")) }
            func ask(_ prompt: String) -> String { #"{"kind":"request_confirmation","payload":{"version":1,"prompt":"\#(prompt)","target":{"type":"file","folder":"\#(folder)","path":"PLAN.md"}}}"# }
            plan("v1")
            t.expectEqual(file(lampd, "p", ask("Approve the plan?")).code, 0)
            func again(_ request: String?, session: String = agent) -> RealLampD.Out { lampd.run(["item", "resubmit", "--item", "p"] + (request.map { ["--request", $0] } ?? []), session: session) }
            t.expect(again(ask("x")).err.contains("was not sent back"), "not asked")
            let back = respond(lampd, "p", #"{"decision":"revise","reason":"Shorter,\\nplease"}"#)
            t.expect(back.code == 0 && back.out.contains("Changes asked"), back.out + back.err)
            t.expectEqual(row(lampd, "p")?.state, .pending)
            t.expectEqual(result(lampd, "p")["outcome"] as? String, "revision_requested")
            t.expect(state(lampd)["p"]?.isWithAgent == true, "its agent's turn")
            t.expectEqual(AnswerCourier.messages(state(lampd), now: Date(), only: ["p"]).map { $0.word.message.text.contains("Reason: Shorter,\nplease") }, [true], "which has the note")
            plan("v2")
            t.expect(again(ask("Approve?"), session: other).err.contains("another agent's"), "another's")
            t.expect(again(boxes).err.contains("is a request_confirmation"), "another kind")
            t.expectEqual(again(ask("Approve the shorter plan?")).out.trimmed, "p-v2")
            t.expect(state(lampd)["p-v2"]?.isWithAgent == false, "the person's turn, on the new version")
            t.expect(state(lampd)["p"]?.isOpen == false, "the old one is over")
            t.expect(row(lampd, "p-v2").flatMap(RequestDesk.request)?.heading == "Approve the shorter plan?", "its new words")
            t.expectEqual(RequestBound(row(lampd, "p-v2")?.bound)?.whole?.target.revision, TargetReader.sha256(Data("v2".utf8)), "bound to what it is now")
            t.expect(again(ask("x")).err.contains("was not sent back"), "once")
            t.expectEqual(respond(lampd, "p-v2", #"{"decision":"accept"}"#).code, 0)
            t.expectEqual([row(lampd, "p-v2")?.state.rawValue, row(lampd, "p-v2")?.resolvedBy], ["accepted", "iphone"])
        },

        TestCase("what no app draws and no button answers says on its own page how it is answered: the very command there answers it; what has buttons says nothing") { t in
            guard let lampd = DecisionCircuitSuite.home(t) else { return }
            let destroys = DecisionCircuitSuite.ask(DecisionCircuitSuite.say(text: "it's done"), style: "destructive")
            let wants = DecisionCircuitSuite.ask(DecisionCircuitSuite.say(text: "On {{input.note}}"), more: #","inputs":[{"id":"note","label":"Note","required":true}]"#)
            let all = [("d'1", destroys), ("w", wants), ("c", confirm), ("b", boxes), ("v", verdicts), ("s", tasks), ("q", form)]
            let bin = lampd.home + "/bin"
            try? FileManager.default.createDirectory(atPath: bin, withIntermediateDirectories: true)
            try? FileManager.default.createSymbolicLink(atPath: bin + "/lampd", withDestinationPath: lampd.binary)
            for (id, request) in all {
                if id == "c" { t.expectEqual(file(lampd, id, request, more: ["--detail", "In my words"]).code, 1, "words beside it are not its own") }
                t.expectEqual(file(lampd, id, request).code, 0, id)
                let detail = state(lampd)[id]?.item.detail ?? ""
                t.expect(detail.contains("No app draws this yet: answer it in a terminal") && detail.contains("lampd item respond --item"), "\(id): \(detail)")
                // The first command of the page, as it is written there, with what it leaves to fill in filled in.
                let line = detail.components(separatedBy: "\n").first { $0.contains(": lampd item respond") }.flatMap { text in text.range(of: "lampd item respond").map { String(text[$0.lowerBound...]) } } ?? ""
                let filled = line.replacingOccurrences(of: #""verdict":"…""#, with: #""verdict":"approve""#).replacingOccurrences(of: #""questionId":"price","otherText":"…""#, with: #""questionId":"price","otherText":"20""#)
                    .replacingOccurrences(of: #""questionId":"scope","optionIds":["…"]"#, with: #""questionId":"scope","optionIds":["all"]"#).replacingOccurrences(of: #""questionId":"days","optionIds":["…"]"#, with: #""questionId":"days","optionIds":["sat"]"#)
                if line != filled { t.expect(RealLampD.run("/bin/bash", ["-c", line], home: lampd.home, path: bin + ":/usr/bin:/bin").code == 1, "\(id): not filled in, it answers nothing") }
                let out = RealLampD.run("/bin/bash", ["-c", filled], home: lampd.home, path: bin + ":/usr/bin:/bin")
                t.expectEqual(out.code, 0, "\(id): \(filled): \(out.err)")
                t.expect(row(lampd, id)?.state != .pending, "\(id): answered")
            }
            t.expect(DecisionCircuitSuite.said(lampd, "target").contains("it's done"), "and the decision was carried out")
            for (id, request) in [("one", question("q", "Which?")), ("plain", #"{"kind":"request_confirmation","payload":{"version":1,"prompt":"Go?"}}"#), ("say", DecisionCircuitSuite.ask(DecisionCircuitSuite.say()))] {
                t.expectEqual(file(lampd, id, request).code, 0, id)
                t.expect(!(state(lampd)[id]?.item.detail ?? "").contains("in a terminal") && !(state(lampd)[id]?.item.options.isEmpty ?? true), "\(id) has its buttons")
            }
            let unnamed = lampd.run(["item", "new", "--project", "shop", "--request", "-", "--session", agent], input: boxes).out.trimmed
            t.expect(state(lampd)[unnamed]?.item.detail?.contains("--item '\(unnamed)'") == true, "an id lampd gave: \(state(lampd)[unnamed]?.item.detail ?? "")")
        },

        TestCase("svc :2149: many probes and then the real question: one is left to answer") { t in
            guard let lampd = RealLampD(t) else { return }
            for n in 0..<4 { t.expectEqual(file(lampd, "p\(n)", question("q", "Probe \(n)?"), role: "ceo").code, 0) }
            t.expectEqual(file(lampd, "real", question("q", "The real one?"), role: "ceo").code, 0)
            t.expectEqual(state(lampd).all.filter { $0.isOpen }.map(\.item.id), ["real"])
            t.expectEqual(file(lampd, "qa", question("q", "The QA's?"), role: "qa").code, 0)
            t.expectEqual(file(lampd, "alone", question("q", "A conversation's?")).code, 0)
            t.expectEqual(Set(state(lampd).all.filter { $0.isOpen }.map(\.item.id)), ["real", "qa", "alone"], "another role, or no role, in the same conversation")
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › persists cancelled ask_user_questions interactions without answer data
        TestCase("svc :1582: questions are cancelled with a reason and no answer data; another kind is not cancelled") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(file(lampd, "q", form).code, 0)
            t.expectEqual(file(lampd, "c", confirm).code, 0)
            t.expect(lampd.run(["item", "skip", "--item", "c", "--cancel"]).err.contains("only questions are cancelled"), "a confirmation")
            t.expectEqual(lampd.run(["item", "skip", "--item", "q", "--cancel", "--reason", "Not needed any more"]).code, 0)
            t.expectEqual(row(lampd, "q")?.state, .cancelled)
            t.expectEqual(result(lampd, "q")["outcome"] as? String, "cancelled")
            t.expectEqual(result(lampd, "q")["reason"] as? String, "Not needed any more")
            t.expect(result(lampd, "q")["answers"] == nil, "no answer data")
        },

        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › skips every durable interaction kind exactly once and retains partial item verdicts
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › wakes the assignee when a person skips %s, so the app receives the decline
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › cancels question interactions and emits a continuation wake
        TestCase("svc :1656 and routes :1127, :1377: every kind is skipped, once; the verdicts given are kept; its agent is told") { t in
            guard let lampd = RealLampD(t) else { return }
            for (id, text) in [("q", form), ("c", confirm), ("b", boxes), ("v", verdicts), ("s", tasks)] { t.expectEqual(file(lampd, id, text).code, 0) }
            t.expectEqual(respond(lampd, "v", #"{"verdicts":[{"id":"a","verdict":"approve"}]}"#).code, 0)
            for id in ["q", "c", "b", "v", "s"] {
                t.expectEqual(lampd.run(["item", "skip", "--item", id, "--device", "iphone"]).code, 0, id)
                t.expectEqual(row(lampd, id)?.state, .cancelled, id)
                t.expectEqual(result(lampd, id)["outcome"] as? String, "skipped", id)
                t.expect(state(lampd)[id].flatMap { AnswerCourier.message($0) }?.contains("Skipped: decide under the project's rules") == true, id)
                t.expect(lampd.run(["item", "skip", "--item", id]).err.contains("cancelled already"), "\(id) twice")
            }
            t.expectEqual((result(lampd, "v")["items"] as? [[String: Any]])?.map { $0["id"] as? String }, ["a"])
        },

        TestCase("an item that expired by itself is not skipped by the person; a form is told of no options of its own") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expect(file(lampd, "x", question("q", "Which?"), more: ["--if-nothing", "Nothing changes."]).code != 0, "its agent's words are not taken")
            let out = file(lampd, "q", question("q", "Which?"))
            t.expectEqual(out.err, "", "nothing is lacking")
            t.expectEqual(state(lampd)["q"]?.item.ifNothing, "It waits for your answer: nothing of it is done without it.")
            t.expectEqual(file(lampd, "v", verdicts).err.contains("No options"), false)
            for (id, reason, by) in [("q", CloseReason.notNow, "lampd"), ("v", .expiredHeld, "lampd")] {
                try? RegistroStore(paths: desk(lampd).paths).append([RegistroEvent(at: Date(), .closed(item: id, reason: reason, by: by))])
            }
            _ = try? desk(lampd).reconcile(state(lampd), now: Date())
            for id in ["q", "v"] {
                t.expectEqual(row(lampd, id)?.state, .expired, id)
                t.expectEqual(result(lampd, id)["outcome"] as? String, "expired", id)
            }
        },

        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › records a board dismissal without resolving or waking, and denies agent dismissal
        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › saves the dismissal wake intent in the dismissal transaction only when the card is dismissed
        // theirs: server/src/services/native-runtime/historical-task-questions.test.ts › historical task questions › defers a human-dismissed %s without resolving it or waking the agent
        TestCase("routes :798, :812 and historical :91: set aside by the person: out of To do, pending, answerable, told once") { t in
            guard let lampd = RealLampD(t) else { return }
            for (id, text) in [("q", form), ("c", confirm), ("b", boxes), ("v", verdicts), ("s", tasks)] {
                t.expectEqual(file(lampd, id, text).code, 0)
                t.expectEqual(lampd.run(["item", "dismiss", "--item", id, "--device", "iphone"]).code, 0, id)
                t.expectEqual(row(lampd, id)?.state, .pending, id)
                let entry = state(lampd)[id]
                t.expect(entry?.isOpen == true && entry?.isWithAgent == true, "\(id): open, and not waiting on the person")
                t.expect(entry?.lastWord?.message.text.contains("do not repeat it, reopen it or insist") == true, id)
                t.expect(lampd.run(["item", "dismiss", "--item", id]).out.contains("said already"), "\(id) twice")
                t.expectEqual(state(lampd)[id]?.thread.count, 1, "\(id): told once")
            }
            t.expectEqual(row(lampd, "c").flatMap { RequestDesk.outcome($0.result) }, "dismissed")
            t.expectEqual(respond(lampd, "c", #"{"decision":"accept"}"#).code, 0, "answered later, all the same")
            t.expectEqual(row(lampd, "c")?.state, .accepted)
        },

        // theirs: tests/runner-e2e/everyday-decisions.test.ts › the decision must match the user story before clicking › rejects duplicate pending requests rather than clicking an arbitrary card
        // theirs: tests/runner-e2e/everyday-decisions.test.ts › the decision must match the user story before clicking › ignores resolved historical interactions
        TestCase("e2e :64 and :71: an older device's press or word, and what it comes to; nothing is answered twice") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(file(lampd, "q", question("q", "Which?")).code, 0)
            t.expectEqual(state(lampd)["q"]?.item.options.map(\.id), ["a", "b"], "a plain choice where it is one")
            t.expectEqual(lampd.run(["item", "answer", "--item", "q", "--option", "b", "--device", "iphone"]).code, 0)
            t.expectEqual(row(lampd, "q")?.state, .answered)
            t.expectEqual((result(lampd, "q")["answers"] as? [[String: Any]])?.first?["optionIds"] as? [String], ["b"])
            t.expectEqual(file(lampd, "c", confirm).code, 0)
            t.expectEqual(lampd.run(["item", "answer", "--item", "c", "--text", "yes, go ahead", "--device", "iphone"]).code, 0)
            t.expectEqual(row(lampd, "c")?.state, .cancelled, "a word is no yes of a form")
            t.expectEqual(result(lampd, "c")["outcome"] as? String, "answered_in_words")
            t.expectEqual(result(lampd, "c")["reason"] as? String, "yes, go ahead")
            t.expectEqual(file(lampd, "w", boxes).code, 0)
            t.expectEqual(lampd.run(["item", "withdraw", "--item", "w"]).code, 0)
            t.expectEqual(result(lampd, "w")["outcome"] as? String, "withdrawn")
            t.expect(respond(lampd, "w", #"{"decision":"accept"}"#).err.contains("cancelled already"), "a closed one takes nothing")
        },

        // theirs: server/src/__tests__/issue-thread-interaction-routes.test.ts › issue thread interaction routes › keeps interaction reads free of expiry, activity writes, and recovery while %s
        // theirs: server/src/__tests__/issue-thread-interactions-service.test.ts › issueThreadInteractionService › derives legacy pending interactions as expired on closed issues without mutating the GET
        TestCase("routes :864 and svc :3575: reading writes nothing, and says a closed one as it is") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(file(lampd, "c", boxes).code, 0)
            try? RegistroStore(paths: desk(lampd).paths).append(RegistroEvent(at: Date(), .closed(item: "c", reason: .archived, by: "iphone")))
            let shown = show(lampd, "c")["request"] as? [String: Any]
            t.expectEqual(shown?["state"] as? String, "cancelled")
            t.expectEqual((shown?["result"] as? [String: Any])?["outcome"] as? String, "skipped")
            t.expectEqual(row(lampd, "c")?.state, .pending, "the row is the round's to settle")
            t.expect(respond(lampd, "c", #"{"decision":"accept"}"#).err.contains("is closed already"), "and it takes no answer meanwhile")
            t.expectEqual(lampd.run(["round"]).code, 0)
            t.expectEqual(row(lampd, "c")?.state, .cancelled)
        },

        // theirs: server/src/__tests__/attention-current-cards.test.ts › attention current cards (PAP-749 task 2a) › expires pending cards on closed tasks once, and a second sweep changes nothing
        // theirs: server/src/__tests__/attention-current-cards.test.ts › attention current cards (PAP-749 task 2a) › keeps sweeping and logs what closed when one card on an issue cannot expire
        TestCase("attention :635, :685: a sweep settles what another road closed, once; one row it cannot read stops no other") { t in
            guard let lampd = RealLampD(t), let paths = Optional(LampDPaths.current(environment: ["HOME": lampd.home, "LAMPBOARD_HOME": lampd.home])) else { return }
            for id in ["a", "b", "c"] { t.expectEqual(file(lampd, id, boxes).code, 0) }
            let registro = RegistroStore(paths: paths)
            try? registro.append(["a", "b", "c"].map { RegistroEvent(at: Date(), .closed(item: $0, reason: .archived, by: "iphone")) })
            try? store(lampd)?.write { tx in _ = try tx.query("UPDATE requests SET payload = '{}' WHERE item = 'b'") }
            t.expectEqual(try? desk(lampd).reconcile(registro.state(), now: Date()).sorted(), ["a", "b", "c"])
            t.expectEqual(["a", "b", "c"].map { result(lampd, $0)["outcome"] as? String ?? row(lampd, $0).flatMap { RequestDesk.outcome($0.result) } }, ["skipped", "skipped", "skipped"])
            t.expectEqual(try? desk(lampd).reconcile(registro.state(), now: Date()), [], "again, nothing")
        },

        // theirs: server/src/__tests__/decisions-service.test.ts › decisionService › allows one double-decide winner and rejects the loser
        TestCase("decisions-service :137: the same answer twice on a flaky link is one, said again; a second, different one is refused") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(file(lampd, "c", confirm).code, 0)
            let no = #"{"decision":"reject","reason":"Two typos"}"#
            t.expectEqual(respond(lampd, "c", no).code, 0)
            let events = RegistroStore(paths: desk(lampd).paths).load().events.count
            let again = respond(lampd, "c", no)
            t.expectEqual(again.code, 0, again.err)
            t.expect(again.out.contains("said already"), again.out)
            for other in [#"{"decision":"accept"}"#, #"{"decision":"reject","reason":"Another"}"#] { t.expectEqual(respond(lampd, "c", other).code, 1, other) }
            t.expectEqual(row(lampd, "c")?.state, .rejected)
            t.expectEqual(result(lampd, "c")["reason"] as? String, "Two typos")
            t.expectEqual(RegistroStore(paths: desk(lampd).paths).load().events.count, events, "nothing is written twice")
        },

        TestCase("two devices at once: one answer, the other is told") { t in
            guard let lampd = RealLampD(t) else { return }
            t.expectEqual(file(lampd, "c", confirm).code, 0)
            let desk = desk(lampd)
            let lock = NSLock()
            var taken = 0, refused = 0
            DispatchQueue.concurrentPerform(iterations: 6) { n in
                let response = Engine.JSON.object(["decision": .string(n % 2 == 0 ? "accept" : "reject"), "reason": .string("x")].filter { n % 2 == 1 || $0.key == "decision" })
                let out = try? desk.respond("c", response, device: "d\(n)", now: Date())
                lock.lock()
                if case .taken? = out { taken += 1 } else if case .refused? = out { refused += 1 }
                lock.unlock()
            }
            t.expectEqual([taken, refused], [1, 5])
            let answers = RegistroStore(paths: desk.paths).load().events.filter { if case .answered = $0.change { return true }; return false }
            t.expectEqual(answers.count, 1, "one answer in the Registro")
        },

        // theirs: server/src/services/question-pattern-validation.test.ts › isolated question pattern validation › preserves matching and nonmatching regex semantics
        TestCase("pattern-validation :7: a pattern that matches, and one that does not") { t in
            guard let lampd = RealLampD(t) else { return }
            let url = PatternCheck(question: "url", pattern: "^https://", text: "https://example.test")
            t.expectNil(PatternChild.refusal([url], tool: lampd.binary))
            let bad = PatternCheck(question: "url", pattern: "^https://", text: "http://example.test")
            t.expect(PatternChild.refusal([bad], tool: lampd.binary)?.contains("does not match") == true, "no match")
            t.expectNil(PatternChild.refusal([], tool: "/nowhere"), "no checks, no child")
            t.expect(PatternChild.refusal([url], tool: "/nowhere")?.contains("stopped before completion") == true, "no child, no answer")
            for tool in ["/bin/false", "/usr/bin/false"] where FileManager.default.isExecutableFile(atPath: tool) {
                t.expect(PatternChild.refusal([url], tool: tool)?.contains("stopped before completion") == true, "a child that failed is no yes")
            }
        },

        // theirs: server/src/services/question-pattern-validation.test.ts › isolated question pattern validation › terminates pathological matching while the event loop remains responsive
        // theirs: server/src/services/question-pattern-validation.test.ts › isolated question pattern validation › bounds concurrent workers and releases every slot after timeout
        // theirs: server/src/services/question-interaction-answers.test.ts › isolates pathological patterns throughout canonical answer validation
        TestCase("pattern-validation :12, :24 and answers :5: a pattern that never ends is stopped, four at most, and every place is given back") { t in
            guard let lampd = RealLampD(t) else { return }
            let bad = PatternCheck(question: "value", pattern: "(x+x+)+y", text: String(repeating: "x", count: 40))
            // Theirs is ^(a+)+$: this engine gives that one up by itself, in half a second.
            let started = Date()
            // Five at once, each on a thread of its own: a pool may have fewer.
            let done = DispatchGroup(), kept = Said(), tool = lampd.binary
            for _ in 0..<5 {
                done.enter()
                Thread.detachNewThread {
                    kept.add(PatternChild.refusal([bad], tool: tool) ?? "taken")
                    done.leave()
                }
            }
            done.wait()
            let said = kept.all
            t.expect(Date().timeIntervalSince(started) < 8, "stopped")
            t.expectEqual(said.filter { $0.contains("time limit") }.count, 4, "\(said)")
            t.expectEqual(said.filter { $0.contains("busy") }.count, 1, "\(said)")
            t.expect(!said.contains("taken"), "\(said)")
            t.expectNil(PatternChild.refusal([PatternCheck(question: "value", pattern: "^a$", text: "a")], tool: lampd.binary), "a place is free again")
            let text = #"{"kind":"ask_user_questions","payload":{"version":1,"questionSet":{"schema":"lampboard.question_set.v1","questions":[{"id":"value","prompt":"V?","required":true,"answerMode":"text","textValidation":{"pattern":"(x+x+)+y"}}]}}}"#
            t.expectEqual(file(lampd, "p", text).code, 0)
            let out = respond(lampd, "p", #"{"answers":[{"questionId":"value","otherText":"\#(String(repeating: "x", count: 40))"}]}"#)
            t.expect(out.err.contains("time limit"), out.err)
            t.expectEqual(row(lampd, "p")?.state, .pending)
        },
    ])
}
