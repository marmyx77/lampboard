// Follows Paperclip's server/src/services/native-runtime/native-interaction-bridge.ts at dadbc495:
// an answer goes first to the request the runtime still waits on, and only else as a
// continuation. MIT, Copyright (c) 2025 Paperclip AI. Changed: the runtime waits on the hooks'
// port, and its answer is the mod's own signed choice. See Ported/PAPERCLIP.md.
import Foundation
import LampBoardCore

/// A session's `AskUserQuestion` held on the hooks' port while the Mac holds it, answered from the
/// Inbox when the person answers there first (A-I40).
///
/// What lampd signs with the node's permission key is narrow on purpose: only a choice, never a
/// permission's verdict (`choose:` and `answer:` are two prefixes the mod tells apart); only for a
/// question the mod proved with that key; only the option the person chose in the Inbox, as the
/// store keeps their answer. Anything else goes on to the Mac as before.
extension HookTee {

    /// The answer the Mac gives, kept for the connection that waits on it.
    final class Captured: @unchecked Sendable {
        private let lock = NSLock()
        private var bytes: [UInt8]?
        func keep(_ answer: [UInt8]) { lock.withLock { bytes = answer } }
        var answer: [UInt8]? { lock.withLock { bytes } }
    }

    /// How often a held question looks at the Inbox.
    static let inboxLook: TimeInterval = 0.25

    // theirs: server/src/services/native-runtime/native-interaction-bridge.ts#materializeNativeInteractionResponses at dadbc495
    /// The signer of this question's choice: nil when it is not one the mod proved with the key,
    /// or nobody here keeps the Inbox's answers.
    func inboxSigner(_ request: HTTPRequest, _ question: PermissionGate.Request) -> ((Int) -> String)? {
        guard inboxChoice != nil, question.tool == QuestionGate.tool, let key = checkKey?(),
              let nonce = request.header("X-LampBoard-Nonce"), let proof = request.header("X-LampBoard-Proof"),
              QuestionGate.isGenuine(key: key, nonce: nonce, proof: proof, session: question.sessionId, call: question.callId) else { return nil }
        return { QuestionGate.signed(choice: $0, key: key, nonce: nonce) }
    }

    /// Passed on to the Mac as ever; whichever answers first, the Mac or the person in the Inbox,
    /// is the answer. With the Mac not there, the session's own dialog asks, as before.
    func held(_ request: HTTPRequest, wait: TimeInterval, _ question: PermissionGate.Request, _ sign: @escaping (Int) -> String) -> Data {
        let captured = Captured(), done = DispatchSemaphore(value: 0)
        final class Reached: @unchecked Sendable { var value = false }
        let reached = Reached(), bytes = forwardBytes(request)
        LampDThread.start { [self] in
            reached.value = deliver(bytes, wait: wait, to: nil, captured: captured)
            done.signal()
        }
        let ask = HTTPRequestParser.response(status: 200, reason: "OK", body: PermissionGate.Verdict.ask.rawValue)
        let deadline = Date().addingTimeInterval(wait)
        while Date() < deadline {
            if done.wait(timeout: .now() + Self.inboxLook) == .success {
                guard reached.value, let answer = captured.answer else { return ask }
                return Data(answer)
            }
            if let choice = inboxChoice?(question), question.options.indices.contains(choice) {
                answeredHere?(question)
                return HTTPRequestParser.response(status: 200, reason: "OK", body: sign(choice))
            }
        }
        return ask
    }
}
