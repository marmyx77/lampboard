// Follows Paperclip's server/src/services/native-runtime/native-interaction-bridge.ts at dadbc495,
// the projection of a resolved interaction back to the runtime that asked. MIT, Copyright (c) 2025
// Paperclip AI. Changed: the runtime's own question is AskUserQuestion, held by the panel's gate;
// one person answers. See Ported/PAPERCLIP.md.
import Foundation

/// A question a session's runtime puts to the person (A-I40): the same card as an agent's, and
/// its answer back to the runtime by the road that is still open. Engine only: nothing files it yet.
public enum RuntimeQuestion {

    /// The item's id: the session and the call, so that the same question is one item.
    public static func id(_ request: PermissionGate.Request) -> String { "ask-" + String(request.sessionId.prefix(8)) + "-" + String(request.callId.suffix(24)) }

    /// The card of a question the gate holds: one question, one choice among its options.
    public static func request(_ request: PermissionGate.Request) -> ItemRequest? {
        guard request.tool == QuestionGate.tool, (2...4).contains(request.options.count) else { return nil }
        let options = request.options.enumerated().map { Engine.JSON.object(["id": .string("o\($0.offset + 1)"), "label": .string($0.element)]) }
        let question: Engine.JSON = .object(["id": .string("q"), "prompt": .string(request.line), "required": .bool(true), "answerMode": .string("single_select"), "options": .array(options)])
        let json: Engine.JSON = .object(["kind": .string(Engine.RequestKind.askUserQuestions.rawValue), "idempotencyKey": .string(id(request)),
                                         "payload": .object(["version": .number(1), "questionSet": .object(["schema": .string(QuestionSet.schema), "questions": .array([question])])])])
        return ItemRequest.read(json).request
    }

    /// Where an answer goes.
    public enum Road: Equatable, Sendable {
        /// To the gate that still holds the question: the option's place, from 0.
        case gate(Int)
        /// The gate let it go: as words, carried to the session.
        case courier(String)
        /// Nothing it can say.
        case none
    }

    // theirs: server/src/services/native-runtime/native-interaction-bridge.ts#materializeNativeInteractionResponses at dadbc495
    /// - Parameters:
    ///   - result: the request's result, as the store keeps it.
    ///   - waiting: the gate still holds the question.
    public static func road(_ result: Engine.JSON?, options: [String], waiting: Bool) -> Road {
        guard case .object(let fields)? = result, case .array(let answers)? = fields["answers"], case .object(let first)? = answers.first,
              case .array(let picked)? = first["optionIds"], case .string(let id)? = picked.first, id.hasPrefix("o"),
              let n = Int(id.dropFirst()), options.indices.contains(n - 1) else { return .none }
        return waiting ? .gate(n - 1) : .courier("Answered: \(options[n - 1])")
    }

    /// What a request came to, as the runtime that asked reads it.
    public struct Projection: Equatable, Sendable {
        public var status: String
        public var result: Engine.JSON?
    }

    public enum Refusal: String, Error, Equatable, Sendable {
        /// Nobody answered yet: nothing is given.
        case unresolved = "native_interaction_unresolved"
        /// Another than the person was to answer it.
        case governed = "native_interaction_governed_request_unresolved"
        /// Its own agent wrote the answer.
        case selfApproved = "native_interaction_self_approval"
    }

    // theirs: server/src/services/native-runtime/native-interaction-bridge.ts#projectInteractionResponse at dadbc495
    /// Withdrawn or cancelled is closed, and grants nothing; a request another than the person
    /// resolves, or whose own agent answered it, fails closed.
    /// - Parameter agent: who asked: its role, or its conversation.
    public static func project(_ row: Engine.Request, agent: String?) -> Result<Projection, Refusal> {
        guard row.resolver == "person" else { return .failure(.governed) }
        if let by = row.resolvedBy, let agent, by == agent { return .failure(.selfApproved) }
        switch row.state {
        case .pending:
            // A list judged in part says what was judged so far.
            guard row.kind == .requestItemVerdicts, row.result != nil else { return .failure(.unresolved) }
            return .success(Projection(status: "pending", result: row.result))
        case .cancelled:
            var fields: [String: Engine.JSON] = ["version": .number(1)]
            if case .object(let kept)? = row.result { fields = kept }
            if row.kind == .askUserQuestions { fields["cancelled"] = .bool(true); fields["answers"] = .array([]) }
            return .success(Projection(status: "cancelled", result: .object(fields)))
        default: return .success(Projection(status: row.state.rawValue, result: row.result))
        }
    }

    // theirs: server/src/services/native-runtime/native-interaction-bridge.ts#materializeLegacyQuestionResponseWakeProjection at dadbc495
    /// «Resolved questions and answers:» and a line each, for a runtime that reads words; nil for
    /// one that was not answered.
    public static func summary(_ request: ItemRequest, _ row: Engine.Request) -> String? {
        guard row.state == .answered, case .questions(let set) = request.payload, case .object(let fields)? = row.result, case .array(let answers)? = fields["answers"] else { return nil }
        var lines = ["Resolved questions and answers:"]
        for answer in answers {
            guard case .object(let a) = answer, case .string(let id)? = a["questionId"], let question = set.questions.first(where: { $0.id == id }) else { continue }
            var said: [String] = []
            if case .array(let picked)? = a["optionIds"] { said += picked.compactMap { pick in if case .string(let o) = pick { return question.options.first { $0.id == o }?.name }; return nil } }
            if case .string(let text)? = a["otherText"] { said.append(text) }
            lines.append("- \(question.prompt.trimmed): \(said.joined(separator: ", "))")
        }
        return lines.joined(separator: "\n")
    }
}
