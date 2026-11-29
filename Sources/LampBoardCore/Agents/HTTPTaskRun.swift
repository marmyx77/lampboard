// Ported from Paperclip (github.com/paperclipai/paperclip),
// server/src/adapters/http/execute.ts at dadbc495 (the body, whose own fields win
// over the configured ones; a status outside 2xx is a failure; the configured
// timeout). MIT, Copyright (c) 2025 Paperclip AI. Changed: the endpoint answers
// with the executor's contract unless the spec says it only takes the work; a
// header's value is read from a file of the person's. See Ported/PAPERCLIP.md.
import Foundation

/// A run of the `http` agent: one request, judged by its answer.
public enum HTTPTaskRun {

    /// What came back.
    public struct Answer: Equatable, Sendable {
        public var status: Int
        public var body: String
        public init(status: Int, body: String) {
            self.status = status
            self.body = body
        }
    }

    /// Why nothing came back.
    public enum Fault: Equatable, Sendable {
        case refused(AgentAddress.Refusal)
        case timedOut(milliseconds: Int)
        /// Nothing was sent.
        case unreachable(String)
        /// It was sent, and the answer was cut.
        case broken(String)
    }

    static let settings = [
        AgentSetting("url", .string, "Its address", required: true),
        AgentSetting("method", .string, "The method", values: ["POST", "PUT", "PATCH"]),
        AgentSetting("headers", .map, "Headers"),
        AgentSetting("headerFiles", .map, "Headers whose value is in a file"),
        AgentSetting("payloadTemplate", .object, "Fields added to what is sent"),
        AgentSetting("timeoutMs", .number, "Milliseconds the request may take, 0 for the run's own time"),
        AgentSetting("answer", .string, "What it answers with", values: ["contract", "accepted"]),
    ]

    static func problem(_ spec: TaskSpec) -> String? {
        if case .failure(let refusal) = AgentAddress.endpoint(spec.text("url")) { return "settings.url: \(refusal.rawValue)" }
        if let timeout = spec.number("timeoutMs"), !(0...86_400_000).contains(timeout) || timeout != timeout.rounded() {
            return "settings.timeoutMs is whole milliseconds, a day at most"
        }
        for (name, value) in spec.map("headers").sorted(by: { $0.key < $1.key }) {
            guard isHeader(name), isValue(value) else { return "settings.headers: «\(name)» is no header" }
            if framing.contains(name.lowercased()) { return "settings.headers: \(name) is the request's own" }
            if SecretRedaction.isSecretName(name.utf8) {
                return "settings.headers: \(name) carries a secret, and a spec is kept in plain text: use headerFiles"
            }
        }
        for (name, path) in spec.map("headerFiles").sorted(by: { $0.key < $1.key }) {
            if framing.contains(name.lowercased()) { return "settings.headerFiles: \(name) is the request's own" }
            guard isHeader(name), path.hasPrefix("/") else { return "settings.headerFiles: \(name) needs a file's absolute path" }
        }
        return nil
    }

    /// What says where the request ends and to whom it is: another would send another request.
    static let framing: Set<String> = ["content-length", "transfer-encoding", "host", "connection", "expect", "te", "trailer", "upgrade", "content-encoding", "content-type"]

    /// A field's name of a header, and no line of two.
    public static func isHeader(_ name: String) -> Bool { name.range(of: "^[A-Za-z0-9!#$%&'*+.^_|~-]{1,100}$", options: .regularExpression) != nil }
    public static func isValue(_ value: String) -> Bool {
        value.utf8.count <= 8192 && value.unicodeScalars.allSatisfy { ($0.value >= 0x20 && $0.value != 0x7F) || $0.value == 0x09 }
    }

    /// Milliseconds the request may take, or nil for the run's own time.
    public static func timeout(_ spec: TaskSpec) -> Int? { spec.number("timeoutMs").flatMap { $0 > 0 ? Int($0) : nil } }

    public static func method(_ spec: TaskSpec) -> String { spec.text("method") ?? "POST" }

    // theirs: server/src/adapters/http/execute.ts#execute at dadbc495
    /// What is sent: the configured fields, and the run's own over them.
    public static func body(_ spec: TaskSpec, run: String?, role: String?) -> Data {
        var object: [String: Engine.JSON] = [:]
        if case .object(let template)? = spec.settings?["payloadTemplate"] { object = template }
        object["task"] = .string(spec.id)
        object["agentId"] = role.map { .string($0) } ?? .null
        object["runId"] = run.map { .string($0) } ?? .null
        object["context"] = json(spec)
        return (try? TaskContract.encoder.encode(object)) ?? Data()
    }

    /// The spec, without what is the sender's own business.
    private static func json(_ spec: TaskSpec) -> Engine.JSON {
        var sent = spec
        sent.settings = nil
        guard let data = try? TaskContract.encoder.encode(sent), let value = try? JSONDecoder().decode(Engine.JSON.self, from: data) else { return .null }
        return value
    }

    // theirs: server/src/adapters/http/execute.ts#execute at dadbc495
    /// - Parameters:
    ///   - address: the request, as it is said to the person: never its query.
    public static func result(spec: TaskSpec, answer: Answer?, fault: Fault? = nil, address: String, startedAt: Date, endedAt: Date,
                              interruption: ClaudeTaskRun.Interruption? = nil, account: String = "default", known: [String] = []) -> TaskResult {
        let verdict = AgentVerdict(spec: spec, startedAt: startedAt, endedAt: endedAt, account: account, known: known)
        if let (outcome, failure) = AgentVerdict.stopped(interruption, spec: spec, tokens: TaskTokens()) {
            return verdict.result(outcome, text: "", failure: failure)
        }
        let request = "HTTP \(method(spec)) \(address)"
        func failed(_ code: RunErrorClass, _ detail: String, outcome: TaskOutcome = .fail, cause: String? = nil) -> TaskResult {
            verdict.result(outcome, text: "", failure: TaskFailure(code: code, detail: detail, cause: cause))
        }
        switch fault {
        case .refused(let refusal)?: return failed(.configuration, "\(request): \(refusal.rawValue)", cause: "http_endpoint_refused")
        case .timedOut(let ms)?: return failed(.timeout, "\(request) timed out after \(ms)ms: its work unknown", outcome: .cantTell)
        case .unreachable(let why)?: return failed(.connection, "\(request) was not reached: \(why)", cause: "provider_connection_failed")
        case .broken(let why)?: return failed(.connection, "\(request) was cut: \(why), its work unknown", outcome: .cantTell, cause: "provider_connection_failed")
        case nil: break
        }
        guard let answer else { return failed(.noResult, "\(request) came back with nothing", outcome: .cantTell) }
        guard (200...299).contains(answer.status) else {
            return failed(statusClass(answer.status), "HTTP invoke failed with status \(answer.status)", cause: RunFailureCause.provider(status: answer.status, kind: nil))
        }
        if spec.text("answer") == "accepted" { return verdict.result(.pass, text: "\(request): \(answer.status)") }
        return CommandTaskRun.result(spec: spec, stdout: answer.body, stderr: "", exitCode: 0, startedAt: startedAt, endedAt: endedAt,
                                     account: account, known: known)
    }

    static func statusClass(_ status: Int) -> RunErrorClass {
        switch status {
        case 401, 403, 407: return .accountAction
        case 408, 429, 502, 503, 504: return .busy
        case 400, 413, 422: return .invalidRequest
        default: return .unclassified
        }
    }
}
