import Foundation
import LampBoardCore
import TestKit

/// A runtime's own question as the same card, and its answer back (A-I40). Cases of Paperclip's
/// `native-interaction-bridge` (bridge) and `native-interaction-bridge-closed` (closed), by line.
enum RuntimeQuestionSuite {

    typealias R = RuntimeQuestion
    static let at = Date(timeIntervalSince1970: 1_800_000_000)
    static let asked = PermissionGate.Request(sessionId: "0f8fad5b-d9cb-469f-a165-70867728950e", callId: "toolu_01ABCDEFGHIJKLMNOPQRSTUV", tool: QuestionGate.tool,
                                              line: "Which path?", receivedAt: at, options: ["Safe", "Fast"])
    static func row(_ kind: Engine.RequestKind, _ state: RequestState, result: String? = nil, resolver: String = "person", by: String? = "iphone") -> Engine.Request {
        var row = Engine.Request(item: "q", project: "shop", kind: kind, payload: .null, resolver: resolver, at: at)
        row.state = state
        row.result = result.map { (try? JSONDecoder().decode(Engine.JSON.self, from: Data($0.utf8))) ?? .null }
        row.resolvedBy = by
        return row
    }

    static let suite = TestSuite("a runtime's own question", [

        TestCase("its card: one question, one choice among its options, one item for the session and the call") { t in
            guard let request = R.request(asked), case .questions(let set) = request.payload else { return t.fail("no card") }
            t.expectEqual(set.questions.map(\.prompt), ["Which path?"])
            t.expectEqual(set.questions.first?.options.map(\.label), ["Safe", "Fast"])
            t.expectEqual(set.questions.first?.mode, .single)
            t.expectEqual(request.idempotencyKey, R.id(asked))
            t.expectEqual(R.id(asked), R.id(PermissionGate.Request(sessionId: asked.sessionId, callId: asked.callId, tool: QuestionGate.tool, line: "Other words", receivedAt: at, options: ["A", "B"])))
            t.expectNil(R.request(PermissionGate.Request(sessionId: asked.sessionId, callId: asked.callId, tool: "Bash", line: "rm", receivedAt: at, options: ["Allow", "Deny"])), "a permission is no question")
        },

        // theirs: server/src/__tests__/native-interaction-bridge.test.ts › native interaction bridge › projects supported typed responses through the authorized interaction service
        TestCase("bridge :213: what each kind came to, as the runtime reads it; the answer to the gate while it holds the question, else as words") { t in
            let answered = #"{"version":1,"answers":[{"questionId":"q","optionIds":["o2"]}]}"#
            for (kind, state, result) in [(Engine.RequestKind.requestConfirmation, RequestState.accepted, #"{"version":1,"outcome":"accepted"}"#), (.askUserQuestions, .answered, answered),
                                          (.requestCheckboxConfirmation, .accepted, #"{"version":1,"outcome":"accepted","selectedOptionIds":["guide"]}"#)] {
                let projected = try? R.project(row(kind, state, result: result), agent: "ceo").get()
                t.expectEqual(projected?.status, state.rawValue, kind.rawValue)
                t.expectEqual(projected?.result, row(kind, state, result: result).result, kind.rawValue)
            }
            let partial = try? R.project(row(.requestItemVerdicts, .pending, result: #"{"version":1,"outcome":"resolved","complete":false,"items":[{"id":"one","verdict":"approve"}]}"#), agent: nil).get()
            t.expectEqual(partial?.status, "pending", "a list judged in part")
            t.expectEqual(R.road(row(.askUserQuestions, .answered, result: answered).result, options: asked.options, waiting: true), .gate(1))
            t.expectEqual(R.road(row(.askUserQuestions, .answered, result: answered).result, options: asked.options, waiting: false), .courier("Answered: Fast"))
            for bad in [#"{"answers":[{"questionId":"q","optionIds":["o3"]}]}"#, #"{"answers":[]}"#, #"{"answers":[{"questionId":"q","optionIds":["x1"]}]}"#] {
                t.expectEqual(R.road(row(.askUserQuestions, .answered, result: bad).result, options: asked.options, waiting: true), .none, bad)
            }
        },

        // theirs: server/src/__tests__/native-interaction-bridge.test.ts › native interaction bridge › projects answered questions for legacy adapter wake prompts
        TestCase("bridge :283: an answered question in words, for a runtime that reads words") { t in
            guard let request = R.request(asked) else { return t.fail("no card") }
            let answered = row(.askUserQuestions, .answered, result: #"{"version":1,"answers":[{"questionId":"q","optionIds":["o1"]}]}"#)
            t.expectEqual(R.summary(request, answered), "Resolved questions and answers:\n- Which path?: Safe")
            t.expectNil(R.summary(request, row(.askUserQuestions, .cancelled, result: #"{"version":1,"outcome":"cancelled"}"#)))
            t.expectNil(R.summary(request, row(.askUserQuestions, .expired, result: #"{"version":1,"answers":[{"questionId":"q","optionIds":["o1"]}]}"#)), "only what was answered")
        },

        // theirs: server/src/__tests__/native-interaction-bridge.test.ts › native interaction bridge › fails closed for governed or self-approved interaction %s
        TestCase("bridge :300: one another than the person resolves, or its own agent answered, fails closed") { t in
            t.expectEqual(R.project(row(.requestConfirmation, .accepted, result: #"{"version":1,"outcome":"accepted"}"#, resolver: "ceo"), agent: "ceo"), .failure(.governed))
            t.expectEqual(R.project(row(.requestConfirmation, .accepted, result: #"{"version":1,"outcome":"accepted"}"#, by: "ceo"), agent: "ceo"), .failure(.selfApproved))
        },

        // theirs: server/src/__tests__/native-interaction-bridge-closed.test.ts › native interaction bridge closed interactions › projects withdrawn and cancelled interactions as closed without granting approval
        TestCase("closed :57: withdrawn and cancelled are closed and grant nothing; one still open is unresolved") { t in
            let withdrawn = try? R.project(row(.requestConfirmation, .cancelled, result: #"{"version":1,"outcome":"withdrawn","reason":"No longer needed"}"#), agent: "ceo").get()
            t.expectEqual(withdrawn?.status, "cancelled")
            if case .object(let f)? = withdrawn?.result { t.expectEqual([f["outcome"], f["reason"]], [.string("withdrawn"), .string("No longer needed")]) } else { t.fail("no result") }
            let cancelled = try? R.project(row(.askUserQuestions, .cancelled, result: #"{"version":1,"outcome":"cancelled"}"#), agent: "ceo").get()
            if case .object(let f)? = cancelled?.result { t.expectEqual([f["cancelled"], f["answers"]], [.bool(true), .array([])]) } else { t.fail("no result") }
            t.expectEqual(R.project(row(.requestConfirmation, .pending), agent: "ceo"), .failure(.unresolved))
            t.expectEqual(R.project(row(.requestConfirmation, .pending, result: #"{"version":1,"outcome":"revision_requested"}"#), agent: "ceo"), .failure(.unresolved), "sent back is no answer")
        },
    ])
}
