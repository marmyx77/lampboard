// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/hermes/src/gateway/server/execute.ts at dadbc495
// (`resolveSessionKey`, `buildRunBody`, `parseSseFramesForTest`, `handleEvent`,
// `extractOutput`, `parseUsage`, `parseCostUsd`, `mapFinalResultForTest`,
// `normalizeBaseUrl`). MIT, Copyright (c) 2025 Paperclip AI. Changed: the session
// key is a project's role's, or its piece of work's; the requests are made by the
// runner's `curl`, and their answers read here. See Ported/PAPERCLIP.md.
// E-H6.
import Foundation

/// A run of Hermes Agent on its API server: what is sent, and what came back read. Pure.
public enum NousGateway {

    public static let strategies = ["item", "role", "run", "none"]
    /// Theirs: `DEFAULT_POLL_INTERVAL_MS`, `DEFAULT_EVENT_RECONNECT_MS`, `STOP_GRACE_MS`.
    public static let pollSeconds: TimeInterval = 1
    public static let reconnectSeconds: TimeInterval = 1
    public static let stopGrace: TimeInterval = 10

    // theirs: packages/adapters/hermes/src/gateway/server/execute.ts#resolveSessionKey at dadbc495
    /// Which of its conversations a run goes on: the piece of work's by default, so that two
    /// pieces of one role never hear each other.
    public static func sessionKey(_ strategy: String?, project: String?, role: String?, run: String, item: String?) -> String? {
        let who = "lampboard:project:\(project ?? "none"):role:\(role ?? "none")"
        switch strategy ?? "item" {
        case "none": return nil
        case "role": return who
        case "run": return "lampboard:run:\(run)"
        default: return who + (item.map { ":item:\($0)" } ?? ":run:\(run)")
        }
    }

    // theirs: packages/adapters/hermes/src/gateway/server/execute.ts#normalizeBaseUrl at dadbc495
    /// Its dashboard's own address on 9119 is its API's under `/api`.
    public static func base(_ url: String) -> String {
        var out = url.replacingOccurrences(of: #"[?#].*$"#, with: "", options: .regularExpression)
        while out.hasSuffix("/") { out.removeLast() }
        if let at = out.range(of: #"^https?://[^/]+:9119(/chat)?$"#, options: .regularExpression), at.lowerBound == out.startIndex {
            out = out.replacingOccurrences(of: "/chat", with: "") + "/api"
        }
        return out
    }

    static let fallback = "Follow the wake's instructions exactly. Do not expose secrets in logs, comments, or final output."

    // theirs: packages/adapters/hermes/src/gateway/server/execute.ts#buildRunBody at dadbc495
    public static func body(input: String, instructions: String?, sessionKey: String?) -> Data {
        var object: [String: Engine.JSON] = ["input": .string(input), "instructions": .string(instructions?.nilIfBlank ?? fallback)]
        if let sessionKey { object["session_id"] = .string(sessionKey) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(Engine.JSON.object(object))) ?? Data()
    }

    // MARK: what comes back

    public struct Frame: Equatable, Sendable {
        public var event: String?
        public var data: String
    }

    // theirs: packages/adapters/hermes/src/gateway/server/execute.ts#parseSseFramesForTest at dadbc495
    /// The whole frames of a stream, and what is left of one not yet whole.
    public static func frames(_ buffer: String) -> (frames: [Frame], rest: String) {
        let text = buffer.replacingOccurrences(of: "\r\n", with: "\n")
        var out: [Frame] = []
        var rest = Substring(text)
        while let end = rest.range(of: "\n\n") {
            let raw = rest[..<end.lowerBound]
            rest = rest[end.upperBound...]
            var event: String?
            var data: [String] = []
            for line in raw.split(separator: "\n", omittingEmptySubsequences: true) where !line.hasPrefix(":") {
                if line.hasPrefix("event:") { event = line.dropFirst(6).trimmingCharacters(in: .whitespaces) }
                else if line.hasPrefix("data:") { data.append(String(line.dropFirst(5).drop { $0 == " " || $0 == "\t" })) }
            }
            if !data.isEmpty { out.append(Frame(event: event, data: data.joined(separator: "\n"))) }
        }
        return (out, String(rest))
    }

    /// The last word of a run: its status, and what it said with it.
    public struct Terminal: Equatable, Sendable {
        public var run: String
        public var status: String
        public var event: String?
        public var payload: [String: Engine.JSON]
        public var output: String?
    }

    /// A stream read so far: what it said, and whether it is over.
    public struct Reading: Equatable, Sendable {
        public var run: String
        public var chunks: [String] = []
        public var lastEvent: String?
        public var terminal: Terminal?
        /// What is left of a frame not yet whole.
        public var buffer = ""
        public init(run: String) { self.run = run }

        // theirs: packages/adapters/hermes/src/gateway/server/execute.ts#handleEvent at dadbc495
        public mutating func take(_ frame: Frame) {
            guard terminal == nil else { return }
            let parsed = NousGateway.json(frame.data)
            let record = NousFailure.object(parsed) ?? [:]
            let name = NousFailure.text(record["event"]) ?? NousFailure.text(record["type"]) ?? frame.event
            lastEvent = name
            if name == "message.delta", let delta = rawDelta(record) {
                chunks.append(delta)
            }
            let status = NousFailure.text(record["status"])?.lowercased() ?? (name?.hasPrefix("run.") == true ? String(name!.dropFirst(4)) : nil)
            if let status, NousFailure.terminal.contains(status) {
                terminal = Terminal(run: run, status: status, event: name, payload: record, output: NousGateway.output(parsed))
            }
        }

        /// A delta is said as it is, spaces and all.
        private func rawDelta(_ record: [String: Engine.JSON]) -> String? {
            if case .string(let s)? = record["delta"], !s.isEmpty { return s }
            if case .string(let s)? = record["text_delta"], !s.isEmpty { return s }
            return nil
        }

        /// A line of the stream, as `curl` gives it.
        public mutating func feed(_ line: String) {
            buffer += line + "\n"
            let read = NousGateway.frames(buffer)
            buffer = read.rest
            for frame in read.frames { take(frame) }
        }

        /// The stream ended: a frame left without its blank line is read all the same.
        public mutating func close() {
            guard !buffer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let read = NousGateway.frames(buffer + "\n\n")
            buffer = ""
            for frame in read.frames { take(frame) }
        }
    }

    public static func json(_ text: String) -> Engine.JSON? {
        (try? JSONDecoder().decode(Engine.JSON.self, from: Data(text.utf8))) ?? .object(["text": .string(text)])
    }

    /// A status answer of `GET /v1/runs/<id>`, as a terminal one, or nil while it goes.
    public static func status(_ body: String, run: String) -> Terminal? {
        guard let parsed = json(body), let record = NousFailure.object(parsed),
              let status = NousFailure.text(record["status"])?.lowercased(), NousFailure.terminal.contains(status) else { return nil }
        return Terminal(run: run, status: status, event: nil, payload: record, output: output(parsed))
    }

    /// The id of the run `POST /v1/runs` made.
    public static func runId(_ body: String) -> String? {
        guard let record = NousFailure.object(json(body)) else { return nil }
        return NousFailure.text(record["run_id"]) ?? NousFailure.text(record["runId"]) ?? NousFailure.text(record["id"])
    }

    // theirs: packages/adapters/hermes/src/gateway/server/execute.ts#extractOutput at dadbc495
    static func output(_ value: Engine.JSON?) -> String? {
        guard let record = NousFailure.object(value) else { return nil }
        for key in ["output", "result", "text", "summary", "message"] { if let found = NousFailure.text(record[key]) { return found } }
        return output(record["data"]) ?? output(record["payload"])
    }

    // theirs: packages/adapters/hermes/src/gateway/server/execute.ts#parseUsage at dadbc495
    static func tokens(_ record: [String: Engine.JSON]) -> TaskTokens? {
        let source = NousFailure.object(record["usage"]) ?? record
        func n(_ keys: String...) -> Int {
            for key in keys { if case .number(let v)? = source[key], v.isFinite { return max(0, Int(v)) } }
            return 0
        }
        let input = n("input_tokens", "inputTokens", "input"), output = n("output_tokens", "outputTokens", "output")
        let cached = n("cached_input_tokens", "cachedInputTokens")
        guard input > 0 || output > 0 || cached > 0 else { return nil }
        return TaskTokens(input: input, cacheWrite: 0, cacheRead: cached, output: output, calls: 1)
    }

    // theirs: packages/adapters/hermes/src/gateway/server/execute.ts#parseCostUsd at dadbc495
    static func cost(_ record: [String: Engine.JSON]) -> Double? {
        let usage = NousFailure.object(record["usage"])
        for value in [record["cost_usd"], record["costUsd"], usage?["cost_usd"], usage?["costUsd"]] {
            if case .number(let v)? = value, v.isFinite { return v }
            if case .string(let s)? = value, let v = Double(s), v.isFinite { return v }
        }
        return nil
    }

    // theirs: packages/adapters/hermes/src/gateway/server/execute.ts#extractErrorMessage at dadbc495
    static func errorMessage(_ record: [String: Engine.JSON]) -> String? {
        let nested = NousFailure.object(record["error"])
        return NousFailure.text(record["error"]) ?? NousFailure.text(nested?["message"]) ?? NousFailure.text(nested?["detail"])
            ?? NousFailure.text(record["message"]) ?? NousFailure.text(record["detail"]) ?? output(.object(record))
    }

    // theirs: packages/adapters/hermes/src/gateway/server/execute.ts#mapFinalResultForTest at dadbc495
    /// The run's end in the contract: what it said, its class, when it may be asked again.
    public static func result(spec: TaskSpec, terminal: Terminal, chunks: [String], startedAt: Date, endedAt: Date, account: String = "default",
                              known: [String] = []) -> TaskResult {
        let verdict = AgentVerdict(spec: spec, startedAt: startedAt, endedAt: endedAt, account: account, known: known)
        let payload = terminal.payload
        let text = String((terminal.output ?? output(.object(payload)) ?? chunks.joined().trimmingCharacters(in: .whitespacesAndNewlines)).prefix(NousTaskRun.summaryLimit))
        let tokens = tokens(payload) ?? TaskTokens()
        var evidence = RunEvidence(usageComplete: tokens.calls > 0 ? true : nil)
        evidence.model = NousFailure.text(payload["model"]) ?? NousFailure.text(NousFailure.object(payload["usage"])?["model"])
        evidence.billing = RunBilling(provider: "\(NousNames.word)_gateway", biller: "\(NousNames.word)_gateway", kind: .unknown)
        evidence.note("its API server's run \(terminal.run) ended \(terminal.status)" + (terminal.event.map { " (\($0))" } ?? ""))
        func end(_ outcome: TaskOutcome, _ failure: TaskFailure? = nil) -> TaskResult {
            var result = verdict.result(outcome, text: text, tokens: tokens, failure: failure, evidence: evidence)
            result.costUsd = cost(payload)
            return result
        }
        if terminal.status == "completed" {
            if let budget = spec.tokenBudget, tokens.total > budget { return end(.fail, ClaudeTaskRun.overBudget(spec, tokens)) }
            return text.isEmpty ? end(.fail, TaskFailure(code: .emptyResult, detail: "empty result")) : end(.pass)
        }
        let said = errorMessage(payload) ?? "\(NousNames.label) run \(terminal.status)"
        let classified = NousFailure.classify(status: terminal.status, payload: payload, message: said, now: endedAt)
        let detail = String(verdict.clean(said).prefix(300))
        if NousFailure.cancelled.contains(terminal.status), !classified.shutdown {
            return end(.cantTell, TaskFailure(code: .killed, detail: "its API server's run was \(terminal.status): " + detail, cause: "\(NousNames.word)_gateway_cancelled"))
        }
        return end(.fail, TaskFailure(code: classified.code ?? .unclassified, detail: detail, resetsAt: classified.retryNotBefore,
                                      cause: classified.shutdown ? "\(NousNames.word)_gateway_shutdown" : "\(NousNames.word)_gateway_run_failed"))
    }
}

extension NousGateway {

    /// A run that ended before its API server said its last word, or never began there.
    public static func ended(spec: TaskSpec, outcome: TaskOutcome, text: String = "", failure: TaskFailure, startedAt: Date, endedAt: Date,
                             account: String = "default", known: [String] = [], notes: [String] = []) -> TaskResult {
        let verdict = AgentVerdict(spec: spec, startedAt: startedAt, endedAt: endedAt, account: account, known: known)
        var evidence = RunEvidence()
        for note in notes { evidence.note(note) }
        return verdict.result(outcome, text: text, failure: failure, evidence: evidence)
    }

    /// Stopped by the runner's deadline or by the person: its work is not known.
    public static func interrupted(_ interruption: ClaudeTaskRun.Interruption, spec: TaskSpec) -> (TaskOutcome, TaskFailure) {
        AgentVerdict.stopped(interruption, spec: spec, tokens: TaskTokens())
            ?? (.cantTell, TaskFailure(code: .killed, detail: "stopped, its work unknown", cause: "\(NousNames.word)_gateway_stopped"))
    }

    // theirs: packages/adapters/hermes/src/gateway/server/execute.ts#classifyHttpError at dadbc495
    /// Its create request refused: a key, an address, a limit, or a server that is down.
    /// - Parameter retry: its `Retry-After`, as it was written.
    public static func refused(status: Int, body: String, retry: String?, now: Date) -> TaskFailure {
        let code: RunErrorClass
        let cause: String
        var detail = "its API server answered HTTP \(status)"
        switch status {
        case 401, 403:
            (code, cause) = (.loginRequired, "\(NousNames.word)_gateway_auth_failed")
            detail += ": the key in settings.gatewayKeyFile is not its API_SERVER_KEY"
        case 404: (code, cause) = (.configuration, "\(NousNames.word)_gateway_runs_unsupported")
        case 429: (code, cause) = (.busy, "\(NousNames.word)_gateway_rate_limited")
        case 500...: (code, cause) = (.busy, "\(NousNames.word)_gateway_upstream_error")
        default: (code, cause) = (.invalidRequest, "\(NousNames.word)_gateway_protocol_error")
        }
        let payload = NousFailure.object(json(body)) ?? [:]
        let after = retry.flatMap { NousFailure.retryNotBefore(["retry_after": .string($0)], now: now) }
            ?? (code == .busy ? NousFailure.retryNotBefore(payload, now: now) : nil)
        return TaskFailure(code: code, detail: detail, resetsAt: after, cause: cause)
    }
}

extension String {
    fileprivate var nilIfBlank: String? { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self }
}
