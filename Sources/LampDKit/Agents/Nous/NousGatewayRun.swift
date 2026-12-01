// Ported from Paperclip (github.com/paperclipai/paperclip),
// packages/adapters/hermes/src/gateway/server/execute.ts at dadbc495 (`execute`:
// POST /v1/runs with its key, its idempotency key and its session key; its events
// read as they come, and read again from the start when the stream is cut; its
// status asked when there is no stream; `stopRun` and `fetchFinalStatus` when it
// is stopped). MIT, Copyright (c) 2025 Paperclip AI. Changed: every request is the
// system's `curl`, a process of the run whose stop and deadline are the runner's,
// to an address approved as the `http` agent's are; a remote one only over https.
// See Ported/PAPERCLIP.md.
// E-H6.
import Foundation
import LampBoardCore

/// A run of Hermes Agent on its API server (E-H6).
struct NousGatewayRun {
    var curl: String? = CurlRelayTransport.find()
    var resolve: (String) -> [String] = HTTPAgent.resolve
    var pause: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }

    static let mark = "lampd-gateway "

    func unrun(_ call: AgentCall, _ why: String, cause: String? = nil) -> TaskResult {
        TaskRunner.unrun(call.spec, why, cause: cause, started: call.started, now: call.now())
    }

    struct Target {
        let endpoint: AgentAddress.Endpoint
        let approved: [String]
        let headers: String
        let known: [String]
        let base: String
    }

    // theirs: packages/adapters/hermes/src/gateway/server/execute.ts#execute at dadbc495
    func run(_ call: AgentCall) -> TaskResult {
        let spec = call.spec
        func failed(_ code: RunErrorClass, _ why: String, cause: String, outcome: TaskOutcome = .fail, known: [String] = []) -> TaskResult {
            NousGateway.ended(spec: spec, outcome: outcome, failure: TaskFailure(code: code, detail: why, cause: cause), startedAt: call.started, endedAt: call.now(),
                              account: TaskRunner.account(spec), known: call.secrets() + known)
        }
        let base = NousGateway.base(spec.text("gateway") ?? "")
        let endpoint: AgentAddress.Endpoint
        switch AgentAddress.endpoint(base) {
        case .success(let e): endpoint = e
        case .failure(let refusal): return failed(.configuration, "settings.gateway: \(refusal.rawValue)", cause: "\(NousNames.word)_gateway_api_base_url_invalid")
        }
        // Theirs: plain http only on this machine's own addresses; here, only to an origin the person allowed.
        if endpoint.scheme == "http", !call.origins.contains(endpoint.origin) {
            return failed(.configuration, "its API server is asked over https, or at an origin you allowed (agentOrigins)", cause: "\(NousNames.word)_gateway_plain_http_remote_denied")
        }
        let approved: [String]
        switch AgentAddress.approved(endpoint, allowed: call.origins, resolve: resolve) {
        case .success(let all): approved = all
        case .failure(let refusal): return failed(.configuration, "settings.gateway: \(refusal.rawValue)", cause: "\(NousNames.word)_gateway_address_refused")
        }
        guard let curl else { return unrun(call, "no curl on this machine") }
        guard let file = spec.text("gatewayKeyFile"), let data = FileManager.default.contents(atPath: file),
              case let key = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty, HTTPTaskRun.isValue(key) else {
            return failed(.configuration, "its API server's key cannot be read from settings.gatewayKeyFile", cause: "\(NousNames.word)_gateway_api_key_missing")
        }
        let parts = (call.role ?? "").split(separator: "/", maxSplits: 1).map(String.init)
        let item = spec.wake?.items.count == 1 ? spec.wake?.items.first?.id : nil
        let runId = call.run ?? spec.id
        let sessionKey = NousGateway.sessionKey(spec.text("sessionKey"), project: parts.first, role: parts.count > 1 ? parts[1] : nil, run: runId, item: item)
        var lines = ["authorization: Bearer \(key)", "idempotency-key: \(runId)", "expect:"]
        if let sessionKey { lines.append("x-\(NousNames.word)-session-key: \(sessionKey)") }
        guard let headers = HTTPAgent.scratch(lines) else { return unrun(call, "the request's headers could not be written") }
        defer { try? FileManager.default.removeItem(atPath: headers) }
        let target = Target(endpoint: endpoint, approved: approved, headers: headers, known: call.secrets() + [key] + (sessionKey.map { [$0] } ?? []), base: base)

        // theirs: the create request is the dispatch boundary; a 429 or 5xx after it fails closed.
        let overlay = NousInvocation.overlay(operator: call.environment[NousNames.overlay], system: spec.appendSystemPrompt, contract: AgentManual.contract)
        let created = request(call, curl, target, "POST", "/v1/runs", body: NousGateway.body(input: spec.instructions, instructions: overlay, sessionKey: sessionKey))
        switch created {
        case .unrun(let result): return result
        case .fault(let fault):
            if case .unreachable(let why) = fault {
                return failed(.connection, "its API server could not be reached: \(why)", cause: "\(NousNames.word)_gateway_connect_failed", known: target.known)
            }
            // It may have made the run before the answer was cut: nothing is said of its work.
            return failed(.connection, "the request that makes its run was cut: \(fault)", cause: "\(NousNames.word)_gateway_connect_failed", outcome: .cantTell, known: target.known)
        case .answer(let status, let body, let retry):
            guard (200..<300).contains(status) else {
                return NousGateway.ended(spec: spec, outcome: .fail, failure: NousGateway.refused(status: status, body: body, retry: retry, now: call.now()),
                                         startedAt: call.started, endedAt: call.now(), account: TaskRunner.account(spec), known: target.known)
            }
            guard let id = NousGateway.runId(body) else {
                return failed(.unclassified, "its /v1/runs answer did not include run_id", cause: "\(NousNames.word)_gateway_protocol_error", known: target.known)
            }
            return follow(call, curl, target, run: id)
        }
    }

    // MARK: following its run

    /// Its events until its last word, its status asked between, stopped with the run.
    func follow(_ call: AgentCall, _ curl: String, _ target: Target, run id: String) -> TaskResult {
        var reading = NousGateway.Reading(run: id)
        var notes = ["its run \(id) was made"]
        var streams = 0
        func remaining() -> TimeInterval { call.deadline > 0 ? call.deadline - call.now().timeIntervalSince(call.started) : 0 }
        while reading.terminal == nil {
            if call.deadline > 0, remaining() <= 0 { return stopped(call, curl, target, run: id, reading: reading, notes: notes, interruption: .timedOut(seconds: Int(call.deadline))) }
            // Each stream is read whole from its start: what came before is read again, never twice.
            var fresh = NousGateway.Reading(run: id)
            streams += 1
            let streamed = stream(call, curl, target, run: id, deadline: call.deadline > 0 ? max(1, remaining()) : 0) { fresh.feed($0); return fresh.terminal != nil }
            if let output = streamed.output, let stop = TaskRunner.interruption(output, deadline: call.deadline, limits: call.limits),
               fresh.terminal == nil {
                reading = fresh.chunks.isEmpty ? reading : fresh
                return stopped(call, curl, target, run: id, reading: reading, notes: notes, interruption: stop)
            }
            fresh.close()
            if fresh.terminal != nil || fresh.chunks.count >= reading.chunks.count { reading = fresh }
            if reading.terminal != nil { break }
            notes.append(streamed.said ?? "its event stream ended before its run did")
            // theirs: pollStatus, while there is no stream.
            if case .answer(200..<300, let body, _) = request(call, curl, target, "GET", "/v1/runs/\(Self.escaped(id))"),
               let terminal = NousGateway.status(body, run: id) {
                reading.terminal = terminal
                break
            }
            pause(streams > 3 ? NousGateway.pollSeconds : NousGateway.reconnectSeconds)
        }
        var result = NousGateway.result(spec: call.spec, terminal: reading.terminal!, chunks: reading.chunks, startedAt: call.started, endedAt: call.now(),
                                        account: TaskRunner.account(call.spec), known: target.known)
        var evidence = result.run ?? RunEvidence()
        for note in notes { evidence.note(note) }
        evidence.invocation = RunInvocation(tool: curl, arguments: ["POST", target.base + "/v1/runs"], directory: call.spec.folder, variables: [],
                                            home: call.environment["HOME"], configDir: nil, promptCharacters: call.spec.instructions.count)
        result.run = evidence
        return result
    }

    // theirs: packages/adapters/hermes/src/gateway/server/execute.ts#stopRun at dadbc495
    // theirs: packages/adapters/hermes/src/gateway/server/execute.ts#fetchFinalStatus at dadbc495
    /// Stopped by the runner or the person: its run is asked to stop, and its last word read.
    func stopped(_ call: AgentCall, _ curl: String, _ target: Target, run id: String, reading: NousGateway.Reading, notes: [String],
                 interruption: ClaudeTaskRun.Interruption) -> TaskResult {
        var notes = notes
        let asked = request(call, curl, target, "POST", "/v1/runs/\(Self.escaped(id))/stop", deadline: NousGateway.stopGrace)
        if case .answer(200..<300, _, _) = asked { notes.append("its run \(id) was asked to stop") } else { notes.append("its run \(id) could not be asked to stop") }
        let until = Date().addingTimeInterval(NousGateway.stopGrace)
        var last: String?
        while Date() < until {
            guard case .answer(200..<300, let body, _) = request(call, curl, target, "GET", "/v1/runs/\(Self.escaped(id))", deadline: NousGateway.stopGrace) else { break }
            if let terminal = NousGateway.status(body, run: id) { last = terminal.status; break }
            pause(0.5)
        }
        notes.append("its last status: \(last ?? "unknown")")
        let (outcome, failure) = NousGateway.interrupted(interruption, spec: call.spec)
        return NousGateway.ended(spec: call.spec, outcome: outcome, text: reading.chunks.joined(), failure: failure, startedAt: call.started, endedAt: call.now(),
                                 account: TaskRunner.account(call.spec), known: target.known, notes: notes)
    }

    static func escaped(_ id: String) -> String { id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? id }

    // MARK: the requests

    enum Answer {
        case answer(Int, String, String?), fault(HTTPTaskRun.Fault), unrun(TaskResult)
    }

    func words(_ target: Target, method: String, path: String, body: Bool, stream: Bool, timeout: TimeInterval) -> [String] {
        let e = target.endpoint
        var out = ["--disable", "--silent", "--show-error", "--globoff", "--proto", "=http,https", "--max-redirs", "0", "--noproxy", "*",
                   "--connect-timeout", String(HTTPAgent.connectTimeout), "--max-filesize", String(HTTPAgent.answerLimit), "--request", method,
                   "--header", "@" + target.headers, "--header", stream ? "accept: text/event-stream" : "accept: application/json"]
        if stream { out.append("--no-buffer") }
        if body { out += ["--header", "content-type: application/json", "--data-binary", "@-"] }
        out += ["--write-out", "%{stderr}\n\(Self.mark)%{http_code} %{remote_ip} %header{retry-after}\n"]
        if timeout > 0 { out += ["--max-time", String(format: "%.3f", timeout)] }
        if AgentAddress.isName(e.host) {
            out += ["--resolve", "\(e.host):\(e.port):" + target.approved.map { $0.contains(":") ? "[\($0)]" : $0 }.joined(separator: ",")]
        }
        return out + ["--url", target.base + path]
    }

    /// One request, its answer read: its status, its body, what it said of a retry.
    func request(_ call: AgentCall, _ curl: String, _ target: Target, _ method: String, _ path: String, body: Data? = nil,
                 deadline: TimeInterval = 30) -> Answer {
        let invocation = TaskInvocation(tool: curl, arguments: words(target, method: method, path: path, body: body != nil, stream: false, timeout: deadline),
                                        directory: call.spec.folder, environment: [:], input: body ?? Data(), limits: call.limits, adapter: .http)
        let output: TaskProcessOutput
        do { output = try call.process.run(invocation, deadline: deadline + 5) { _ in false } } catch {
            return .unrun(unrun(call, "\(error)", cause: RunFailureCause.of(error)))
        }
        return Self.read(output, approved: target.approved, timeout: Int(deadline * 1000))
    }

    /// Its event stream, a line at a time, until `line` answers true or it ends.
    func stream(_ call: AgentCall, _ curl: String, _ target: Target, run id: String, deadline: TimeInterval,
                line: @escaping (String) -> Bool) -> (output: TaskProcessOutput?, said: String?) {
        let invocation = TaskInvocation(tool: curl, arguments: words(target, method: "GET", path: "/v1/runs/\(Self.escaped(id))/events", body: false, stream: true, timeout: 0),
                                        directory: call.spec.folder, environment: [:], input: Data(), limits: call.limits, adapter: .http)
        do {
            let output = try call.process.run(invocation, deadline: deadline) { text in text.hasPrefix(Self.mark) ? false : line(text) }
            if case .answer(let status, _, _) = Self.read(output, approved: target.approved, timeout: 0), !(200..<300).contains(status) {
                return (output, "its event stream answered HTTP \(status)")
            }
            return (output, nil)
        } catch {
            return (nil, "its event stream could not be read: \(RunFailureCause.of(error))")
        }
    }

    static func read(_ output: TaskProcessOutput, approved: [String], timeout: Int) -> Answer {
        let lines = output.stderr.components(separatedBy: "\n")
        let said = lines.last { $0.hasPrefix(mark) }?.dropFirst(mark.count).split(separator: " ", maxSplits: 2).map(String.init) ?? []
        let why = lines.first { $0.hasPrefix("curl: ") }.map { String($0.dropFirst(6).prefix(200)) } ?? "curl exited \(output.status)"
        switch output.status {
        case 0: break
        case 28 where said.first.flatMap(Int.init) ?? 0 == 0: return .fault(.timedOut(milliseconds: timeout))
        case 5, 6, 7, 35, 51, 58, 60, 77: return .fault(.unreachable(why))
        default: if said.first.flatMap(Int.init) ?? 0 == 0 { return .fault(.broken(why)) }
        }
        guard let status = said.first.flatMap(Int.init), status > 0 else { return .fault(.broken("no status came back")) }
        guard let peer = said.dropFirst().first, approved.contains(where: { AgentAddress.same($0, peer) }) else { return .fault(.refused(.privateNetwork)) }
        let retry = said.count > 2 ? said[2].trimmingCharacters(in: .whitespaces) : nil
        return .answer(status, output.stdout, retry.flatMap { $0.isEmpty || $0.hasPrefix("%") ? nil : $0 })
    }
}
